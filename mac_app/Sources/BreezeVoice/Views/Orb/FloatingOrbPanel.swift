import AppKit
import SwiftUI

/// Pure geometry helpers for floating orb drag threshold detection and multi-display positioning.
struct OrbWindowPositioner {
    static let dragThreshold: CGFloat = 4.0

    /// Returns true once pointer travel meets or exceeds the drag threshold (4pt Euclidean distance).
    static func isDrag(delta: CGSize) -> Bool {
        hypot(delta.width, delta.height) >= dragThreshold
    }

    /// Clamps `origin` to the screen containing the panel center (or the nearest screen if outside all screens),
    /// keeping the centered orb body visible inside the target screen while allowing multi-monitor dragging
    /// without snapping back to the primary display.
    static func clamp(origin: NSPoint, panelSize: NSSize, screenFrames: [NSRect]) -> NSPoint {
        guard !screenFrames.isEmpty else { return origin }

        let center = NSPoint(
            x: origin.x + panelSize.width / 2,
            y: origin.y + panelSize.height / 2
        )

        let targetScreen = screenFrames.first(where: { $0.contains(center) })
            ?? screenFrames.min(by: {
                squaredDistance(from: center, to: $0) < squaredDistance(from: center, to: $1)
            })
            ?? screenFrames[0]

        // Allow subtle horizontal overhang of transparent side margins while keeping the centered 112pt orb body visible.
        let horizontalOverhang = min(60, max(0, (panelSize.width - 120) / 2))
        let minX = targetScreen.minX - horizontalOverhang
        let maxX = max(minX, targetScreen.maxX - panelSize.width + horizontalOverhang)

        let minY = targetScreen.minY
        let maxY = max(minY, targetScreen.maxY - panelSize.height)

        return NSPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    /// Default bottom-right resting position on the primary display with comfortable corner margins.
    static func defaultOrigin(panelSize: NSSize, primaryScreenFrame: NSRect) -> NSPoint {
        let desired = NSPoint(
            x: primaryScreenFrame.maxX - panelSize.width - 36,
            y: primaryScreenFrame.minY + 48
        )
        return clamp(origin: desired, panelSize: panelSize, screenFrames: [primaryScreenFrame])
    }

    /// Validates a saved origin against all connected screens before falling back to bottom-right of the primary screen.
    static func resolveRestoredOrigin(
        saved: NSPoint?,
        panelSize: NSSize,
        screenFrames: [NSRect],
        primaryScreenFrame: NSRect
    ) -> NSPoint {
        if let saved, saved.x.isFinite, saved.y.isFinite {
            let center = NSPoint(
                x: saved.x + panelSize.width / 2,
                y: saved.y + panelSize.height / 2
            )
            if screenFrames.contains(where: { $0.contains(center) }) {
                return clamp(origin: saved, panelSize: panelSize, screenFrames: screenFrames)
            }
        }
        return defaultOrigin(panelSize: panelSize, primaryScreenFrame: primaryScreenFrame)
    }

    private static func squaredDistance(from point: NSPoint, to rect: NSRect) -> CGFloat {
        let dx: CGFloat
        if point.x < rect.minX {
            dx = rect.minX - point.x
        } else if point.x > rect.maxX {
            dx = point.x - rect.maxX
        } else {
            dx = 0
        }

        let dy: CGFloat
        if point.y < rect.minY {
            dy = rect.minY - point.y
        } else if point.y > rect.maxY {
            dy = point.y - rect.maxY
        } else {
            dy = 0
        }

        return dx * dx + dy * dy
    }
}

/// Minimal panel abstraction for unit-testing `OrbDragCoordinator` without requiring a live screen server.
@MainActor
protocol OrbDraggablePanel: AnyObject {
    var panelFrame: NSRect { get }
    func setPanelOrigin(_ origin: NSPoint)
    func savePosition()
}

/// Ensures single-click dragging and tapping work immediately on the floating non-activating panel
/// even while another application is frontmost.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

/// Coordinates jitter-free dragging of `FloatingOrbPanel` using AppKit global screen coordinates (`NSEvent.mouseLocation`).
@MainActor
final class OrbDragCoordinator: ObservableObject {
    @Published private(set) var isDragging = false

    private weak var panel: (any OrbDraggablePanel)?
    private let screenFramesProvider: () -> [NSRect]
    private var dragStartMouseLocation: NSPoint?
    private var dragStartPanelOrigin: NSPoint?
    private var hasExceededThreshold = false
    private var draggableHoverCount = 0
    private var buttonHoverCount = 0

    init(screenFramesProvider: @escaping () -> [NSRect] = { NSScreen.screens.map(\.visibleFrame) }) {
        self.screenFramesProvider = screenFramesProvider
    }

    func attach(to panel: any OrbDraggablePanel) {
        self.panel = panel
    }

    func beginDrag(at screenLocation: NSPoint = NSEvent.mouseLocation) {
        dragStartMouseLocation = screenLocation
        dragStartPanelOrigin = panel?.panelFrame.origin
        hasExceededThreshold = false
        if isDragging {
            isDragging = false
            updateCursor()
        }
    }

    func updateDrag(at screenLocation: NSPoint = NSEvent.mouseLocation) {
        guard let panel,
              let startMouse = dragStartMouseLocation,
              let startOrigin = dragStartPanelOrigin else {
            return
        }

        let delta = CGSize(
            width: screenLocation.x - startMouse.x,
            height: screenLocation.y - startMouse.y
        )

        if !hasExceededThreshold {
            guard OrbWindowPositioner.isDrag(delta: delta) else { return }
            hasExceededThreshold = true
            isDragging = true
        }

        NSCursor.closedHand.set()

        let desiredOrigin = NSPoint(
            x: startOrigin.x + delta.width,
            y: startOrigin.y + delta.height
        )
        let screenFrames = screenFramesProvider()
        let clampedOrigin = OrbWindowPositioner.clamp(
            origin: desiredOrigin,
            panelSize: panel.panelFrame.size,
            screenFrames: screenFrames
        )
        panel.setPanelOrigin(clampedOrigin)
    }

    /// Ends the current press/drag gesture. Returns `true` if the gesture moved >= 4pt (drag), `false` if it was a tap.
    @discardableResult
    func endDrag(at screenLocation: NSPoint = NSEvent.mouseLocation) -> Bool {
        if hasExceededThreshold {
            updateDrag(at: screenLocation)
        } else if let startMouse = dragStartMouseLocation {
            let finalDelta = CGSize(
                width: screenLocation.x - startMouse.x,
                height: screenLocation.y - startMouse.y
            )
            if OrbWindowPositioner.isDrag(delta: finalDelta) {
                updateDrag(at: screenLocation)
            }
        }

        let didDrag = hasExceededThreshold
        if didDrag {
            panel?.savePosition()
        }

        dragStartMouseLocation = nil
        dragStartPanelOrigin = nil
        hasExceededThreshold = false
        if isDragging {
            isDragging = false
        }
        updateCursor()
        return didDrag
    }

    func cancelDrag() {
        dragStartMouseLocation = nil
        dragStartPanelOrigin = nil
        hasExceededThreshold = false
        draggableHoverCount = 0
        buttonHoverCount = 0
        if isDragging {
            isDragging = false
        }
        NSCursor.arrow.set()
    }

    func setHoveringDraggable(_ hovering: Bool) {
        if hovering {
            draggableHoverCount += 1
        } else {
            draggableHoverCount = max(0, draggableHoverCount - 1)
        }
        updateCursor()
    }

    func setHoveringButton(_ hovering: Bool) {
        if hovering {
            buttonHoverCount += 1
        } else {
            buttonHoverCount = max(0, buttonHoverCount - 1)
        }
        updateCursor()
    }

    private func updateCursor() {
        if isDragging {
            NSCursor.closedHand.set()
        } else if buttonHoverCount > 0 {
            NSCursor.pointingHand.set()
        } else if draggableHoverCount > 0 {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }
}

/// Borderless, transparent, always-on-top floating NSPanel for the detached Aurora Voice Orb.
/// Stays alive independently even after the Main Window is closed, and persists its screen position.
final class FloatingOrbPanel: NSPanel, OrbDraggablePanel {
    private static let posXKey = "BreezeVoice.OrbOriginX"
    private static let posYKey = "BreezeVoice.OrbOriginY"

    let dragCoordinator: OrbDragCoordinator

    var panelFrame: NSRect { frame }

    func setPanelOrigin(_ origin: NSPoint) {
        setFrameOrigin(origin)
    }

    init<Content: View>(rootView: Content) {
        let initialRect = NSRect(x: 0, y: 0, width: 320, height: 270)
        let coordinator = OrbDragCoordinator()
        self.dragCoordinator = coordinator

        super.init(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        coordinator.attach(to: self)

        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        animationBehavior = .utilityWindow

        let hosting = FirstMouseHostingView(rootView: rootView.environmentObject(coordinator))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        contentView = hosting

        restorePosition()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func showFloating() {
        restorePosition()
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }

    func hideFloating() {
        dragCoordinator.cancelDrag()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.orderOut(nil)
            self?.alphaValue = 1
        })
    }

    func savePosition() {
        UserDefaults.standard.set(Double(frame.origin.x), forKey: Self.posXKey)
        UserDefaults.standard.set(Double(frame.origin.y), forKey: Self.posYKey)
    }

    private func restorePosition() {
        let defaults = UserDefaults.standard
        let screenFrames = NSScreen.screens.map(\.visibleFrame)
        let primaryFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let savedOrigin: NSPoint?
        if defaults.object(forKey: Self.posXKey) != nil && defaults.object(forKey: Self.posYKey) != nil {
            savedOrigin = NSPoint(
                x: CGFloat(defaults.double(forKey: Self.posXKey)),
                y: CGFloat(defaults.double(forKey: Self.posYKey))
            )
        } else {
            savedOrigin = nil
        }

        let resolved = OrbWindowPositioner.resolveRestoredOrigin(
            saved: savedOrigin,
            panelSize: frame.size,
            screenFrames: screenFrames.isEmpty ? [primaryFrame] : screenFrames,
            primaryScreenFrame: primaryFrame
        )
        setFrameOrigin(resolved)
    }
}

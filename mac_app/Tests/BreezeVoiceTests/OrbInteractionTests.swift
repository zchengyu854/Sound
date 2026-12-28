import AppKit
import SwiftUI
import Testing
@testable import BreezeVoice

@MainActor
private final class MockDraggablePanel: OrbDraggablePanel {
    var panelFrame: NSRect
    var savedOrigins: [NSPoint] = []
    var setOriginCallCount = 0

    init(frame: NSRect) {
        self.panelFrame = frame
    }

    func setPanelOrigin(_ origin: NSPoint) {
        setOriginCallCount += 1
        panelFrame.origin = origin
    }

    func savePosition() {
        savedOrigins.append(panelFrame.origin)
    }
}

@MainActor
@Test func orbDragCoordinatorSubThresholdPressActsAsTapWithoutMovingOrSaving() {
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let panel = MockDraggablePanel(frame: NSRect(x: 500, y: 300, width: 320, height: 270))
    let coordinator = OrbDragCoordinator(screenFramesProvider: { [screen] })
    coordinator.attach(to: panel)

    coordinator.beginDrag(at: NSPoint(x: 660, y: 435))
    coordinator.updateDrag(at: NSPoint(x: 662, y: 437)) // ~2.83pt < 4pt
    #expect(!coordinator.isDragging)
    #expect(panel.setOriginCallCount == 0)

    let didDrag = coordinator.endDrag(at: NSPoint(x: 661, y: 436))
    #expect(!didDrag)
    #expect(!coordinator.isDragging)
    #expect(panel.panelFrame.origin == NSPoint(x: 500, y: 300))
    #expect(panel.savedOrigins.isEmpty)
}

@MainActor
@Test func orbDragCoordinatorMovesPanelAcrossScreensAndPersistsOnRelease() {
    let primary = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let secondary = NSRect(x: 1440, y: 0, width: 1920, height: 1080)
    let panel = MockDraggablePanel(frame: NSRect(x: 1000, y: 300, width: 320, height: 270))
    let coordinator = OrbDragCoordinator(screenFramesProvider: { [primary, secondary] })
    coordinator.attach(to: panel)

    coordinator.beginDrag(at: NSPoint(x: 1160, y: 435))
    coordinator.updateDrag(at: NSPoint(x: 1164, y: 435)) // exactly 4pt
    #expect(coordinator.isDragging)
    #expect(panel.panelFrame.origin == NSPoint(x: 1004, y: 300))

    // Drag onto secondary monitor
    coordinator.updateDrag(at: NSPoint(x: 2160, y: 535))
    #expect(panel.panelFrame.origin == NSPoint(x: 2000, y: 400))

    let didDrag = coordinator.endDrag(at: NSPoint(x: 2170, y: 545))
    #expect(didDrag)
    #expect(!coordinator.isDragging)
    #expect(panel.panelFrame.origin == NSPoint(x: 2010, y: 410))
    #expect(panel.savedOrigins == [NSPoint(x: 2010, y: 410)])
}

@MainActor
@Test func orbDragCoordinatorFastSwipeDetectedOnEndDragAndCancelResetsState() {
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let panel = MockDraggablePanel(frame: NSRect(x: 400, y: 200, width: 320, height: 270))
    let coordinator = OrbDragCoordinator(screenFramesProvider: { [screen] })
    coordinator.attach(to: panel)

    // Fast swipe where pointer jumps directly past threshold at release
    coordinator.beginDrag(at: NSPoint(x: 500, y: 300))
    let didDrag = coordinator.endDrag(at: NSPoint(x: 550, y: 320))
    #expect(didDrag)
    #expect(panel.panelFrame.origin == NSPoint(x: 450, y: 220))
    #expect(panel.savedOrigins.count == 1)

    // Cancel mid-drag clears isDragging without saving
    coordinator.beginDrag(at: NSPoint(x: 550, y: 320))
    coordinator.updateDrag(at: NSPoint(x: 570, y: 340))
    #expect(coordinator.isDragging)
    coordinator.cancelDrag()
    #expect(!coordinator.isDragging)
    #expect(panel.savedOrigins.count == 1)
}

@MainActor
@Test func firstMouseHostingViewAcceptsFirstMouseForBackgroundDragging() {
    let view = FirstMouseHostingView(rootView: EmptyView())
    #expect(view.acceptsFirstMouse(for: nil))
}

@Test func dynamicIslandChromeVisibilityStateMachine() {
    // Active minimal states hide chrome when idle cursor & no popover
    for minimalPhase in [OrbPhase.idle, .listening, .thinking, .speaking] {
        #expect(!OrbChromePolicy.shouldShowChrome(
            isHovering: false,
            isDragging: false,
            isTonePopoverPresented: false,
            phase: minimalPhase
        ))
    }

    // Hover, drag, or tone popover always reveal chrome
    #expect(OrbChromePolicy.shouldShowChrome(isHovering: true, isDragging: false, isTonePopoverPresented: false, phase: .listening))
    #expect(OrbChromePolicy.shouldShowChrome(isHovering: false, isDragging: true, isTonePopoverPresented: false, phase: .speaking))
    #expect(OrbChromePolicy.shouldShowChrome(isHovering: false, isDragging: false, isTonePopoverPresented: true, phase: .listening))

    // Muted, loading, and error keep chrome visible even without hover
    #expect(OrbChromePolicy.shouldShowChrome(isHovering: false, isDragging: false, isTonePopoverPresented: false, phase: .muted))
    #expect(OrbChromePolicy.shouldShowChrome(isHovering: false, isDragging: false, isTonePopoverPresented: false, phase: .loading))
    #expect(OrbChromePolicy.shouldShowChrome(isHovering: false, isDragging: false, isTonePopoverPresented: false, phase: .error("网络异常")))
}

@Test func orbTapActionRoutesByPhase() {
    #expect(OrbChromePolicy.tapAction(for: .error("err")) == .startCall)
    #expect(OrbChromePolicy.tapAction(for: .speaking) == .stopSpeaking)
    #expect(OrbChromePolicy.tapAction(for: .listening) == .toggleMute)
    #expect(OrbChromePolicy.tapAction(for: .muted) == .toggleMute)
    #expect(OrbChromePolicy.tapAction(for: .thinking) == .toggleMute)
    #expect(OrbChromePolicy.tapAction(for: .loading) == .toggleMute)
    #expect(OrbChromePolicy.tapAction(for: .idle) == .toggleMute)
}

@Test func liveCaptionResolutionFollowsPriority() {
    // 1. Error overrides everything, preferring statusHint over raw error string
    let errWithHint = OrbChromePolicy.resolveCaption(
        phase: .error("raw"),
        userCaption: "hi",
        assistantCaption: "hello",
        statusHint: "麦克风权限未开",
        activeTargetName: "小张"
    )
    #expect(errWithHint == OrbCaptionLine(prefix: "提示", text: "麦克风权限未开", isUser: false))

    let errFallback = OrbChromePolicy.resolveCaption(
        phase: .error("连接失败"),
        userCaption: "",
        assistantCaption: "",
        statusHint: "",
        activeTargetName: "小张"
    )
    #expect(errFallback == OrbCaptionLine(prefix: "提示", text: "连接失败", isUser: false))

    // 2. Assistant caption wins while speaking/thinking
    let speaking = OrbChromePolicy.resolveCaption(
        phase: .speaking,
        userCaption: "今天天气如何",
        assistantCaption: "今天阳光很好",
        statusHint: "",
        activeTargetName: "小张"
    )
    #expect(speaking == OrbCaptionLine(prefix: "小张", text: "今天阳光很好", isUser: false))

    // 3. User caption wins while listening
    let listening = OrbChromePolicy.resolveCaption(
        phase: .listening,
        userCaption: "帮我记一下",
        assistantCaption: "上轮回复",
        statusHint: "",
        activeTargetName: "小张"
    )
    #expect(listening == OrbCaptionLine(prefix: "我", text: "帮我记一下", isUser: true))

    // 4. Empty target name falls back to "对方"
    let fallbackName = OrbChromePolicy.resolveCaption(
        phase: .thinking,
        userCaption: "",
        assistantCaption: "让我想想",
        statusHint: "",
        activeTargetName: ""
    )
    #expect(fallbackName == OrbCaptionLine(prefix: "对方", text: "让我想想", isUser: false))

    // 5. Nothing available -> nil
    let empty = OrbChromePolicy.resolveCaption(
        phase: .listening,
        userCaption: "",
        assistantCaption: "",
        statusHint: "",
        activeTargetName: "小张"
    )
    #expect(empty == nil)
}

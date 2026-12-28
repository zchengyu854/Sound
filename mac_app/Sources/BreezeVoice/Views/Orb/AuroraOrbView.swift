import AppKit
import SwiftUI

enum OrbTapAction: Equatable {
    case startCall
    case stopSpeaking
    case toggleMute
}

struct OrbCaptionLine: Equatable {
    let prefix: String
    let text: String
    let isUser: Bool
}

enum OrbChromePolicy {
    static func shouldShowChrome(
        isHovering: Bool,
        isDragging: Bool,
        isTonePopoverPresented: Bool,
        phase: OrbPhase
    ) -> Bool {
        if isHovering || isDragging || isTonePopoverPresented {
            return true
        }
        switch phase {
        case .muted, .loading, .error:
            return true
        case .idle, .listening, .thinking, .speaking:
            return false
        }
    }

    static func tapAction(for phase: OrbPhase) -> OrbTapAction {
        if case .error = phase {
            return .startCall
        }
        if phase == .speaking {
            return .stopSpeaking
        }
        return .toggleMute
    }

    static func resolveCaption(
        phase: OrbPhase,
        userCaption: String,
        assistantCaption: String,
        statusHint: String,
        activeTargetName: String
    ) -> OrbCaptionLine? {
        let speakerName = activeTargetName.isEmpty ? "对方" : activeTargetName
        if case .error(let err) = phase {
            return OrbCaptionLine(prefix: "提示", text: statusHint.isEmpty ? err : statusHint, isUser: false)
        }
        if !assistantCaption.isEmpty && (phase == .speaking || phase == .thinking) {
            return OrbCaptionLine(prefix: speakerName, text: assistantCaption, isUser: false)
        }
        if !userCaption.isEmpty {
            return OrbCaptionLine(prefix: "我", text: userCaption, isUser: true)
        }
        if !assistantCaption.isEmpty {
            return OrbCaptionLine(prefix: speakerName, text: assistantCaption, isUser: false)
        }
        if !statusHint.isEmpty {
            return OrbCaptionLine(prefix: "", text: statusHint, isUser: false)
        }
        return nil
    }
}

struct AuroraOrbView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var call: VoiceCallController
    @EnvironmentObject private var dragCoordinator: OrbDragCoordinator

    @ViewState private var isHovering = false
    @ViewState private var isTonePopoverPresented = false
    @ViewState private var isToneButtonHovered = false
    @ViewState private var hoverDismissTask: Task<Void, Never>?

    private var showChrome: Bool {
        OrbChromePolicy.shouldShowChrome(
            isHovering: isHovering,
            isDragging: dragCoordinator.isDragging,
            isTonePopoverPresented: isTonePopoverPresented,
            phase: call.phase
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            // Subtle transparent hover-bridge active ONLY while the pointer is hovering,
            // preventing flicker as the cursor crosses the gap between the orb and top/bottom chrome.
            if isHovering {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color.white.opacity(0.001))
                    .frame(width: 240, height: 256)
                    .padding(.top, 6)
            }

            VStack(spacing: 8) {
                // Slot 1 (fixed 28pt): Top status pill with subtle drag grip
                topStatusPill
                    .frame(height: 28)
                    .opacity(showChrome ? 1 : 0)
                    .scaleEffect(showChrome ? 1 : 0.92, anchor: .bottom)
                    .offset(y: showChrome ? 0 : 5)
                    .allowsHitTesting(showChrome)

                // Slot 2 (fixed 112pt): Fluid Aurora Glass Orb — always vertically anchored
                ZStack {
                    AuroraSphereCanvas(phase: call.phase, level: CGFloat(call.audioLevel))
                        .frame(width: 112, height: 112)
                        .scaleEffect(dragCoordinator.isDragging ? 1.04 : 1.0)
                        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: dragCoordinator.isDragging)

                    // Subtle center icon for muted/loading/error states
                    if call.phase == .muted {
                        Image(systemName: "mic.slash.fill")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(.white.opacity(0.88))
                    } else if call.phase == .loading {
                        ProgressView()
                            .controlSize(.regular)
                            .tint(.white)
                    } else if case .error = call.phase {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(.white.opacity(0.92))
                    }
                }
                .frame(width: 112, height: 112)
                .contentShape(Circle())
                .modifier(OrbDragAndTapModifier(onTap: handleOrbTap))

                // Slot 3 (fixed 50pt): Minimal frosted-glass live caption card (visible whenever non-empty)
                liveCaptionSlot
                    .frame(height: 50)

                // Slot 4 (fixed 40pt): Compact Dynamic-Island action dock
                bottomDock
                    .frame(height: 40)
                    .opacity(showChrome ? 1 : 0)
                    .scaleEffect(showChrome ? 1 : 0.92, anchor: .top)
                    .offset(y: showChrome ? 0 : -5)
                    .allowsHitTesting(showChrome)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: showChrome)
        }
        .frame(width: 320, height: 270, alignment: .top)
        .background(Color.clear)
        .onHover { hovering in
            hoverDismissTask?.cancel()
            if hovering {
                isHovering = true
            } else {
                hoverDismissTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 220_000_000)
                    guard !Task.isCancelled else { return }
                    isHovering = false
                }
            }
        }
        .onDisappear {
            hoverDismissTask?.cancel()
            isHovering = false
            isTonePopoverPresented = false
        }
    }

    private func handleOrbTap() {
        switch OrbChromePolicy.tapAction(for: call.phase) {
        case .startCall:
            Task { await call.startCall() }
        case .stopSpeaking:
            call.stopSpeakingManually()
        case .toggleMute:
            call.toggleMute()
        }
    }

    private var topStatusPill: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.42))

            Circle()
                .fill(statusDotColor)
                .frame(width: 6.5, height: 6.5)

            Text(call.activeTargetName.isEmpty ? store.activeTargetDisplayName : call.activeTargetName)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.94))
                .lineLimit(1)

            Text("·")
                .foregroundStyle(.white.opacity(0.42))

            Text(call.phase.label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.76))
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().fill(Color(red: 0.07, green: 0.09, blue: 0.14).opacity(0.80)))
        )
        .overlay(Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 0.7))
        .shadow(color: .black.opacity(0.24), radius: 8, y: 3)
        .contentShape(Capsule())
        .modifier(OrbDragAndTapModifier(onTap: nil))
    }

    private var bottomDock: some View {
        HStack(spacing: 9) {
            OrbActionButton(
                icon: call.isMuted ? "mic.slash.fill" : "mic.fill",
                tooltip: call.isMuted ? "取消静音" : "静音",
                isActive: call.isMuted,
                tint: call.isMuted ? .orange : .white
            ) {
                call.toggleMute()
            }

            if call.phase == .speaking || call.phase == .thinking {
                OrbActionButton(
                    icon: "hand.raised.fill",
                    tooltip: "打断并停止播报",
                    isActive: false,
                    tint: .yellow
                ) {
                    call.stopSpeakingManually()
                }
            }

            OrbActionButton(
                icon: "plus.bubble",
                tooltip: "新开一段对话",
                isActive: false,
                tint: .white
            ) {
                Task { await call.startNewConversation() }
            }

            if let activeVoice = store.activeVoice {
                let isCustomTone = activeVoice.effectiveTone != "default"
                Button {
                    isTonePopoverPresented.toggle()
                } label: {
                    Image(systemName: "theatermasks.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isCustomTone ? Color.cyan : Color.white.opacity(0.92))
                        .frame(width: 28, height: 28)
                        .background(
                            Circle().fill(
                                isTonePopoverPresented
                                    ? Color.cyan.opacity(0.28)
                                    : (isCustomTone ? Color.cyan.opacity(0.18) : Color.white.opacity(0.12))
                            )
                        )
                        .overlay(
                            Circle().strokeBorder(
                                isTonePopoverPresented ? Color.cyan.opacity(0.65) : Color.clear,
                                lineWidth: 0.8
                            )
                        )
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    guard hovering != isToneButtonHovered else { return }
                    isToneButtonHovered = hovering
                    dragCoordinator.setHoveringButton(hovering)
                }
                .onDisappear {
                    if isToneButtonHovered {
                        isToneButtonHovered = false
                        dragCoordinator.setHoveringButton(false)
                    }
                }
                .help("切换说话语气与变调幅度")
                .popover(isPresented: $isTonePopoverPresented, arrowEdge: .bottom) {
                    OrbTonePopoverView(
                        voice: activeVoice,
                        onSelectTone: { preset in
                            Task {
                                await store.updateVoiceTone(
                                    voiceId: activeVoice.id,
                                    preset: preset,
                                    cfg: activeVoice.effectiveToneCfg
                                )
                            }
                        },
                        onSelectStrength: { cfg in
                            Task {
                                await store.updateVoiceTone(
                                    voiceId: activeVoice.id,
                                    preset: activeVoice.effectiveTone,
                                    cfg: cfg
                                )
                            }
                        }
                    )
                }
            }

            OrbActionButton(
                icon: "slider.horizontal.3",
                tooltip: "打开主窗口与设置",
                isActive: false,
                tint: .white
            ) {
                store.onOpenMainWindow?(nil)
            }

            OrbActionButton(
                icon: "xmark",
                tooltip: "挂断并收起 (\(store.hotkeyConfig.displayString))",
                isActive: true,
                tint: .red
            ) {
                store.hideOrbAndHangUp()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().fill(Color(red: 0.07, green: 0.09, blue: 0.14).opacity(0.82)))
                .contentShape(Capsule())
                .modifier(OrbDragAndTapModifier(onTap: nil))
        )
        .overlay(
            Capsule()
                .strokeBorder(.white.opacity(0.20), lineWidth: 0.7)
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.26), radius: 10, y: 4)
    }

    @ViewBuilder
    private var liveCaptionSlot: some View {
        let activeLine = OrbChromePolicy.resolveCaption(
            phase: call.phase,
            userCaption: call.userCaption,
            assistantCaption: call.assistantCaption,
            statusHint: call.statusHint,
            activeTargetName: call.activeTargetName
        )

        if let line = activeLine {
            HStack(alignment: .top, spacing: 6) {
                if !line.prefix.isEmpty {
                    Text(line.prefix)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(line.isUser ? Color.cyan : Color.white.opacity(0.85))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule().fill(line.isUser ? Color.cyan.opacity(0.22) : Color.white.opacity(0.15))
                        )
                }
                Text(line.text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: 288)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(red: 0.07, green: 0.09, blue: 0.14).opacity(0.80))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.7)
            )
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .modifier(OrbDragAndTapModifier(onTap: nil))
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
            .animation(.easeOut(duration: 0.16), value: line.text)
        } else {
            Color.clear
                .allowsHitTesting(false)
        }
    }

    private var statusDotColor: Color {
        switch call.phase {
        case .listening: return Color(red: 0.25, green: 0.85, blue: 1.0)
        case .thinking: return Color(red: 0.85, green: 0.58, blue: 1.0)
        case .speaking: return Color(red: 0.22, green: 0.58, blue: 1.0)
        case .muted: return .orange
        case .loading: return .yellow
        case .error: return .red
        case .idle: return .gray
        }
    }
}

/// Unified drag-and-tap gesture modifier backed by AppKit global `NSEvent.mouseLocation`.
/// Movement < 4pt triggers `onTap` on mouse-up; movement >= 4pt smoothly moves the `FloatingOrbPanel`.
private struct OrbDragAndTapModifier: ViewModifier {
    @EnvironmentObject private var dragCoordinator: OrbDragCoordinator
    @ViewState private var isTrackingGesture = false
    @ViewState private var isHoveringElement = false

    let onTap: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                guard hovering != isHoveringElement else { return }
                isHoveringElement = hovering
                dragCoordinator.setHoveringDraggable(hovering)
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        let mouse = NSEvent.mouseLocation
                        if !isTrackingGesture {
                            isTrackingGesture = true
                            dragCoordinator.beginDrag(at: mouse)
                        }
                        dragCoordinator.updateDrag(at: mouse)
                    }
                    .onEnded { _ in
                        let mouse = NSEvent.mouseLocation
                        let didDrag = dragCoordinator.endDrag(at: mouse)
                        isTrackingGesture = false
                        if !didDrag {
                            onTap?()
                        }
                    }
            )
            .onDisappear {
                if isHoveringElement {
                    isHoveringElement = false
                    dragCoordinator.setHoveringDraggable(false)
                }
                if isTrackingGesture {
                    isTrackingGesture = false
                    dragCoordinator.cancelDrag()
                }
            }
    }
}

/// Dark frosted SwiftUI popover for switching voice tone preset & strength from the floating orb dock.
private struct OrbTonePopoverView: View {
    let voice: Voice
    let onSelectTone: (String) -> Void
    let onSelectStrength: (Double) -> Void

    @ViewState private var hoveredKey: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("切换语气")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, 8)
                .padding(.top, 2)

            VStack(spacing: 2) {
                ForEach(VoiceToneOption.allCases.filter { $0 != .custom }) { option in
                    let isSelected = voice.effectiveTone == option.rawValue
                    let rowKey = "tone_\(option.rawValue)"
                    Button {
                        onSelectTone(option.rawValue)
                    } label: {
                        HStack(spacing: 8) {
                            Text(option.label)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? Color.cyan : Color.white.opacity(0.92))
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(Color.cyan)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(
                                    isSelected
                                        ? Color.cyan.opacity(0.16)
                                        : (hoveredKey == rowKey ? Color.white.opacity(0.10) : Color.clear)
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredKey = hovering ? rowKey : (hoveredKey == rowKey ? nil : hoveredKey)
                    }
                }
            }

            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(height: 0.7)
                .padding(.horizontal, 4)

            Text("变调幅度")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, 8)

            VStack(spacing: 2) {
                ForEach(VoiceToneStrength.allCases) { strength in
                    let isSelected = VoiceToneStrength.nearest(to: voice.effectiveToneCfg) == strength
                    let rowKey = "strength_\(strength.rawValue)"
                    Button {
                        onSelectStrength(strength.rawValue)
                    } label: {
                        HStack(spacing: 8) {
                            Text(strength.label)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? Color.cyan : Color.white.opacity(0.92))
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(Color.cyan)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(
                                    isSelected
                                        ? Color.cyan.opacity(0.16)
                                        : (hoveredKey == rowKey ? Color.white.opacity(0.10) : Color.clear)
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredKey = hovering ? rowKey : (hoveredKey == rowKey ? nil : hoveredKey)
                    }
                }
            }
        }
        .padding(10)
        .frame(width: 204)
        .background(
            Color(red: 0.08, green: 0.10, blue: 0.15).opacity(0.88)
                .background(.ultraThinMaterial)
        )
        .preferredColorScheme(.dark)
    }
}

private struct OrbActionButton: View {
    @EnvironmentObject private var dragCoordinator: OrbDragCoordinator
    @ViewState private var isHovered = false

    let icon: String
    let tooltip: String
    let isActive: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isActive ? .white : tint.opacity(isHovered ? 1.0 : 0.90))
                .frame(width: 28, height: 28)
                .background(
                    Circle().fill(
                        isActive
                            ? tint.opacity(isHovered ? 0.95 : 0.85)
                            : Color.white.opacity(isHovered ? 0.22 : 0.12)
                    )
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            guard hovering != isHovered else { return }
            isHovered = hovering
            dragCoordinator.setHoveringButton(hovering)
        }
        .onDisappear {
            if isHovered {
                isHovered = false
                dragCoordinator.setHoveringButton(false)
            }
        }
        .help(tooltip)
    }
}

/// Animated aurora glass sphere driven by TimelineView & live audio amplitude.
private struct AuroraSphereCanvas: View {
    let phase: OrbPhase
    let level: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let colors = palette(for: phase)
            let boost = min(1.0, max(0.0, level))
            let breathe = 1.0 + sin(t * speed(for: phase)) * 0.035 + boost * 0.14

            ZStack {
                // Outer ambient aurora halo
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [colors.primary.opacity(0.45 + boost * 0.35), colors.secondary.opacity(0.12), .clear],
                            center: .center,
                            startRadius: 24,
                            endRadius: 60
                        )
                    )
                    .scaleEffect(breathe * 1.08)
                    .blur(radius: 10)

                // Expanding sound wave ring when speaking or listening loudly
                if boost > 0.08 && (phase == .speaking || phase == .listening) {
                    Circle()
                        .strokeBorder(
                            LinearGradient(colors: [colors.primary.opacity(0.65), colors.accent.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1.5
                        )
                        .frame(width: 86, height: 86)
                        .scaleEffect(1.0 + boost * 0.32)
                        .opacity(Double(0.25 + boost * 0.55))
                }

                // Core fluid aurora orb
                Canvas { context, size in
                    let rect = CGRect(origin: .zero, size: size)
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let radius = min(size.width, size.height) * 0.36 * breathe
                    let orbPath = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))

                    context.clip(to: orbPath)

                    // Base deep glass gradient
                    context.fill(
                        orbPath,
                        with: .radialGradient(
                            Gradient(colors: [colors.core, colors.primary, colors.deep]),
                            center: CGPoint(x: center.x - radius * 0.25, y: center.y - radius * 0.25),
                            startRadius: 2,
                            endRadius: radius * 1.35
                        )
                    )

                    // Swirling aurora blobs inside the sphere
                    let angle1 = t * speed(for: phase)
                    let angle2 = -t * speed(for: phase) * 0.72 + 1.8
                    let drift = radius * (0.28 + boost * 0.16)

                    let blob1Center = CGPoint(x: center.x + cos(angle1) * drift, y: center.y + sin(angle1) * drift)
                    let blob2Center = CGPoint(x: center.x + cos(angle2) * drift, y: center.y + sin(angle2) * drift)

                    context.addFilter(.blur(radius: 12))
                    context.fill(
                        Path(ellipseIn: CGRect(x: blob1Center.x - radius * 0.72, y: blob1Center.y - radius * 0.72, width: radius * 1.44, height: radius * 1.44)),
                        with: .color(colors.secondary.opacity(0.75))
                    )
                    context.fill(
                        Path(ellipseIn: CGRect(x: blob2Center.x - radius * 0.62, y: blob2Center.y - radius * 0.62, width: radius * 1.24, height: radius * 1.24)),
                        with: .color(colors.accent.opacity(0.72))
                    )
                    let _ = rect
                }
                .overlay(
                    // Specular glass highlight + crisp rim
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.75), .white.opacity(0.12), colors.accent.opacity(0.45)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.4
                        )
                        .frame(width: 80 * breathe, height: 80 * breathe)
                )
                .overlay(
                    Ellipse()
                        .fill(
                            LinearGradient(colors: [.white.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                        )
                        .frame(width: 44 * breathe, height: 22 * breathe)
                        .offset(y: -20 * breathe)
                        .blur(radius: 2)
                )
                .shadow(color: colors.primary.opacity(0.45), radius: 14, y: 6)
            }
        }
    }

    private func speed(for phase: OrbPhase) -> Double {
        switch phase {
        case .thinking: return 2.8
        case .speaking: return 2.2
        case .listening: return 1.3
        case .loading: return 1.8
        case .muted, .idle, .error: return 0.5
        }
    }

    private func palette(for phase: OrbPhase) -> (core: Color, primary: Color, secondary: Color, accent: Color, deep: Color) {
        switch phase {
        case .listening:
            return (
                core: Color(red: 0.72, green: 0.96, blue: 1.0),
                primary: Color(red: 0.14, green: 0.65, blue: 0.98),
                secondary: Color(red: 0.16, green: 0.88, blue: 0.85),
                accent: Color(red: 0.35, green: 0.55, blue: 1.0),
                deep: Color(red: 0.05, green: 0.18, blue: 0.42)
            )
        case .thinking:
            return (
                core: Color(red: 0.98, green: 0.88, blue: 1.0),
                primary: Color(red: 0.56, green: 0.34, blue: 0.96),
                secondary: Color(red: 0.96, green: 0.58, blue: 0.32),
                accent: Color(red: 0.82, green: 0.36, blue: 0.92),
                deep: Color(red: 0.18, green: 0.08, blue: 0.36)
            )
        case .speaking:
            return (
                core: Color(red: 0.82, green: 0.95, blue: 1.0),
                primary: Color(red: 0.12, green: 0.42, blue: 0.98),
                secondary: Color(red: 0.18, green: 0.82, blue: 1.0),
                accent: Color(red: 0.45, green: 0.32, blue: 1.0),
                deep: Color(red: 0.04, green: 0.12, blue: 0.44)
            )
        case .muted:
            return (
                core: Color(red: 0.82, green: 0.84, blue: 0.88),
                primary: Color(red: 0.42, green: 0.45, blue: 0.52),
                secondary: Color(red: 0.62, green: 0.56, blue: 0.48),
                accent: Color(red: 0.32, green: 0.35, blue: 0.42),
                deep: Color(red: 0.14, green: 0.16, blue: 0.20)
            )
        case .loading:
            return (
                core: Color(red: 0.92, green: 0.95, blue: 1.0),
                primary: Color(red: 0.32, green: 0.56, blue: 0.88),
                secondary: Color(red: 0.55, green: 0.72, blue: 0.96),
                accent: Color(red: 0.42, green: 0.48, blue: 0.82),
                deep: Color(red: 0.10, green: 0.16, blue: 0.32)
            )
        case .error:
            return (
                core: Color(red: 1.0, green: 0.84, blue: 0.82),
                primary: Color(red: 0.90, green: 0.26, blue: 0.26),
                secondary: Color(red: 0.98, green: 0.52, blue: 0.24),
                accent: Color(red: 0.75, green: 0.16, blue: 0.32),
                deep: Color(red: 0.32, green: 0.06, blue: 0.10)
            )
        case .idle:
            return (
                core: Color(red: 0.85, green: 0.92, blue: 1.0),
                primary: Color(red: 0.24, green: 0.46, blue: 0.84),
                secondary: Color(red: 0.32, green: 0.68, blue: 0.86),
                accent: Color(red: 0.40, green: 0.45, blue: 0.78),
                deep: Color(red: 0.08, green: 0.14, blue: 0.28)
            )
        }
    }
}

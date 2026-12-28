import SwiftUI

/// Uses the native SwiftUI.State property wrapper directly so CommandLineTools builds without Xcode's SwiftUIMacros plugin.
typealias ViewState = SwiftUI.State

enum BackendStatusLevel: Equatable {
    case healthy
    case loading
    case error
}

struct BackendStatusSummary: Equatable {
    let level: BackendStatusLevel
    let text: String
}

enum MainWindowLogic {
    static func compactLabel(for section: MainSidebarSection) -> String {
        switch section {
        case .conversations: return "对话"
        case .characters: return "人物"
        case .voices: return "声音"
        case .settings: return "设置"
        }
    }

    static func evaluateBackend(
        health: HealthStatus?,
        backendState: BackendLifecycleState
    ) -> BackendStatusSummary {
        guard let h = health else {
            if case .starting = backendState {
                return BackendStatusSummary(level: .loading, text: backendState.label)
            }
            return BackendStatusSummary(level: .error, text: backendState.label)
        }
        if let err = h.serviceError, !err.isEmpty {
            return BackendStatusSummary(level: .error, text: err)
        }
        if h.acceptingTasks == false {
            return BackendStatusSummary(level: .error, text: "引擎已停止接收任务")
        }
        if h.modelStatus == "failed" {
            return BackendStatusSummary(level: .error, text: "语音模型加载失败")
        }
        if h.modelStatus == "loading" {
            return BackendStatusSummary(level: .loading, text: "Breeze 语音模型加载中…")
        }
        if !h.llmConfigured {
            return BackendStatusSummary(level: .healthy, text: "待配置大模型")
        }
        return BackendStatusSummary(
            level: .healthy,
            text: h.busy ? "本地引擎合成中…" : "本地引擎已就绪"
        )
    }
}

struct MainWindowView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var backend: BackendManager
    @ObservedObject var call: VoiceCallController

    @Namespace private var tabNamespace
    @ViewState private var showEnginePopover = false

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(BreezePalette.hairline)
                    .frame(height: 0.5)

                Group {
                    switch store.selectedSection {
                    case .conversations:
                        ChatHistoryView(store: store)
                    case .characters:
                        CharactersView(store: store)
                    case .voices:
                        VoicesView(store: store)
                    case .settings:
                        SettingsView(store: store, backend: backend, call: call)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(BreezePalette.canvas)

            if let toast = store.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BreezePalette.accent)
                    Text(toast)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(
                    Capsule()
                        .fill(BreezePalette.surface)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                )
                .shadow(color: Color.black.opacity(0.14), radius: 14, x: 0, y: 5)
                .padding(.bottom, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: store.toastMessage)
        .toolbar {
            ToolbarItem(placement: .principal) {
                segmentedNavBar
            }

            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 8) {
                    ToolbarOrbCapsule(store: store)
                    engineStatusButton
                }
            }
        }
        .frame(minWidth: 860, minHeight: 580)
    }

    // MARK: - Centered Segmented Pill Navigation

    private var segmentedNavBar: some View {
        HStack(spacing: 2) {
            ForEach(MainSidebarSection.allCases) { section in
                let isSelected = store.selectedSection == section
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        store.selectedSection = section
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: section.icon)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        Text(compactLabel(for: section))
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(BreezePalette.surface)
                                .overlay(
                                    Capsule()
                                        .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                                )
                                .shadow(color: Color.black.opacity(0.06), radius: 2, x: 0, y: 1)
                                .matchedGeometryEffect(id: "MainNavActivePill", in: tabNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(BreezePalette.surfaceSubtle.opacity(0.9))
        )
        .overlay(
            Capsule()
                .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
        )
    }

    private func compactLabel(for section: MainSidebarSection) -> String {
        MainWindowLogic.compactLabel(for: section)
    }

    // MARK: - Engine Status Dot & Popover

    private var engineStatusButton: some View {
        Button {
            showEnginePopover.toggle()
        } label: {
            ZStack {
                Circle()
                    .fill(BreezePalette.surface)
                    .frame(width: 28, height: 28)
                    .overlay(
                        Circle()
                            .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                    )
                Circle()
                    .fill(backendStatusColor)
                    .frame(width: 8, height: 8)
                    .shadow(color: backendStatusColor.opacity(0.45), radius: 3)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(backendStatusText)
        .popover(isPresented: $showEnginePopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(backendStatusColor)
                        .frame(width: 8, height: 8)
                    Text(backendStatusText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(backendStatusColor == .red ? .red : .primary)
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 6) {
                    engineDetailRow(
                        title: "语音引擎",
                        value: ttsStatusLabel,
                        isHealthy: store.health?.isTTSReady == true
                    )
                    engineDetailRow(
                        title: "语音识别",
                        value: sttStatusLabel,
                        isHealthy: store.health?.isSTTReady == true
                    )
                    engineDetailRow(
                        title: "大模型接口",
                        value: store.health?.llmConfigured == true ? "已配置" : "未配置",
                        isHealthy: store.health?.llmConfigured == true
                    )
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(BreezePalette.surfaceSubtle.opacity(0.75))
                )

                HStack(spacing: 8) {
                    Button {
                        Task { await store.refreshEverything() }
                    } label: {
                        Label("刷新状态", systemImage: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if backendStatusColor == .red {
                        Button {
                            Task {
                                await backend.restartManagedBackend(api: store.api)
                                await store.refreshEverything()
                            }
                        } label: {
                            Label("重启引擎", systemImage: "arrow.triangle.2.circlepath")
                                .font(.system(size: 12, weight: .medium))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.small)
                    }
                }
            }
            .padding(14)
            .frame(width: 268)
        }
    }

    private func engineDetailRow(title: String, value: String, isHealthy: Bool) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isHealthy ? Color.primary : Color.secondary)
        }
    }

    private var ttsStatusLabel: String {
        guard let h = store.health else { return backend.state.label }
        switch h.modelStatus {
        case "ready": return h.busy ? "合成中" : "已就绪"
        case "loading": return "加载中…"
        case "failed": return "加载失败"
        default: return h.modelStatus
        }
    }

    private var sttStatusLabel: String {
        guard let h = store.health else { return "未连接" }
        switch h.sttStatus {
        case "ready": return "已就绪"
        case "loading": return "加载中…"
        case "failed": return "加载失败"
        default: return h.sttStatus
        }
    }

    private var backendStatusSummary: BackendStatusSummary {
        MainWindowLogic.evaluateBackend(health: store.health, backendState: backend.state)
    }

    private var backendStatusColor: Color {
        switch backendStatusSummary.level {
        case .healthy: return .green
        case .loading: return .yellow
        case .error: return .red
        }
    }

    private var backendStatusText: String {
        backendStatusSummary.text
    }
}

// MARK: - Unified Toolbar Orb Capsule

private struct ToolbarOrbCapsule: View {
    @ObservedObject var store: AppStore

    private var activeIsCharacter: Bool {
        if let cid = store.activeCharacterId, store.characters.contains(where: { $0.id == cid }) {
            return true
        }
        if store.activeVoiceId != nil {
            return false
        }
        return !store.characters.isEmpty
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left: Active target selector Menu
            Menu {
                if !store.characters.isEmpty {
                    Section("人物") {
                        ForEach(store.characters) { char in
                            Button {
                                store.selectVoiceTarget(.character(char.id))
                            } label: {
                                HStack {
                                    Text(char.name)
                                    if store.activeCharacterId == char.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                }
                if !store.voices.isEmpty {
                    Section("仅声音") {
                        ForEach(store.voices) { voice in
                            Button {
                                store.selectVoiceTarget(.voice(voice.id))
                            } label: {
                                HStack {
                                    Text(voice.name)
                                    if store.activeCharacterId == nil && store.activeVoiceId == voice.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                }
                if store.characters.isEmpty && store.voices.isEmpty {
                    Text("暂无可选人物或声音")
                }
            } label: {
                HStack(spacing: 6) {
                    PersonaAvatar(
                        name: store.activeTargetDisplayName,
                        isCharacter: activeIsCharacter,
                        size: 20
                    )
                    Text(store.activeTargetDisplayName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .frame(maxWidth: 96, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 6)
                .padding(.trailing, 8)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .help("切换当前语音对象")

            // Subtle vertical hairline divider
            Rectangle()
                .fill(BreezePalette.hairline)
                .frame(width: 1, height: 15)

            // Right: Sleek Floating Orb toggle button
            Button {
                store.toggleOrb()
            } label: {
                HStack(spacing: 5) {
                    if store.isOrbVisible {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 7, height: 7)
                            .shadow(color: Color.green.opacity(0.55), radius: 3)
                        Text("通话中")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.green)
                    } else {
                        Image(systemName: "waveform.circle.fill")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(BreezePalette.accent)
                        Text("呼出语音球")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(BreezePalette.accent)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(
                store.isOrbVisible
                    ? "挂断并收起悬浮语音球 (\(store.hotkeyConfig.displayString))"
                    : "呼出悬浮语音球开聊 (\(store.hotkeyConfig.displayString))"
            )
        }
        .frame(height: 28)
        .background(
            Capsule()
                .fill(BreezePalette.surface)
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    store.isOrbVisible ? Color.green.opacity(0.32) : BreezePalette.hairline,
                    lineWidth: 0.75
                )
        )
        .shadow(color: Color.black.opacity(0.04), radius: 3, x: 0, y: 1)
    }
}

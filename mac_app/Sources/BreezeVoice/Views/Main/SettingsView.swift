import SwiftUI
import AppKit
import Carbon

struct SettingsView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var backend: BackendManager
    @ObservedObject var call: VoiceCallController

    @ViewState private var baseUrl = ""
    @ViewState private var modelName = ""
    @ViewState private var apiKey = ""
    @ViewState private var clearApiKey = false
    @ViewState private var isSavingLLM = false
    @ViewState private var llmFeedback: String?

    @ViewState private var isRecordingHotkey = false
    @ViewState private var keyMonitor: Any?
    @ViewState private var isHoveringHotkey = false

    private let statusGridColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        ZStack {
            BreezePalette.canvas
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Clean Page Header
                    VStack(alignment: .leading, spacing: 4) {
                        Text("设置中心")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.primary)
                        Text("管理大模型接口、悬浮语音球交互习惯与本地语音合成引擎。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }

                    // 1. LLM Configuration
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            SettingsSectionHeader(title: "大模型接口配置", icon: "cpu")
                            Spacer()
                            PillBadge(
                                store.llmSettings.apiKeySet ? "API Key 已保存" : "未设置 API Key",
                                tint: store.llmSettings.apiKeySet ? .green : .secondary
                            )
                        }

                        SurfaceCard(padding: 0, cornerRadius: 14) {
                            VStack(spacing: 0) {
                                HStack(spacing: 14) {
                                    Text("接口地址")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .frame(width: 72, alignment: .leading)
                                    TextField("https://api.lingsuan.si/v1", text: $baseUrl)
                                        .textFieldStyle(.roundedBorder)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)

                                SettingsHairline()

                                HStack(spacing: 14) {
                                    Text("模型名称")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .frame(width: 72, alignment: .leading)
                                    TextField("deepseek-v4.1-flash-1017", text: $modelName)
                                        .textFieldStyle(.roundedBorder)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)

                                SettingsHairline()

                                HStack(spacing: 14) {
                                    Text("API Key")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .frame(width: 72, alignment: .leading)
                                    SecureField(
                                        store.llmSettings.apiKeySet
                                            ? "留空则保留已保存的密钥"
                                            : "输入服务商 API Key（本地无鉴权可留空）",
                                        text: $apiKey
                                    )
                                    .textFieldStyle(.roundedBorder)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)

                                SettingsHairline()

                                HStack(spacing: 12) {
                                    Toggle("清除已保存的 API Key", isOn: $clearApiKey)
                                        .toggleStyle(.checkbox)
                                        .font(.system(size: 12.5))
                                        .disabled(!store.llmSettings.apiKeySet)

                                    Spacer()

                                    if let llmFeedback {
                                        Text(llmFeedback)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    Button(isSavingLLM ? "保存中…" : "保存大模型配置") {
                                        Task { await saveLLM() }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(BreezePalette.accent)
                                    .disabled(isSavingLLM)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .background(BreezePalette.surfaceSubtle.opacity(0.6))
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }

                    // 2. Voice Orb & Conversation Preferences
                    VStack(alignment: .leading, spacing: 8) {
                        SettingsSectionHeader(title: "语音球与对话体验", icon: "waveform.circle")

                        SurfaceCard(padding: 0, cornerRadius: 14) {
                            VStack(spacing: 0) {
                                // Global Hotkey Row
                                HStack(spacing: 14) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("全局呼出 / 挂断快捷键")
                                            .font(.system(size: 13.5, weight: .medium))
                                            .foregroundStyle(.primary)
                                        Text("在任何软件界面按下即可立刻弹出悬浮语音球开聊，再按一次挂断收起。")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer(minLength: 12)

                                    HStack(spacing: 8) {
                                        Button {
                                            toggleHotkeyRecorder()
                                        } label: {
                                            if isRecordingHotkey {
                                                HStack(spacing: 6) {
                                                    Circle()
                                                        .fill(Color.orange)
                                                        .frame(width: 6, height: 6)
                                                    Text("请按下新组合键…")
                                                        .font(.system(size: 11.5, weight: .semibold))
                                                        .foregroundStyle(.orange)
                                                }
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                        .fill(Color.orange.opacity(0.14))
                                                )
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                        .strokeBorder(Color.orange.opacity(0.45), lineWidth: 1)
                                                )
                                            } else {
                                                HStack(spacing: 6) {
                                                    KeycapBadge(store.hotkeyConfig.displayString)
                                                    Image(systemName: "pencil")
                                                        .font(.system(size: 10, weight: .medium))
                                                        .foregroundStyle(.secondary)
                                                }
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                        .fill(isHoveringHotkey ? BreezePalette.accentSoft : BreezePalette.surfaceSubtle.opacity(0.75))
                                                )
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                        .strokeBorder(
                                                            isHoveringHotkey ? BreezePalette.accent.opacity(0.35) : BreezePalette.hairline,
                                                            lineWidth: 0.75
                                                        )
                                                )
                                            }
                                        }
                                        .buttonStyle(.plain)
                                        .onHover { hovering in
                                            isHoveringHotkey = hovering
                                        }
                                        .help(isRecordingHotkey ? "按 Esc 取消录制" : "点击录制新的全局快捷键")

                                        Button("恢复默认") {
                                            stopHotkeyRecorder()
                                            store.hotkeyConfig = .defaultOptionSpace
                                            store.showToast("快捷键已恢复为 Option + Space")
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 14)

                                SettingsHairline()

                                // Pause Preset Row
                                HStack(spacing: 14) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("说话停顿灵敏度")
                                            .font(.system(size: 13.5, weight: .medium))
                                            .foregroundStyle(.primary)
                                        Text("决定你说完话停顿多久后自动接话。")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer(minLength: 12)

                                    Picker("", selection: $store.pausePreset) {
                                        ForEach(PausePreset.allCases) { preset in
                                            Text(preset.label).tag(preset)
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 205)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 14)

                                SettingsHairline()

                                // Speech Engine Row
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 14) {
                                        Text("语音识别引擎")
                                            .font(.system(size: 13.5, weight: .medium))
                                            .foregroundStyle(.primary)
                                        Spacer(minLength: 12)
                                        Picker("", selection: $store.speechEngineMode) {
                                            ForEach(SpeechEngineMode.allCases) { mode in
                                                Text(mode.label).tag(mode)
                                            }
                                        }
                                        .labelsHidden()
                                        .frame(width: 260)
                                    }

                                    Text(store.speechEngineMode.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)

                                    if !call.activeSpeechBackendNote.isEmpty {
                                        PillBadge(
                                            "最近一次通话实际使用：\(call.activeSpeechBackendNote)",
                                            tint: BreezePalette.accent
                                        )
                                        .padding(.top, 2)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 14)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }

                    // 3. Local Engine & Storage
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            SettingsSectionHeader(title: "本地语音引擎与数据目录", icon: "server.rack")
                            Spacer()
                            Button {
                                Task {
                                    await backend.restartManagedBackend(api: store.api)
                                    await store.refreshEverything()
                                }
                            } label: {
                                Label("重启后台服务", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        SurfaceCard(padding: 0, cornerRadius: 14) {
                            VStack(spacing: 0) {
                                // Project Directory Selector
                                HStack(spacing: 12) {
                                    Text("项目目录")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .frame(width: 64, alignment: .leading)
                                    TextField("", text: $backend.projectRoot)
                                        .textFieldStyle(.roundedBorder)
                                    Button("选择目录…") {
                                        chooseProjectDirectory()
                                    }
                                    .buttonStyle(.bordered)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 13)

                                SettingsHairline()

                                // Clean 4-Column Status Grid
                                LazyVGrid(columns: statusGridColumns, spacing: 10) {
                                    StatusChip(
                                        title: "服务状态",
                                        value: backend.state.label,
                                        subtitle: nil,
                                        dotColor: backendStateColor
                                    )
                                    StatusChip(
                                        title: "Breeze 合成",
                                        value: modelLabel(store.health?.modelStatus),
                                        subtitle: nil,
                                        dotColor: modelStatusColor(store.health?.modelStatus)
                                    )
                                    StatusChip(
                                        title: "Whisper 兜底",
                                        value: modelLabel(store.health?.sttStatus),
                                        subtitle: nil,
                                        dotColor: modelStatusColor(store.health?.sttStatus)
                                    )
                                    StatusChip(
                                        title: "本机音频",
                                        value: storageSummaryTitle,
                                        subtitle: storageSummaryBytes,
                                        dotColor: nil
                                    )
                                }
                                .padding(16)

                                SettingsHairline()

                                // Collapsible Monospaced Log Box
                                DisclosureGroup("后台运行日志 (\(backend.logLines.count))") {
                                    ScrollView {
                                        LazyVStack(alignment: .leading, spacing: 3) {
                                            if backend.logLines.isEmpty {
                                                Text("暂无日志输出")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(.secondary)
                                            } else {
                                                ForEach(Array(backend.logLines.enumerated()), id: \.offset) { _, line in
                                                    Text(line)
                                                        .font(.system(size: 11, design: .monospaced))
                                                        .foregroundStyle(.secondary)
                                                        .textSelection(.enabled)
                                                }
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(10)
                                    }
                                    .frame(height: 160)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(BreezePalette.surfaceSubtle)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                                    )
                                    .padding(.top, 8)
                                }
                                .font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            syncLLMFields()
        }
        .onChange(of: store.llmSettings) { _, _ in
            syncLLMFields()
        }
        .onDisappear {
            stopHotkeyRecorder()
        }
    }

    // MARK: - Helpers & Actions

    private var backendStateColor: Color {
        switch backend.state {
        case .running: return .green
        case .starting: return .orange
        case .failed: return .red
        case .stopped: return .secondary
        }
    }

    private func modelStatusColor(_ status: String?) -> Color {
        switch status {
        case "ready": return .green
        case "loading": return .orange
        case "failed": return .red
        default: return .secondary
        }
    }

    private var storageSummaryTitle: String {
        guard let st = store.storageStats else { return "未读取" }
        return "参考 \(st.recordings.count) · 合成 \(st.generated.count)"
    }

    private var storageSummaryBytes: String? {
        guard let st = store.storageStats else { return nil }
        return formatBytes(st.generated.bytes + st.recordings.bytes)
    }

    private func syncLLMFields() {
        baseUrl = store.llmSettings.baseUrl.isEmpty ? "https://api.lingsuan.si/v1" : store.llmSettings.baseUrl
        modelName = store.llmSettings.model.isEmpty ? "deepseek-v4.1-flash-1017" : store.llmSettings.model
    }

    private func saveLLM() async {
        isSavingLLM = true
        llmFeedback = nil
        do {
            let saved = try await store.api.saveLLMSettings(
                LLMSettingsPayload(
                    baseUrl: baseUrl.trimmingCharacters(in: .whitespacesAndNewlines),
                    model: modelName.trimmingCharacters(in: .whitespacesAndNewlines),
                    apiKey: apiKey,
                    clearApiKey: clearApiKey
                )
            )
            store.llmSettings = saved
            apiKey = ""
            clearApiKey = false
            await store.refreshHealth()
            llmFeedback = "配置已保存，新对话立即生效"
            store.showToast("大模型配置已保存")
        } catch {
            llmFeedback = error.localizedDescription
        }
        isSavingLLM = false
    }

    private func chooseProjectDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "请选择包含 voice_app.py 与 .venv 的 BreezeTTS2_Mac_Streaming 目录"
        if panel.runModal() == .OK, let url = panel.url {
            backend.projectRoot = url.path
            Task {
                await backend.restartManagedBackend(api: store.api)
                await store.refreshEverything()
            }
        }
    }

    private func toggleHotkeyRecorder() {
        if isRecordingHotkey {
            stopHotkeyRecorder()
            return
        }
        isRecordingHotkey = true
        store.hotkeyManager.unregister()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == UInt16(kVK_Escape) {
                stopHotkeyRecorder()
                store.registerHotkey()
                return nil
            }
            guard !flags.isEmpty else {
                NSSound.beep()
                return nil
            }
            var carbonMods: UInt32 = 0
            if flags.contains(.command) { carbonMods |= UInt32(cmdKey) }
            if flags.contains(.option) { carbonMods |= UInt32(optionKey) }
            if flags.contains(.control) { carbonMods |= UInt32(controlKey) }
            if flags.contains(.shift) { carbonMods |= UInt32(shiftKey) }
            store.hotkeyConfig = HotkeyConfig(keyCode: UInt32(event.keyCode), modifiers: carbonMods)
            stopHotkeyRecorder()
            store.showToast("全局快捷键已更新为 \(store.hotkeyConfig.displayString)")
            return nil
        }
    }

    private func stopHotkeyRecorder() {
        isRecordingHotkey = false
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func modelLabel(_ status: String?) -> String {
        switch status {
        case "ready": return "已就绪"
        case "loading": return "加载中"
        case "failed": return "加载失败"
        default: return "未连接"
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Supporting Components

private struct SettingsSectionHeader: View {
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
        }
        .padding(.leading, 4)
    }
}

private struct SettingsHairline: View {
    var body: some View {
        Rectangle()
            .fill(BreezePalette.hairline)
            .frame(height: 0.5)
    }
}

private struct StatusChip: View {
    let title: String
    let value: String
    let subtitle: String?
    let dotColor: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Text(value)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(BreezePalette.surfaceSubtle.opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
        )
    }
}

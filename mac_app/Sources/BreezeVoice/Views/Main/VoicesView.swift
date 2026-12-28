import SwiftUI
import UniformTypeIdentifiers

struct VoicesView: View {
    @ObservedObject var store: AppStore
    @StateObject private var player = SimpleAudioPlayer()

    @ViewState private var showAddVoiceSheet = false
    @ViewState private var showImportAdapterSheet = false
    @ViewState private var previewingVoiceId: String?
    @ViewState private var customToneDrafts: [String: String] = [:]

    var body: some View {
        ZStack {
            BreezePalette.canvas
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Clean Page Header
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("声音库")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(.primary)
                            Text("添加参考录音 WAV 或导入训练声音；选「智能随情绪」可随聊天内容自动变调，调高「变调幅度」可突破原声固定腔调。")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 16)

                        HStack(spacing: 10) {
                            Button {
                                showImportAdapterSheet = true
                            } label: {
                                Label("导入训练产物 ZIP", systemImage: "square.and.arrow.down.on.square")
                            }
                            .buttonStyle(.bordered)

                            Button {
                                showAddVoiceSheet = true
                            } label: {
                                Label("添加参考声音", systemImage: "plus")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(BreezePalette.accent)
                        }
                    }

                    // Voice Cards
                    if store.voices.isEmpty {
                        SurfaceCard(padding: 40, cornerRadius: 16) {
                            ContentUnavailableView(
                                "还没有声音",
                                systemImage: "waveform",
                                description: Text("点击右上角“添加参考声音”上传一段 3–30 秒清晰人声 WAV 和对应原文。")
                            )
                            .frame(maxWidth: .infinity)
                        }
                    } else {
                        LazyVStack(spacing: 14) {
                            ForEach(store.voices) { voice in
                                voiceCard(for: voice)
                            }
                        }
                    }
                }
                .frame(maxWidth: 860, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(isPresented: $showAddVoiceSheet) {
            AddReferenceVoiceSheet(store: store)
        }
        .sheet(isPresented: $showImportAdapterSheet) {
            ImportAdapterVoiceSheet(store: store)
        }
    }

    @ViewBuilder
    private func voiceCard(for voice: Voice) -> some View {
        let isCustomTone = voice.effectiveTone == "custom"

        SurfaceCard(padding: 18, cornerRadius: 14) {
            VStack(alignment: .leading, spacing: 14) {
                // Top Row: Avatar, Title & Badges, Transcript, Actions
                HStack(alignment: .top, spacing: 14) {
                    PersonaAvatar(name: voice.name, isCharacter: false, size: 40)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(voice.name)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.primary)

                            if voice.isAdapterVoice {
                                PillBadge("LoRA 训练声音", tint: .purple)
                            }

                            if voice.duration > 0 {
                                PillBadge(String(format: "%.1f 秒", voice.duration), tint: .secondary)
                            } else {
                                PillBadge("无参考录音模式", tint: .secondary)
                            }
                        }

                        if !voice.transcript.isEmpty {
                            Text(voice.transcript)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }

                    Spacer(minLength: 12)

                    HStack(spacing: 8) {
                        Button {
                            Task { await previewVoice(voice) }
                        } label: {
                            if previewingVoiceId == voice.id {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(minWidth: 20)
                            } else {
                                Label(
                                    player.playingId == voice.id ? "停止" : "试听当前语气",
                                    systemImage: player.playingId == voice.id ? "stop.fill" : "play.fill"
                                )
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(previewingVoiceId != nil && previewingVoiceId != voice.id)

                        Button("用它开聊") {
                            store.selectVoiceTarget(.voice(voice.id), restartCallIfActive: true)
                            store.showOrbAndStartCall(forceNew: false)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(BreezePalette.accent)
                    }
                }

                // Bottom Inset Bar: Tone Style & Strength Controls
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        Picker("说话语气", selection: Binding(
                            get: { voice.effectiveTone },
                            set: { newTone in
                                Task {
                                    await store.updateVoiceTone(
                                        voiceId: voice.id,
                                        preset: newTone,
                                        instruct: newTone == "custom" ? (customToneDrafts[voice.id] ?? voice.effectiveToneInstruct) : nil,
                                        cfg: voice.effectiveToneCfg
                                    )
                                }
                            }
                        )) {
                            ForEach(VoiceToneOption.allCases) { option in
                                Text(option.label).tag(option.rawValue)
                            }
                        }
                        .frame(width: 205)

                        Picker("变调幅度", selection: Binding(
                            get: { VoiceToneStrength.nearest(to: voice.effectiveToneCfg).rawValue },
                            set: { newCfg in
                                Task {
                                    await store.updateVoiceTone(
                                        voiceId: voice.id,
                                        preset: voice.effectiveTone,
                                        cfg: newCfg
                                    )
                                }
                            }
                        )) {
                            ForEach(VoiceToneStrength.allCases) { strength in
                                Text(strength.label).tag(strength.rawValue)
                            }
                        }
                        .frame(width: 215)

                        if let opt = VoiceToneOption(rawValue: voice.effectiveTone) {
                            Text(opt.hint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)
                    }

                    if isCustomTone {
                        Rectangle()
                            .fill(BreezePalette.hairline)
                            .frame(height: 0.5)

                        HStack(spacing: 8) {
                            TextField(
                                "输入想要的语气，例如：带着点撒娇和委屈的语气，语速放慢",
                                text: Binding(
                                    get: { customToneDrafts[voice.id] ?? voice.effectiveToneInstruct },
                                    set: { customToneDrafts[voice.id] = $0 }
                                )
                            )
                            .textFieldStyle(.roundedBorder)

                            Button("保存描述") {
                                let text = (customToneDrafts[voice.id] ?? voice.effectiveToneInstruct)
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                Task {
                                    await store.updateVoiceTone(
                                        voiceId: voice.id,
                                        preset: "custom",
                                        instruct: text,
                                        cfg: voice.effectiveToneCfg
                                    )
                                }
                            }
                            .buttonStyle(.bordered)
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(BreezePalette.surfaceSubtle)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                )
                .animation(.easeInOut(duration: 0.2), value: isCustomTone)
            }
        }
    }

    private func previewVoice(_ voice: Voice) async {
        if player.playingId == voice.id {
            player.stop()
            return
        }
        previewingVoiceId = voice.id
        do {
            let sampleText: String
            switch voice.effectiveTone {
            case "auto":
                sampleText = "[调侃]哎呀，你今天怎么这么晚才回来？[温柔]快歇会儿吧，我都等你半天了。"
            case "bright":
                sampleText = "太好了！今天天气真不错，咱们出去逛逛吧！"
            case "playful":
                sampleText = "哟，嘴上哄得挺好听呀，哪天记得兑成一顿大餐哦。"
            case "comfort", "gentle":
                sampleText = "辛苦啦，别着急，慢慢来，我在呢。"
            case "serious":
                sampleText = "说真的，这件事咱们得认真盘算一下，不能马虎。"
            case "whisper":
                sampleText = "悄悄跟你说一句，其实我刚刚一直在想你呢。"
            default:
                sampleText = "哎呀，你今天怎么这么晚才回来，我都等你半天了。"
            }
            let wav = try await store.api.previewTone(
                voiceId: voice.id,
                text: sampleText,
                tonePreset: voice.effectiveTone,
                toneInstruct: voice.effectiveTone == "custom" ? (customToneDrafts[voice.id] ?? voice.effectiveToneInstruct) : nil,
                toneCfg: voice.effectiveToneCfg,
                useVoiceTone: true
            )
            player.play(id: voice.id, data: wav)
        } catch {
            store.showToast(error.localizedDescription)
        }
        previewingVoiceId = nil
    }
}

// MARK: - Add Reference Voice Sheet

private struct AddReferenceVoiceSheet: View {
    @ObservedObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @ViewState private var name = ""
    @ViewState private var transcript = ""
    @ViewState private var selectedURL: URL?
    @ViewState private var showFileImporter = false
    @ViewState private var isSubmitting = false
    @ViewState private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                PersonaAvatar(
                    name: name.trimmingCharacters(in: .whitespaces).isEmpty ? "声" : name,
                    isCharacter: false,
                    size: 38
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text("添加参考声音")
                        .font(.system(size: 17, weight: .bold))
                    Text("请选择 3–30 秒清晰单人声的未压缩 PCM WAV 录音（不超过 10 MB），并逐字输入录音原文。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 14)

            Rectangle()
                .fill(BreezePalette.hairline)
                .frame(height: 0.5)

            VStack(alignment: .leading, spacing: 14) {
                SurfaceCard(padding: 16, cornerRadius: 12) {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("声音名称")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("例如：温柔女声 / 自己的声音", text: $name)
                                .textFieldStyle(.roundedBorder)
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text("参考音频（WAV）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 10) {
                                Image(systemName: selectedURL == nil ? "waveform.badge.plus" : "checkmark.circle.fill")
                                    .foregroundStyle(selectedURL == nil ? Color.secondary : Color.green)
                                Text(selectedURL?.lastPathComponent ?? "尚未选择 WAV 文件")
                                    .font(.system(size: 13))
                                    .foregroundStyle(selectedURL == nil ? .secondary : .primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button("选择 WAV 文件…") { showFileImporter = true }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(BreezePalette.surfaceSubtle)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                            )
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text("录音原文（逐字核对）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextEditor(text: $transcript)
                                .font(.system(size: 13))
                                .scrollContentBackground(.hidden)
                                .padding(6)
                                .frame(height: 112)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(BreezePalette.surfaceSubtle.opacity(0.65))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(BreezePalette.hairline, lineWidth: 0.75)
                                )
                        }
                    }
                }

                if let errorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                        Text(errorMessage)
                            .font(.caption)
                    }
                    .foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)

            Spacer(minLength: 0)

            Rectangle()
                .fill(BreezePalette.hairline)
                .frame(height: 0.5)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.bordered)
                Button(isSubmitting ? "上传中…" : "保存声音") {
                    Task { await submit() }
                }
                .buttonStyle(.borderedProminent)
                .tint(BreezePalette.accent)
                .disabled(
                    isSubmitting ||
                    name.trimmingCharacters(in: .whitespaces).isEmpty ||
                    transcript.trimmingCharacters(in: .whitespaces).isEmpty ||
                    selectedURL == nil
                )
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
        .background(BreezePalette.canvas)
        .frame(width: 500, height: 460)
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.wav]) { result in
            if case .success(let url) = result {
                selectedURL = url
            }
        }
    }

    private func submit() async {
        guard let url = selectedURL else { return }
        isSubmitting = true
        errorMessage = nil
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            _ = try await store.api.addVoice(name: name, transcript: transcript, wavData: data, filename: url.lastPathComponent)
            await store.refreshAllLists()
            store.showToast("参考声音已添加")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
        isSubmitting = false
    }
}

// MARK: - Import Adapter Voice Sheet

private struct ImportAdapterVoiceSheet: View {
    @ObservedObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @ViewState private var name = ""
    @ViewState private var referenceVoiceId: String = ""
    @ViewState private var selectedURL: URL?
    @ViewState private var showFileImporter = false
    @ViewState private var isSubmitting = false
    @ViewState private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.purple.opacity(0.14))
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.purple)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 3) {
                    Text("导入 Ubuntu 训练声音（result.zip）")
                        .font(.system(size: 17, weight: .bold))
                    Text("支持绑定已有参考声音，或选择“无参考录音”直接使用基座加 LoRA 合成。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 14)

            Rectangle()
                .fill(BreezePalette.hairline)
                .frame(height: 0.5)

            VStack(alignment: .leading, spacing: 14) {
                SurfaceCard(padding: 16, cornerRadius: 12) {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("新声音名称")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            TextField("输入声音名称", text: $name)
                                .textFieldStyle(.roundedBorder)
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text("参考声音")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Picker("", selection: $referenceVoiceId) {
                                Text("无参考录音（纯 LoRA 模式）").tag("")
                                ForEach(store.voices.filter { $0.duration > 0 }) { voice in
                                    Text(voice.name).tag(voice.id)
                                }
                            }
                            .labelsHidden()
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text("训练产物文件（ZIP）")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 10) {
                                Image(systemName: selectedURL == nil ? "doc.zipper" : "checkmark.circle.fill")
                                    .foregroundStyle(selectedURL == nil ? Color.secondary : Color.green)
                                Text(selectedURL?.lastPathComponent ?? "尚未选择 ZIP 文件")
                                    .font(.system(size: 13))
                                    .foregroundStyle(selectedURL == nil ? .secondary : .primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button("选择 ZIP…") { showFileImporter = true }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(BreezePalette.surfaceSubtle)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                            )
                        }
                    }
                }

                if let errorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                        Text(errorMessage)
                            .font(.caption)
                    }
                    .foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)

            Spacer(minLength: 0)

            Rectangle()
                .fill(BreezePalette.hairline)
                .frame(height: 0.5)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.bordered)
                Button(isSubmitting ? "导入校验中…" : "导入声音") {
                    Task { await submit() }
                }
                .buttonStyle(.borderedProminent)
                .tint(BreezePalette.accent)
                .disabled(isSubmitting || name.trimmingCharacters(in: .whitespaces).isEmpty || selectedURL == nil)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
        .background(BreezePalette.canvas)
        .frame(width: 500, height: 390)
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.zip]) { result in
            if case .success(let url) = result {
                selectedURL = url
            }
        }
    }

    private func submit() async {
        guard let url = selectedURL else { return }
        isSubmitting = true
        errorMessage = nil
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            _ = try await store.api.importVoiceAdapter(
                name: name,
                referenceVoiceId: referenceVoiceId.isEmpty ? nil : referenceVoiceId,
                zipData: data,
                filename: url.lastPathComponent
            )
            await store.refreshAllLists()
            store.showToast("训练声音已导入")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
        isSubmitting = false
    }
}

import SwiftUI
import AVFoundation
import AppKit
import UniformTypeIdentifiers

@MainActor
final class SimpleAudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playingId: String?
    private var player: AVAudioPlayer?

    func play(id: String, data: Data) {
        stop()
        do {
            let p = try AVAudioPlayer(data: data)
            p.delegate = self
            p.prepareToPlay()
            p.play()
            player = p
            playingId = id
        } catch {
            playingId = nil
        }
    }

    func stop() {
        player?.stop()
        player = nil
        playingId = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.playingId = nil
            self.player = nil
        }
    }
}

struct ChatHistoryView: View {
    @ObservedObject var store: AppStore
    @StateObject private var audioPlayer = SimpleAudioPlayer()

    @ViewState private var searchText = ""
    @ViewState private var draftText = ""
    @ViewState private var isSending = false
    @ViewState private var activeStreamTask: Task<Void, Never>?
    @ViewState private var showSummarySheet = false
    @ViewState private var expandedReasoningIds: Set<String> = []
    @ViewState private var hoveredConversationId: String?

    var selectedConversation: Conversation? {
        store.conversations.first(where: { $0.id == store.selectedConversationId })
    }

    var filteredConversations: [Conversation] {
        ChatHistoryLogic.filterConversations(
            store.conversations,
            query: searchText,
            displayTitle: { store.conversationDisplayTitle($0) }
        )
    }

    var messages: [ChatMessage] {
        guard let id = store.selectedConversationId else { return [] }
        return store.messagesByConversation[id] ?? []
    }

    private var canSendDraft: Bool {
        ChatHistoryLogic.canSendDraft(draftText, isSending: isSending)
    }

    var body: some View {
        HSplitView {
            // Left: Translucent frosted conversation sidebar
            conversationSidebar
                .frame(minWidth: 248, idealWidth: 268, maxWidth: 290)

            // Right: Wide open chat canvas
            chatCanvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(BreezePalette.canvas)
        .onChange(of: store.selectedConversationId) { _, newId in
            audioPlayer.stop()
            if let newId {
                Task { await store.loadMessages(for: newId) }
            }
        }
        .task {
            if let id = store.selectedConversationId {
                await store.loadMessages(for: id)
            }
        }
        .sheet(isPresented: $showSummarySheet) {
            if let convId = store.selectedConversationId {
                ConversationSummarySheet(store: store, conversationId: convId)
            }
        }
    }

    // MARK: - Left Sidebar

    private var conversationSidebar: some View {
        VStack(spacing: 0) {
            // Top inline search + new conversation button
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("搜索对话或人物…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(BreezePalette.surfaceSubtle.opacity(0.85))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                )

                Menu {
                    if !store.characters.isEmpty {
                        Section("使用人物新建会话") {
                            ForEach(store.characters) { char in
                                Button(char.name) {
                                    Task { await createConversation(characterId: char.id) }
                                }
                            }
                        }
                    }
                    if !store.voices.isEmpty {
                        Section("仅用声音新建会话") {
                            ForEach(store.voices) { voice in
                                Button(voice.name) {
                                    Task { await createConversation(voiceId: voice.id) }
                                }
                            }
                        }
                    }
                    if store.characters.isEmpty && store.voices.isEmpty {
                        Text("请先添加人物或声音")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(BreezePalette.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .help("新建会话")
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Rectangle()
                .fill(BreezePalette.hairline)
                .frame(height: 0.5)

            if store.conversations.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("暂无会话")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("先添加声音或人物，或直接呼出悬浮语音球开始聊天。")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredConversations.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("未找到匹配会话")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filteredConversations) { conv in
                            conversationRow(conv)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                }
            }
        }
        .background(.ultraThinMaterial)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(BreezePalette.hairline)
                .frame(width: 0.5)
        }
    }

    private func conversationRow(_ conv: Conversation) -> some View {
        let isSelected = store.selectedConversationId == conv.id
        let isHovered = hoveredConversationId == conv.id
        let targetName = store.conversationDisplayTitle(conv)
        let trimmedTitle = conv.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPlaceholderTitle = trimmedTitle.isEmpty || trimmedTitle == "新的对话"
        let displayTopic = trimmedTitle.isEmpty ? "新的对话" : trimmedTitle
        let timestampLabel = Self.compactTimestamp(conv.updatedAt ?? conv.createdAt)

        return Button {
            store.selectedConversationId = conv.id
        } label: {
            HStack(spacing: 10) {
                PersonaAvatar(
                    name: targetName,
                    isCharacter: conv.characterId != nil,
                    size: 30
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(displayTopic)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isPlaceholderTitle ? Color.secondary : Color.primary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(targetName)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(isSelected ? BreezePalette.accent : Color.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule()
                                    .fill(isSelected ? BreezePalette.accentSoft : BreezePalette.surfaceSubtle.opacity(0.9))
                            )
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if let timestampLabel {
                            Text(timestampLabel)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isSelected
                            ? BreezePalette.surface
                            : (isHovered ? Color.primary.opacity(0.04) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected ? BreezePalette.hairline : Color.clear,
                        lineWidth: 0.5
                    )
            )
            .shadow(
                color: isSelected ? Color.black.opacity(0.045) : Color.clear,
                radius: 3,
                x: 0,
                y: 1
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredConversationId = conv.id
            } else if hoveredConversationId == conv.id {
                hoveredConversationId = nil
            }
        }
    }

    // MARK: - Right Chat Canvas

    private var chatCanvas: some View {
        VStack(spacing: 0) {
            if let conv = selectedConversation {
                chatHeader(for: conv)

                Rectangle()
                    .fill(BreezePalette.hairline)
                    .frame(height: 0.5)

                // Centered reading stream
                ScrollViewReader { proxy in
                    ScrollView {
                        if messages.isEmpty {
                            VStack(spacing: 10) {
                                PersonaAvatar(
                                    name: store.conversationDisplayTitle(conv),
                                    isCharacter: conv.characterId != nil,
                                    size: 44
                                )
                                Text("与 \(store.conversationDisplayTitle(conv)) 开始对话")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text("在下方输入文字，或点击右上角语音图标呼出语音球直接聊。")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 96)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                ForEach(messages) { msg in
                                    MessageRowView(
                                        message: msg,
                                        isPlaying: audioPlayer.playingId == msg.id,
                                        isReasoningExpanded: expandedReasoningIds.contains(msg.id),
                                        onToggleReasoning: {
                                            if expandedReasoningIds.contains(msg.id) {
                                                expandedReasoningIds.remove(msg.id)
                                            } else {
                                                expandedReasoningIds.insert(msg.id)
                                            }
                                        },
                                        onPlayToggle: {
                                            Task { await togglePlay(message: msg) }
                                        },
                                        onDownload: {
                                            Task { await exportWav(message: msg) }
                                        },
                                        onRetry: {
                                            Task { await retryMessage(msg) }
                                        },
                                        onCancel: {
                                            Task { await cancelMessage(msg) }
                                        }
                                    )
                                    .id(msg.id)
                                }
                            }
                            .frame(maxWidth: 740)
                            .padding(.horizontal, 24)
                            .padding(.top, 20)
                            .padding(.bottom, 16)
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .onChange(of: messages.count) { _, _ in
                        if let lastId = messages.last?.id {
                            withAnimation { proxy.scrollTo(lastId, anchor: .bottom) }
                        }
                    }
                }

                // Bottom floating composer
                floatingComposer(conversationId: conv.id)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "waveform")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(BreezePalette.accent.opacity(0.75))
                    Text("选择或新建一段对话")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        Text("随时按")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                        KeycapBadge(store.hotkeyConfig.displayString)
                        Text("呼出桌面悬浮语音球直接说话聊天")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(BreezePalette.canvas)
    }

    private func chatHeader(for conv: Conversation) -> some View {
        let targetName = store.conversationDisplayTitle(conv)
        return HStack(spacing: 10) {
            PersonaAvatar(
                name: targetName,
                isCharacter: conv.characterId != nil,
                size: 32
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(targetName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(conv.title)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                showSummarySheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("摘要")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(BreezePalette.surface)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)
            .help("查看或编辑会话摘要")

            Button {
                if let cid = conv.characterId {
                    store.selectVoiceTarget(.character(cid), restartCallIfActive: false)
                } else {
                    store.selectVoiceTarget(.voice(conv.voiceId), restartCallIfActive: false)
                }
                store.showOrbAndStartCall(forceNew: false)
            } label: {
                Image(systemName: "waveform.circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(BreezePalette.accent)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(BreezePalette.accentSoft)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(BreezePalette.accent.opacity(0.22), lineWidth: 0.5)
                    )
            }
            .buttonStyle(.plain)
            .help("语音续聊")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(BreezePalette.canvas)
    }

    private func floatingComposer(conversationId: String) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("也可以在这里输入文字发送…", text: $draftText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .lineLimit(1...5)
                .padding(.vertical, 5)
                .padding(.leading, 6)
                .onSubmit {
                    Task { await sendManualText(conversationId: conversationId) }
                }

            Button {
                Task { await sendManualText(conversationId: conversationId) }
            } label: {
                ZStack {
                    Circle()
                        .fill(canSendDraft ? BreezePalette.accent : BreezePalette.surfaceSubtle)
                        .frame(width: 30, height: 30)
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(canSendDraft ? Color.white : Color.secondary.opacity(0.6))
                }
            }
            .buttonStyle(.plain)
            .disabled(!canSendDraft)
            .help("发送消息")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(BreezePalette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(BreezePalette.hairline, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.07), radius: 14, x: 0, y: 4)
        .frame(maxWidth: 740)
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .padding(.bottom, 16)
    }

    // MARK: - Actions

    private func createConversation(characterId: String? = nil, voiceId: String? = nil) async {
        do {
            let created = try await store.api.createConversation(characterId: characterId, voiceId: voiceId)
            await store.refreshConversations()
            store.selectedConversationId = created.id
            await store.loadMessages(for: created.id)
        } catch {
            store.showToast(error.localizedDescription)
        }
    }

    private func sendManualText(conversationId: String) async {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSending = true
        draftText = ""
        do {
            let msg = try await store.api.sendMessage(
                conversationId: conversationId,
                content: text,
                mode: "standard",
                idempotencyKey: UUID().uuidString.lowercased()
            )
            await store.loadMessages(for: conversationId)
            watchMessageStream(messageId: msg.id, conversationId: conversationId)
        } catch {
            draftText = text
            store.showToast(error.localizedDescription)
        }
        isSending = false
    }

    private func watchMessageStream(messageId: String, conversationId: String) {
        activeStreamTask?.cancel()
        activeStreamTask = Task {
            do {
                for try await updated in store.api.streamMessageEvents(messageId: messageId) {
                    var list = store.messagesByConversation[conversationId] ?? []
                    if let idx = list.firstIndex(where: { $0.id == updated.id }) {
                        list[idx] = updated
                        store.messagesByConversation[conversationId] = list
                    } else {
                        await store.loadMessages(for: conversationId)
                    }
                    if updated.isTerminal {
                        await store.refreshConversations()
                        break
                    }
                }
            } catch {
                await store.loadMessages(for: conversationId)
            }
        }
    }

    private func togglePlay(message: ChatMessage) async {
        if audioPlayer.playingId == message.id {
            audioPlayer.stop()
            return
        }
        do {
            let data = try await store.api.downloadAudio(messageId: message.id)
            audioPlayer.play(id: message.id, data: data)
        } catch {
            store.showToast(error.localizedDescription)
        }
    }

    private func exportWav(message: ChatMessage) async {
        do {
            let data = try await store.api.downloadAudio(messageId: message.id)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.wav]
            panel.nameFieldStringValue = "voice-\(message.id.prefix(8)).wav"
            if panel.runModal() == .OK, let url = panel.url {
                try data.write(to: url)
                store.showToast("已导出 WAV 音频")
            }
        } catch {
            store.showToast("导出失败：\(error.localizedDescription)")
        }
    }

    private func retryMessage(_ msg: ChatMessage) async {
        do {
            let retried = try await store.api.retryMessage(id: msg.id)
            await store.loadMessages(for: msg.conversationId)
            watchMessageStream(messageId: retried.id, conversationId: msg.conversationId)
        } catch {
            store.showToast(error.localizedDescription)
        }
    }

    private func cancelMessage(_ msg: ChatMessage) async {
        try? await store.api.cancelMessage(id: msg.id, attempt: msg.attempt)
        await store.loadMessages(for: msg.conversationId)
    }

    private static func compactTimestamp(_ raw: String?) -> String? {
        ChatHistoryLogic.compactTimestamp(raw)
    }
}

/// Pure testable logic for conversation search, draft validation, and compact timestamp formatting.
enum ChatHistoryLogic {
    private static let isoWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let sqliteDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func filterConversations(
        _ conversations: [Conversation],
        query: String,
        displayTitle: (Conversation) -> String
    ) -> [Conversation] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return conversations }
        return conversations.filter { conv in
            conv.title.localizedCaseInsensitiveContains(trimmed)
                || displayTitle(conv).localizedCaseInsensitiveContains(trimmed)
        }
    }

    static func canSendDraft(_ draft: String, isSending: Bool) -> Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSending
    }

    static func compactTimestamp(
        _ raw: String?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let date = isoWithFractional.date(from: raw)
            ?? isoStandard.date(from: raw)
            ?? sqliteDateFormatter.date(from: raw)
        guard let date else { return nil }

        if calendar.isDate(date, inSameDayAs: now) {
            let f = DateFormatter()
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.dateFormat = "HH:mm"
            return f.string(from: date)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天"
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            let f = DateFormatter()
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.dateFormat = "M/d"
            return f.string(from: date)
        }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "yy/M/d"
        return f.string(from: date)
    }
}

// MARK: - Message Row

private struct MessageRowView: View {
    let message: ChatMessage
    let isPlaying: Bool
    let isReasoningExpanded: Bool
    let onToggleReasoning: () -> Void
    let onPlayToggle: () -> Void
    let onDownload: () -> Void
    let onRetry: () -> Void
    let onCancel: () -> Void

    @ViewState private var isHovered = false

    var body: some View {
        HStack(alignment: .top) {
            if message.isAssistant {
                assistantCard
                Spacer(minLength: 56)
            } else {
                Spacer(minLength: 72)
                userBubble
            }
        }
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private var userBubble: some View {
        Text(message.content)
            .font(.system(size: 13.5))
            .lineSpacing(3)
            .foregroundStyle(.white)
            .textSelection(.enabled)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(BreezePalette.userBubble)
            )
            .shadow(color: Color.black.opacity(0.06), radius: 5, x: 0, y: 2)
    }

    private var assistantCard: some View {
        SurfaceCard(padding: 14, cornerRadius: 16) {
            VStack(alignment: .leading, spacing: 10) {
                if let reasoning = message.reasoning, !reasoning.isEmpty {
                    DisclosureGroup(
                        isExpanded: Binding(
                            get: { isReasoningExpanded },
                            set: { _ in onToggleReasoning() }
                        )
                    ) {
                        Text(reasoning)
                            .font(.system(size: 12))
                            .lineSpacing(2.5)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(.top, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10))
                            Text("模型思考过程")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(BreezePalette.surfaceSubtle.opacity(0.65))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                    )
                }

                if !message.content.isEmpty {
                    Text(message.content)
                        .font(.system(size: 13.5))
                        .lineSpacing(3.5)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                } else if !message.isTerminal {
                    HStack(spacing: 7) {
                        ProgressView()
                            .controlSize(.small)
                        Text(statusLabel(message.status))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                if let warning = message.warning, !warning.isEmpty {
                    Text(warning)
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                }

                if let error = message.error, !error.isEmpty {
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                }

                assistantFooter
            }
        }
    }

    @ViewBuilder
    private var assistantFooter: some View {
        if message.status == "complete" {
            HStack(spacing: 8) {
                CompactAudioPill(
                    isPlaying: isPlaying,
                    duration: message.duration,
                    action: onPlayToggle
                )

                Button(action: onDownload) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle()
                                .fill(BreezePalette.surfaceSubtle.opacity(0.85))
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                        )
                }
                .buttonStyle(.plain)
                .help("导出 WAV")
                .opacity(isHovered ? 1 : 0)
                .animation(.easeInOut(duration: 0.15), value: isHovered)
            }
            .padding(.top, 2)
        } else if !message.isTerminal {
            HStack(spacing: 8) {
                Text(statusLabel(message.status))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Button("停止", action: onCancel)
                    .font(.system(size: 11.5, weight: .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(.top, 2)
        } else if message.status == "text_failed" || message.status == "audio_failed" {
            Button(message.status == "audio_failed" ? "重试合成语音" : "重试回复", action: onRetry)
                .font(.system(size: 11.5, weight: .medium))
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 2)
        } else if message.status == "interrupted" {
            Text("已打断")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
        }
    }

    private func statusLabel(_ status: String) -> String {
        switch status {
        case "queued": return "排队中…"
        case "thinking": return "正在思考…"
        case "replying": return "正在回复…"
        case "synthesizing": return "正在合成语音…"
        default: return status
        }
    }
}

// MARK: - Conversation Summary Sheet

struct ConversationSummarySheet: View {
    @ObservedObject var store: AppStore
    let conversationId: String
    @Environment(\.dismiss) private var dismiss

    private enum SummaryTab: String, CaseIterable, Identifiable {
        case current
        case revisions

        var id: String { rawValue }
    }

    @ViewState private var selectedTab: SummaryTab = .current
    @ViewState private var summary: ConversationSummary?
    @ViewState private var editableItems: [SummaryEntry] = []
    @ViewState private var revisions: [SummaryRevision] = []
    @ViewState private var isLoading = true
    @ViewState private var statusMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Sheet Header
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("会话摘要与版本历史")
                        .font(.system(size: 16, weight: .semibold))
                    if let statusMessage {
                        Text(statusMessage)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("重新整理") { Task { await refreshSummary() } }
                    .controlSize(.small)
                Button("清空摘要", role: .destructive) { Task { await clearSummary() } }
                    .controlSize(.small)
                    .disabled(summary == nil)
                Button("关闭") { dismiss() }
                    .controlSize(.small)
            }

            if isLoading {
                VStack {
                    ProgressView("读取摘要中…")
                        .controlSize(.regular)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let summary {
                // Coverage Badges & Tab Switcher
                HStack(spacing: 8) {
                    PillBadge(
                        "已覆盖 \(summary.coveredPairCount ?? 0) / \(summary.totalPairCount ?? 0) 组对话",
                        tint: BreezePalette.accent
                    )
                    if let pending = summary.pendingPairs, pending > 0 {
                        PillBadge("待整理 \(pending) 组", tint: .orange)
                    }
                    if let err = summary.error, !err.isEmpty {
                        Text(err)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    }
                    Spacer()

                    HStack(spacing: 2) {
                        summaryTabButton(.current, label: "当前摘要")
                        summaryTabButton(.revisions, label: "历史版本 (\(revisions.count))")
                    }
                    .padding(3)
                    .background(
                        Capsule()
                            .fill(BreezePalette.surfaceSubtle)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                    )
                }

                // Tab Content
                if selectedTab == .current {
                    currentSummaryTab
                } else {
                    revisionsTab(currentRevisionId: summary.currentRevisionId)
                }
            }
        }
        .padding(20)
        .frame(width: 660, height: 520)
        .background(BreezePalette.canvas)
        .task { await loadAll() }
    }

    private func summaryTabButton(_ tab: SummaryTab, label: String) -> some View {
        let isSelected = selectedTab == tab
        return Button {
            selectedTab = tab
        } label: {
            Text(label)
                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(BreezePalette.surface)
                            .overlay(
                                Capsule()
                                    .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                            )
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var currentSummaryTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if editableItems.isEmpty {
                SurfaceCard(padding: 28, cornerRadius: 14) {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.tertiary)
                        Text("暂无摘要条目")
                            .font(.system(size: 14, weight: .semibold))
                        Text("累计 20 组有效对话后会自动整理，也可点击右上角手动整理。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach($editableItems) { $entry in
                            SurfaceCard(padding: 12, cornerRadius: 12) {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        PillBadge(entry.kindLabel)
                                        Spacer()
                                        Button(role: .destructive) {
                                            editableItems.removeAll(where: { $0.id == entry.id })
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 12))
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help("删除条目")
                                    }

                                    TextField("摘要内容", text: $entry.text, axis: .vertical)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 13))
                                        .padding(8)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(BreezePalette.surfaceSubtle.opacity(0.65))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                                        )

                                    if let sources = entry.sources, !sources.isEmpty {
                                        VStack(alignment: .leading, spacing: 3) {
                                            ForEach(sources) { src in
                                                Text("来源：\(src.content ?? src.id)")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(2)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                HStack {
                    Spacer()
                    Button("保存修改") { Task { await saveEdits() } }
                        .buttonStyle(.borderedProminent)
                        .tint(BreezePalette.accent)
                }
            }
        }
    }

    private func revisionsTab(currentRevisionId: String?) -> some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if revisions.isEmpty {
                    SurfaceCard(padding: 24, cornerRadius: 14) {
                        Text("暂无历史版本")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    ForEach(revisions) { rev in
                        SurfaceCard(padding: 12, cornerRadius: 12) {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("版本 \(rev.id.prefix(8)) · \(rev.origin)")
                                        .font(.system(size: 13, weight: .semibold))
                                    Text("\(rev.items.count) 条摘要 · \(rev.createdAt ?? "")")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if rev.id == currentRevisionId {
                                    PillBadge("当前版本", tint: .green)
                                } else {
                                    Button("恢复到此版本") {
                                        Task { await rollback(to: rev.id) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func loadAll() async {
        isLoading = true
        do {
            let s = try await store.api.fetchSummary(conversationId: conversationId)
            summary = s
            editableItems = s.items
            let revs = try await store.api.fetchSummaryRevisions(conversationId: conversationId)
            revisions = revs.items
        } catch {
            statusMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func refreshSummary() async {
        do {
            let s = try await store.api.refreshSummary(conversationId: conversationId)
            summary = s
            editableItems = s.items
            statusMessage = "已提交后台整理任务"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func saveEdits() async {
        do {
            let s = try await store.api.editSummary(
                conversationId: conversationId,
                baseRevisionId: summary?.currentRevisionId,
                items: editableItems
            )
            summary = s
            editableItems = s.items
            statusMessage = "摘要修改已保存"
            let revs = try await store.api.fetchSummaryRevisions(conversationId: conversationId)
            revisions = revs.items
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func clearSummary() async {
        do {
            let s = try await store.api.clearSummary(conversationId: conversationId, baseRevisionId: summary?.currentRevisionId)
            summary = s
            editableItems = s.items
            statusMessage = "摘要已清空（原始聊天保留）"
            let revs = try await store.api.fetchSummaryRevisions(conversationId: conversationId)
            revisions = revs.items
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func rollback(to targetId: String) async {
        do {
            let s = try await store.api.rollbackSummary(
                conversationId: conversationId,
                baseRevisionId: summary?.currentRevisionId,
                targetRevisionId: targetId
            )
            summary = s
            editableItems = s.items
            statusMessage = "已恢复历史版本"
            let revs = try await store.api.fetchSummaryRevisions(conversationId: conversationId)
            revisions = revs.items
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}

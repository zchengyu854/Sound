import SwiftUI

struct CharactersView: View {
    @ObservedObject var store: AppStore
    @ViewState private var showCreateSheet = false
    @ViewState private var editingCharacter: CharacterProfile?

    var selectedCharacter: CharacterProfile? {
        store.characters.first(where: { $0.id == store.selectedCharacterId })
    }

    var body: some View {
        HSplitView {
            // Left: Frosted Character List
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("人物")
                        .font(.system(size: 15.5, weight: .semibold))
                    if !store.characters.isEmpty {
                        Text("\(store.characters.count)")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 1.5)
                            .background(BreezePalette.surfaceSubtle, in: Capsule())
                    }
                    Spacer()
                    Button {
                        showCreateSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(store.voices.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                            .frame(width: 26, height: 26)
                            .background(BreezePalette.surfaceSubtle.opacity(0.85), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("创建人物")
                    .disabled(store.voices.isEmpty)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                Rectangle()
                    .fill(BreezePalette.hairline)
                    .frame(height: 0.5)

                if store.characters.isEmpty {
                    ContentUnavailableView(
                        "暂无人物",
                        systemImage: "person.2",
                        description: Text(store.voices.isEmpty ? "请先在「声音库」添加至少一个声音。" : "点击右上角 + 创建虚拟人物，开启长期记忆。")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(store.characters) { char in
                                CharacterSidebarRow(
                                    character: char,
                                    voiceName: store.voiceName(for: char.voiceId),
                                    isSelected: store.selectedCharacterId == char.id,
                                    onSelect: {
                                        store.selectedCharacterId = char.id
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                    }
                }
            }
            .background(.ultraThinMaterial)
            .frame(minWidth: 240, idealWidth: 258, maxWidth: 280)

            // Right: Centered Character Detail Canvas
            ZStack {
                BreezePalette.canvas
                    .ignoresSafeArea()

                if let char = selectedCharacter {
                    CharacterDetailPane(
                        store: store,
                        character: char,
                        onEdit: { editingCharacter = char }
                    )
                } else {
                    ContentUnavailableView(
                        "选择或创建人物",
                        systemImage: "person.crop.circle",
                        description: Text("人物可绑定声音、设定性格与说话习惯，并在多次对话间自动积累长期记忆。")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $showCreateSheet) {
            CharacterEditorSheet(store: store, existing: nil)
        }
        .sheet(item: $editingCharacter) { char in
            CharacterEditorSheet(store: store, existing: char)
        }
    }
}

private struct CharacterSidebarRow: View {
    let character: CharacterProfile
    let voiceName: String
    let isSelected: Bool
    let onSelect: () -> Void

    @ViewState private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                PersonaAvatar(name: character.name, isCharacter: true, size: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(character.name)
                        .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        Image(systemName: "waveform")
                            .font(.system(size: 9.5, weight: .medium))
                        Text(voiceName)
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isSelected
                            ? BreezePalette.accentSoft
                            : (isHovered ? BreezePalette.surfaceSubtle.opacity(0.85) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected ? BreezePalette.accent.opacity(0.28) : Color.clear,
                        lineWidth: 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct CharacterDetailPane: View {
    @ObservedObject var store: AppStore
    let character: CharacterProfile
    let onEdit: () -> Void

    @ViewState private var selectedTab = 0
    @ViewState private var memories: [MemoryItem] = []
    @ViewState private var memoryCandidates: [MemoryCandidate] = []
    @ViewState private var memoryStatusNote: String?
    @ViewState private var newMemKey = ""
    @ViewState private var newMemContent = ""

    @ViewState private var growthCandidates: [ProfileCandidate] = []
    @ViewState private var growthRevisions: [ProfileRevision] = []
    @ViewState private var growthStatusNote: String?

    private let profileColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Hero Card Header
                SurfaceCard(padding: 20, cornerRadius: 16) {
                    HStack(spacing: 16) {
                        PersonaAvatar(name: character.name, isCharacter: true, size: 48)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(character.name)
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.primary)

                            HStack(spacing: 8) {
                                PillBadge("绑定声音：\(store.voiceName(for: character.voiceId))", tint: BreezePalette.accent)
                            }
                        }

                        Spacer(minLength: 12)

                        HStack(spacing: 10) {
                            Button("编辑档案", action: onEdit)
                                .buttonStyle(.bordered)

                            Button {
                                store.selectVoiceTarget(.character(character.id), restartCallIfActive: true)
                                store.showOrbAndStartCall(forceNew: false)
                            } label: {
                                Label("用语音球聊天", systemImage: "waveform.circle.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(BreezePalette.accent)
                        }
                    }
                }

                // Custom Pill Segmented Switcher
                HStack(spacing: 4) {
                    CharacterTabPill(
                        title: "人物档案",
                        count: nil,
                        showAttentionDot: false,
                        isSelected: selectedTab == 0
                    ) {
                        withAnimation(.easeInOut(duration: 0.16)) { selectedTab = 0 }
                    }

                    CharacterTabPill(
                        title: "长期记忆",
                        count: memories.count,
                        showAttentionDot: !memoryCandidates.isEmpty,
                        isSelected: selectedTab == 1
                    ) {
                        withAnimation(.easeInOut(duration: 0.16)) { selectedTab = 1 }
                    }

                    CharacterTabPill(
                        title: "风格成长",
                        count: nil,
                        showAttentionDot: !growthCandidates.isEmpty,
                        isSelected: selectedTab == 2
                    ) {
                        withAnimation(.easeInOut(duration: 0.16)) { selectedTab = 2 }
                    }
                }
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(BreezePalette.surfaceSubtle)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                )

                // Active Tab Content
                switch selectedTab {
                case 0:
                    profileTab
                case 1:
                    memoriesTab
                default:
                    growthTab
                }
            }
            .frame(maxWidth: 800, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .task(id: character.id) {
            await reloadExtras()
        }
    }

    // MARK: - Profile Tab

    private var profileTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: profileColumns, spacing: 14) {
                ProfileFieldBlock(title: "背景设定", icon: "book.pages", content: character.background)
                ProfileFieldBlock(title: "性格特点", icon: "sparkles", content: character.personality)
                ProfileFieldBlock(title: "与你的关系", icon: "person.2", content: character.relationship)
                ProfileFieldBlock(title: "说话习惯", icon: "quote.bubble", content: character.speechStyle)
            }

            if !character.examples.isEmpty {
                SurfaceCard(padding: 18, cornerRadius: 14) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 7) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(BreezePalette.accent)
                            Text("示例对话")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            PillBadge("\(character.examples.count) 组", tint: .secondary)
                        }

                        VStack(spacing: 14) {
                            ForEach(Array(character.examples.enumerated()), id: \.element.id) { idx, ex in
                                if idx > 0 {
                                    Rectangle()
                                        .fill(BreezePalette.hairline)
                                        .frame(height: 0.5)
                                }

                                VStack(spacing: 8) {
                                    // User mini-bubble
                                    HStack {
                                        Spacer(minLength: 48)
                                        VStack(alignment: .trailing, spacing: 3) {
                                            Text("你")
                                                .font(.system(size: 10.5, weight: .medium))
                                                .foregroundStyle(.secondary)
                                            Text(ex.user)
                                                .font(.system(size: 13))
                                                .foregroundStyle(.white)
                                                .textSelection(.enabled)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 8)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                        .fill(BreezePalette.userBubble)
                                                )
                                        }
                                    }

                                    // Character mini-bubble
                                    HStack(alignment: .bottom, spacing: 8) {
                                        PersonaAvatar(name: character.name, isCharacter: true, size: 24)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(character.name)
                                                .font(.system(size: 10.5, weight: .medium))
                                                .foregroundStyle(.secondary)
                                            Text(ex.assistant)
                                                .font(.system(size: 13))
                                                .foregroundStyle(.primary)
                                                .textSelection(.enabled)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 8)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                        .fill(BreezePalette.surfaceSubtle)
                                                )
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                        .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                                                )
                                        }
                                        Spacer(minLength: 48)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Memories Tab

    private var memoriesTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已记住的事实（最多 30 条）")
                        .font(.system(size: 14.5, weight: .semibold))
                    if let memoryStatusNote {
                        Text(memoryStatusNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    Task { await refreshMemoriesNow() }
                } label: {
                    Label("手动提炼新记忆", systemImage: "sparkles")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            // Pending memory candidates
            if !memoryCandidates.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 7, height: 7)
                        Text("待确认记忆建议 (\(memoryCandidates.count))")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.orange)
                    }

                    ForEach(memoryCandidates) { cand in
                        ReviewAccentCard(tint: .orange) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(cand.key)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    PillBadge("待确认", tint: .orange)
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    if let old = cand.oldContent, !old.isEmpty {
                                        HStack(alignment: .top, spacing: 6) {
                                            Text("原记录")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(.secondary)
                                                .padding(.top, 1)
                                            Text(old)
                                                .font(.system(size: 13))
                                                .foregroundStyle(.secondary)
                                                .strikethrough()
                                        }
                                    }

                                    HStack(alignment: .top, spacing: 6) {
                                        Text("拟记住")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(.orange)
                                            .padding(.top, 1)
                                        Text(cand.content)
                                            .font(.system(size: 13.5, weight: .medium))
                                            .foregroundStyle(.primary)
                                    }
                                }

                                if let src = cand.sourceText, !src.isEmpty {
                                    Text("来源原话：\(src)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(BreezePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }

                                HStack(spacing: 8) {
                                    Button("确认记住") {
                                        Task { await reviewMemCandidate(cand, action: "approve") }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.orange)
                                    .controlSize(.small)

                                    Button("驳回", role: .destructive) {
                                        Task { await reviewMemCandidate(cand, action: "reject") }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }

            // Inline Add Memory Bar inside SurfaceCard
            SurfaceCard(padding: 14, cornerRadius: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("手动添加记忆")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        TextField("主题（如：作息）", text: $newMemKey)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 150)

                        TextField("内容（如：平时晚上十一点睡觉）", text: $newMemContent)
                            .textFieldStyle(.roundedBorder)

                        Button("添加") {
                            Task { await addManualMemory() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(BreezePalette.accent)
                        .disabled(
                            newMemKey.trimmingCharacters(in: .whitespaces).isEmpty ||
                            newMemContent.trimmingCharacters(in: .whitespaces).isEmpty
                        )
                    }
                }
            }

            // Approved memories list
            if memories.isEmpty {
                SurfaceCard(padding: 20, cornerRadius: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "brain.head.profile")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                        Text("还没有已确认的长期记忆。聊天累计 3 轮以上后会自动提炼，也可以在上方手动添加。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                }
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(memories) { item in
                        SurfaceCard(padding: 14, cornerRadius: 12) {
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.key)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                    Text(item.content)
                                        .font(.system(size: 13))
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                                Spacer(minLength: 8)
                                Button(role: .destructive) {
                                    Task { await deleteMemory(item.id) }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .help("删除记忆")
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Growth Tab

    private var growthTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("跨会话交流风格成长建议")
                        .font(.system(size: 14.5, weight: .semibold))
                    if let growthStatusNote {
                        Text(growthStatusNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    Task { await refreshGrowth() }
                } label: {
                    Label("检查新建议", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if !growthCandidates.isEmpty {
                VStack(spacing: 12) {
                    ForEach(growthCandidates) { cand in
                        ReviewAccentCard(tint: BreezePalette.accent) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("建议调整「\(cand.fieldDisplayName)」")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    PillBadge("待审批", tint: BreezePalette.accent)
                                }

                                Text("原因：\(cand.reason)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                VStack(alignment: .leading, spacing: 6) {
                                    if !cand.oldValue.isEmpty {
                                        HStack(alignment: .top, spacing: 6) {
                                            Text("原设定")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(.secondary)
                                                .padding(.top, 1)
                                            Text(cand.oldValue)
                                                .font(.system(size: 13))
                                                .foregroundStyle(.secondary)
                                                .strikethrough()
                                        }
                                    }

                                    HStack(alignment: .top, spacing: 6) {
                                        Text("拟改为")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(BreezePalette.accent)
                                            .padding(.top, 1)
                                        Text(cand.newValue)
                                            .font(.system(size: 13.5, weight: .medium))
                                            .foregroundStyle(.primary)
                                    }
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(BreezePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                                HStack(spacing: 8) {
                                    Button("同意并生成新版本") {
                                        Task { await reviewGrowth(cand, action: "approve") }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(BreezePalette.accent)
                                    .controlSize(.small)

                                    Button("驳回", role: .destructive) {
                                        Task { await reviewGrowth(cand, action: "reject") }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            } else {
                SurfaceCard(padding: 18, cornerRadius: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                        Text("暂无待审批的风格建议。跨 2 个会话累计至少 20 轮有效对话后会自动整理。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("人物设定版本历史 (\(growthRevisions.count))")
                    .font(.system(size: 14.5, weight: .semibold))
                    .padding(.top, 6)

                LazyVStack(spacing: 10) {
                    ForEach(growthRevisions) { rev in
                        SurfaceCard(padding: 14, cornerRadius: 12) {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(rev.reason)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(.primary)
                                        PillBadge(rev.origin, tint: .secondary)
                                    }
                                    if let createdAt = rev.createdAt, !createdAt.isEmpty {
                                        Text(createdAt)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 8)
                                if rev.id == character.profileRevisionId {
                                    PillBadge("当前版本", tint: .green)
                                } else {
                                    Button("恢复此版本") {
                                        Task { await rollbackProfile(to: rev.id) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - API Actions

    private func reloadExtras() async {
        async let memTask = try? store.api.fetchMemories(characterId: character.id)
        async let candTask = try? store.api.fetchMemoryCandidates(characterId: character.id)
        async let gCandTask = try? store.api.fetchProfileCandidates(characterId: character.id)
        async let gRevTask = try? store.api.fetchProfileRevisions(characterId: character.id)

        if let m = await memTask {
            memories = m.items
            memoryStatusNote = m.error
        }
        if let c = await candTask { memoryCandidates = c.items }
        if let g = await gCandTask {
            growthCandidates = g.items
            growthStatusNote = g.error
        }
        if let r = await gRevTask { growthRevisions = r.items }
    }

    private func addManualMemory() async {
        do {
            let resp = try await store.api.addMemory(characterId: character.id, key: newMemKey, content: newMemContent)
            memories = resp.items
            newMemKey = ""
            newMemContent = ""
            store.showToast("已添加长期记忆")
        } catch {
            store.showToast(error.localizedDescription)
        }
    }

    private func deleteMemory(_ memId: String) async {
        do {
            let resp = try await store.api.deleteMemory(characterId: character.id, memoryId: memId)
            memories = resp.items
            await reloadExtras()
        } catch {
            store.showToast(error.localizedDescription)
        }
    }

    private func refreshMemoriesNow() async {
        do {
            _ = try await store.api.refreshMemories(characterId: character.id)
            memoryStatusNote = "已排队提炼记忆，稍后刷新查看。"
        } catch {
            memoryStatusNote = error.localizedDescription
        }
    }

    private func reviewMemCandidate(_ cand: MemoryCandidate, action: String) async {
        do {
            _ = try await store.api.reviewMemoryCandidate(
                characterId: character.id,
                candidateId: cand.id,
                action: action,
                reviewToken: action == "approve" ? cand.reviewToken : nil
            )
            await reloadExtras()
            store.showToast(action == "approve" ? "已确认记住" : "已驳回建议")
        } catch {
            store.showToast(error.localizedDescription)
        }
    }

    private func refreshGrowth() async {
        do {
            _ = try await store.api.refreshProfileCandidates(characterId: character.id)
            growthStatusNote = "已提交风格建议整理任务。"
        } catch {
            growthStatusNote = error.localizedDescription
        }
    }

    private func reviewGrowth(_ cand: ProfileCandidate, action: String) async {
        do {
            _ = try await store.api.reviewProfileCandidate(
                characterId: character.id,
                candidateId: cand.id,
                action: action,
                reviewToken: action == "approve" ? cand.reviewToken : nil,
                baseRevisionId: action == "approve" ? (character.profileRevisionId ?? cand.baseRevisionId) : nil
            )
            await store.refreshAllLists()
            await reloadExtras()
            store.showToast(action == "approve" ? "人物风格已更新" : "已驳回建议")
        } catch {
            store.showToast(error.localizedDescription)
        }
    }

    private func rollbackProfile(to targetId: String) async {
        guard let baseId = character.profileRevisionId else { return }
        do {
            _ = try await store.api.rollbackProfile(characterId: character.id, baseRevisionId: baseId, targetRevisionId: targetId)
            await store.refreshAllLists()
            await reloadExtras()
            store.showToast("已恢复到选定版本")
        } catch {
            store.showToast(error.localizedDescription)
        }
    }
}

// MARK: - Supporting Components

private struct CharacterTabPill: View {
    let title: String
    let count: Int?
    let showAttentionDot: Bool
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)

                if let count {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(isSelected ? BreezePalette.accent : .secondary)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule()
                                .fill(isSelected ? BreezePalette.accentSoft : BreezePalette.hairline)
                        )
                }

                if showAttentionDot {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(isSelected ? BreezePalette.surface : Color.clear)
                    .shadow(color: isSelected ? Color.black.opacity(0.06) : Color.clear, radius: 2, x: 0, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(isSelected ? BreezePalette.hairline : Color.clear, lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct ProfileFieldBlock: View {
    let title: String
    let icon: String
    let content: String

    var body: some View {
        SurfaceCard(padding: 16, cornerRadius: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BreezePalette.accent)
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                }

                Text(content.isEmpty ? "（未填写）" : content)
                    .font(.system(size: 13))
                    .foregroundStyle(content.isEmpty ? .secondary : .primary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct ReviewAccentCard<Content: View>: View {
    let tint: Color
    private let content: Content

    init(tint: Color, @ViewBuilder content: () -> Content) {
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(tint)
                .frame(width: 3.5)

            content
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(
            ZStack {
                BreezePalette.surface
                tint.opacity(0.05)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.03), radius: 5, x: 0, y: 2)
    }
}

// MARK: - Character Editor Sheet

private struct CharacterEditorSheet: View {
    @ObservedObject var store: AppStore
    let existing: CharacterProfile?
    @Environment(\.dismiss) private var dismiss

    @ViewState private var name = ""
    @ViewState private var voiceId = ""
    @ViewState private var background = ""
    @ViewState private var personality = ""
    @ViewState private var relationship = ""
    @ViewState private var speechStyle = ""
    @ViewState private var examples: [DialogueExample] = []
    @ViewState private var isSaving = false
    @ViewState private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                PersonaAvatar(
                    name: name.trimmingCharacters(in: .whitespaces).isEmpty ? (existing?.name ?? "人") : name,
                    isCharacter: true,
                    size: 38
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(existing == nil ? "创建人物" : "编辑人物档案")
                        .font(.system(size: 17, weight: .bold))
                    Text("绑定声音并设定背景、性格与说话习惯，让语音交流更具真实感。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 14)

            Rectangle()
                .fill(BreezePalette.hairline)
                .frame(height: 0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SurfaceCard(padding: 14, cornerRadius: 12) {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("人物名称 *")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                TextField("例如：林夏", text: $name)
                                    .textFieldStyle(.roundedBorder)
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text("绑定声音 *")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Picker("", selection: $voiceId) {
                                    ForEach(store.voices) { v in
                                        Text(v.name).tag(v.id)
                                    }
                                }
                                .labelsHidden()
                            }
                        }
                    }

                    SurfaceCard(padding: 14, cornerRadius: 12) {
                        VStack(alignment: .leading, spacing: 12) {
                            LabeledTextEditor(title: "背景设定（最多 1500 字）", text: $background, height: 72)
                            LabeledTextEditor(title: "性格特点（最多 1000 字）", text: $personality, height: 64)
                            LabeledTextEditor(title: "与你的关系（最多 500 字）", text: $relationship, height: 52)
                            LabeledTextEditor(title: "说话习惯（最多 1000 字）", text: $speechStyle, height: 64)
                        }
                    }

                    SurfaceCard(padding: 14, cornerRadius: 12) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("示例对话（最多 3 组）")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if examples.count < 3 {
                                    Button {
                                        examples.append(DialogueExample())
                                    } label: {
                                        Label("添加一组示例", systemImage: "plus")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }

                            if examples.isEmpty {
                                Text("添加 1–3 组简短对话样本，可帮助模型更快拿捏语气和口癖。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach($examples) { $ex in
                                    VStack(spacing: 6) {
                                        HStack(spacing: 8) {
                                            TextField("你说…", text: $ex.user)
                                                .textFieldStyle(.roundedBorder)
                                            Button(role: .destructive) {
                                                examples.removeAll(where: { $0.id == ex.id })
                                            } label: {
                                                Image(systemName: "minus.circle")
                                                    .foregroundStyle(.secondary)
                                            }
                                            .buttonStyle(.borderless)
                                        }
                                        TextField("对方回…", text: $ex.assistant)
                                            .textFieldStyle(.roundedBorder)
                                    }
                                    .padding(10)
                                    .background(BreezePalette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
            }

            if let errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                    Text(errorMessage)
                        .font(.caption)
                    Spacer()
                }
                .foregroundStyle(.red)
                .padding(.horizontal, 22)
                .padding(.bottom, 10)
            }

            Rectangle()
                .fill(BreezePalette.hairline)
                .frame(height: 0.5)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.bordered)
                Button(isSaving ? "保存中…" : "保存") {
                    Task { await save() }
                }
                .buttonStyle(.borderedProminent)
                .tint(BreezePalette.accent)
                .disabled(isSaving || name.trimmingCharacters(in: .whitespaces).isEmpty || voiceId.isEmpty)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
        .background(BreezePalette.canvas)
        .frame(width: 580, height: 610)
        .onAppear {
            if let existing {
                name = existing.name
                voiceId = existing.voiceId
                background = existing.background
                personality = existing.personality
                relationship = existing.relationship
                speechStyle = existing.speechStyle
                examples = existing.examples
            } else {
                voiceId = store.voices.first?.id ?? ""
            }
        }
    }

    private func save() async {
        isSaving = true
        errorMessage = nil
        let validExamples = examples.filter {
            !$0.user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !$0.assistant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let payload = CharacterSavePayload(
            name: name,
            voiceId: voiceId,
            background: background,
            personality: personality,
            relationship: relationship,
            speechStyle: speechStyle,
            examples: validExamples,
            baseRevisionId: existing?.profileRevisionId
        )
        do {
            let saved: CharacterProfile
            if let existing {
                saved = try await store.api.updateCharacter(id: existing.id, payload: payload)
            } else {
                saved = try await store.api.createCharacter(payload)
            }
            await store.refreshAllLists()
            store.selectedCharacterId = saved.id
            store.showToast(existing == nil ? "人物已创建" : "人物档案已更新")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
        isSaving = false
    }
}

private struct LabeledTextEditor: View {
    let title: String
    @Binding var text: String
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: height)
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

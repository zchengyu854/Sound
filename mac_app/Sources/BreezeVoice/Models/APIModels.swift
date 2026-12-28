import Foundation
import Carbon

// MARK: - Health & Settings

struct HealthStatus: Codable, Equatable {
    let startupId: String?
    let modelStatus: String
    let modelError: String?
    let busy: Bool
    let llmConfigured: Bool
    let sttStatus: String
    let sttError: String?
    let activeKind: String?
    let acceptingTasks: Bool?
    let serviceError: String?

    enum CodingKeys: String, CodingKey {
        case startupId = "startup_id"
        case modelStatus = "model_status"
        case modelError = "model_error"
        case busy
        case llmConfigured = "llm_configured"
        case sttStatus = "stt_status"
        case sttError = "stt_error"
        case activeKind = "active_kind"
        case acceptingTasks = "accepting_tasks"
        case serviceError = "service_error"
    }

    var isTTSReady: Bool { modelStatus == "ready" }
    var isSTTReady: Bool { sttStatus == "ready" }
}

struct LLMSettings: Codable, Equatable {
    var baseUrl: String
    var model: String
    var apiKeySet: Bool

    enum CodingKeys: String, CodingKey {
        case baseUrl = "base_url"
        case model
        case apiKeySet = "api_key_set"
    }
}

struct LLMSettingsPayload: Codable {
    var baseUrl: String
    var model: String
    var apiKey: String
    var clearApiKey: Bool

    enum CodingKeys: String, CodingKey {
        case baseUrl = "base_url"
        case model
        case apiKey = "api_key"
        case clearApiKey = "clear_api_key"
    }
}

struct StorageBucket: Codable, Equatable {
    let count: Int
    let bytes: Int64
}

struct StorageStats: Codable, Equatable {
    let generated: StorageBucket
    let recordings: StorageBucket
}

// MARK: - Voices

struct Voice: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let name: String
    let transcript: String
    let duration: Double
    let adapterId: String?
    let tonePreset: String?
    let toneInstruct: String?
    let toneCfg: Double?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, name, transcript, duration
        case adapterId = "adapter_id"
        case tonePreset = "tone_preset"
        case toneInstruct = "tone_instruct"
        case toneCfg = "tone_cfg"
        case createdAt = "created_at"
    }

    var effectiveTone: String { tonePreset ?? "default" }
    var effectiveToneInstruct: String { toneInstruct ?? "" }
    var effectiveToneCfg: Double { toneCfg ?? 1.0 }
    var isAdapterVoice: Bool { adapterId != nil }
}

enum VoiceToneOption: String, CaseIterable, Identifiable {
    case auto = "auto"
    case `default` = "default"
    case gentle = "gentle"
    case bright = "bright"
    case playful = "playful"
    case comfort = "comfort"
    case serious = "serious"
    case whisper = "whisper"
    case custom = "custom"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "智能随情绪"
        case .default: return "原始语气"
        case .gentle: return "温柔轻声"
        case .bright: return "开心轻快"
        case .playful: return "俏皮调侃"
        case .comfort: return "暖心安慰"
        case .serious: return "认真沉稳"
        case .whisper: return "耳边低语"
        case .custom: return "自定义语气"
        }
    }

    var hint: String {
        switch self {
        case .auto: return "聊天时自动按语境切换开心、温柔、调侃、安慰等语调"
        case .default: return "贴近参考录音的原始调调"
        case .gentle: return "轻柔克制、舒缓亲切"
        case .bright: return "明快上扬、带着笑意"
        case .playful: return "像熟人打趣、起伏灵动"
        case .comfort: return "温暖安抚、语速略慢"
        case .serious: return "沉稳有力、吐字清晰"
        case .whisper: return "压低声音、轻柔亲近"
        case .custom: return "自由输入你想要的说话风格"
        }
    }
}

enum VoiceToneStrength: Double, CaseIterable, Identifiable {
    case smooth = 1.0
    case expressive = 2.0
    case dramatic = 2.5

    var id: Double { rawValue }

    var label: String {
        switch self {
        case .smooth: return "自然流畅 (1.0x)"
        case .expressive: return "情绪鲜明 (2.0x)"
        case .dramatic: return "强烈变调 (2.5x)"
        }
    }

    var shortLabel: String {
        switch self {
        case .smooth: return "流畅"
        case .expressive: return "鲜明"
        case .dramatic: return "强烈"
        }
    }

    static func nearest(to value: Double) -> VoiceToneStrength {
        if value >= 2.25 { return .dramatic }
        if value >= 1.5 { return .expressive }
        return .smooth
    }
}

// MARK: - Characters

struct DialogueExample: Codable, Equatable, Hashable, Identifiable {
    var id: UUID = UUID()
    var user: String
    var assistant: String

    enum CodingKeys: String, CodingKey {
        case user, assistant
    }

    init(id: UUID = UUID(), user: String = "", assistant: String = "") {
        self.id = id
        self.user = user
        self.assistant = assistant
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = UUID()
        self.user = try container.decode(String.self, forKey: .user)
        self.assistant = try container.decode(String.self, forKey: .assistant)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(user, forKey: .user)
        try container.encode(assistant, forKey: .assistant)
    }
}

struct CharacterProfile: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let name: String
    let voiceId: String
    let background: String
    let personality: String
    let relationship: String
    let speechStyle: String
    let examples: [DialogueExample]
    let profileRevisionId: String?
    let memoryStatus: String?
    let memoryError: String?
    let memoryVersion: Int?
    let growthStatus: String?
    let growthError: String?
    let createdAt: String?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, name, background, personality, relationship, examples
        case voiceId = "voice_id"
        case speechStyle = "speech_style"
        case profileRevisionId = "profile_revision_id"
        case memoryStatus = "memory_status"
        case memoryError = "memory_error"
        case memoryVersion = "memory_version"
        case growthStatus = "growth_status"
        case growthError = "growth_error"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        voiceId = try c.decode(String.self, forKey: .voiceId)
        background = try c.decodeIfPresent(String.self, forKey: .background) ?? ""
        personality = try c.decodeIfPresent(String.self, forKey: .personality) ?? ""
        relationship = try c.decodeIfPresent(String.self, forKey: .relationship) ?? ""
        speechStyle = try c.decodeIfPresent(String.self, forKey: .speechStyle) ?? ""
        examples = try c.decodeIfPresent([DialogueExample].self, forKey: .examples) ?? []
        profileRevisionId = try c.decodeIfPresent(String.self, forKey: .profileRevisionId)
        memoryStatus = try c.decodeIfPresent(String.self, forKey: .memoryStatus)
        memoryError = try c.decodeIfPresent(String.self, forKey: .memoryError)
        memoryVersion = try c.decodeIfPresent(Int.self, forKey: .memoryVersion)
        growthStatus = try c.decodeIfPresent(String.self, forKey: .growthStatus)
        growthError = try c.decodeIfPresent(String.self, forKey: .growthError)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
    }
}

struct CharacterSavePayload: Codable {
    var name: String
    var voiceId: String
    var background: String
    var personality: String
    var relationship: String
    var speechStyle: String
    var examples: [DialogueExample]
    var baseRevisionId: String?

    enum CodingKeys: String, CodingKey {
        case name, background, personality, relationship, examples
        case voiceId = "voice_id"
        case speechStyle = "speech_style"
        case baseRevisionId = "base_revision_id"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(voiceId, forKey: .voiceId)
        try c.encode(background, forKey: .background)
        try c.encode(personality, forKey: .personality)
        try c.encode(relationship, forKey: .relationship)
        try c.encode(speechStyle, forKey: .speechStyle)
        try c.encode(examples, forKey: .examples)
        if let baseRevisionId {
            try c.encode(baseRevisionId, forKey: .baseRevisionId)
        }
    }
}

// MARK: - Memories & Growth

struct MemoryItem: Codable, Identifiable, Equatable {
    let id: String
    let characterId: String
    let key: String
    let content: String
    let origin: String?
    let sourceId: String?
    let revision: Int?
    let createdAt: String?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, key, content, origin, revision
        case characterId = "character_id"
        case sourceId = "source_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct MemoriesResponse: Codable, Equatable {
    let items: [MemoryItem]
    let status: String?
    let error: String?
    let version: Int?
    let busy: Bool?
}

struct MemoryCandidate: Codable, Identifiable, Equatable {
    let id: String
    let key: String
    let content: String
    let oldContent: String?
    let reviewToken: String
    let sourceId: String
    let sourceText: String?
    let createdAt: String?
    let sourceCreatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, key, content
        case oldContent = "old_content"
        case reviewToken = "review_token"
        case sourceId = "source_id"
        case sourceText = "source_text"
        case createdAt = "created_at"
        case sourceCreatedAt = "source_created_at"
    }
}

struct MemoryCandidatesResponse: Codable, Equatable {
    let items: [MemoryCandidate]
}

struct ProfileSourceTurn: Codable, Equatable, Identifiable {
    var id: String { sourceId ?? UUID().uuidString }
    let sourceId: String?
    let text: String?
    let createdAt: String?
    let conversationId: String?

    enum CodingKeys: String, CodingKey {
        case text
        case sourceId = "source_id"
        case createdAt = "created_at"
        case conversationId = "conversation_id"
    }
}

struct ProfileCandidate: Codable, Identifiable, Equatable {
    let id: String
    let characterId: String
    let field: String
    let oldValue: String
    let newValue: String
    let reason: String
    let sources: [ProfileSourceTurn]
    let baseRevisionId: String
    let reviewToken: String
    let status: String
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, field, reason, sources, status
        case characterId = "character_id"
        case oldValue = "old_value"
        case newValue = "new_value"
        case baseRevisionId = "base_revision_id"
        case reviewToken = "review_token"
        case createdAt = "created_at"
    }

    var fieldDisplayName: String {
        switch field {
        case "speech_style": return "说话习惯"
        case "personality": return "性格"
        default: return field
        }
    }
}

struct ProfileCandidatesResponse: Codable, Equatable {
    let items: [ProfileCandidate]
    let status: String?
    let error: String?
    let busy: Bool?
    let profileRevisionId: String?

    enum CodingKeys: String, CodingKey {
        case items, status, error, busy
        case profileRevisionId = "profile_revision_id"
    }
}

struct ProfileRevisionProfile: Codable, Equatable {
    let name: String
    let voiceId: String
    let background: String?
    let personality: String?
    let relationship: String?
    let speechStyle: String?

    enum CodingKeys: String, CodingKey {
        case name, background, personality, relationship
        case voiceId = "voice_id"
        case speechStyle = "speech_style"
    }
}

struct ProfileRevision: Codable, Identifiable, Equatable {
    let id: String
    let characterId: String
    let parentId: String?
    let profile: ProfileRevisionProfile
    let origin: String
    let reason: String
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, profile, origin, reason
        case characterId = "character_id"
        case parentId = "parent_id"
        case createdAt = "created_at"
    }
}

struct ProfileRevisionsResponse: Codable, Equatable {
    let items: [ProfileRevision]
    let nextOffset: Int?

    enum CodingKeys: String, CodingKey {
        case items
        case nextOffset = "next_offset"
    }
}

// MARK: - Conversations, Messages & Summary

struct Conversation: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let voiceId: String
    let voiceName: String?
    let characterId: String?
    let characterSnapshot: String?
    let characterRevisionId: String?
    let title: String
    let createdAt: String?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, title
        case voiceId = "voice_id"
        case voiceName = "voice_name"
        case characterId = "character_id"
        case characterSnapshot = "character_snapshot"
        case characterRevisionId = "character_revision_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    var snapshotName: String? {
        guard let raw = characterSnapshot, let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return dict["name"] as? String
    }
}

struct ChatMessage: Codable, Identifiable, Equatable {
    let id: String
    let conversationId: String
    let role: String
    let content: String
    let reasoning: String?
    let status: String
    let replyTo: String?
    let error: String?
    let errorCode: String?
    let warning: String?
    let duration: Double?
    let attempt: Int?
    let mode: String?
    let textFinalized: Int?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, role, content, reasoning, status, error, warning, duration, attempt, mode
        case conversationId = "conversation_id"
        case replyTo = "reply_to"
        case errorCode = "error_code"
        case textFinalized = "text_finalized"
        case createdAt = "created_at"
    }

    var isTerminal: Bool {
        ["complete", "text_failed", "audio_failed", "interrupted"].contains(status)
    }

    var isAssistant: Bool { role == "assistant" }
}

struct SummarySourceRef: Codable, Equatable, Identifiable {
    let id: String
    let role: String?
    let content: String?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, role, content
        case createdAt = "created_at"
    }
}

struct SummaryEntry: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var kind: String
    var text: String
    var sourceMessageIds: [String]
    var sources: [SummarySourceRef]?

    enum CodingKeys: String, CodingKey {
        case kind, text, sources
        case sourceMessageIds = "source_message_ids"
    }

    init(id: UUID = UUID(), kind: String, text: String, sourceMessageIds: [String], sources: [SummarySourceRef]? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.sourceMessageIds = sourceMessageIds
        self.sources = sources
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = UUID()
        self.kind = try c.decode(String.self, forKey: .kind)
        self.text = try c.decode(String.self, forKey: .text)
        self.sourceMessageIds = try c.decode([String].self, forKey: .sourceMessageIds)
        self.sources = try c.decodeIfPresent([SummarySourceRef].self, forKey: .sources)
    }

    var kindLabel: String {
        switch kind {
        case "user_statement": return "用户陈述"
        case "assistant_suggestion": return "人物建议"
        case "open_thread": return "待续话题"
        default: return kind
        }
    }
}

struct ConversationSummary: Codable, Equatable {
    let conversationId: String
    let currentRevisionId: String?
    let status: String
    let backgroundStatus: String?
    let error: String?
    let items: [SummaryEntry]
    let coveredPairCount: Int?
    let totalPairCount: Int?
    let pendingPairs: Int?
    let valid: Bool?
    let origin: String?

    enum CodingKeys: String, CodingKey {
        case status, error, items, valid, origin
        case conversationId = "conversation_id"
        case currentRevisionId = "current_revision_id"
        case backgroundStatus = "background_status"
        case coveredPairCount = "covered_pair_count"
        case totalPairCount = "total_pair_count"
        case pendingPairs = "pending_pairs"
    }
}

struct SummaryRevision: Codable, Identifiable, Equatable {
    let id: String
    let parentId: String?
    let origin: String
    let items: [SummaryEntry]
    let valid: Bool?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, origin, items, valid
        case parentId = "parent_id"
        case createdAt = "created_at"
    }
}

struct SummaryRevisionsResponse: Codable, Equatable {
    let items: [SummaryRevision]
    let nextOffset: Int?

    enum CodingKeys: String, CodingKey {
        case items
        case nextOffset = "next_offset"
    }
}

struct TranscriptionResponse: Codable, Equatable {
    let text: String
    let language: String?
    let duration: Double?
}

// MARK: - App Local Preferences & Call State

enum PausePreset: String, CaseIterable, Identifiable, Codable {
    case fast
    case normal
    case slow

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fast: return "快速接话 (0.5s)"
        case .normal: return "正常停顿 (0.75s)"
        case .slow: return "慢速表达 (1.15s)"
        }
    }

    var shortLabel: String {
        switch self {
        case .fast: return "快速接话"
        case .normal: return "正常停顿"
        case .slow: return "慢速表达"
        }
    }

    var silenceDuration: TimeInterval {
        switch self {
        case .fast: return 0.50
        case .normal: return 0.75
        case .slow: return 1.15
        }
    }
}

enum SpeechEngineMode: String, CaseIterable, Identifiable, Codable {
    case appleNative
    case localWhisper

    var id: String { rawValue }

    var label: String {
        switch self {
        case .appleNative: return "Mac 系统原生实时识别（推荐）"
        case .localWhisper: return "后台本地 Whisper"
        }
    }

    var detail: String {
        switch self {
        case .appleNative: return "边说边实时出字幕，不占用语音合成显卡线程；若系统离线语音包未就绪将自动回退。"
        case .localWhisper: return "复用后台 Whisper-small 模型，说完后统一识别，中文稳定准确。"
        }
    }
}

struct HotkeyConfig: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let defaultOptionSpace = HotkeyConfig(
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(optionKey)
    )

    var displayString: String {
        var parts: [String] = []
        if (modifiers & UInt32(controlKey)) != 0 { parts.append("⌃") }
        if (modifiers & UInt32(optionKey)) != 0 { parts.append("⌥") }
        if (modifiers & UInt32(shiftKey)) != 0 { parts.append("⇧") }
        if (modifiers & UInt32(cmdKey)) != 0 { parts.append("⌘") }
        parts.append(Self.keyName(for: keyCode))
        return parts.joined(separator: " ")
    }

    static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_Tab: return "Tab"
        case kVK_Escape: return "Esc"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        default: return "Key(\(keyCode))"
        }
    }
}

enum VoiceTarget: Equatable, Hashable {
    case character(String)
    case voice(String)
}

enum OrbPhase: Equatable {
    case idle
    case loading
    case listening
    case thinking
    case speaking
    case muted
    case error(String)

    var label: String {
        switch self {
        case .idle: return "待命"
        case .loading: return "模型加载中…"
        case .listening: return "正在聆听"
        case .thinking: return "正在思考…"
        case .speaking: return "正在说话"
        case .muted: return "已静音"
        case .error(let msg): return msg
        }
    }
}

enum MainSidebarSection: String, CaseIterable, Identifiable {
    case conversations = "对话与历史"
    case characters = "人物与记忆"
    case voices = "声音库"
    case settings = "设置中心"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .conversations: return "bubble.left.and.bubble.right"
        case .characters: return "person.2"
        case .voices: return "waveform"
        case .settings: return "gearshape"
        }
    }
}

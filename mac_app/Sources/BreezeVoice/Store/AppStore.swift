import Foundation
import SwiftUI
import AppKit

@MainActor
final class AppStore: ObservableObject {
    let api: APIClient
    let backend: BackendManager
    let callController: VoiceCallController
    let hotkeyManager: GlobalHotkeyManager

    // Navigation & UI state
    @Published var selectedSection: MainSidebarSection = .conversations
    @Published var selectedConversationId: String?
    @Published var selectedCharacterId: String?
    @Published var isOrbVisible: Bool = false
    @Published var toastMessage: String?

    // Server Data
    @Published var health: HealthStatus?
    @Published var llmSettings: LLMSettings = LLMSettings(baseUrl: "https://api.lingsuan.si/v1", model: "deepseek-v4.1-flash-1017", apiKeySet: false)
    @Published var storageStats: StorageStats?
    @Published var voices: [Voice] = []
    @Published var characters: [CharacterProfile] = []
    @Published var conversations: [Conversation] = []
    @Published var messagesByConversation: [String: [ChatMessage]] = [:]

    // Active Voice Target (character preferred, fallback voice)
    @Published var activeCharacterId: String? {
        didSet {
            UserDefaults.standard.set(activeCharacterId, forKey: Keys.activeCharacterId)
            if activeCharacterId != nil {
                activeVoiceId = nil
            }
        }
    }
    @Published var activeVoiceId: String? {
        didSet {
            UserDefaults.standard.set(activeVoiceId, forKey: Keys.activeVoiceId)
        }
    }

    // Local Preferences
    @Published var pausePreset: PausePreset {
        didSet {
            UserDefaults.standard.set(pausePreset.rawValue, forKey: Keys.pausePreset)
            callController.updatePreferences(pausePreset: pausePreset, speechMode: speechEngineMode)
        }
    }
    @Published var speechEngineMode: SpeechEngineMode {
        didSet {
            UserDefaults.standard.set(speechEngineMode.rawValue, forKey: Keys.speechEngineMode)
            callController.updatePreferences(pausePreset: pausePreset, speechMode: speechEngineMode)
        }
    }
    @Published var hotkeyConfig: HotkeyConfig {
        didSet {
            if let data = try? JSONEncoder().encode(hotkeyConfig) {
                UserDefaults.standard.set(data, forKey: Keys.hotkeyConfig)
            }
            registerHotkey()
        }
    }

    // Callbacks wired by AppDelegate
    var onShowOrb: (() -> Void)?
    var onHideOrb: (() -> Void)?
    var onOpenMainWindow: ((MainSidebarSection?) -> Void)?

    private var healthTimer: Timer?
    private var toastTask: Task<Void, Never>?

    private enum Keys {
        static let activeCharacterId = "BreezeVoice.ActiveCharacterId"
        static let activeVoiceId = "BreezeVoice.ActiveVoiceId"
        static let pausePreset = "BreezeVoice.PausePreset"
        static let speechEngineMode = "BreezeVoice.SpeechEngineMode"
        static let hotkeyConfig = "BreezeVoice.HotkeyConfig"
    }

    init() {
        let api = APIClient()
        self.api = api
        self.backend = BackendManager()
        self.callController = VoiceCallController(api: api)
        self.hotkeyManager = GlobalHotkeyManager()

        self.activeCharacterId = UserDefaults.standard.string(forKey: Keys.activeCharacterId)
        self.activeVoiceId = UserDefaults.standard.string(forKey: Keys.activeVoiceId)
        self.pausePreset = PausePreset(rawValue: UserDefaults.standard.string(forKey: Keys.pausePreset) ?? "") ?? .normal
        self.speechEngineMode = SpeechEngineMode(rawValue: UserDefaults.standard.string(forKey: Keys.speechEngineMode) ?? "") ?? .appleNative
        if let data = UserDefaults.standard.data(forKey: Keys.hotkeyConfig),
           let decoded = try? JSONDecoder().decode(HotkeyConfig.self, from: data) {
            self.hotkeyConfig = decoded
        } else {
            self.hotkeyConfig = .defaultOptionSpace
        }

        self.callController.attach(store: self)
        self.callController.updatePreferences(pausePreset: pausePreset, speechMode: speechEngineMode)
    }

    // MARK: - Lifecycle

    func bootstrap() async {
        registerHotkey()
        await backend.ensureRunning(api: api)
        await refreshEverything()
        startHealthPolling()

        // First launch guide: if LLM is not configured yet, open Main Window on Settings
        if let health, !health.llmConfigured {
            selectedSection = .settings
            onOpenMainWindow?(.settings)
            showToast("首次使用请先配置大模型接口与模型名。")
        } else if voices.isEmpty && characters.isEmpty {
            selectedSection = .voices
            onOpenMainWindow?(.voices)
            showToast("请先添加至少一个参考声音，即可开始语音对话。")
        }
    }

    func shutdown() {
        healthTimer?.invalidate()
        healthTimer = nil
        hotkeyManager.unregister()
        callController.endCall()
        backend.stopManagedBackend()
    }

    private func startHealthPolling() {
        healthTimer?.invalidate()
        healthTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshHealth()
            }
        }
    }

    func registerHotkey() {
        hotkeyManager.register(config: hotkeyConfig) { [weak self] in
            Task { @MainActor [weak self] in
                self?.toggleOrb()
            }
        }
    }

    // MARK: - Orb Controls

    func toggleOrb() {
        if isOrbVisible {
            hideOrbAndHangUp()
        } else {
            showOrbAndStartCall()
        }
    }

    func showOrbAndStartCall(forceNew: Bool = false) {
        isOrbVisible = true
        onShowOrb?()
        Task {
            await callController.startCall(forceNewConversation: forceNew)
        }
    }

    func hideOrbAndHangUp() {
        callController.endCall()
        isOrbVisible = false
        onHideOrb?()
    }

    func selectVoiceTarget(_ target: VoiceTarget, restartCallIfActive: Bool = true) {
        switch target {
        case .character(let id):
            activeCharacterId = id
            activeVoiceId = nil
        case .voice(let id):
            activeCharacterId = nil
            activeVoiceId = id
        }
        if restartCallIfActive && isOrbVisible {
            Task {
                await callController.startCall(forceNewConversation: false)
            }
        }
    }

    func resolveActiveVoiceTarget() -> VoiceTarget? {
        if let cid = activeCharacterId, characters.contains(where: { $0.id == cid }) {
            return .character(cid)
        }
        if let vid = activeVoiceId, voices.contains(where: { $0.id == vid }) {
            return .voice(vid)
        }
        if let firstChar = characters.first {
            activeCharacterId = firstChar.id
            return .character(firstChar.id)
        }
        if let firstVoice = voices.first {
            activeVoiceId = firstVoice.id
            return .voice(firstVoice.id)
        }
        return nil
    }

    var activeTargetDisplayName: String {
        if let cid = activeCharacterId, let c = characters.first(where: { $0.id == cid }) {
            return c.name
        }
        if let vid = activeVoiceId, let v = voices.first(where: { $0.id == vid }) {
            return v.name
        }
        if let firstChar = characters.first { return firstChar.name }
        if let firstVoice = voices.first { return firstVoice.name }
        return "未选择人物或声音"
    }

    var activeVoice: Voice? {
        if let cid = activeCharacterId, let c = characters.first(where: { $0.id == cid }) {
            return voices.first(where: { $0.id == c.voiceId })
        }
        if let vid = activeVoiceId, let v = voices.first(where: { $0.id == vid }) {
            return v
        }
        if let firstChar = characters.first {
            return voices.first(where: { $0.id == firstChar.voiceId })
        }
        return voices.first
    }

    func updateVoiceTone(
        voiceId: String,
        preset: String,
        instruct: String? = nil,
        cfg: Double? = nil
    ) async {
        do {
            let updated = try await api.setVoiceTone(
                voiceId: voiceId,
                tonePreset: preset,
                toneInstruct: instruct,
                toneCfg: cfg
            )
            if let idx = voices.firstIndex(where: { $0.id == updated.id }) {
                voices[idx] = updated
            } else {
                await refreshAllLists()
            }
            let optionLabel = VoiceToneOption(rawValue: updated.effectiveTone)?.label ?? updated.effectiveTone
            let strengthLabel = VoiceToneStrength.nearest(to: updated.effectiveToneCfg).shortLabel
            showToast("已切换语气：\(optionLabel)（\(strengthLabel)）")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    // MARK: - Data Fetching

    func refreshEverything() async {
        await refreshHealth()
        await refreshAllLists()
        await refreshSettingsAndStorage()
    }

    func refreshHealth() async {
        if let h = try? await api.fetchHealth() {
            health = h
        } else {
            health = nil
        }
    }

    func refreshAllLists() async {
        async let vTask: [Voice]? = try? api.fetchVoices()
        async let cTask: [CharacterProfile]? = try? api.fetchCharacters()
        async let convTask: [Conversation]? = try? api.fetchConversations()

        if let v = await vTask { voices = v }
        if let c = await cTask {
            characters = c
            if selectedCharacterId == nil { selectedCharacterId = c.first?.id }
        }
        if let conv = await convTask {
            conversations = conv
            if selectedConversationId == nil { selectedConversationId = conv.first?.id }
        }
        _ = resolveActiveVoiceTarget()
    }

    func refreshConversations() async {
        if let conv = try? await api.fetchConversations() {
            conversations = conv
            if selectedConversationId == nil {
                selectedConversationId = conv.first?.id
            }
        }
    }

    func refreshSettingsAndStorage() async {
        if let s = try? await api.fetchLLMSettings() {
            llmSettings = s
        }
        if let st = try? await api.fetchStorageStats() {
            storageStats = st
        }
    }

    func loadMessages(for conversationId: String) async {
        if let msgs = try? await api.fetchMessages(conversationId: conversationId) {
            messagesByConversation[conversationId] = msgs
        }
    }

    func refreshMessagesIfViewing(conversationId: String) async {
        if selectedConversationId == conversationId {
            await loadMessages(for: conversationId)
        }
        await refreshConversations()
    }

    func voiceName(for voiceId: String) -> String {
        voices.first(where: { $0.id == voiceId })?.name ?? "未知声音"
    }

    func conversationDisplayTitle(_ conv: Conversation) -> String {
        if let cid = conv.characterId, let char = characters.first(where: { $0.id == cid }) {
            return char.name
        }
        if let snap = conv.snapshotName, !snap.isEmpty {
            return snap
        }
        return conv.voiceName ?? voiceName(for: conv.voiceId)
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled {
                toastMessage = nil
            }
        }
    }
}

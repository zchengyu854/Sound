import Foundation
import AVFoundation
import Speech

/// Isolated background-queue VAD & barge-in processor (zero MainActor data races).
/// Headset audio must pass the level and duration checks before either recognizer sees it.
final class VADProcessor {
    private enum BargeInState { case none, suspected(Date), confirmed }

    private let queue = DispatchQueue(label: "com.breezevoice.vad", qos: .userInteractive)
    private let audioEngine: VoiceAudioEngine
    private let speechRecognizer: SpeechRecognizerService

    private var calibrating = false
    private var calibrationSamples: [Float] = []
    private var calibrationStart: Date = .distantPast
    private var noiseFloor: Float = 0.0015

    private var userSpeaking = false
    private var speechStartTime: Date = .distantPast
    private var lastVoiceTime: Date = .distantPast
    private var preRollSamples: [Float] = []
    private var preRollRawBuffers: [AVAudioPCMBuffer] = []
    private var utteranceSamples: [Float] = []
    private let maxUtteranceSamples = 16_000 * 28 // 28s safety cap
    private let preRollLimit = 16_000 * 2 / 5     // ~400ms pre-roll
    private let preRollBufferLimit = 20

    private var bargeInState: BargeInState = .none
    private var appleSpeechActive = false
    private var appleSpeechSessionStart: Date = .distantPast
    private var appleSpeechDisabled = false
    private var appleSessionID: UInt64 = 0
    private var retryAppleAfter = Date.distantPast
    private var latestApplePartial: String = ""
    private var lastAppleTextChangeTime: Date = .distantPast
    private var currentPauseDuration: TimeInterval = PausePreset.normal.silenceDuration
    private var currentSpeechMode: SpeechEngineMode = .appleNative
    private var isAwaitingReplyOrSpeaking = false
    private var isListeningActive = false

    var onListeningLevel: ((Float) -> Void)?
    var onPartialCaption: ((String) -> Void)?
    var onSpeechEngineError: ((String) -> Void)?
    var onConfirmedBargeIn: (() -> Void)?
    var onUtteranceCompleted: ((_ usedAppleSpeech: Bool, _ samples16k: [Float]) -> Void)?

    init(audioEngine: VoiceAudioEngine, speechRecognizer: SpeechRecognizerService) {
        self.audioEngine = audioEngine
        self.speechRecognizer = speechRecognizer
    }

    func updatePreferences(pauseDuration: TimeInterval, speechMode: SpeechEngineMode, appleDisabled: Bool? = nil) {
        queue.async { [weak self] in
            guard let self else { return }
            self.currentPauseDuration = pauseDuration
            self.currentSpeechMode = speechMode
            if let appleDisabled {
                self.appleSpeechDisabled = appleDisabled
                self.retryAppleAfter = .distantPast
            }
        }
    }

    func resetForListening(startCalibration: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.resetCaptureLocked()
            self.bargeInState = .none
            self.isAwaitingReplyOrSpeaking = false
            self.isListeningActive = true
            if startCalibration {
                self.noiseFloor = 0.0015
                self.calibrating = true
                self.calibrationSamples = []
                self.calibrationStart = Date()
            } else {
                self.calibrating = false
            }
            if !self.audioEngine.isHeadphoneRoute {
                self.startAppleSpeechLocked(replayPreRoll: false)
            }
        }
    }

    func clearForMuteOrStop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.resetCaptureLocked()
            self.bargeInState = .none
            self.isAwaitingReplyOrSpeaking = false
            self.isListeningActive = false
        }
    }

    func setAwaitingReplyOrSpeaking(_ active: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.isAwaitingReplyOrSpeaking = active
            if !active {
                self.bargeInState = .none
            }
        }
    }

    func processMicFrame(rawBuffer: AVAudioPCMBuffer, samples16k: [Float], rms: Float) {
        queue.async { [weak self] in
            self?.processMicFrameLocked(rawBuffer: rawBuffer, samples16k: samples16k, rms: rms)
        }
    }

    private func resetCaptureLocked() {
        appleSessionID &+= 1
        appleSpeechActive = false
        speechRecognizer.cancelSession()
        clearUtteranceLocked()
    }

    private func clearPreRollLocked() {
        preRollSamples.removeAll(keepingCapacity: true)
        preRollRawBuffers.removeAll(keepingCapacity: true)
    }

    private func clearUtteranceLocked() {
        clearPreRollLocked()
        userSpeaking = false
        utteranceSamples.removeAll(keepingCapacity: true)
        latestApplePartial = ""
        lastAppleTextChangeTime = .distantPast
    }

    private func processMicFrameLocked(rawBuffer: AVAudioPCMBuffer, samples16k: [Float], rms: Float) {
        guard isListeningActive else { return }
        let now = Date()
        if let last = preRollRawBuffers.last, last.format != rawBuffer.format {
            // Never append buffers from two hardware formats to one Speech request.
            if isAwaitingReplyOrSpeaking, case .none = bargeInState {
                clearPreRollLocked()
            } else {
                resetCaptureLocked()
                bargeInState = .none
            }
        }

        let isHeadphone = audioEngine.isHeadphoneRoute
        let speechThreshold: Float = isHeadphone
            ? max(0.006, min(0.018, noiseFloor * 3.2))
            : max(0.006, noiseFloor * 2.3)
        let bargeInThreshold: Float = isHeadphone
            ? max(0.010, min(0.026, noiseFloor * 4.2))
            : max(0.022, noiseFloor * 3.8)

        if calibrating {
            // A user may already be speaking on the very first frame.
            if userSpeaking || rms >= speechThreshold {
                calibrating = false
            } else {
                calibrationSamples.append(rms)
                if now.timeIntervalSince(calibrationStart) >= 0.50 {
                    noiseFloor = max(0.0005, calibrationSamples.sorted()[calibrationSamples.count / 2])
                    calibrating = false
                }
            }
        }

        if !isAwaitingReplyOrSpeaking {
            let gain: Float = isHeadphone ? 45.0 : 18.0
            let baseline = isHeadphone ? speechThreshold : noiseFloor * 0.6
            let visual = min(1.0, max(0, (rms - baseline) * gain))
            onListeningLevel?(visual)
        }

        if !userSpeaking, case .none = bargeInState {
            let threshold = isAwaitingReplyOrSpeaking ? bargeInThreshold : speechThreshold
            if isHeadphone && rms < threshold {
                clearPreRollLocked()
                noiseFloor = noiseFloor * 0.97 + min(rms, 0.006) * 0.03
                return
            }
            preRollSamples.append(contentsOf: samples16k)
            if preRollSamples.count > preRollLimit {
                preRollSamples.removeFirst(preRollSamples.count - preRollLimit)
            }
            preRollRawBuffers.append(rawBuffer)
            if preRollRawBuffers.count > preRollBufferLimit {
                preRollRawBuffers.removeFirst(preRollRawBuffers.count - preRollBufferLimit)
            }

            if isHeadphone {
                // Count captured audio, not callback timing. Require 120 ms to speak, 200 ms to interrupt.
                let minimumSamples = isAwaitingReplyOrSpeaking ? 3_200 : 1_920
                guard preRollRawBuffers.count >= 2, preRollSamples.count >= minimumSamples else { return }
            }
        }

        // Case 1: AI is thinking or speaking -> detect natural barge-in
        if isAwaitingReplyOrSpeaking {
            let loudEnough = rms >= bargeInThreshold
            switch bargeInState {
            case .none:
                if loudEnough {
                    let onset = isHeadphone ? now.addingTimeInterval(-Double(preRollSamples.count) / 16_000) : now
                    bargeInState = .suspected(onset)
                    utteranceSamples = preRollSamples
                    audioEngine.pausePlayback()
                    startAppleSpeechLocked(replayPreRoll: true)
                }

            case .suspected(let start):
                utteranceSamples.append(contentsOf: samples16k)
                if appleSpeechActive {
                    speechRecognizer.appendAudio(rawBuffer)
                }
                let elapsed = now.timeIntervalSince(start)
                let hasWords = !latestApplePartial.isEmpty
                if (elapsed >= 0.30 && (loudEnough || hasWords)) || hasWords {
                    bargeInState = .confirmed
                    isAwaitingReplyOrSpeaking = false
                    userSpeaking = true
                    speechStartTime = start
                    lastVoiceTime = now
                    onConfirmedBargeIn?()
                } else if (!loudEnough && elapsed >= 0.28) || elapsed >= 1.6 {
                    bargeInState = .none
                    clearUtteranceLocked()
                    appleSessionID &+= 1
                    speechRecognizer.cancelSession()
                    appleSpeechActive = false
                    audioEngine.resumePlayback()
                }

            case .confirmed:
                break
            }
            return
        }

        let continuingVoice = rms >= speechThreshold * (isHeadphone ? 0.90 : 0.78)
        let quietTail = isHeadphone && userSpeaking && !continuingVoice
            && now.timeIntervalSince(lastVoiceTime) > 0.15
        if currentSpeechMode == .appleNative && !appleSpeechDisabled {
            let recycle = !userSpeaking && now.timeIntervalSince(appleSpeechSessionStart) >= 45.0
            if !isHeadphone && (!appleSpeechActive || recycle) {
                startAppleSpeechLocked(replayPreRoll: false)
            }
            if appleSpeechActive && !quietTail {
                speechRecognizer.appendAudio(rawBuffer)
            }
        }

        // Headset pre-roll contains only the consecutive frames that passed the gate.
        if !userSpeaking {
            if !latestApplePartial.isEmpty || rms >= speechThreshold {
                userSpeaking = true
                speechStartTime = now
                lastVoiceTime = now
                utteranceSamples = preRollSamples
                if isHeadphone { startAppleSpeechLocked(replayPreRoll: true) }
            } else {
                noiseFloor = noiseFloor * 0.985 + min(rms, 0.015) * 0.015
            }
            return
        }

        // Currently inside a user utterance
        if quietTail {
            utteranceSamples.append(contentsOf: repeatElement(0, count: samples16k.count))
        } else {
            utteranceSamples.append(contentsOf: samples16k)
        }

        if continuingVoice {
            lastVoiceTime = now
        }
        let effectiveLastActivity = max(lastVoiceTime, lastAppleTextChangeTime)
        let silenceElapsed = now.timeIntervalSince(effectiveLastActivity)
        let utterDuration = now.timeIntervalSince(speechStartTime)
        let reachedMax = utteranceSamples.count >= maxUtteranceSamples

        if silenceElapsed >= currentPauseDuration || reachedMax {
            let capturedSamples = utteranceSamples
            let usedApple = appleSpeechActive
            let hadPartial = !latestApplePartial.isEmpty
            clearUtteranceLocked()
            appleSpeechActive = false

            if utterDuration < 0.22 && !hadPartial {
                // Brief click with no speech recognized -> keep listening cleanly
                if !isHeadphone && currentSpeechMode == .appleNative && !appleSpeechDisabled {
                    startAppleSpeechLocked(replayPreRoll: false)
                }
                return
            }

            isAwaitingReplyOrSpeaking = true
            bargeInState = .none
            onUtteranceCompleted?(usedApple, capturedSamples)
        }
    }

    private func startAppleSpeechLocked(replayPreRoll: Bool) {
        guard currentSpeechMode == .appleNative, !appleSpeechDisabled, Date() >= retryAppleAfter else {
            appleSpeechActive = false
            return
        }
        appleSessionID &+= 1
        let id = appleSessionID
        latestApplePartial = ""
        lastAppleTextChangeTime = .distantPast
        let started = speechRecognizer.startSession(
            onPartial: { [weak self] text in
                guard let self else { return }
                let now = Date()
                self.queue.async {
                    guard id == self.appleSessionID, self.appleSpeechActive else { return }
                    if text != self.latestApplePartial {
                        self.latestApplePartial = text
                        self.lastAppleTextChangeTime = now
                        if !self.userSpeaking && !self.isAwaitingReplyOrSpeaking && self.isListeningActive {
                            self.userSpeaking = true
                            self.speechStartTime = now
                            self.lastVoiceTime = now
                            self.utteranceSamples = self.preRollSamples
                        }
                    }
                    self.onPartialCaption?(text)
                }
            },
            onFinal: { [weak self] text in
                guard let self else { return }
                let now = Date()
                self.queue.async {
                    guard id == self.appleSessionID, self.appleSpeechActive else { return }
                    guard !text.isEmpty else {
                        self.appleSpeechActive = false
                        self.retryAppleAfter = now.addingTimeInterval(1)
                        return
                    }
                    self.latestApplePartial = text
                    self.lastAppleTextChangeTime = now
                    self.onPartialCaption?(text)
                }
            },
            onError: { [weak self] error in
                guard let self else { return }
                self.queue.async {
                    guard id == self.appleSessionID, self.appleSpeechActive else { return }
                    let ns = error as NSError
                    if ns.domain == "kAFAssistantErrorDomain", [216, 209, 1110].contains(ns.code) {
                        self.appleSpeechActive = !self.latestApplePartial.isEmpty
                        self.retryAppleAfter = Date().addingTimeInterval(1)
                    } else {
                        self.fallbackToWhisperLocked(error.localizedDescription)
                    }
                }
            }
        )
        appleSpeechActive = started
        guard started else {
            fallbackToWhisperLocked("系统识别服务不可用")
            return
        }
        appleSpeechSessionStart = Date()
        if replayPreRoll {
            for buf in preRollRawBuffers { speechRecognizer.appendAudio(buf) }
        }
    }

    private func fallbackToWhisperLocked(_ reason: String) {
        appleSpeechActive = false
        appleSpeechDisabled = true
        speechRecognizer.cancelSession()
        onSpeechEngineError?(reason)
    }
}

/// Full-duplex voice call state machine powering the detached floating aurora orb.
@MainActor
final class VoiceCallController: ObservableObject {
    @Published private(set) var isCallActive = false
    @Published private(set) var phase: OrbPhase = .idle
    @Published private(set) var isMuted = false
    @Published private(set) var audioLevel: Float = 0
    @Published private(set) var userCaption: String = ""
    @Published private(set) var assistantCaption: String = ""
    @Published private(set) var activeConversationId: String?
    @Published private(set) var activeTargetName: String = ""
    @Published private(set) var statusHint: String = ""
    @Published private(set) var usingVoiceProcessingAEC = false
    @Published private(set) var activeSpeechBackendNote: String = ""

    private let api: APIClient
    private let audioEngine = VoiceAudioEngine()
    private let speechRecognizer = SpeechRecognizerService(localeIdentifier: "zh-CN")
    private let vad: VADProcessor

    private weak var store: AppStore?

    // Turn & session guards
    private var sessionNonce: UInt64 = 0
    private var roundNonce: UInt64 = 0
    private var activeMessageId: String?
    private var activeAttempt: Int = 1
    private var sseTask: Task<Void, Never>?
    private var audioStreamTask: URLSessionDataTask?
    private var currentPlaybackGen: UInt64 = 0
    private var audioStreamStartedForRound = false

    init(api: APIClient) {
        self.api = api
        self.vad = VADProcessor(audioEngine: audioEngine, speechRecognizer: speechRecognizer)
        wireCallbacks()
    }

    func attach(store: AppStore) {
        self.store = store
    }

    // MARK: - Public Controls

    func startCall(forceNewConversation: Bool = false) async {
        guard let store else { return }
        sessionNonce &+= 1
        let mySession = sessionNonce

        isCallActive = true
        isMuted = false
        audioEngine.setMuted(false)
        userCaption = ""
        assistantCaption = ""
        statusHint = ""

        phase = .loading
        statusHint = "正在连接本地语音引擎…"
        await store.refreshHealth()
        guard mySession == sessionNonce else { return }

        guard let health = store.health else {
            phase = .error("本地服务未就绪")
            statusHint = "正在启动本地服务，请稍候重试"
            return
        }
        if health.modelStatus == "loading" {
            phase = .loading
            statusHint = "Breeze 语音模型加载中…"
            for _ in 0..<90 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard mySession == sessionNonce, isCallActive else { return }
                await store.refreshHealth()
                if store.health?.isTTSReady == true || store.health?.modelStatus == "failed" {
                    break
                }
            }
        }

        guard let readyHealth = store.health else {
            phase = .error("无法连接本地服务")
            return
        }
        if readyHealth.acceptingTasks == false || readyHealth.serviceError != nil {
            phase = .error("本地引擎异常")
            statusHint = readyHealth.serviceError ?? "本地服务已停止接收任务，请在设置中心重启后台"
            return
        }
        if readyHealth.modelStatus == "failed" {
            phase = .error("语音模型加载失败")
            statusHint = readyHealth.modelError ?? "请检查模型缓存后重启"
            return
        }
        if !readyHealth.llmConfigured {
            phase = .error("请先配置大模型")
            statusHint = "点击设置图标填写接口地址与模型"
            return
        }

        let micGranted = await requestMicrophonePermission()
        guard mySession == sessionNonce, isCallActive else { return }
        guard micGranted else {
            phase = .error("需要麦克风权限")
            statusHint = "请在系统设置 → 隐私与安全性 → 麦克风 中允许声语"
            return
        }

        var disableAppleSpeech = false
        var speechFallbackHint: String? = nil
        if store.speechEngineMode == .appleNative {
            let status = await SpeechRecognizerService.requestAuthorization()
            guard mySession == sessionNonce, isCallActive else { return }
            if status == .authorized && speechRecognizer.isAvailable {
                activeSpeechBackendNote = speechRecognizer.supportsOnDevice
                    ? "Mac 原生离线实时识别"
                    : "Mac 系统语音识别"
            } else {
                disableAppleSpeech = true
                activeSpeechBackendNote = "已自动回退后台本地 Whisper"
                speechFallbackHint = status == .denied
                    ? "未开启系统语音识别权限，已自动改用本地 Whisper"
                    : "系统语音识别暂不可用，已自动改用本地 Whisper"
            }
        } else {
            activeSpeechBackendNote = "后台本地 Whisper"
        }

        vad.updatePreferences(
            pauseDuration: store.pausePreset.silenceDuration,
            speechMode: store.speechEngineMode,
            appleDisabled: disableAppleSpeech
        )

        do {
            let convId = try await resolveConversation(forceNew: forceNewConversation)
            guard mySession == sessionNonce, isCallActive else { return }
            activeConversationId = convId
        } catch {
            phase = .error("无法开始对话")
            statusHint = error.localizedDescription
            return
        }

        do {
            try audioEngine.start { [weak self] error in
                Task { @MainActor [weak self] in
                    guard let self, self.isCallActive, self.sessionNonce == mySession else { return }
                    self.handleAudioRecovery(error)
                }
            }
            usingVoiceProcessingAEC = audioEngine.isVoiceProcessingEnabled
        } catch {
            phase = .error("无法打开麦克风")
            statusHint = error.localizedDescription
            return
        }

        vad.resetForListening(startCalibration: true)
        phase = .listening
        let routeDesc = audioEngine.isHeadphoneRoute
            ? (usingVoiceProcessingAEC ? "耳机语音处理" : "耳机标准输入")
            : (usingVoiceProcessingAEC ? "外放回声消除模式" : "标准麦克风模式")
        let input = VoiceAudioEngine.defaultInputName
        store.backend.appendLog("语音通话已开始：输入 \(input) · \(routeDesc) · \(activeSpeechBackendNote)")
        if let speechFallbackHint {
            statusHint = "输入：\(input) · \(speechFallbackHint)"
        } else {
            statusHint = "输入：\(input) · 请说话"
        }
    }

    private func handleAudioRecovery(_ error: Error?) {
        audioLevel = 0
        if let error {
            roundNonce &+= 1
            cancelActiveReply()
            vad.clearForMuteOrStop()
            phase = .error("麦克风恢复失败")
            statusHint = "\(error.localizedDescription) 点击语音球重试"
            store?.backend.appendLog("音频恢复失败：\(error.localizedDescription)")
            return
        }
        usingVoiceProcessingAEC = audioEngine.isVoiceProcessingEnabled
        let input = VoiceAudioEngine.defaultInputName
        store?.backend.appendLog("音频已恢复，输入：\(input)")
        if phase == .thinking { return }
        if phase == .speaking {
            roundNonce &+= 1
            cancelActiveReply()
        }
        guard !isMuted else { phase = .muted; return }
        userCaption = ""
        assistantCaption = ""
        vad.resetForListening(startCalibration: true)
        phase = .listening
        statusHint = "输入已恢复：\(input) · 请说话"
    }

    func endCall() {
        sessionNonce &+= 1
        roundNonce &+= 1
        isCallActive = false
        isMuted = false
        phase = .idle
        audioLevel = 0
        statusHint = ""

        cancelActiveReply()
        audioEngine.stop()
        vad.clearForMuteOrStop()
    }

    func toggleMute() {
        guard isCallActive else { return }
        isMuted.toggle()
        audioEngine.setMuted(isMuted)
        if isMuted {
            vad.clearForMuteOrStop()
            if phase == .listening {
                phase = .muted
                statusHint = "麦克风已静音"
            }
        } else {
            if phase == .muted {
                vad.resetForListening(startCalibration: false)
                phase = .listening
                statusHint = "麦克风已恢复，请说话"
            }
        }
    }

    func stopSpeakingManually() {
        guard isCallActive else { return }
        cancelActiveReply()
        if !isMuted {
            vad.resetForListening(startCalibration: false)
            phase = .listening
            statusHint = "已停止播报，可以继续说"
        } else {
            phase = .muted
        }
    }

    func startNewConversation() async {
        guard isCallActive else {
            await startCall(forceNewConversation: true)
            return
        }
        cancelActiveReply()
        userCaption = ""
        assistantCaption = ""
        do {
            let convId = try await resolveConversation(forceNew: true)
            activeConversationId = convId
            vad.resetForListening(startCalibration: false)
            phase = isMuted ? .muted : .listening
            statusHint = "已开启新一段对话"
        } catch {
            statusHint = error.localizedDescription
        }
    }

    func updatePreferences(pausePreset: PausePreset, speechMode: SpeechEngineMode) {
        vad.updatePreferences(pauseDuration: pausePreset.silenceDuration, speechMode: speechMode)
    }

    // MARK: - Conversation Resolution

    private func resolveConversation(forceNew: Bool) async throws -> String {
        guard let store else { throw APIError.network("应用状态未就绪") }
        await store.refreshAllLists()

        guard let target = store.resolveActiveVoiceTarget() else {
            throw APIError.http(400, "请先在主窗口「声音库」添加声音或创建人物。")
        }

        switch target {
        case .character(let charId):
            if let char = store.characters.first(where: { $0.id == charId }) {
                activeTargetName = char.name
            }
            if !forceNew, let existing = store.conversations.first(where: { $0.characterId == charId }) {
                return existing.id
            }
            let created = try await api.createConversation(characterId: charId)
            await store.refreshConversations()
            return created.id

        case .voice(let voiceId):
            if let v = store.voices.first(where: { $0.id == voiceId }) {
                activeTargetName = v.name
            }
            if !forceNew, let existing = store.conversations.first(where: { $0.characterId == nil && $0.voiceId == voiceId }) {
                return existing.id
            }
            let created = try await api.createConversation(voiceId: voiceId)
            await store.refreshConversations()
            return created.id
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    continuation.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    // MARK: - Wiring Audio & VAD Callbacks

    private func wireCallbacks() {
        let vadRef = vad
        audioEngine.onMicFrame = { rawBuffer, samples16k, rms in
            vadRef.processMicFrame(rawBuffer: rawBuffer, samples16k: samples16k, rms: rms)
        }

        audioEngine.onPlaybackLevel = { [weak self] rms in
            Task { @MainActor [weak self] in
                guard let self, self.phase == .speaking else { return }
                let normalized = min(1.0, rms * 5.2)
                self.audioLevel = self.audioLevel * 0.65 + normalized * 0.35
            }
        }

        audioEngine.onPlaybackDrained = { [weak self] generation in
            Task { @MainActor [weak self] in
                guard let self, self.isCallActive, generation == self.currentPlaybackGen else { return }
                if self.phase == .speaking {
                    self.audioLevel = 0
                    if self.isMuted {
                        self.phase = .muted
                    } else {
                        self.vad.resetForListening(startCalibration: false)
                        self.phase = .listening
                        self.statusHint = ""
                    }
                }
            }
        }

        vad.onListeningLevel = { [weak self] visual in
            Task { @MainActor [weak self] in
                guard let self, self.phase == .listening else { return }
                self.audioLevel = self.audioLevel * 0.55 + visual * 0.45
            }
        }

        vad.onPartialCaption = { [weak self] text in
            Task { @MainActor [weak self] in
                guard let self, self.isCallActive else { return }
                self.userCaption = text
            }
        }

        vad.onSpeechEngineError = { [weak self] message in
            Task { @MainActor [weak self] in
                guard let self, self.isCallActive else { return }
                self.activeSpeechBackendNote = "本次通话已切换到本地 Whisper"
                self.store?.backend.appendLog("系统识别不可用：\(message) · \(self.activeSpeechBackendNote)")
                if self.phase == .listening {
                    self.statusHint = "输入：\(VoiceAudioEngine.defaultInputName) · 本地 Whisper"
                }
            }
        }

        vad.onConfirmedBargeIn = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isCallActive, !self.isMuted,
                      self.phase == .thinking || self.phase == .speaking else { return }
                self.handleConfirmedBargeIn()
            }
        }

        vad.onUtteranceCompleted = { [weak self] usedApple, samples in
            Task { @MainActor [weak self] in
                guard let self, self.isCallActive, !self.isMuted, self.phase == .listening else { return }
                await self.finishUserUtterance(
                    usedAppleSpeech: usedApple,
                    samples16k: samples
                )
            }
        }
    }

    private func handleConfirmedBargeIn() {
        roundNonce &+= 1
        cancelActiveReply()
        phase = .listening
        assistantCaption = ""
        statusHint = "已打断，继续说…"
    }

    // MARK: - Turn Submission, SSE & Streaming Audio

    private func finishUserUtterance(usedAppleSpeech: Bool, samples16k: [Float]) async {
        roundNonce &+= 1
        let myRound = roundNonce
        let mySession = sessionNonce

        phase = .thinking
        audioLevel = 0.25
        assistantCaption = ""

        var finalText = ""

        if usedAppleSpeech {
            let flushed = await speechRecognizer.endAudioAndAwaitFinal(timeoutSeconds: 0.65)
            guard mySession == sessionNonce, myRound == roundNonce, isCallActive else { return }
            finalText = flushed.trimmingCharacters(in: .whitespacesAndNewlines)
            speechRecognizer.cancelSession()
            if !finalText.isEmpty {
                store?.backend.appendLog("系统实时识别：\(finalText)")
            }
        }

        // Fall back to local Whisper backend when Apple Speech didn't produce text or Whisper mode was selected
        if finalText.isEmpty {
            if samples16k.count >= 8000 {
                guard store?.health?.isSTTReady == true else {
                    statusHint = store?.health?.sttError ?? "本地识别服务尚未就绪，请稍后再说"
                    resumeListeningAfterTurn()
                    return
                }
                statusHint = "正在识别刚才那句话…"
                let wav = VoiceAudioEngine.encodeWav16k(samples: samples16k)
                do {
                    if store?.health?.busy == true {
                        await waitUntilBackendIdle(session: mySession, round: myRound)
                        guard mySession == sessionNonce, myRound == roundNonce, isCallActive else { return }
                    }
                    let result = try await api.transcribe(wavData: wav)
                    guard mySession == sessionNonce, myRound == roundNonce, isCallActive else { return }
                    finalText = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !finalText.isEmpty {
                        store?.backend.appendLog("Whisper 识别：\(finalText)")
                    }
                } catch {
                    guard mySession == sessionNonce, myRound == roundNonce, isCallActive else { return }
                    store?.backend.appendLog("Whisper 转写未通过：\(error.localizedDescription)")
                    statusHint = "没听清（\(error.localizedDescription)）"
                    resumeListeningAfterTurn()
                    return
                }
            }
        }

        guard !finalText.isEmpty else {
            resumeListeningAfterTurn()
            return
        }

        userCaption = finalText
        statusHint = "正在思考回复…"

        guard let convId = activeConversationId else {
            resumeListeningAfterTurn()
            return
        }

        await waitUntilBackendIdle(session: mySession, round: myRound)
        guard mySession == sessionNonce, myRound == roundNonce, isCallActive else { return }

        do {
            let message = try await api.sendMessage(
                conversationId: convId,
                content: finalText,
                mode: "realtime",
                idempotencyKey: UUID().uuidString.lowercased()
            )
            guard mySession == sessionNonce, myRound == roundNonce, isCallActive else {
                try? await api.cancelMessage(id: message.id, attempt: message.attempt ?? 1)
                return
            }
            activeMessageId = message.id
            activeAttempt = message.attempt ?? 1
            audioStreamStartedForRound = false
            followMessageEvents(messageId: message.id, attempt: activeAttempt, session: mySession, round: myRound)
        } catch {
            guard mySession == sessionNonce, myRound == roundNonce, isCallActive else { return }
            statusHint = error.localizedDescription
            resumeListeningAfterTurn()
        }
    }

    private func waitUntilBackendIdle(session: UInt64, round: UInt64) async {
        for _ in 0..<25 {
            guard session == sessionNonce, round == roundNonce, isCallActive else { return }
            if let h = try? await api.fetchHealth(), !h.busy {
                return
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
    }

    private func followMessageEvents(messageId: String, attempt: Int, session: UInt64, round: UInt64) {
        sseTask?.cancel()
        sseTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                for try await msg in self.api.streamMessageEvents(messageId: messageId) {
                    guard session == self.sessionNonce, round == self.roundNonce, self.isCallActive else { return }

                    if !msg.content.isEmpty {
                        self.assistantCaption = msg.content
                    }

                    if msg.status == "thinking" || msg.status == "replying" {
                        if !self.audioStreamStartedForRound {
                            self.phase = .thinking
                            self.statusHint = msg.status == "thinking" ? "正在思考…" : "正在组织回复…"
                        }
                    }

                    if (msg.status == "synthesizing" || msg.status == "complete") && !self.audioStreamStartedForRound {
                        self.audioStreamStartedForRound = true
                        self.startStreamingAudio(messageId: messageId, attempt: msg.attempt ?? attempt, session: session, round: round)
                    }

                    if msg.isTerminal {
                        await self.store?.refreshMessagesIfViewing(conversationId: msg.conversationId)
                        if msg.status == "text_failed" || msg.status == "audio_failed" {
                            self.statusHint = msg.error ?? "回复失败，请再说一次"
                            if !self.audioStreamStartedForRound {
                                self.resumeListeningAfterTurn()
                            }
                        } else if msg.status == "complete" && !self.audioStreamStartedForRound {
                            self.resumeListeningAfterTurn()
                        }
                        break
                    }
                }
            } catch {
                guard session == self.sessionNonce, round == self.roundNonce, self.isCallActive else { return }
                self.statusHint = "连接波动：\(error.localizedDescription)"
                if !self.audioStreamStartedForRound {
                    self.resumeListeningAfterTurn()
                }
            }
        }
    }

    private func startStreamingAudio(messageId: String, attempt: Int, session: UInt64, round: UInt64) {
        audioStreamTask?.cancel()
        phase = .speaking
        statusHint = "正在回答（随时开口可打断）"

        var playbackGen: UInt64 = 0
        audioStreamTask = api.streamAudioPCM(
            messageId: messageId,
            attempt: attempt,
            onHeader: { [weak self] sampleRate in
                guard let self else { return }
                let gen = self.audioEngine.beginPlaybackStream(sampleRate: sampleRate)
                playbackGen = gen
                Task { @MainActor [weak self] in
                    self?.currentPlaybackGen = gen
                }
            },
            onChunk: { [weak self] data in
                guard let self, playbackGen != 0 else { return }
                self.audioEngine.enqueuePCM16Chunk(data, generation: playbackGen)
            },
            onComplete: { [weak self] error in
                guard let self else { return }
                if playbackGen != 0 {
                    self.audioEngine.markStreamEnded(generation: playbackGen)
                } else {
                    Task { @MainActor [weak self] in
                        guard let self, session == self.sessionNonce, round == self.roundNonce, self.isCallActive else { return }
                        if let error {
                            self.statusHint = error.localizedDescription
                        }
                        self.resumeListeningAfterTurn()
                    }
                }
            }
        )
    }

    private func resumeListeningAfterTurn() {
        audioLevel = 0
        if isMuted {
            phase = .muted
            vad.setAwaitingReplyOrSpeaking(false)
        } else {
            vad.resetForListening(startCalibration: false)
            phase = .listening
        }
    }

    private func cancelActiveReply() {
        sseTask?.cancel()
        sseTask = nil
        audioStreamTask?.cancel()
        audioStreamTask = nil
        audioEngine.stopPlayback()
        if let msgId = activeMessageId {
            let attempt = activeAttempt
            activeMessageId = nil
            Task {
                try? await api.cancelMessage(id: msgId, attempt: attempt)
            }
        }
    }
}

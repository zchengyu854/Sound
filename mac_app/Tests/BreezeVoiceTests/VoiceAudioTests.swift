import AVFoundation
import Testing
@testable import BreezeVoice

// Simulate hardware stopping immediately after start, without opening the microphone.
private final class InterruptedEngine: VoiceAudioEngine {
    let restarted = DispatchSemaphore(value: 0)
    private(set) var starts = 0
    var failRecovery = false

    override func configureAndStartLocked() throws {
        starts += 1
        if starts > 1 {
            if failRecovery { throw CocoaError(.fileReadUnknown) }
            restarted.signal()
        }
    }
}

@Test func restartsAfterHeadsetFormatChange() throws {
    let audio = InterruptedEngine()
    try audio.start()
    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: audio.engine)
    #expect(audio.restarted.wait(timeout: .now() + 2) == .success)
    audio.stop()
}

@Test func hangingUpCancelsPendingRecovery() throws {
    let audio = InterruptedEngine()
    try audio.start()
    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: audio.engine)
    audio.stop()
    #expect(audio.restarted.wait(timeout: .now() + 0.55) == .timedOut)
}

@Test func recoveryIsBoundedAndReportsFailure() throws {
    let audio = InterruptedEngine()
    audio.failRecovery = true
    let failed = DispatchSemaphore(value: 0)
    try audio.start { error in
        #expect(error != nil)
        failed.signal()
    }
    for _ in 0..<10 {
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: audio.engine)
    }
    #expect(failed.wait(timeout: .now() + 3) == .success)
    audio.stop()
    #expect(audio.starts == 4)
}

private final class UnavailableSpeech: SpeechRecognizerService, @unchecked Sendable {
    var attempts = 0
    override func startSession(onPartial: @escaping (String) -> Void, onFinal: @escaping (String) -> Void,
                               onError: @escaping (Error) -> Void) -> Bool {
        attempts += 1
        return false
    }
}

@Test func immediateSpeechSurvivesCalibrationAndAppearsOnce() throws {
    let speech = UnavailableSpeech()
    let vad = VADProcessor(audioEngine: VoiceAudioEngine(), speechRecognizer: speech)
    let frame = try #require(AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: 16000,
        channels: 1)!, frameCapacity: 1600))
    let heard = DispatchSemaphore(value: 0)
    let completed = DispatchSemaphore(value: 0)
    vad.onListeningLevel = { _ in heard.signal() }
    vad.onUtteranceCompleted = { usedApple, samples in
        #expect(!usedApple)
        #expect(samples.count == 9600)
        #expect(samples.filter { $0 != 0 }.count == 1600)
        #expect(speech.attempts == 1)
        completed.signal()
    }
    vad.updatePreferences(pauseDuration: 0.50, speechMode: .appleNative)
    vad.resetForListening(startCalibration: true)
    vad.processMicFrame(rawBuffer: frame, samples16k: Array(repeating: 0.03, count: 1600), rms: 0.03)
    #expect(heard.wait(timeout: .now() + 1) == .success)
    for _ in 0..<4 {
        vad.processMicFrame(rawBuffer: frame, samples16k: Array(repeating: 0, count: 1600), rms: 0)
    }
    Thread.sleep(forTimeInterval: 0.55)
    vad.processMicFrame(rawBuffer: frame, samples16k: Array(repeating: 0, count: 1600), rms: 0)
    #expect(completed.wait(timeout: .now() + 1) == .success)
}

private final class Headset: VoiceAudioEngine {
    override var isHeadphoneRoute: Bool { true }
    let paused = DispatchSemaphore(value: 0)
    override func pausePlayback() { paused.signal() }
}

private final class MockSpeech: SpeechRecognizerService, @unchecked Sendable {
    var frames: [AVAudioFrameCount] = []
    private var partial: ((String) -> Void)?
    override func startSession(onPartial: @escaping (String) -> Void, onFinal: @escaping (String) -> Void,
                               onError: @escaping (Error) -> Void) -> Bool {
        partial = onPartial
        return true
    }
    override func appendAudio(_ buffer: AVAudioPCMBuffer) {
        frames.append(buffer.frameLength)
        partial?("测试")
    }
}

private func feed(_ vad: VADProcessor, rms: Float, count: Int = 1, size: Int = 1600) {
    let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
    let frame = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size))!
    frame.frameLength = frame.frameCapacity
    for _ in 0..<count {
        vad.processMicFrame(rawBuffer: frame, samples16k: Array(repeating: rms, count: size), rms: rms)
    }
}

@Test func headsetFiltersBackgroundBeforeAppleSpeech() {
    let speech = MockSpeech()
    let vad = VADProcessor(audioEngine: Headset(), speechRecognizer: speech)
    let caption = DispatchSemaphore(value: 0)
    vad.onPartialCaption = { _ in caption.signal() }
    vad.resetForListening(startCalibration: true)
    feed(vad, rms: 0.004, count: 16, size: 800)
    feed(vad, rms: 0.04) // one isolated loud frame
    feed(vad, rms: 0.001, size: 800)
    #expect(caption.wait(timeout: .now() + 0.25) == .timedOut)
    feed(vad, rms: 0.035, count: 2)
    #expect(caption.wait(timeout: .now() + 1) == .success)
    #expect(speech.frames == [1600, 1600])
}

@Test func headsetRejectsWeakBargeInButStillPausesForSpeech() {
    let audio = Headset()
    let vad = VADProcessor(audioEngine: audio, speechRecognizer: UnavailableSpeech())
    vad.updatePreferences(pauseDuration: 0.5, speechMode: .localWhisper)
    vad.resetForListening(startCalibration: false)
    vad.setAwaitingReplyOrSpeaking(true)
    feed(vad, rms: 0.006, count: 8)
    feed(vad, rms: 0.04)
    feed(vad, rms: 0.001)
    #expect(audio.paused.wait(timeout: .now() + 0.25) == .timedOut)
    feed(vad, rms: 0.04, count: 3)
    #expect(audio.paused.wait(timeout: .now() + 1) == .success)
}

@Test func headsetDoesNotSubmitWeakSpeechToWhisper() {
    let vad = VADProcessor(audioEngine: Headset(), speechRecognizer: UnavailableSpeech())
    let completed = DispatchSemaphore(value: 0)
    vad.onUtteranceCompleted = { _, _ in completed.signal() }
    vad.updatePreferences(pauseDuration: 0.5, speechMode: .localWhisper)
    vad.resetForListening(startCalibration: false)
    feed(vad, rms: 0.004, count: 10)
    Thread.sleep(forTimeInterval: 0.55)
    feed(vad, rms: 0)
    #expect(completed.wait(timeout: .now() + 0.25) == .timedOut)
}

@Test func headsetAdaptsToBackgroundAndKeepsTheLouderPhrase() {
    let vad = VADProcessor(audioEngine: Headset(), speechRecognizer: UnavailableSpeech())
    let completed = DispatchSemaphore(value: 0)
    let levels = DispatchSemaphore(value: 0)
    vad.onListeningLevel = { _ in levels.signal() }
    vad.onUtteranceCompleted = { usedApple, samples in
        #expect(!usedApple)
        #expect(samples.count == 9600)
        #expect(samples.prefix(8000).allSatisfy { $0 == 0.025 })
        #expect(samples.suffix(1600).allSatisfy { $0 == 0 })
        completed.signal()
    }
    vad.updatePreferences(pauseDuration: 0.5, speechMode: .localWhisper)
    vad.resetForListening(startCalibration: false)
    feed(vad, rms: 0.004, count: 40)
    feed(vad, rms: 0.008, count: 8) // above the quiet-room threshold
    feed(vad, rms: 0.025, count: 5)
    for _ in 0..<53 {
        guard levels.wait(timeout: .now() + 1) == .success else {
            Issue.record("未处理完模拟麦克风输入")
            return
        }
    }
    Thread.sleep(forTimeInterval: 0.55)
    feed(vad, rms: 0.004)
    #expect(completed.wait(timeout: .now() + 1) == .success)
}

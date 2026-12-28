import Foundation
import AVFoundation
import Speech

/// Apple native speech recognition (zh-CN) with real-time partial transcription and clean final-result flushing.
class SpeechRecognizerService: @unchecked Sendable {
    private let recognizer: SFSpeechRecognizer?
    private let lock = NSLock()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var sessionToken: UInt64 = 0
    private var latestText: String = ""
    private var isFinalReceived = false
    private var finalWaiters: [(String) -> Void] = []

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var isAvailable: Bool {
        recognizer?.isAvailable ?? false
    }

    var supportsOnDevice: Bool {
        recognizer?.supportsOnDeviceRecognition ?? false
    }

    init(localeIdentifier: String = "zh-CN") {
        self.recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier))
            ?? SFSpeechRecognizer()
    }

    static func authorizationStatus() -> SFSpeechRecognizerAuthorizationStatus {
        SFSpeechRecognizer.authorizationStatus()
    }

    static func requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    func startSession(
        onPartial: @escaping (_ text: String) -> Void,
        onFinal: @escaping (_ text: String) -> Void,
        onError: @escaping (_ error: Error) -> Void
    ) -> Bool {
        guard let recognizer, recognizer.isAvailable else {
            return false
        }

        cancelSession()

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        lock.lock()
        sessionToken &+= 1
        let token = sessionToken
        latestText = ""
        isFinalReceived = false
        finalWaiters.removeAll()
        recognitionRequest = request
        lock.unlock()

        let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                var waitersToResume: [(String) -> Void] = []
                self.lock.lock()
                guard token == self.sessionToken else { self.lock.unlock(); return }
                if !text.isEmpty {
                    self.latestText = text
                }
                if result.isFinal {
                    self.isFinalReceived = true
                    waitersToResume = self.finalWaiters
                    self.finalWaiters.removeAll()
                }
                let currentBest = self.latestText
                self.lock.unlock()

                if result.isFinal {
                    onFinal(currentBest)
                    for waiter in waitersToResume {
                        waiter(currentBest)
                    }
                } else if !text.isEmpty {
                    onPartial(text)
                }
            }

            if let error {
                var waitersToResume: [(String) -> Void] = []
                self.lock.lock()
                guard token == self.sessionToken else { self.lock.unlock(); return }
                let currentBest = self.latestText
                self.isFinalReceived = true
                waitersToResume = self.finalWaiters
                self.finalWaiters.removeAll()
                self.lock.unlock()

                for waiter in waitersToResume {
                    waiter(currentBest)
                }

                onError(error)
            }
        }

        lock.lock()
        if token == sessionToken {
            recognitionTask = task
        } else {
            task.cancel()
        }
        lock.unlock()
        return true
    }

    func appendAudio(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let req = recognitionRequest
        lock.unlock()
        req?.append(buffer)
    }

    /// Signals end of audio and awaits Apple Speech's final flush (up to timeout), resolving immediately when final arrives.
    func endAudioAndAwaitFinal(timeoutSeconds: TimeInterval = 0.65) async -> String {
        let snapshot: (req: SFSpeechAudioBufferRecognitionRequest?, alreadyFinal: Bool, current: String) = withLock {
            (recognitionRequest, isFinalReceived, latestText)
        }

        snapshot.req?.endAudio()

        if snapshot.alreadyFinal {
            return snapshot.current
        }

        return await withCheckedContinuation { continuation in
            var resumed = false
            let resumeOnce: (String) -> Void = { [weak self] value in
                guard let self else { return }
                let shouldResume = self.withLock { () -> Bool in
                    guard !resumed else { return false }
                    resumed = true
                    return true
                }
                if shouldResume {
                    continuation.resume(returning: value)
                }
            }

            let immediate: String? = self.withLock {
                if self.isFinalReceived {
                    return self.latestText
                }
                self.finalWaiters.append(resumeOnce)
                return nil
            }
            if let immediate {
                resumeOnce(immediate)
                return
            }

            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeoutSeconds) { [weak self] in
                guard let self else {
                    resumeOnce("")
                    return
                }
                let best = self.withLock { self.latestText }
                resumeOnce(best)
            }
        }
    }

    func currentText() -> String {
        lock.lock()
        defer { lock.unlock() }
        return latestText
    }

    func cancelSession() {
        lock.lock()
        sessionToken &+= 1
        let req = recognitionRequest
        let task = recognitionTask
        let waiters = finalWaiters
        let best = latestText
        recognitionRequest = nil
        recognitionTask = nil
        finalWaiters.removeAll()
        latestText = ""
        isFinalReceived = false
        lock.unlock()

        req?.endAudio()
        task?.cancel()
        for waiter in waiters {
            waiter(best)
        }
    }
}

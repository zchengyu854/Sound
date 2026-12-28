import Foundation
import AVFoundation
import CoreAudio

/// Native macOS full-duplex audio engine.
/// Use system voice processing when available, including during Bluetooth calls.
class VoiceAudioEngine {
    let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let audioQueue = DispatchQueue(label: "com.breezevoice.audio.engine", qos: .userInteractive)
    private let lock = NSLock()

    private var wantsAudio = false
    private var tapInstalled = false
    private var configurationObserver: NSObjectProtocol?
    private var recovery: DispatchWorkItem?
    private var recentRestarts: [TimeInterval] = []
    private var voiceProcessingActive = false
    private var useRawHeadsetInput = false
    private var usingHeadphones = false
    private var playbackFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!

    private var residualByte: UInt8?
    private var pendingBuffers = 0
    private var streamEnded = false
    private var isPausedForBargeIn = false
    private var playbackGeneration: UInt64 = 0
    private var micMuted = false

    private var onRecovery: ((Error?) -> Void)?
    var onMicFrame: ((_ rawBuffer: AVAudioPCMBuffer, _ samples16k: [Float], _ rms: Float) -> Void)?
    var onPlaybackLevel: ((_ rms: Float) -> Void)?
    var onPlaybackDrained: ((_ generation: UInt64) -> Void)?

    var isVoiceProcessingEnabled: Bool { audioQueue.sync { voiceProcessingActive } }
    var isHeadphoneRoute: Bool { audioQueue.sync { usingHeadphones } }

    init() {
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            self?.audioQueue.async { [weak self] in self?.scheduleRecoveryLocked() }
        }
    }

    deinit {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
    }

    func setMuted(_ muted: Bool) {
        lock.lock()
        micMuted = muted
        lock.unlock()
    }

    func start(onRecovery: ((Error?) -> Void)? = nil) throws {
        try audioQueue.sync {
            self.onRecovery = onRecovery
            if wantsAudio && engine.isRunning { return }
            recentRestarts.removeAll()
            useRawHeadsetInput = false
            do {
                try configureAndStartLocked()
                wantsAudio = true
            } catch {
                stopLocked()
                throw error
            }
        }
    }

    func stop() {
        audioQueue.sync { stopLocked() }
    }

    private func stopLocked() {
        wantsAudio = false
        recovery?.cancel()
        recovery = nil
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        stopPlaybackLocked()
        engine.stop()
        engine.reset()
    }

    private func scheduleRecoveryLocked() {
        guard wantsAudio, !engine.isRunning, recovery == nil else { return }
        // Bluetooth can change formats several times while switching into call mode.
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.recovery = nil
            guard self.wantsAudio, !self.engine.isRunning else { return }
            let now = ProcessInfo.processInfo.systemUptime
            self.recentRestarts.removeAll { now - $0 > 5 }
            guard self.recentRestarts.count < 3 else {
                self.stopLocked()
                self.onRecovery?(NSError(domain: "VoiceAudioEngine", code: -2, userInfo: [
                    NSLocalizedDescriptionKey: "音频设备反复断开，请检查系统声音输入。"
                ]))
                return
            }
            self.recentRestarts.append(now)
            self.stopPlaybackLocked()
            do {
                try self.configureAndStartLocked()
                self.onRecovery?(nil)
            } catch {
                if self.recentRestarts.count < 3 {
                    self.scheduleRecoveryLocked()
                } else {
                    self.stopLocked()
                    self.onRecovery?(error)
                }
            }
        }
        recovery = work
        audioQueue.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func configureAndStartLocked() throws {
        usingHeadphones = Self.isDefaultOutputHeadphonesOrBluetooth()
        if !usingHeadphones { useRawHeadsetInput = false }
        if usingHeadphones && recentRestarts.count >= 2 { useRawHeadsetInput = true }
        do {
            try startHardwareLocked(processVoice: !useRawHeadsetInput)
        } catch {
            guard usingHeadphones, voiceProcessingActive else { throw error }
            // Some Bluetooth call formats cannot start a full-duplex voice processing unit.
            useRawHeadsetInput = true
            try startHardwareLocked(processVoice: false)
        }
    }

    private func startHardwareLocked(processVoice: Bool) throws {
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine.stop()
        engine.reset()

        let inputNode = engine.inputNode
        if inputNode.isVoiceProcessingEnabled != processVoice {
            if processVoice {
                try? inputNode.setVoiceProcessingEnabled(true)
            } else {
                try inputNode.setVoiceProcessingEnabled(false)
            }
        }
        voiceProcessingActive = inputNode.isVoiceProcessingEnabled
        if voiceProcessingActive {
            // Automatic gain can lift distant voices above the headset speech threshold.
            inputNode.isVoiceProcessingAGCEnabled = !usingHeadphones
        }

        if !engine.attachedNodes.contains(playerNode) {
            engine.attach(playerNode)
        }
        engine.connect(playerNode, to: engine.mainMixerNode, format: playbackFormat)

        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else {
            throw NSError(domain: "VoiceAudioEngine", code: -1, userInfo: [NSLocalizedDescriptionKey: "未检测到可用麦克风输入设备。"])
        }

        // Install tap using nil format so AVAudioEngine hands us the exact native hardware format cleanly.
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            self?.handleMicBuffer(buffer)
        }
        tapInstalled = true

        engine.prepare()
        try engine.start()
    }

    private func handleMicBuffer(_ inputBuffer: AVAudioPCMBuffer) {
        lock.lock()
        let muted = micMuted
        lock.unlock()
        if muted { return }

        let frameCount = Int(inputBuffer.frameLength)
        guard frameCount > 0 else { return }

        // Extract mono Float32 samples cleanly from channel 0 (works for both non-interleaved float32 and int16/interleaved formats)
        var monoRaw = [Float](repeating: 0, count: frameCount)
        if let floatData = inputBuffer.floatChannelData {
            let ch0 = floatData[0]
            if inputBuffer.format.isInterleaved && inputBuffer.format.channelCount > 1 {
                let stride = Int(inputBuffer.format.channelCount)
                for i in 0..<frameCount {
                    monoRaw[i] = ch0[i * stride]
                }
            } else {
                for i in 0..<frameCount {
                    monoRaw[i] = ch0[i]
                }
            }
        } else if let int16Data = inputBuffer.int16ChannelData {
            let ch0 = int16Data[0]
            let stride = inputBuffer.format.isInterleaved ? Int(inputBuffer.format.channelCount) : 1
            for i in 0..<frameCount {
                monoRaw[i] = Float(ch0[i * stride]) / 32768.0
            }
        } else {
            return
        }

        // Compute RMS on raw signal
        var sumSq: Float = 0
        for s in monoRaw {
            sumSq += s * s
        }
        let rms = sqrt(sumSq / Float(max(1, frameCount)))

        // Resample deterministically to 16 kHz mono Float32 (zero AVAudioConverter state glitches)
        let srcRate = inputBuffer.format.sampleRate
        let samples16k: [Float]
        if abs(srcRate - 16_000.0) < 1.0 {
            samples16k = monoRaw
        } else {
            samples16k = Self.resampleLinear(monoRaw, from: srcRate, to: 16_000.0)
        }

        // Copy raw buffer so downstream Apple Speech pre-roll can hold it safely across callbacks
        let rawCopy = Self.copyBuffer(inputBuffer) ?? inputBuffer
        onMicFrame?(rawCopy, samples16k, rms)
    }

    private static func copyBuffer(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength) else {
            return nil
        }
        copy.frameLength = source.frameLength
        let frames = Int(source.frameLength)
        let channels = Int(source.format.channelCount)
        if let srcF = source.floatChannelData, let dstF = copy.floatChannelData {
            if source.format.isInterleaved {
                memcpy(dstF[0], srcF[0], frames * channels * MemoryLayout<Float>.size)
            } else {
                for ch in 0..<channels {
                    memcpy(dstF[ch], srcF[ch], frames * MemoryLayout<Float>.size)
                }
            }
            return copy
        }
        if let srcI = source.int16ChannelData, let dstI = copy.int16ChannelData {
            if source.format.isInterleaved {
                memcpy(dstI[0], srcI[0], frames * channels * MemoryLayout<Int16>.size)
            } else {
                for ch in 0..<channels {
                    memcpy(dstI[ch], srcI[ch], frames * MemoryLayout<Int16>.size)
                }
            }
            return copy
        }
        return nil
    }

    private static func resampleLinear(_ input: [Float], from srcRate: Double, to dstRate: Double) -> [Float] {
        guard !input.isEmpty, srcRate > 0, dstRate > 0 else { return [] }
        let ratio = srcRate / dstRate
        let outCount = max(1, Int(Double(input.count) / ratio))
        var out = [Float](repeating: 0, count: outCount)
        let lastIdx = input.count - 1
        for i in 0..<outCount {
            let pos = Double(i) * ratio
            let idx = Int(pos)
            let frac = Float(pos - Double(idx))
            let a = input[min(idx, lastIdx)]
            let b = input[min(idx + 1, lastIdx)]
            out[i] = a + (b - a) * frac
        }
        return out
    }

    private static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID) == noErr,
              deviceID != 0 else {
            return nil
        }
        return deviceID
    }

    static var defaultInputName: String {
        guard let device = defaultDevice(kAudioHardwarePropertyDefaultInputDevice) else { return "未检测到输入" }
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: name))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr,
              let name else { return "系统默认麦克风" }
        return name.takeRetainedValue() as String
    }

    private static func isDefaultOutputHeadphonesOrBluetooth() -> Bool {
        guard let deviceID = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) else { return false }

        // Check transport type (Bluetooth, BluetoothLE, USB headset, etc.)
        var transport: UInt32 = 0
        var tSize = UInt32(MemoryLayout<UInt32>.size)
        var tAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &tAddr, 0, nil, &tSize, &transport) == noErr {
            if transport == kAudioDeviceTransportTypeBluetooth
                || transport == kAudioDeviceTransportTypeBluetoothLE
                || transport == kAudioDeviceTransportTypeUSB {
                return true
            }
        }

        // Check built-in wired headphone jack data source ('hdpn' vs 'ispk')
        var dataSource: UInt32 = 0
        var dsSize = UInt32(MemoryLayout<UInt32>.size)
        var dsAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &dsAddr, 0, nil, &dsSize, &dataSource) == noErr {
            let hdpn: UInt32 = 0x6864706E // 'hdpn'
            if dataSource == hdpn {
                return true
            }
        }

        return false
    }

    // MARK: - Streaming Playback

    @discardableResult
    func beginPlaybackStream(sampleRate: Double) -> UInt64 {
        var gen: UInt64 = 0
        audioQueue.sync {
            guard self.wantsAudio, self.engine.isRunning else {
                self.scheduleRecoveryLocked()
                return
            }
            if abs(sampleRate - self.playbackFormat.sampleRate) > 1.0, sampleRate >= 8000, sampleRate <= 96000 {
                self.playbackFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
                self.playerNode.stop()
                self.engine.disconnectNodeOutput(self.playerNode)
                self.engine.connect(self.playerNode, to: self.engine.mainMixerNode, format: self.playbackFormat)
            } else {
                self.playerNode.stop()
            }
            self.lock.lock()
            self.playbackGeneration &+= 1
            gen = self.playbackGeneration
            self.pendingBuffers = 0
            self.residualByte = nil
            self.streamEnded = false
            self.isPausedForBargeIn = false
            self.lock.unlock()

            if self.engine.isRunning, !self.playerNode.isPlaying {
                self.playerNode.play()
            }
        }
        return gen
    }

    func enqueuePCM16Chunk(_ rawData: Data, generation: UInt64) {
        audioQueue.async { [weak self] in
            guard let self, self.wantsAudio, self.engine.isRunning else { return }
            self.lock.lock()
            guard generation == self.playbackGeneration else {
                self.lock.unlock()
                return
            }
            var data = Data()
            if let carry = self.residualByte {
                data.append(carry)
                self.residualByte = nil
            }
            data.append(rawData)
            if data.count % 2 == 1 {
                self.residualByte = data.removeLast()
            }
            self.lock.unlock()

            let sampleCount = data.count / 2
            guard sampleCount > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: self.playbackFormat, frameCapacity: AVAudioFrameCount(sampleCount)),
                  let floatChannel = buffer.floatChannelData?[0] else {
                return
            }
            buffer.frameLength = AVAudioFrameCount(sampleCount)

            var sumSq: Float = 0
            data.withUnsafeBytes { rawPtr in
                let int16Ptr = rawPtr.bindMemory(to: Int16.self)
                for i in 0..<sampleCount {
                    let sample = Float(Int16(littleEndian: int16Ptr[i])) / 32768.0
                    floatChannel[i] = sample
                    sumSq += sample * sample
                }
            }
            let rms = sqrt(sumSq / Float(max(1, sampleCount)))

            self.lock.lock()
            guard generation == self.playbackGeneration else {
                self.lock.unlock()
                return
            }
            self.pendingBuffers += 1
            let paused = self.isPausedForBargeIn
            self.lock.unlock()

            if !paused {
                self.onPlaybackLevel?(rms)
            }

            self.playerNode.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                guard let self else { return }
                var shouldNotifyDrained = false
                self.lock.lock()
                if generation == self.playbackGeneration {
                    self.pendingBuffers = max(0, self.pendingBuffers - 1)
                    if self.pendingBuffers == 0 && self.streamEnded && !self.isPausedForBargeIn {
                        shouldNotifyDrained = true
                    }
                }
                self.lock.unlock()
                if shouldNotifyDrained {
                    self.onPlaybackLevel?(0)
                    self.onPlaybackDrained?(generation)
                }
            }

            if !paused && !self.playerNode.isPlaying && self.engine.isRunning {
                self.playerNode.play()
            }
        }
    }

    func markStreamEnded(generation: UInt64) {
        audioQueue.async { [weak self] in
            guard let self else { return }
            var drainedNow = false
            self.lock.lock()
            if generation == self.playbackGeneration {
                self.streamEnded = true
                if self.pendingBuffers == 0 && !self.isPausedForBargeIn {
                    drainedNow = true
                }
            }
            self.lock.unlock()
            if drainedNow {
                self.onPlaybackLevel?(0)
                self.onPlaybackDrained?(generation)
            }
        }
    }

    func pausePlayback() {
        audioQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.isPausedForBargeIn = true
            self.lock.unlock()
            if self.playerNode.isPlaying {
                self.playerNode.pause()
            }
            self.onPlaybackLevel?(0)
        }
    }

    func resumePlayback() {
        audioQueue.async { [weak self] in
            guard let self else { return }
            var drainedNow = false
            var gen: UInt64 = 0
            self.lock.lock()
            self.isPausedForBargeIn = false
            gen = self.playbackGeneration
            if self.pendingBuffers == 0 && self.streamEnded {
                drainedNow = true
            }
            self.lock.unlock()
            if drainedNow {
                self.onPlaybackDrained?(gen)
            } else if self.wantsAudio, self.engine.isRunning {
                self.playerNode.play()
            }
        }
    }

    func stopPlayback() {
        audioQueue.async { [weak self] in self?.stopPlaybackLocked() }
    }

    private func stopPlaybackLocked() {
        lock.lock()
        playbackGeneration &+= 1
        pendingBuffers = 0
        residualByte = nil
        streamEnded = false
        isPausedForBargeIn = false
        lock.unlock()
        if playerNode.engine != nil { playerNode.stop() }
        onPlaybackLevel?(0)
    }

    // MARK: - 16 kHz Mono PCM16 WAV Encoder (with gentle auto-gain for quiet headset mics)

    static func encodeWav16k(samples: [Float], sampleRate: Int = 16_000) -> Data {
        // Auto-normalize quiet speech (common on Bluetooth HFP headsets) without amplifying pure silence
        var peak: Float = 0
        for s in samples {
            let a = abs(s)
            if a > peak { peak = a }
        }
        let gain: Float
        if peak >= 0.004 && peak < 0.40 {
            gain = min(10.0, 0.65 / peak)
        } else {
            gain = 1.0
        }

        let numSamples = samples.count
        let dataSize = numSamples * 2
        var data = Data(capacity: 44 + dataSize)

        func appendUInt32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendUInt16(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        data.append("RIFF".data(using: .ascii)!)
        appendUInt32(UInt32(36 + dataSize))
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        appendUInt32(16)
        appendUInt16(1)
        appendUInt16(1)
        appendUInt32(UInt32(sampleRate))
        appendUInt32(UInt32(sampleRate * 2))
        appendUInt16(2)
        appendUInt16(16)
        data.append("data".data(using: .ascii)!)
        appendUInt32(UInt32(dataSize))

        for s in samples {
            let clamped = max(-1.0, min(1.0, s * gain))
            var int16 = Int16(clamped * 32767.0).littleEndian
            withUnsafeBytes(of: &int16) { data.append(contentsOf: $0) }
        }
        return data
    }
}

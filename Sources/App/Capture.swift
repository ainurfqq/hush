import Foundation
import AVFoundation
import CoreAudio
import AudioToolbox

/// Captures everything the Mac plays (Zoom, Meet in a browser, Teams…) through a Core Audio process tap.
/// No virtual driver, no bot. Hush's own process is excluded so prompter sounds never loop back.
final class SystemAudioTap {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private(set) var sampleRate: Double = 48000
    /// Called on the audio thread with mono Float samples at `sampleRate`.
    var onSamples: (([Float]) -> Void)?

    func start() throws {
        let exclude = Self.ownProcessObject().map { [$0] } ?? []
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: exclude)
        desc.uuid = UUID(); desc.muteBehavior = .unmuted; desc.isPrivate = true; desc.name = "Hush system audio"
        try check(AudioHardwareCreateProcessTap(desc, &tapID), "create process tap")

        var fmt = AudioStreamBasicDescription(); var size = UInt32(MemoryLayout.size(ofValue: fmt))
        var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        try check(AudioObjectGetPropertyData(tapID, &addr, 0, nil, &size, &fmt), "read tap format")
        sampleRate = fmt.mSampleRate

        // Tap-only aggregate: no output sub-device. With voice processing on, the output device gains extra
        // input streams (echo reference); including it mixes those into the call audio (found in QA, run-1/QA-REPORT.md).
        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Hush Tap", kAudioAggregateDeviceUIDKey: "app.airo.hush.tap.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        try check(AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID), "create aggregate device")
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, nil) { [weak self] _, inData, _, _, _ in
            self?.handle(inData)
        }, "create IO proc")
        try check(AudioDeviceStart(aggID, procID), "start tap")
        Log.write("system tap started \(sampleRate) Hz, \(fmt.mChannelsPerFrame) ch")
    }

    private var dbgFrames = 0, dbgCalls = 0, dbgStart = Date()
    private func handle(_ inData: UnsafePointer<AudioBufferList>) {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
        guard let first = abl.first, first.mDataByteSize > 0 else { return }
        if ProcessInfo.processInfo.environment["HUSH_DEBUG_TAP"] == "1" {
            dbgCalls += 1; dbgFrames += Int(first.mDataByteSize) / 4 / max(1, Int(first.mNumberChannels))
            if dbgCalls % 200 == 0 { Log.write("tap dbg: buffers=\(abl.count) ch=\(first.mNumberChannels) bytes=\(first.mDataByteSize) frames/s=\(Double(dbgFrames) / Date().timeIntervalSince(dbgStart))") }
        }
        if abl.count == 1 {
            let ch = max(1, Int(first.mNumberChannels)), n = Int(first.mDataByteSize) / 4 / ch
            guard let p = first.mData?.assumingMemoryBound(to: Float.self) else { return }
            var mono = [Float](repeating: 0, count: n)
            for i in 0..<n { var s: Float = 0; for c in 0..<ch { s += p[i * ch + c] }; mono[i] = s / Float(ch) }
            onSamples?(mono)
        } else {
            let n = Int(first.mDataByteSize) / 4
            var mono = [Float](repeating: 0, count: n)
            for b in abl { guard let p = b.mData?.assumingMemoryBound(to: Float.self) else { continue }; for i in 0..<n { mono[i] += p[i] } }
            let k = Float(abl.count); for i in 0..<n { mono[i] /= k }
            onSamples?(mono)
        }
    }

    func stop() {
        if aggID != kAudioObjectUnknown {
            AudioDeviceStop(aggID, procID)
            if let procID { AudioDeviceDestroyIOProcID(aggID, procID) }
            AudioHardwareDestroyAggregateDevice(aggID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        aggID = AudioObjectID(kAudioObjectUnknown); tapID = AudioObjectID(kAudioObjectUnknown); procID = nil
    }

    static func ownProcessObject() -> AudioObjectID? {
        var pid = getpid(); var obj = AudioObjectID(kAudioObjectUnknown); var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let st = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &obj)
        return st == noErr && obj != kAudioObjectUnknown ? obj : nil
    }

    private func check(_ s: OSStatus, _ what: String) throws {
        if s != noErr { throw HushError.engine("system audio: \(what) failed (OSStatus \(s)). Allow Hush in System Settings → Privacy & Security → Screen & System Audio Recording.") }
    }
}

/// Microphone capture. Voice processing (Apple's echo cancellation) removes call audio that leaks from the speakers.
final class MicCapture {
    private let engine = AVAudioEngine()
    private(set) var sampleRate: Double = 48000
    /// Called on the audio thread with mono Float samples and their rate (it can change when the input device changes).
    var onSamples: (([Float], Double) -> Void)?
    var echoCancel = true
    private var configObserver: NSObjectProtocol?
    private var running = false
    /// Audio thread only: host time where the next buffer should start.
    private var nextHost: UInt64 = 0

    func start() throws {
        let input = engine.inputNode
        if echoCancel {
            do {
                try input.setVoiceProcessingEnabled(true)
                if #available(macOS 14.0, *) {
                    // Do not turn down the meeting audio the user is listening to.
                    input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
                }
            } catch { Log.write("voice processing unavailable, plain mic: \(error)") }
        }
        try startTap()
        running = true
        // A headset plugged in or removed (or a new default input) stops the engine: start it again with the new format.
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.restart()
        }
    }

    private func startTap() throws {
        let input = engine.inputNode
        // Without voice processing, the output format keeps the old device's rate after a switch to a device with
        // another rate, and the tap then gets no audio: use the device's own format. Voice processing converts the
        // rate itself, and its input format is not one a tap accepts.
        let fmt = input.isVoiceProcessingEnabled ? input.outputFormat(forBus: 0) : input.inputFormat(forBus: 0)
        // Just after a device change the format can be empty; installTap would then crash the app.
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else { throw HushError.engine("no microphone input format yet") }
        sampleRate = fmt.sampleRate
        input.installTap(onBus: 0, bufferSize: 4096, format: fmt) { [weak self] buf, when in
            guard let d = buf.floatChannelData else { return }
            let n = Int(buf.frameLength), ch = Int(buf.format.channelCount)
            var mono = [Float](repeating: 0, count: n)
            for c in 0..<ch { let p = d[c]; for i in 0..<n { mono[i] += p[i] } }
            if ch > 1 { let k = Float(ch); for i in 0..<n { mono[i] /= k } }
            self?.deliver(mono, rate: buf.format.sampleRate, at: when)
        }
        engine.prepare()
        try engine.start()
        Log.write("mic started \(sampleRate) Hz, voice processing \(input.isVoiceProcessingEnabled)")
    }

    /// Audio thread. After a restart the first buffer starts later than the last one ended: write silence for the gap,
    /// so mic.wav stays in step with system.wav (the pipeline merges the two by time).
    private func deliver(_ mono: [Float], rate: Double, at when: AVAudioTime) {
        if when.isHostTimeValid {
            if nextHost > 0, when.hostTime > nextHost {
                let gap = AVAudioTime.seconds(forHostTime: when.hostTime - nextHost)
                if gap > 0.05, gap < 30 { onSamples?([Float](repeating: 0, count: Int(gap * rate)), rate) }
            }
            nextHost = when.hostTime + AVAudioTime.hostTime(forSeconds: Double(mono.count) / rate)
        }
        onSamples?(mono, rate)
    }

    /// On the main queue, after an audio configuration change. Safe to run again for each change in a burst.
    private func restart(attempt: Int = 1) {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        do { try startTap(); Log.write("mic restarted after an audio device change") }
        catch {
            engine.inputNode.removeTap(onBus: 0)
            if attempt < 5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.restart(attempt: attempt + 1) }
            } else { Log.write("mic restart after an audio device change failed: \(error)") }
        }
    }

    func stop() {
        running = false
        if let o = configObserver { NotificationCenter.default.removeObserver(o); configObserver = nil }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    static func requestAccess(_ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: done(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { done(ok) } }
        default: done(false)
        }
    }
}

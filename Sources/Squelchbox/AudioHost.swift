import AVFoundation
import CoreAudio
import AudioToolbox
import SquelchCore

struct AudioDevice: Identifiable, Hashable { let id: AudioDeviceID; let name: String }

/// Real-time output: one AVAudioSourceNode that calls straight into the C engine.
final class AudioHost {
    let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    let core: SQCore
    private(set) var sampleRate: Double = 48_000
    private var observer: NSObjectProtocol?
    var lastError: String?

    init(core: SQCore) {
        self.core = core
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.rebuild()
        }
        rebuild()
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func rebuild() {
        engine.stop()
        if let s = source { engine.detach(s); source = nil }
        let out = engine.outputNode.outputFormat(forBus: 0)
        sampleRate = out.sampleRate > 0 ? out.sampleRate : 48_000
        core.setSampleRate(sampleRate)            // safe: audio is stopped here
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let c = core
        let node = AVAudioSourceNode(format: fmt) { _, _, frameCount, abl -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(abl)
            guard let l0 = list[0].mData else { return noErr }
            let l = l0.assumingMemoryBound(to: Float.self)
            let r = list.count > 1 ? (list[1].mData?.assumingMemoryBound(to: Float.self) ?? l) : l
            c.render(left: l, right: r, frames: Int(frameCount))
            return noErr
        }
        source = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: fmt)
        engine.mainMixerNode.outputVolume = 1
        setBufferSize(256)
        engine.prepare()
        do { try engine.start(); lastError = nil } catch { lastError = error.localizedDescription }
    }

    // MARK: device selection

    static func outputDevices() -> [AudioDevice] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
            var s: UInt32 = 0
            AudioObjectGetPropertyDataSize(id, &a, 0, nil, &s)
            guard s > 0 else { return nil }
            var n = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var name: Unmanaged<CFString>?
            var ns = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            AudioObjectGetPropertyData(id, &n, 0, nil, &ns, &name)
            return AudioDevice(id: id, name: (name?.takeRetainedValue() as String?) ?? "Device \(id)")
        }
    }

    var currentDevice: AudioDeviceID {
        guard let unit = engine.outputNode.audioUnit else { return 0 }
        var id = AudioDeviceID(0); var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, &size)
        return id
    }

    func selectDevice(_ id: AudioDeviceID) {
        guard let unit = engine.outputNode.audioUnit else { return }
        engine.stop()
        var dev = id
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &dev, UInt32(MemoryLayout<AudioDeviceID>.size))
        rebuild()
    }

    func setBufferSize(_ frames: UInt32) {
        let dev = currentDevice
        guard dev != 0 else { return }
        var f = frames
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &f)
    }
}

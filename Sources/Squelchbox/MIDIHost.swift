import Foundation
import CoreMIDI
import SquelchCore
import SQDSP

/// CoreMIDI: all inputs merged, virtual in/out ports, MIDI learn, clock sync in/out, notes in/out.
final class MIDIHost: @unchecked Sendable {
    struct Endpoint: Identifiable, Hashable { let id: MIDIEndpointRef; let name: String }

    let core: SQCore
    private var client = MIDIClientRef()
    private var inPort = MIDIPortRef()
    private var outPort = MIDIPortRef()
    private var virtualSrc = MIDIEndpointRef()
    private var virtualDst = MIDIEndpointRef()
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private let outBuf = UnsafeMutableRawPointer.allocate(byteCount: 16_384, alignment: 8)

    // settings (read on the MIDI thread; written on main under lock)
    private var _mappings: [Int: Int] = [:]          // (ch << 8 | cc) -> param id
    private var _learnTarget: Int? = nil
    var followFocus = true
    var focusSection = 0
    var extSync = false { didSet { core.setExternalSync(extSync) } }
    var destination: MIDIEndpointRef = 0
    var channelMap: [Int] = [0, 1, 9, 10]            // MIDI channel per section (0-based)

    // activity / learn callbacks (polled by the UI)
    private(set) var activity = false
    var onLearned: ((Int, Int, Int) -> Void)?       // (param, ch, cc) on main
    var onProgramChange: ((Int, Int) -> Void)?      // (section, pattern) on main
    private var lastCC = [Int: Date]()

    static let gmToInst8: [Int: Int] = [36: 1, 35: 1, 38: 2, 40: 2, 41: 3, 43: 3, 45: 4, 47: 4, 48: 5, 50: 5, 37: 6, 39: 7, 56: 8, 49: 9, 57: 9, 46: 10, 42: 11, 44: 11, 64: 3, 63: 4, 62: 5, 75: 6, 70: 7]
    static let gmToInst9: [Int: Int] = [36: 1, 35: 1, 38: 2, 40: 2, 41: 3, 43: 3, 45: 4, 47: 4, 48: 5, 50: 5, 37: 6, 39: 7, 42: 8, 44: 8, 46: 9, 49: 10, 57: 10, 51: 11, 59: 11]

    init(core: SQCore) {
        self.core = core
        loadSettings()
        MIDIClientCreateWithBlock("Squelchbox" as CFString, &client) { [weak self] note in
            if note.pointee.messageID == .msgSetupChanged { DispatchQueue.main.async { self?.connectSources() } }
        }
        MIDIInputPortCreateWithProtocol(client, "In" as CFString, ._1_0, &inPort) { [weak self] list, _ in
            self?.receive(list)
        }
        MIDIOutputPortCreate(client, "Out" as CFString, &outPort)
        MIDISourceCreateWithProtocol(client, "Squelchbox Out" as CFString, ._1_0, &virtualSrc)
        MIDIDestinationCreateWithProtocol(client, "Squelchbox In" as CFString, ._1_0, &virtualDst) { [weak self] list, _ in
            self?.receive(list)
        }
        connectSources()
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "squelchbox.midi.out", qos: .userInteractive))
        t.schedule(deadline: .now(), repeating: .milliseconds(1), leeway: .microseconds(200))
        t.setEventHandler { [weak self] in self?.pumpOutput() }
        t.resume()
        timer = t
    }

    deinit { timer?.cancel(); outBuf.deallocate(); MIDIClientDispose(client) }

    // MARK: endpoints

    func connectSources() {
        for i in 0..<MIDIGetNumberOfSources() {
            let src = MIDIGetSource(i)
            if src == virtualSrc { continue }
            MIDIPortConnectSource(inPort, src, nil)
        }
    }

    static func name(_ e: MIDIEndpointRef) -> String {
        var n: Unmanaged<CFString>?
        MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &n)
        return (n?.takeRetainedValue() as String?) ?? "MIDI \(e)"
    }
    func sources() -> [Endpoint] { (0..<MIDIGetNumberOfSources()).map { MIDIGetSource($0) }.filter { $0 != virtualSrc }.map { Endpoint(id: $0, name: Self.name($0)) } }
    func destinations() -> [Endpoint] { (0..<MIDIGetNumberOfDestinations()).map { MIDIGetDestination($0) }.filter { $0 != virtualDst }.map { Endpoint(id: $0, name: Self.name($0)) } }

    // MARK: mappings

    var mappings: [Int: Int] {
        get { lock.lock(); defer { lock.unlock() }; return _mappings }
        set { lock.lock(); _mappings = newValue; lock.unlock(); saveSettings() }
    }
    var learnTarget: Int? {
        get { lock.lock(); defer { lock.unlock() }; return _learnTarget }
        set { lock.lock(); _learnTarget = newValue; lock.unlock() }
    }

    static func defaultMappings() -> [Int: Int] {
        var m: [Int: Int] = [:]
        for s in 0..<2 {
            let b = s == 0 ? SQP_S1 : SQP_S2
            let ch = s
            m[ch << 8 | 74] = b + SQS_CUTOFF
            m[ch << 8 | 71] = b + SQS_RESO
            m[ch << 8 | 79] = b + SQS_ENVMOD
            m[ch << 8 | 75] = b + SQS_DECAY
            m[ch << 8 | 76] = b + SQS_ACCENT
            m[ch << 8 | 77] = b + SQS_TUNE
            m[ch << 8 | 78] = b + SQS_DRIVE
        }
        let chans = [0, 1, 9, 10]
        for (sec, ch) in chans.enumerated() {
            let base = SQP_MIX + sec * SQM_STRIDE
            m[ch << 8 | 7] = base + SQM_LEVEL
            m[ch << 8 | 10] = base + SQM_PAN
            m[ch << 8 | 91] = base + SQM_DELAY
        }
        // global effects on channel 16
        let g = 15 << 8
        m[g | 20] = SQP_DIST_AMT; m[g | 21] = SQP_DIST_SHAPE
        m[g | 22] = SQP_PCF_FREQ; m[g | 23] = SQP_PCF_Q; m[g | 24] = SQP_PCF_AMT; m[g | 25] = SQP_PCF_DECAY
        m[g | 26] = SQP_COMP_THRESH; m[g | 27] = SQP_COMP_RATIO
        m[g | 28] = SQP_DLY_FB; m[g | 29] = SQP_DLY_PAN
        m[g | 7] = SQP_MASTER; m[g | 30] = SQP_SHUFFLE
        return m
    }

    func mappingDescription(for param: Int) -> String? {
        let m = mappings.filter { $0.value == param }.keys.sorted()
        guard let k = m.first else { return nil }
        return "Ch \((k >> 8) + 1) CC \(k & 0x7F)"
    }

    private func loadSettings() {
        let d = UserDefaults.standard
        if let dict = d.dictionary(forKey: "midiMappings") as? [String: Int] {
            _mappings = Dictionary(uniqueKeysWithValues: dict.compactMap { k, v in Int(k).map { ($0, v) } })
        } else { _mappings = Self.defaultMappings() }
        if d.object(forKey: "midiFollowFocus") != nil { followFocus = d.bool(forKey: "midiFollowFocus") }
    }
    func saveSettings() {
        let d = UserDefaults.standard
        d.set(Dictionary(uniqueKeysWithValues: mappings.map { (String($0.key), $0.value) }), forKey: "midiMappings")
        d.set(followFocus, forKey: "midiFollowFocus")
    }

    // MARK: input

    private func receive(_ list: UnsafePointer<MIDIEventList>) {
        for pkt in list.unsafeSequence() {
            let n = Int(pkt.pointee.wordCount)
            withUnsafeBytes(of: pkt.pointee.words) { raw in
                let w = raw.bindMemory(to: UInt32.self)
                var i = 0
                while i < n {
                    let word = w[i]
                    let mt = Int(word >> 28)
                    let size = [1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4][mt]
                    if mt == 1 || mt == 2 {
                        handle(status: Int((word >> 16) & 0xFF), d1: Int((word >> 8) & 0x7F), d2: Int(word & 0x7F))
                    }
                    i += size
                }
            }
        }
    }

    private func section(forChannel ch: Int) -> Int? {
        if followFocus { return focusSection }
        return channelMap.firstIndex(of: ch)
    }

    private func handle(status: Int, d1: Int, d2: Int) {
        activity = true
        switch status {
        case 0xF8: core.midiClock(type: 0)
        case 0xFA: core.midiClock(type: 1)
        case 0xFC: core.midiClock(type: 2)
        case 0xFB: core.midiClock(type: 3)
        case 0xF2: core.midiClock(type: 4, value: d1 | (d2 << 7))
        default: break
        }
        guard status < 0xF0 else { return }
        let type = status & 0xF0, ch = status & 0x0F
        switch type {
        case 0x90, 0x80:
            let vel = type == 0x90 ? d2 : 0
            guard let sec = section(forChannel: ch) else { return }
            if sec < 2 {
                core.liveNote(producer: 1, sec: sec, note: d1, velocity: vel)
            } else if vel > 0 {
                let map = sec == 2 ? Self.gmToInst8 : Self.gmToInst9
                if let inst = map[d1] { core.liveNote(producer: 1, sec: sec, note: inst, velocity: vel) }
            }
        case 0xB0:
            let key = ch << 8 | d1
            if let target = learnTarget {
                learnTarget = nil
                var m = mappings
                for (k, v) in m where v == target { m.removeValue(forKey: k) }
                m[key] = target
                mappings = m
                DispatchQueue.main.async { self.onLearned?(target, ch, d1) }
                return
            }
            lock.lock(); let p = _mappings[key]; lock.unlock()
            if let p {
                core.setParam(p, Float(d2) / 127)
                core.touch(p, true)
                lock.lock(); lastCC[p] = Date(); lock.unlock()
            }
        case 0xC0:
            if let sec = section(forChannel: ch) { DispatchQueue.main.async { self.onProgramChange?(sec, d1 % 32) } }
        default: break
        }
    }

    /// Called from the UI timer: release CC "touch" so song recording stops overwriting after the controller stops moving.
    func releaseStaleTouches() -> Bool {
        let was = activity; activity = false
        lock.lock()
        let now = Date()
        for (p, t) in lastCC where now.timeIntervalSince(t) > 0.25 { core.touch(p, false); lastCC.removeValue(forKey: p) }
        lock.unlock()
        return was
    }

    // MARK: output

    private func pumpOutput() {
        var msgs = [SQMidiOut](repeating: SQMidiOut(), count: 256)
        let n = Int(sq_drain_midi(core.e, &msgs, 256))
        guard n > 0 else { return }
        let list = outBuf.bindMemory(to: MIDIEventList.self, capacity: 1)
        var pkt: UnsafeMutablePointer<MIDIEventPacket>? = MIDIEventListInit(list, ._1_0)
        for i in 0..<n {
            let m = msgs[i]
            var word: UInt32
            if m.status >= 0xF0 { word = 0x1000_0000 | UInt32(m.status) << 16 }
            else { word = 0x2000_0000 | UInt32(m.status) << 16 | UInt32(m.d1 & 0x7F) << 8 | UInt32(m.d2 & 0x7F) }
            if let p = pkt { pkt = MIDIEventListAdd(list, 16_384, p, 0, 1, &word) }
        }
        MIDIReceivedEventList(virtualSrc, list)
        if destination != 0 { MIDISendEventList(outPort, destination, list) }
    }
}

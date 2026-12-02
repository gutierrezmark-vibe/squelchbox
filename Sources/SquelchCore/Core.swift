import Foundation
import SQDSP

public enum Part: Int, CaseIterable, Codable, Sendable {
    case bass1 = 0, bass2, drum8, drum9
    public var title: String {
        switch self {
        case .bass1: return "BASS LINE 1"
        case .bass2: return "BASS LINE 2"
        case .drum8: return "DRUM UNIT 8"
        case .drum9: return "DRUM UNIT 9"
        }
    }
    public var short: String { ["BL1", "BL2", "DR8", "DR9"][rawValue] }
    public var isSynth: Bool { rawValue < 2 }
    public var machine: Int { rawValue - 2 }
    public var synthBase: Int { rawValue == 0 ? SQP_S1 : SQP_S2 }
    public func mixParam(_ off: Int) -> Int { SQP_MIX + rawValue * SQM_STRIDE + off }
}

public struct StepFlags: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let accent = StepFlags(rawValue: 1)
    public static let slide = StepFlags(rawValue: 2)
    public static let up = StepFlags(rawValue: 4)
    public static let down = StepFlags(rawValue: 8)
    public static let rest = StepFlags(rawValue: 16)
}

public struct SynthPattern: Codable, Equatable, Sendable {
    public var pitch: [UInt8] = Array(repeating: 0, count: 16)
    public var flags: [StepFlags] = Array(repeating: .rest, count: 16)
    public var length: Int = 16
    public init() {}
    public func isNote(_ i: Int) -> Bool { !flags[i].contains(.rest) }
    /// absolute semitone offset from the low C including octave switches
    public func semitone(_ i: Int) -> Int {
        var o = 0
        if flags[i].contains(.up) && !flags[i].contains(.down) { o = 12 }
        if flags[i].contains(.down) && !flags[i].contains(.up) { o = -12 }
        return Int(pitch[i]) + o
    }
    public mutating func setSemitone(_ i: Int, _ semi: Int) {
        var s = semi
        var f = flags[i]
        f.remove(.up); f.remove(.down)
        if s > 12 { f.insert(.up); s -= 12 } else if s < 0 { f.insert(.down); s += 12 }
        s = max(0, min(12, s))
        pitch[i] = UInt8(s); flags[i] = f
    }
}

public struct DrumPattern: Codable, Equatable, Sendable {
    public var cells: [[UInt8]] = Array(repeating: Array(repeating: 0, count: 12), count: 16)
    public var length: Int = 16
    public init() {}
}

/// Thread-light wrapper around the C engine. The engine owns the song state; all edits go through here.
public final class SQCore: @unchecked Sendable {
    public let e: OpaquePointer

    public init(sampleRate: Double) { e = sq_create(sampleRate) }
    deinit { sq_destroy(e) }

    public func setSampleRate(_ sr: Double) { sq_set_sample_rate(e, sr) }

    // params
    public func param(_ id: Int) -> Float { sq_get_param(e, Int32(id)) }
    public func setParam(_ id: Int, _ v: Float) { sq_set_param(e, Int32(id), v) }
    public func touch(_ id: Int, _ on: Bool) { sq_touch(e, Int32(id), on ? 1 : 0) }
    public static func info(_ id: Int) -> (name: String, def: Float, steps: Int, used: Bool) {
        let p = sq_param_info(Int32(id))!.pointee
        return (p.name.map { String(cString: $0) } ?? "", p.def, Int(p.steps), p.used != 0)
    }
    public static let paramCount = Int(SQ_NPARAM)
    public func discrete(_ id: Int) -> Int {
        let steps = SQCore.info(id).steps
        return steps <= 1 ? (param(id) > 0.5 ? 1 : 0) : Int((param(id) * Float(steps - 1)).rounded())
    }
    public func setDiscrete(_ id: Int, _ v: Int) {
        let steps = SQCore.info(id).steps
        setParam(id, steps <= 1 ? Float(v) : Float(v) / Float(max(1, steps - 1)))
    }

    // patterns
    public func synthPattern(_ s: Int, _ pat: Int) -> SynthPattern {
        var p = SynthPattern()
        for i in 0..<16 {
            p.pitch[i] = UInt8(sq_synth_pitch(e, Int32(s), Int32(pat), Int32(i)))
            p.flags[i] = StepFlags(rawValue: UInt8(sq_synth_flags(e, Int32(s), Int32(pat), Int32(i))))
        }
        p.length = Int(sq_pattern_length(e, Int32(s), Int32(pat)))
        return p
    }
    public func setSynthPattern(_ s: Int, _ pat: Int, _ p: SynthPattern) {
        for i in 0..<16 { sq_set_synth_step(e, Int32(s), Int32(pat), Int32(i), Int32(p.pitch[i]), Int32(p.flags[i].rawValue)) }
        sq_set_pattern_length(e, Int32(s), Int32(pat), Int32(p.length))
    }
    public func drumPattern(_ m: Int, _ pat: Int) -> DrumPattern {
        var p = DrumPattern()
        for st in 0..<16 { for i in 0..<12 { p.cells[st][i] = UInt8(sq_drum_cell(e, Int32(m), Int32(pat), Int32(st), Int32(i))) } }
        p.length = Int(sq_pattern_length(e, Int32(m + 2), Int32(pat)))
        return p
    }
    public func setDrumPattern(_ m: Int, _ pat: Int, _ p: DrumPattern) {
        for st in 0..<16 { for i in 0..<12 { sq_set_drum_cell(e, Int32(m), Int32(pat), Int32(st), Int32(i), Int32(p.cells[st][i])) } }
        sq_set_pattern_length(e, Int32(m + 2), Int32(pat), Int32(p.length))
    }
    public func patternLength(_ sec: Int, _ pat: Int) -> Int { Int(sq_pattern_length(e, Int32(sec), Int32(pat))) }
    public func setPatternLength(_ sec: Int, _ pat: Int, _ l: Int) { sq_set_pattern_length(e, Int32(sec), Int32(pat), Int32(l)) }

    // section state
    public func currentPattern(_ sec: Int) -> Int { Int(sq_cur_pat(e, Int32(sec))) }
    public func selectPattern(_ sec: Int, _ pat: Int) { sq_select_pattern(e, Int32(sec), Int32(pat)) }
    public func setCurrentPatternDirect(_ sec: Int, _ pat: Int) { sq_set_cur_pat_direct(e, Int32(sec), Int32(pat)) }
    public func shuffleOn(_ sec: Int) -> Bool { sq_get_shuffle_on(e, Int32(sec)) != 0 }
    public func setShuffleOn(_ sec: Int, _ on: Bool) { sq_set_shuffle_on(e, Int32(sec), on ? 1 : 0) }
    public func mute(_ sec: Int) -> Bool { sq_get_mute(e, Int32(sec)) != 0 }
    public func setMute(_ sec: Int, _ on: Bool) { sq_set_mute(e, Int32(sec), on ? 1 : 0) }
    public func solo(_ sec: Int) -> Bool { sq_get_solo(e, Int32(sec)) != 0 }
    public func setSolo(_ sec: Int, _ on: Bool) { sq_set_solo(e, Int32(sec), on ? 1 : 0) }

    // global
    public var bpm: Double { get { sq_get_bpm(e) } set { sq_set_bpm(e, newValue) } }
    public var songMode: Bool { get { sq_get_song_mode(e) != 0 } set { sq_set_song_mode(e, newValue ? 1 : 0) } }
    public var songLength: Int { get { Int(sq_get_song_len(e)) } set { sq_set_song_len(e, Int32(newValue)) } }
    public var vintage: Bool { get { sq_get_vintage(e) != 0 } set { sq_set_vintage(e, newValue ? 1 : 0) } }
    public var loop: (on: Bool, start: Int, length: Int) {
        get { var on: Int32 = 0, s: Int32 = 0, l: Int32 = 0; sq_get_loop(e, &on, &s, &l); return (on != 0, Int(s), Int(l)) }
        set { sq_set_loop(e, newValue.on ? 1 : 0, Int32(newValue.start), Int32(newValue.length)) }
    }
    public func scale(_ s: Int) -> ScaleSetting {
        var on: Int32 = 0, r: Int32 = 0, m: Int32 = 0
        sq_get_scale(e, Int32(s), &on, &r, &m)
        return ScaleSetting(enabled: on != 0, root: Int(r), mask: UInt16(truncatingIfNeeded: m))
    }
    public func setScale(_ s: Int, _ sc: ScaleSetting) { sq_set_scale(e, Int32(s), sc.enabled ? 1 : 0, Int32(sc.root), Int32(sc.mask)) }

    // song
    public static let maxBars = Int(SQ_MAXBARS)
    public func songPattern(bar: Int, sec: Int) -> Int { Int(sq_song_pat(e, Int32(bar), Int32(sec))) }
    public func setSongPattern(bar: Int, sec: Int, _ v: Int) { sq_set_song_pat(e, Int32(bar), Int32(sec), Int32(v)) }
    public func automation(bar: Int, step: Int, param: Int) -> Int { Int(sq_autom(e, Int32(bar), Int32(step), Int32(param))) }
    public func setAutomation(bar: Int, step: Int, param: Int, _ v: Int) { sq_set_autom(e, Int32(bar), Int32(step), Int32(param), Int32(v)) }
    public func clearAutomation(param: Int? = nil) { sq_clear_autom(e, Int32(param ?? -1)) }
    public func hasAutomation(_ p: Int) -> Bool { sq_has_autom(e, Int32(p)) != 0 }
    public func insertBars(at: Int, count: Int) { sq_song_insert_bars(e, Int32(at), Int32(count)) }
    public func deleteBars(at: Int, count: Int) { sq_song_delete_bars(e, Int32(at), Int32(count)) }

    // transport
    public func play() { sq_play(e) }
    public func stop() { sq_stop(e) }
    public func setRecord(_ on: Bool) { sq_set_record(e, on ? 1 : 0) }
    public func locate(bar: Int) { sq_locate(e, Int32(bar)) }
    public func setExternalSync(_ on: Bool) { sq_set_ext_sync(e, on ? 1 : 0) }
    public func status() -> SQStatus { var s = SQStatus(); sq_get_status(e, &s); return s }

    public func liveNote(producer: Int, sec: Int, note: Int, velocity: Int) {
        sq_live_note(e, Int32(producer), Int32(sec), Int32(note), Int32(velocity))
    }
    public func midiClock(type: Int, value: Int = 0) { sq_midi_clock(e, Int32(type), Int32(value)) }
    public func setMidiOut(notes: Bool, clock: Bool) { sq_set_midi_out(e, notes ? 1 : 0, clock ? 1 : 0) }

    public func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        sq_render(e, left, right, Int32(frames))
    }

    public func resetSong() { sq_reset_state(e); sq_reset_runtime(e) }
    public func resetRuntime() { sq_reset_runtime(e) }

    /// Fresh engine with an identical copy of this song (used for offline export).
    public func clone(sampleRate: Double) -> SQCore {
        let c = SQCore(sampleRate: sampleRate)
        sq_copy_state(c.e, e)
        sq_reset_runtime(c.e)
        return c
    }
}

// MARK: - scales

public struct ScaleSetting: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var root: Int
    public var mask: UInt16
    public init(enabled: Bool, root: Int, mask: UInt16) { self.enabled = enabled; self.root = root; self.mask = mask }
    public func contains(_ note: Int) -> Bool { mask & (1 << UInt16(((note - root) % 12 + 12) % 12)) != 0 }
    public func quantize(_ note: Int) -> Int { Int(sq_quantize(Int32(note), Int32(root), mask)) }
    public var degrees: [Int] { (0..<12).filter { mask & (1 << UInt16($0)) != 0 } }
}

public enum Scales {
    public static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    public static let all: [(name: String, mask: UInt16)] = [
        ("Chromatic", 0xFFF),
        ("Minor", mask([0, 2, 3, 5, 7, 8, 10])),
        ("Major", mask([0, 2, 4, 5, 7, 9, 11])),
        ("Dorian", mask([0, 2, 3, 5, 7, 9, 10])),
        ("Phrygian", mask([0, 1, 3, 5, 7, 8, 10])),
        ("Lydian", mask([0, 2, 4, 6, 7, 9, 11])),
        ("Mixolydian", mask([0, 2, 4, 5, 7, 9, 10])),
        ("Locrian", mask([0, 1, 3, 5, 6, 8, 10])),
        ("Harmonic Minor", mask([0, 2, 3, 5, 7, 8, 11])),
        ("Melodic Minor", mask([0, 2, 3, 5, 7, 9, 11])),
        ("Phrygian Dominant", mask([0, 1, 4, 5, 7, 8, 10])),
        ("Minor Pentatonic", mask([0, 3, 5, 7, 10])),
        ("Major Pentatonic", mask([0, 2, 4, 7, 9])),
        ("Blues", mask([0, 3, 5, 6, 7, 10])),
        ("Acid (Root/b3/4/5/b7)", mask([0, 3, 5, 7, 10, 1])),
        ("Hungarian Minor", mask([0, 2, 3, 6, 7, 8, 11])),
        ("Whole Tone", mask([0, 2, 4, 6, 8, 10])),
        ("Diminished", mask([0, 2, 3, 5, 6, 8, 9, 11])),
    ]
    public static func mask(_ d: [Int]) -> UInt16 { d.reduce(0) { $0 | (1 << UInt16($1 % 12)) } }
    public static func name(for mask: UInt16) -> String { all.first { $0.mask == mask }?.name ?? "Custom" }
}

import Foundation
import SQDSP

public struct SplitMix: RandomNumberGenerator, Sendable {
    var state: UInt64
    public init(seed: UInt64) { state = seed }
    public init() { state = UInt64.random(in: 1...UInt64.max) }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

extension RandomNumberGenerator {
    mutating func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &self) < p }
    mutating func weighted<T>(_ items: [(T, Double)]) -> T {
        let total = items.reduce(0) { $0 + $1.1 }
        var r = Double.random(in: 0..<total, using: &self)
        for (v, w) in items { if r < w { return v }; r -= w }
        return items.last!.0
    }
}

public struct AcidOptions: Codable, Equatable, Sendable {
    public var density: Double = 0.72
    public var accentRate: Double = 0.3
    public var slideRate: Double = 0.22
    public var octaveRate: Double = 0.28
    public var length: Int = 16
    public var randomizeSound: Bool = true
    public init() {}
}

public enum PatternTools {
    // MARK: synth — classic edit functions

    public static func clear() -> SynthPattern { SynthPattern() }

    public static func shift(_ p: SynthPattern, right: Bool) -> SynthPattern {
        var q = p
        for i in 0..<16 {
            let src = right ? (i + 15) % 16 : (i + 1) % 16
            q.pitch[i] = p.pitch[src]; q.flags[i] = p.flags[src]
        }
        return q
    }

    public static func transpose(_ p: SynthPattern, by semis: Int, scale: ScaleSetting? = nil) -> SynthPattern {
        var q = p
        for i in 0..<16 {
            var s = p.semitone(i) + semis
            while s > 24 { s -= 12 }
            while s < -12 { s += 12 }
            if let sc = scale, sc.enabled { s = sc.quantize(36 + s) - 36 }
            q.setSemitone(i, s)
        }
        return q
    }

    /// Conform every step to the scale (nearest scale tone, ties resolve downward).
    public static func quantize(_ p: SynthPattern, to sc: ScaleSetting) -> SynthPattern {
        var q = p
        for i in 0..<16 {
            var s = sc.quantize(36 + p.semitone(i)) - 36
            s = max(-12, min(24, s))
            q.setSemitone(i, s)
        }
        return q
    }

    public static func randomPattern<R: RandomNumberGenerator>(_ r: inout R, scale: ScaleSetting?) -> SynthPattern {
        var p = randomPitches(SynthPattern(), &r, scale: scale)
        p = randomAccentsEtc(p, &r)
        return p
    }

    public static func randomPitches<R: RandomNumberGenerator>(_ p: SynthPattern, _ r: inout R, scale: ScaleSetting?) -> SynthPattern {
        var q = p
        for i in 0..<16 {
            var s = Int.random(in: 0...12, using: &r)
            if let sc = scale, sc.enabled { s = sc.quantize(36 + s) - 36; s = max(0, min(12, s)) }
            let f = q.flags[i]
            q.pitch[i] = UInt8(max(0, min(12, s)))
            q.flags[i] = f
        }
        return q
    }

    public static func randomAccentsEtc<R: RandomNumberGenerator>(_ p: SynthPattern, _ r: inout R) -> SynthPattern {
        var q = p
        for i in 0..<16 {
            var f: StepFlags = []
            if r.chance(0.3) { f.insert(.rest) }
            if r.chance(0.3) { f.insert(.accent) }
            if r.chance(0.25) { f.insert(.slide) }
            if r.chance(0.2) { f.insert(.up) } else if r.chance(0.12) { f.insert(.down) }
            q.flags[i] = f
        }
        return q
    }

    /// Alter: shuffle the existing data among steps (pitches, the switches, or both).
    public static func alter<R: RandomNumberGenerator>(_ p: SynthPattern, _ r: inout R, pitches: Bool, switches: Bool) -> SynthPattern {
        var q = p
        if pitches { q.pitch = p.pitch.shuffled(using: &r) }
        if switches {
            let fl = p.flags.shuffled(using: &r)
            for i in 0..<16 {
                // keep octave info attached to the pitch when only shuffling switches
                let oct = p.flags[i].intersection([.up, .down])
                q.flags[i] = fl[i].subtracting([.up, .down]).union(pitches ? fl[i].intersection([.up, .down]) : oct)
            }
        }
        return q
    }

    // MARK: synth — acid generator

    /// Generates a musical acid bass line: motif-based, root-centred, with accents/slides placed where they make sense.
    public static func randomAcid<R: RandomNumberGenerator>(_ r: inout R, scale sc: ScaleSetting, options o: AcidOptions = AcidOptions()) -> SynthPattern {
        var p = SynthPattern()
        p.length = max(1, min(16, o.length))
        let degrees = sc.enabled ? sc.degrees : [0, 3, 5, 7, 10]
        // weight scale degrees: root strongest, then fifth, third, seventh
        func weight(_ d: Int) -> Double {
            switch d { case 0: return 6; case 7: return 3; case 3, 4: return 2.2; case 10, 11: return 2; case 5: return 1.6; default: return 1 }
        }
        let pool = degrees.map { ($0, weight($0)) }
        let motifLen = r.weighted([(4, 4.0), (3, 2.0), (8, 2.0), (6, 1.0), (5, 0.6)])
        var motif: [(note: Bool, semi: Int, acc: Bool, slide: Bool)] = []
        for i in 0..<motifLen {
            let strong = i == 0 || (i % 4 == 0)
            let note = i == 0 ? true : r.chance(strong ? min(0.97, o.density + 0.2) : o.density)
            var semi = sc.root + r.weighted(pool)
            if semi >= 12 { semi -= 12 }
            if r.chance(o.octaveRate) { semi += 12 } else if r.chance(o.octaveRate * 0.25) { semi -= 12 }
            motif.append((note, semi, r.chance(o.accentRate * (strong ? 1.3 : 0.9)), r.chance(o.slideRate)))
        }
        for i in 0..<16 {
            var m = motif[i % motifLen]
            // variation: second half / last bar-quarter mutates
            if i >= 8 && r.chance(0.22) {
                var semi = sc.root + r.weighted(pool); if semi >= 12 { semi -= 12 }
                if r.chance(o.octaveRate) { semi += 12 }
                m.semi = semi
                m.note = r.chance(o.density)
            }
            if i >= 12 && r.chance(0.15) { m.acc.toggle() }
            var f: StepFlags = []
            if !m.note { f.insert(.rest) }
            if m.acc && m.note { f.insert(.accent) }
            p.flags[i] = f
            p.setSemitone(i, m.semi)
            if m.slide { p.flags[i].insert(.slide) }
        }
        // slides only make sense into a note; boost slides on octave jumps
        for i in 0..<16 {
            let n = (i + 1) % p.length
            if p.flags[i].contains(.slide) && !p.isNote(n) { p.flags[i].remove(.slide) }
            if p.isNote(i) && p.isNote(n) && abs(p.semitone(i) - p.semitone(n)) >= 12 && r.chance(o.slideRate * 1.5) { p.flags[i].insert(.slide) }
        }
        p.flags[0].remove(.rest)
        if sc.enabled { p = quantize(p, to: sc) }
        return p
    }

    /// Random sound settings in musical ranges for a bass synth (normalised param values keyed by offset).
    public static func randomAcidSound<R: RandomNumberGenerator>(_ r: inout R) -> [Int: Float] {
        [
            SQS_WAVE: r.chance(0.62) ? 0 : 1,
            SQS_CUTOFF: Float.random(in: 0.12...0.52, using: &r),
            SQS_RESO: Float.random(in: 0.55...0.95, using: &r),
            SQS_ENVMOD: Float.random(in: 0.3...0.92, using: &r),
            SQS_DECAY: Float.random(in: 0.12...0.7, using: &r),
            SQS_ACCENT: Float.random(in: 0.45...1.0, using: &r),
            SQS_DRIVE: r.chance(0.3) ? Float.random(in: 0.1...0.5, using: &r) : 0,
        ]
    }

    // MARK: drums

    public static func shift(_ p: DrumPattern, right: Bool, instrument: Int? = nil) -> DrumPattern {
        var q = p
        for i in 0..<16 {
            let src = right ? (i + 15) % 16 : (i + 1) % 16
            if let inst = instrument { q.cells[i][inst] = p.cells[src][inst] } else { q.cells[i] = p.cells[src] }
        }
        return q
    }

    public static func randomDrum<R: RandomNumberGenerator>(_ p: DrumPattern, _ r: inout R, instrument: Int, machine: Int) -> DrumPattern {
        var q = p
        let density = instrument == 0 ? 0.25 : ([1: 0.35, 2: 0.25, 11: 0.6, 10: 0.25, 8: 0.6, 9: 0.25][instrument] ?? 0.2)
        for i in 0..<16 {
            q.cells[i][instrument] = r.chance(density) ? (machine == 1 && instrument > 0 && r.chance(0.25) ? 2 : 1) : 0
        }
        return q
    }

    public static func alterDrum<R: RandomNumberGenerator>(_ p: DrumPattern, _ r: inout R, instrument: Int?) -> DrumPattern {
        var q = p
        let rows = instrument.map { [$0] } ?? Array(0..<12)
        for inst in rows {
            let col = (0..<16).map { p.cells[$0][inst] }.shuffled(using: &r)
            for i in 0..<16 { q.cells[i][inst] = col[i] }
        }
        return q
    }

    public enum Groove: String, CaseIterable, Codable, Sendable { case acidHouse = "Acid House", techno = "Techno", electro = "Electro", breaks = "Breaks", minimal = "Minimal" }

    /// Full drum pattern in a genre, with randomised details. Column order: AC BD SD LT MT HT RS CP (CB|CH) (CY|OH) (OH|CC) (CH|RC)
    public static func randomGroove<R: RandomNumberGenerator>(_ r: inout R, machine: Int, groove: Groove) -> DrumPattern {
        var p = DrumPattern()
        let BD = 1, SD = 2, LT = 3, MT = 4, HT = 5, RS = 6, CP = 7
        let CH = machine == 0 ? 11 : 8, OH = machine == 0 ? 10 : 9
        func set(_ i: Int, _ inst: Int, _ v: UInt8 = 1) { p.cells[i][inst] = v }
        switch groove {
        case .acidHouse, .techno, .minimal:
            for i in stride(from: 0, to: 16, by: 4) { set(i, BD) }
            if groove != .minimal { for i in [4, 12] { set(i, groove == .acidHouse ? CP : (r.chance(0.5) ? CP : SD)) } }
            for i in stride(from: 2, to: 16, by: 4) { set(i, OH) }
            for i in 0..<16 where i % 4 != 2 && r.chance(groove == .minimal ? 0.35 : 0.6) { set(i, CH) }
            if r.chance(0.5) { set([7, 11, 15, 14].randomElement(using: &r)!, BD) }
            if r.chance(0.4) { for i in [3, 10, 13].shuffled(using: &r).prefix(2) { set(i, RS) } }
            if groove == .techno && machine == 1 && r.chance(0.5) { set(0, 10) }
        case .electro:
            for i in [0, 6, 10] { set(i, BD) }
            if r.chance(0.5) { set(3, BD) }
            for i in [4, 12] { set(i, SD) }
            for i in stride(from: 0, to: 16, by: 2) { set(i, CH) }
            if r.chance(0.6) { set(14, CP) }
            if r.chance(0.5) { for i in [9, 11, 13] where r.chance(0.5) { set(i, [LT, MT, HT].randomElement(using: &r)!) } }
        case .breaks:
            for i in [0, 10] { set(i, BD) }
            if r.chance(0.6) { set(7, BD) }
            for i in [4, 12] { set(i, SD) }
            if r.chance(0.5) { set(15, SD) }
            for i in stride(from: 0, to: 16, by: 2) { set(i, CH) }
            if r.chance(0.5) { set(6, OH) }
        }
        // accents on the main hits
        for i in [0, 4, 8, 12] where r.chance(0.5) { set(i, 0, 1) }
        if machine == 1 { for i in 0..<16 where p.cells[i][CH] == 1 && i % 4 == 0 { p.cells[i][CH] = 2 } }
        return p
    }
}

// sqrender — headless test/render tool for the Squelchbox engine.
// usage: sqrender out.wav [--rbs song.rbs] [--bars N] [--format wav24|flac24|...] [--midi out.mid] [--stems] [--seed N]
import Foundation
import SquelchCore
import SQDSP

var args = Array(CommandLine.arguments.dropFirst())
func opt(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v
}
func flag(_ name: String) -> Bool { if let i = args.firstIndex(of: name) { args.remove(at: i); return true }; return false }

let rbs = opt("--rbs")
let bars = Int(opt("--bars") ?? "4") ?? 4
let fmtName = opt("--format") ?? "wav24"
let midiOut = opt("--midi")
let seed = UInt64(opt("--seed") ?? "338") ?? 338
let stems = flag("--stems")
let songOut = opt("--save")
guard let out = args.first else { print("usage: sqrender out.wav [--rbs f.rbs] [--bars N] [--format wav24] [--midi f.mid] [--stems] [--save f.sqbox]"); exit(2) }

let core = SQCore(sampleRate: 48_000)
if let rbs {
    let rep = try RBSImport.load(url: URL(fileURLWithPath: rbs), into: core)
    print("imported \(rep.title) @ \(rep.bpm) BPM; \(rep.notes.joined(separator: " "))")
} else {
    var r = SplitMix(seed: seed)
    let sc = ScaleSetting(enabled: true, root: 9, mask: Scales.all[1].mask)  // A minor
    core.setScale(0, sc); core.setScale(1, sc)
    core.setSynthPattern(0, 0, PatternTools.randomAcid(&r, scale: sc))
    var o = AcidOptions(); o.density = 0.45; o.octaveRate = 0.5
    core.setSynthPattern(1, 0, PatternTools.randomAcid(&r, scale: sc, options: o))
    for (k, v) in PatternTools.randomAcidSound(&r) { core.setParam(Part.bass1.synthBase + Int(k), v) }
    core.setDrumPattern(0, 0, PatternTools.randomGroove(&r, machine: 0, groove: .electro))
    core.setDrumPattern(1, 0, PatternTools.randomGroove(&r, machine: 1, groove: .acidHouse))
    core.setParam(Part.drum8.mixParam(SQM_LEVEL), 0.45)
    core.setParam(Int(SQP_DIST_ON), 1); core.setParam(Part.bass1.mixParam(SQM_DIST), 1)
    core.setParam(Int(SQP_PCF_ON), 1); core.setParam(Part.bass2.mixParam(SQM_PCF), 1)
    core.setDiscrete(Int(SQP_PCF_PAT), 22)
    core.setParam(Int(SQP_COMP_ON), 1); core.setParam(Int(SQP_COMP_MASTER), 1)
    core.setShuffleOn(2, true); core.setShuffleOn(3, true); core.setParam(Int(SQP_SHUFFLE), 0.35)
    core.bpm = 132
}
var o = ExportOptions()
o.bars = bars; o.stems = stems
o.format = AudioExportFormat.allCases.first { "\($0)" == fmtName } ?? .wav24
let t0 = Date()
let urls = try Exporter.exportAudio(from: core, to: URL(fileURLWithPath: out), options: o)
print(String(format: "rendered %d file(s) in %.2fs", urls.count, Date().timeIntervalSince(t0)))
for u in urls { print("  ", u.path) }
if let midiOut { try Exporter.exportMIDI(from: core, to: URL(fileURLWithPath: midiOut), options: o); print("midi:", midiOut) }
if let songOut {
    let d = SongDocument.capture(core, title: "test")
    try d.write(to: URL(fileURLWithPath: songOut))
    let back = try SongDocument.read(from: URL(fileURLWithPath: songOut))
    let c2 = SQCore(sampleRate: 48_000); back.apply(to: c2)
    let same = (0..<2).allSatisfy { s in (0..<32).allSatisfy { c2.synthPattern(s, $0) == core.synthPattern(s, $0) } }
        && (0..<2).allSatisfy { m in (0..<32).allSatisfy { c2.drumPattern(m, $0) == core.drumPattern(m, $0) } }
        && (0..<SQCore.paramCount).allSatisfy { c2.param($0) == core.param($0) }
    print("song round-trip:", same ? "OK" : "MISMATCH")
}
// analysis of the first file
let s = core.synthPattern(0, core.currentPattern(0) < 0 ? 0 : core.currentPattern(0))
print("BL1 pattern:", (0..<16).map { s.isNote($0) ? Scales.noteNames[(s.semitone($0) % 12 + 12) % 12] + (s.flags[$0].contains(.accent) ? "!" : "") + (s.flags[$0].contains(.slide) ? "~" : "") : "-" }.joined(separator: " "))

// ---- diagnostics: one hit per drum instrument, and a synth stress sweep ----
if CommandLine.arguments.contains("--diag") {
    let names8 = ["AC","BD","SD","LT","MT","HT","RS","CP","CB","CY","OH","CH"]
    let names9 = ["AC","BD","SD","LT","MT","HT","RS","CP","CH","OH","CC","RC"]
    for m in 0..<2 {
        for inst in 1..<12 {
            let c = SQCore(sampleRate: 48_000)
            c.setParam(Int(SQP_DLY_ON), 0)
            let n = 48_000
            let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
            c.liveNote(producer: 0, sec: 2 + m, note: inst, velocity: 100)
            c.render(left: l, right: r, frames: n)
            var pk: Float = 0, e: Double = 0, zc = 0
            var last: Float = 0
            for i in 0..<n { pk = max(pk, abs(l[i])); e += Double(l[i] * l[i]); if (l[i] >= 0) != (last >= 0) { zc += 1 }; last = l[i] }
            var tail = 0; for i in stride(from: n - 1, to: 0, by: -1) where abs(l[i]) > 0.001 { tail = i; break }
            let rmsDb = 10 * log10(e / Double(n) + 1e-12)
            print(String(format: "DR%@ %@ peak=%.3f energy=%6.1fdB len=%.2fs zcr≈%5.0fHz", m == 0 ? "8" : "9", (m == 0 ? names8 : names9)[inst], pk, rmsDb, Double(tail) / 48_000, Double(zc) / 2 / (Double(tail + 1) / 48_000)))
            l.deallocate(); r.deallocate()
        }
    }
    // synth stress: max reso/cutoff/envmod/accent with slides, must stay finite and bounded
    let c = SQCore(sampleRate: 44_100)
    var p = SynthPattern()
    for i in 0..<16 { p.flags[i] = [.accent, .slide]; p.setSemitone(i, (i * 7) % 25 - 12) }
    c.setSynthPattern(0, 0, p)
    for k in [SQS_RESO, SQS_CUTOFF, SQS_ENVMOD, SQS_ACCENT, SQS_DRIVE] { c.setParam(SQP_S1 + k, 1) }
    c.setParam(Int(SQP_DIST_ON), 1); c.setParam(Part.bass1.mixParam(SQM_DIST), 1); c.setParam(Int(SQP_DIST_AMT), 1)
    c.setParam(Int(SQP_PCF_ON), 1); c.setParam(Part.bass1.mixParam(SQM_PCF), 1); c.setParam(Int(SQP_PCF_Q), 1); c.setParam(Int(SQP_PCF_AMT), 1)
    c.setParam(Int(SQP_DLY_FB), 1); c.setParam(Part.bass1.mixParam(SQM_DELAY), 1)
    c.bpm = 500
    c.play()
    let n = 44_100 * 20
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    var pk: Float = 0; var bad = false
    var off = 0
    while off < n { c.render(left: l + off, right: r + off, frames: 512); off += 512 }
    for i in 0..<n { if !l[i].isFinite { bad = true }; pk = max(pk, abs(l[i])) }
    print("stress: finite=\(!bad) peak=\(pk)")
}

// ---- FX diagnostics: compressor makeup and stereo delay ----
if CommandLine.arguments.contains("--fxtest") {
    func run(_ setup: (SQCore) -> Void, seconds: Double = 6) -> (rmsL: Double, rmsR: Double, corr: Double, gr: Float, inDb: Float, outDb: Float) {
        let c = SQCore(sampleRate: 48_000)
        var r = SplitMix(seed: 7)
        c.setDrumPattern(1, 0, PatternTools.randomGroove(&r, machine: 1, groove: .techno))
        c.setSynthPattern(0, 0, PatternTools.randomAcid(&r, scale: ScaleSetting(enabled: true, root: 9, mask: Scales.all[1].mask)))
        setup(c)
        c.play()
        let n = Int(48_000 * seconds), blk = 256
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), rr = UnsafeMutablePointer<Float>.allocate(capacity: n)
        var off = 0; var gr: Float = 0; var inDb: Float = -120; var outDb: Float = -120
        while off < n { c.render(left: l + off, right: rr + off, frames: blk); off += blk
            let s = c.status(); gr = min(gr, s.compGR); inDb = max(inDb, s.compInDb); outDb = max(outDb, s.compOutDb) }
        var sl = 0.0, sr = 0.0, slr = 0.0
        for i in n / 2..<n { sl += Double(l[i] * l[i]); sr += Double(rr[i] * rr[i]); slr += Double(l[i] * rr[i]) }
        let m = Double(n / 2)
        return ((sl / m).squareRoot(), (sr / m).squareRoot(), slr / (sl * sr).squareRoot(), gr, inDb, outDb)
    }
    func db(_ x: Double) -> String { String(format: "%6.1f dB", 20 * log10(max(x, 1e-9))) }
    let dry = run { c in c.setParam(SQP_DLY_ON, 0) }
    let comp0 = run { c in c.setParam(SQP_DLY_ON, 0); c.setParam(SQP_COMP_ON, 1); c.setParam(SQP_COMP_MASTER, 1); c.setParam(SQP_COMP_THRESH, 0.25); c.setParam(SQP_COMP_RATIO, 0.8) }
    let comp12 = run { c in c.setParam(SQP_DLY_ON, 0); c.setParam(SQP_COMP_ON, 1); c.setParam(SQP_COMP_MASTER, 1); c.setParam(SQP_COMP_THRESH, 0.25); c.setParam(SQP_COMP_RATIO, 0.8); c.setParam(SQP_COMP_MAKEUP, 0.5) }
    print("dry            rms", db(dry.rmsL))
    print("comp makeup 0  rms", db(comp0.rmsL), String(format: " GR %.1f dB  in %.1f  out %.1f", comp0.gr, comp0.inDb, comp0.outDb))
    print("comp makeup 12 rms", db(comp12.rmsL), String(format: " GR %.1f dB  in %.1f  out %.1f", comp12.gr, comp12.inDb, comp12.outDb))
    let mono = run { c in c.setParam(Part.bass1.mixParam(SQM_DELAY), 0.8); c.setParam(SQP_DLY_SPREAD, 0); c.setParam(SQP_DLY_FB, 0.6) }
    let pp = run { c in c.setParam(Part.bass1.mixParam(SQM_DELAY), 0.8); c.setParam(SQP_DLY_PINGPONG, 1); c.setParam(SQP_DLY_FB, 0.6) }
    let free = run { c in c.setParam(Part.bass1.mixParam(SQM_DELAY), 0.8); c.setParam(SQP_DLY_MODE, 1); c.setParam(SQP_DLY_FB, 0.95); c.setParam(SQP_DLY_DRIVE, 1); c.setParam(SQP_DLY_MOD, 1); c.setParam(SQP_DLY_HICUT, 0.3); c.setParam(SQP_DLY_LOWCUT, 0.6); c.setParam(SQP_DLY_DUCK, 1) }
    print(String(format: "delay normal   L/R corr %.2f", mono.corr))
    print(String(format: "delay pingpong L/R corr %.2f  rmsL %@ rmsR %@", pp.corr, db(pp.rmsL), db(pp.rmsR)))
    print(String(format: "delay extreme (free, fb .95, drive, mod, filters, duck) finite=%@ rms %@", (free.rmsL.isFinite && free.rmsR.isFinite) ? "yes" : "NO", db(free.rmsL)))
}

// ---- LFO check: square LFO at 1/4 on BL2's mixer level must gate the level beat by beat ----
if CommandLine.arguments.contains("--lfotest") {
    let c = SQCore(sampleRate: 48_000)
    var p = SynthPattern()
    for i in 0..<16 { p.flags[i] = [.slide]; p.pitch[i] = 0 }        // one sustained drone note
    c.setSynthPattern(1, 0, p)
    c.setParam(SQP_DLY_ON, 0)
    c.setParam(SQP_S2 + SQS_DECAY, 1); c.setParam(SQP_S2 + SQS_CUTOFF, 0.6)
    let b = SQP_LFO1
    c.setDiscrete(b + SQL_WAVE, 4)                                    // square
    c.setDiscrete(b + SQL_DIV, 7)                                     // 1/4
    c.setDiscrete(b + SQL_DEST, Part.bass2.mixParam(SQM_LEVEL) + 1)
    c.setParam(b + SQL_DEPTH, 1.0)
    c.bpm = 120
    c.play()
    let sr = 48_000, beat = sr / 2, n = beat * 8
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    var off = 0
    while off < n { c.render(left: l + off, right: r + off, frames: 256); off += 256 }
    var rows: [String] = []
    for q in 0..<8 {               // RMS of each half-beat window
        for h in 0..<2 {
            let s = q * beat + h * beat / 2
            var e = 0.0; for i in s..<(s + beat / 2) { e += Double(l[i] * l[i]) }
            rows.append(String(format: "%.0f", 20 * log10(max(1e-9, (e / Double(beat / 2)).squareRoot()))))
        }
    }
    print("LFO square 1/4 on BL2 level, RMS per 1/8 (dB):", rows.joined(separator: " "))
    print("lfo1 value now:", c.status().lfoVal.0)
}

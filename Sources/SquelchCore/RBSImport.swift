import Foundation
import SQDSP

/// Imports legacy ReBirth (.rbs, form RB40) song files: tempo, all 4x32 patterns + lengths, and bass synth knobs.
/// Layout notes and confidence levels: docs/REVERSE_ENGINEERING.md.
public enum RBSImport {
    public enum ImportError: Error, LocalizedError {
        case notRBS, truncated
        public var errorDescription: String? {
            switch self {
            case .notRBS: return "Not a ReBirth song file (missing CAT/RB40 header)."
            case .truncated: return "The song file is truncated or damaged."
            }
        }
    }

    public struct Report { public var title: String; public var bpm: Double; public var notes: [String] }

    static func be32(_ d: [UInt8], _ o: Int) -> Int { Int(d[o]) << 24 | Int(d[o + 1]) << 16 | Int(d[o + 2]) << 8 | Int(d[o + 3]) }

    static func chunks(_ d: [UInt8], _ start: Int, _ end: Int, into out: inout [(String, ArraySlice<UInt8>)]) {
        var o = start
        while o + 8 <= end {
            let tag = String(bytes: d[o..<o + 4], encoding: .isoLatin1) ?? "????"
            let n = be32(d, o + 4)
            let bodyEnd = min(end, o + 8 + n)
            if tag == "CAT " { chunks(d, o + 12, bodyEnd, into: &out) } else { out.append((tag, d[(o + 8)..<bodyEnd])) }
            o += 8 + n + (n & 1)
        }
    }

    @discardableResult
    public static func load(url: URL, into c: SQCore) throws -> Report {
        let d = [UInt8](try Data(contentsOf: url))
        guard d.count > 12, d[0..<4].elementsEqual("CAT ".utf8), d[8..<12].elementsEqual("RB40".utf8) else { throw ImportError.notRBS }
        var list: [(String, ArraySlice<UInt8>)] = []
        chunks(d, 12, d.count, into: &list)
        var rep = Report(title: url.deletingPathExtension().lastPathComponent, bpm: 130, notes: [])
        c.resetSong()

        var synthIndex = 0
        for (tag, body) in list {
            let b = Array(body)
            switch tag {
            case "GLOB" where b.count >= 6:
                let t = Double(be32(b, 2)) / 1000.0
                if t >= 20 && t <= 500 { c.bpm = t; rep.bpm = t }
            case "MIXR" where b.count >= 1:
                c.setParam(Int(SQP_MASTER), min(1, Float(b[0]) / 127 * 0.9))
            case "303 " where b.count >= 9 + 32 * 34 && synthIndex < 2:
                let s = synthIndex; synthIndex += 1
                let base = s == 0 ? Int(SQP_S1) : Int(SQP_S2)
                c.setShuffleOn(s, b[0] != 0)
                if b[1] < 32 { c.setCurrentPatternDirect(s, Int(b[1])) }
                let knobs: [Int] = [SQS_TUNE, SQS_CUTOFF, SQS_RESO, SQS_ENVMOD, SQS_DECAY, SQS_ACCENT]
                for (k, id) in knobs.enumerated() { c.setParam(base + Int(id), Float(min(127, b[2 + k])) / 127) }
                c.setParam(base + Int(SQS_WAVE), b[8] != 0 ? 1 : 0)
                for pat in 0..<32 {
                    let o = 9 + pat * 34
                    var p = SynthPattern()
                    p.length = b[o + 1] == 0 || b[o + 1] > 16 ? 16 : Int(b[o + 1])
                    for i in 0..<16 {
                        p.pitch[i] = min(12, b[o + 2 + i * 2])
                        p.flags[i] = StepFlags(rawValue: b[o + 3 + i * 2] & 0x1F)
                    }
                    c.setSynthPattern(s, pat, p)
                }
            case "808 ", "909 ":
                let m = tag == "808 " ? 0 : 1
                let hdr = m == 0 ? 30 : 31
                guard b.count >= hdr + 32 * 194 else { rep.notes.append("\(tag) chunk too short; skipped"); continue }
                c.setShuffleOn(2 + m, b[0] != 0)
                if b[1] < 32 { c.setCurrentPatternDirect(2 + m, Int(b[1])) }
                for pat in 0..<32 {
                    let o = hdr + pat * 194
                    var p = DrumPattern()
                    p.length = b[o + 1] == 0 || b[o + 1] > 16 ? 16 : Int(b[o + 1])
                    for st in 0..<16 { for i in 0..<12 {
                        let v = b[o + 2 + st * 12 + i]
                        p.cells[st][i] = m == 0 ? (v != 0 ? 1 : 0) : min(3, v)
                    } }
                    c.setDrumPattern(m, pat, p)
                }
            case "TRAK":
                if !rep.notes.contains(where: { $0.hasPrefix("Song") }) {
                    rep.notes.append("Song arrangement/automation tracks are not imported (format not decoded); patterns are ready in Pattern mode.")
                }
            default: break
            }
        }
        if synthIndex == 0 { throw ImportError.truncated }
        rep.notes.append("Drum, mixer and effect knob settings use Squelchbox defaults.")
        c.resetRuntime()
        return rep
    }
}

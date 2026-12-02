import Foundation
import SQDSP

/// Native song file (.sqbox): JSON, human readable, versioned.
public struct SongDocument: Codable {
    public struct SongCell: Codable { public var bar: Int; public var sec: Int; public var pat: Int }
    public struct AutoEvent: Codable { public var bar: Int; public var step: Int; public var param: Int; public var value: Int }

    public var format = "squelchbox-song"
    /// 1 = original; 2 = LFO parameters (ids 144+) are meaningful. Version-1 files keep LFO defaults on load.
    public static let currentVersion = 2
    public var version = SongDocument.currentVersion
    public var title: String = "Untitled"
    public var bpm: Double = 130
    public var params: [Float] = []
    public var synth: [[SynthPattern]] = []
    public var drums: [[DrumPattern]] = []
    public var currentPattern: [Int] = [0, 0, 0, 0]
    public var shuffleOn: [Bool] = [false, false, false, false]
    public var mute: [Bool] = [false, false, false, false]
    public var solo: [Bool] = [false, false, false, false]
    public var songMode = false
    public var songLength = 0
    public var loopOn = false, loopStart = 0, loopLength = 4
    public var scales: [ScaleSetting] = []
    public var vintage = false
    public var song: [SongCell] = []
    public var automation: [AutoEvent] = []
    public var midiMappings: [String: Int]? = nil   // "ch:cc" -> param id

    public init() {}

    public static func capture(_ c: SQCore, title: String) -> SongDocument {
        var d = SongDocument()
        d.title = title
        d.bpm = c.bpm
        d.params = (0..<SQCore.paramCount).map { c.param($0) }
        d.synth = (0..<2).map { s in (0..<32).map { c.synthPattern(s, $0) } }
        d.drums = (0..<2).map { m in (0..<32).map { c.drumPattern(m, $0) } }
        d.currentPattern = (0..<4).map { c.currentPattern($0) }
        d.shuffleOn = (0..<4).map { c.shuffleOn($0) }
        d.mute = (0..<4).map { c.mute($0) }
        d.solo = (0..<4).map { c.solo($0) }
        d.songMode = c.songMode
        d.songLength = c.songLength
        let l = c.loop; d.loopOn = l.on; d.loopStart = l.start; d.loopLength = l.length
        d.scales = [c.scale(0), c.scale(1)]
        d.vintage = c.vintage
        let lastBar = max(c.songLength, 0)
        for bar in 0..<min(SQCore.maxBars, lastBar + 1) {
            for sec in 0..<4 {
                let v = c.songPattern(bar: bar, sec: sec)
                if v != -2 { d.song.append(.init(bar: bar, sec: sec, pat: v)) }
            }
            for st in 0..<16 { for p in 0..<SQCore.paramCount {
                let v = c.automation(bar: bar, step: st, param: p)
                if v != 255 { d.automation.append(.init(bar: bar, step: st, param: p, value: v)) }
            } }
        }
        return d
    }

    public func apply(to c: SQCore) {
        c.resetSong()
        c.bpm = bpm
        let limit = version >= 2 ? SQCore.paramCount : min(SQCore.paramCount, Int(SQP_LFO1))
        for (i, v) in params.enumerated() where i < limit { c.setParam(i, v) }
        for (s, pats) in synth.prefix(2).enumerated() { for (i, p) in pats.prefix(32).enumerated() { c.setSynthPattern(s, i, p) } }
        for (m, pats) in drums.prefix(2).enumerated() { for (i, p) in pats.prefix(32).enumerated() { c.setDrumPattern(m, i, p) } }
        for (sec, p) in currentPattern.prefix(4).enumerated() { c.setCurrentPatternDirect(sec, p) }
        for (sec, v) in shuffleOn.prefix(4).enumerated() { c.setShuffleOn(sec, v) }
        for (sec, v) in mute.prefix(4).enumerated() { c.setMute(sec, v) }
        for (sec, v) in solo.prefix(4).enumerated() { c.setSolo(sec, v) }
        c.songMode = songMode
        c.songLength = songLength
        c.loop = (loopOn, loopStart, loopLength)
        for (s, sc) in scales.prefix(2).enumerated() { c.setScale(s, sc) }
        c.vintage = vintage
        for cell in song { c.setSongPattern(bar: cell.bar, sec: cell.sec, cell.pat) }
        for a in automation { c.setAutomation(bar: a.bar, step: a.step, param: a.param, a.value) }
        c.resetRuntime()
    }

    public func write(to url: URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: url, options: .atomic)
    }

    public static func read(from url: URL) throws -> SongDocument {
        try JSONDecoder().decode(SongDocument.self, from: Data(contentsOf: url))
    }
}

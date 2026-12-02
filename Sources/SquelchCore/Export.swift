import Foundation
import AVFoundation
import SQDSP

public enum AudioExportFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case wav16 = "WAV 16-bit", wav24 = "WAV 24-bit", wav32f = "WAV 32-bit float"
    case aiff16 = "AIFF 16-bit", aiff24 = "AIFF 24-bit", caf32f = "CAF 32-bit float"
    case flac24 = "FLAC 24-bit", alac24 = "Apple Lossless (M4A)", aac256 = "AAC 256 kbps (M4A)"
    public var id: String { rawValue }
    public var fileExtension: String {
        switch self {
        case .wav16, .wav24, .wav32f: return "wav"
        case .aiff16, .aiff24: return "aiff"
        case .caf32f: return "caf"
        case .flac24: return "flac"
        case .alac24, .aac256: return "m4a"
        }
    }
    var isInteger16: Bool { self == .wav16 || self == .aiff16 }
    func settings(sampleRate: Double) -> [String: Any] {
        var s: [String: Any] = [AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2]
        switch self {
        case .wav16, .wav24, .wav32f, .aiff16, .aiff24, .caf32f:
            s[AVFormatIDKey] = kAudioFormatLinearPCM
            s[AVLinearPCMBitDepthKey] = (self == .wav16 || self == .aiff16) ? 16 : (self == .wav32f || self == .caf32f ? 32 : 24)
            s[AVLinearPCMIsFloatKey] = (self == .wav32f || self == .caf32f)
            s[AVLinearPCMIsBigEndianKey] = (self == .aiff16 || self == .aiff24)
            s[AVLinearPCMIsNonInterleaved] = false
        case .flac24:
            s[AVFormatIDKey] = kAudioFormatFLAC
            s[AVEncoderBitDepthHintKey] = 24
        case .alac24:
            s[AVFormatIDKey] = kAudioFormatAppleLossless
            s[AVEncoderBitDepthHintKey] = 24
        case .aac256:
            s[AVFormatIDKey] = kAudioFormatMPEG4AAC
            s[AVEncoderBitRateKey] = 256_000
            if sampleRate > 48_000 { s[AVSampleRateKey] = 48_000.0 }
        }
        return s
    }
}

public struct ExportOptions: Sendable {
    public var format: AudioExportFormat = .wav24
    public var sampleRate: Double = 48_000
    public var bars: Int = 4                 // used in pattern mode (or when the song is empty)
    public var useSong: Bool = true          // export the song arrangement when in song mode
    public var tailSeconds: Double = 2.0
    public var stems: Bool = false
    public var normalize: Bool = false
    public init() {}
}

public enum Exporter {
    static func makeRenderCore(_ src: SQCore, sampleRate: Double, options: ExportOptions, stemMask: Int32) -> (SQCore, Int) {
        let c = src.clone(sampleRate: sampleRate)
        c.setMidiOut(notes: true, clock: false)
        sq_stem_mask(c.e, stemMask)
        var bars = max(1, options.bars)
        if c.songMode && options.useSong && c.songLength > 0 {
            bars = c.songLength
            var l = c.loop; l.on = false; c.loop = l
            c.locate(bar: 0)
        } else {
            c.songMode = false
        }
        c.play()
        return (c, bars)
    }

    static func totalFrames(bars: Int, bpm: Double, sr: Double, tail: Double) -> Int {
        let sps = sr * 60.0 / bpm / 4.0
        return Int(Double(bars * 16) * sps + tail * sr)
    }

    /// Renders the song/patterns to audio. Returns the written file URLs (one, or one per stem).
    public static func exportAudio(from src: SQCore, to url: URL, options: ExportOptions,
                                   progress: ((Double) -> Void)? = nil) throws -> [URL] {
        var jobs: [(URL, Int32)] = []
        if options.stems {
            let base = url.deletingPathExtension()
            for s in Part.allCases {
                jobs.append((URL(fileURLWithPath: base.path + "-" + s.short).appendingPathExtension(options.format.fileExtension), Int32(1 << s.rawValue)))
            }
        } else {
            jobs.append((url.pathExtension.lowercased() == options.format.fileExtension ? url : url.deletingPathExtension().appendingPathExtension(options.format.fileExtension), 0))
        }
        var written: [URL] = []
        for (j, job) in jobs.enumerated() {
            try renderOne(src, url: job.0, mask: job.1, options: options) { p in progress?((Double(j) + p) / Double(jobs.count)) }
            written.append(job.0)
        }
        return written
    }

    static func renderOne(_ src: SQCore, url: URL, mask: Int32, options: ExportOptions, progress: (Double) -> Void) throws {
        let sr = options.sampleRate
        var gain: Float = 1
        if options.normalize {
            let (c, bars) = makeRenderCore(src, sampleRate: sr, options: options, stemMask: mask)
            let total = totalFrames(bars: bars, bpm: c.bpm, sr: sr, tail: options.tailSeconds)
            var peak: Float = 0
            renderLoop(c, frames: total) { l, r, n in
                for i in 0..<n { peak = max(peak, abs(l[i]), abs(r[i])) }
            }
            if peak > 1e-6 { gain = 0.966 / peak }   // -0.3 dBFS
        }
        let (c, bars) = makeRenderCore(src, sampleRate: sr, options: options, stemMask: mask)
        let total = totalFrames(bars: bars, bpm: c.bpm, sr: sr, tail: options.tailSeconds)
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: options.format.settings(sampleRate: sr),
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        let block = 4096
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(block))!
        var done = 0
        var dither = SplitMix(seed: 0x5EED)
        let lsb: Float = options.format.isInteger16 ? 1.0 / 32768.0 : 0
        var err: Error?
        renderLoop(c, frames: total, block: block) { l, r, n in
            guard err == nil else { return }
            let L = buf.floatChannelData![0], R = buf.floatChannelData![1]
            for i in 0..<n {
                var a = l[i] * gain, b = r[i] * gain
                if lsb > 0 {
                    a += (Float.random(in: -0.5...0.5, using: &dither) + Float.random(in: -0.5...0.5, using: &dither)) * lsb
                    b += (Float.random(in: -0.5...0.5, using: &dither) + Float.random(in: -0.5...0.5, using: &dither)) * lsb
                }
                L[i] = max(-1, min(1, a)); R[i] = max(-1, min(1, b))
            }
            buf.frameLength = AVAudioFrameCount(n)
            do { try file.write(from: buf) } catch { err = error }
            done += n
            progress(Double(done) / Double(total))
        }
        if let err { throw err }
    }

    static func renderLoop(_ c: SQCore, frames: Int, block: Int = 4096, _ sink: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void) {
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var midi = [SQMidiOut](repeating: SQMidiOut(), count: 2048)
        var left = frames
        while left > 0 {
            let n = min(block, left)
            c.render(left: l, right: r, frames: n)
            _ = sq_drain_midi(c.e, &midi, 2048)   // keep the outgoing queue from filling
            sink(l, r, n)
            left -= n
        }
    }

    // MARK: - Standard MIDI File

    /// Exports the sequenced notes (exactly as the engine plays them: shuffle, slides, accents, scale lock, song arrangement).
    public static func exportMIDI(from src: SQCore, to url: URL, options: ExportOptions) throws {
        let sr = 48_000.0
        let (c, bars) = makeRenderCore(src, sampleRate: sr, options: options, stemMask: 0)
        let ppq = 480
        let sps = sr * 60.0 / c.bpm / 4.0
        let total = Int(Double(bars * 16) * sps)
        var events: [[(tick: Int, bytes: [UInt8])]] = Array(repeating: [], count: 4)
        let block = 16
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var midi = [SQMidiOut](repeating: SQMidiOut(), count: 512)
        var pos = 0
        var held: [Set<UInt16>] = Array(repeating: [], count: 4)
        while pos < total {
            let n = min(block, total - pos)
            let tick = Int((Double(pos) / sps * Double(ppq) / 4.0).rounded())
            c.render(left: l, right: r, frames: n)
            pos += n
            let got = Int(sq_drain_midi(c.e, &midi, 512))
            for k in 0..<got {
                let m = midi[k]
                let ch = Int(m.status & 0x0F)
                let track = ch < 2 ? ch : (ch == 9 ? 2 : 3)
                let isOn = m.status & 0xF0 == 0x90 && m.d2 > 0
                let key = UInt16(ch) << 8 | UInt16(m.d1)
                if isOn { held[track].insert(key) } else { held[track].remove(key) }
                events[track].append((tick, [m.status, m.d1, m.d2]))
            }
        }
        let endTick = Int(Double(total) / sps * Double(ppq) / 4.0)
        for t in 0..<4 { for key in held[t] { events[t].append((endTick, [0x80 | UInt8(key >> 8), UInt8(key & 0xFF), 0])) } }

        var data = Data("MThd".utf8)
        data.append(contentsOf: be32(6)); data.append(contentsOf: [0, 1]); data.append(contentsOf: be16(5)); data.append(contentsOf: be16(ppq))
        // tempo track
        var t0 = Data()
        t0.append(contentsOf: metaText(0x03, "Squelchbox"))
        let mpq = Int(60_000_000.0 / c.bpm)
        t0.append(contentsOf: [0x00, 0xFF, 0x51, 0x03, UInt8(mpq >> 16 & 0xFF), UInt8(mpq >> 8 & 0xFF), UInt8(mpq & 0xFF)])
        t0.append(contentsOf: [0x00, 0xFF, 0x58, 0x04, 4, 2, 24, 8])
        t0.append(contentsOf: [0x00, 0xFF, 0x2F, 0x00])
        data.append(track(t0))
        for t in 0..<4 {
            var body = Data()
            body.append(contentsOf: metaText(0x03, Part(rawValue: t)!.title.capitalized))
            var last = 0
            // note-offs before note-ons at the same tick
            let sorted = events[t].enumerated().sorted { a, b in
                if a.element.tick != b.element.tick { return a.element.tick < b.element.tick }
                let aOff = a.element.bytes[0] & 0xF0 == 0x80, bOff = b.element.bytes[0] & 0xF0 == 0x80
                if aOff != bOff { return aOff }
                return a.offset < b.offset
            }.map { $0.element }
            for ev in sorted {
                body.append(contentsOf: vlq(ev.tick - last)); last = ev.tick
                body.append(contentsOf: ev.bytes)
            }
            body.append(contentsOf: vlq(max(0, endTick - last))); body.append(contentsOf: [0xFF, 0x2F, 0x00])
            data.append(track(body))
        }
        try data.write(to: url, options: .atomic)
    }

    static func be32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    static func be16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
    static func vlq(_ v: Int) -> [UInt8] {
        var v = max(0, v); var out = [UInt8(v & 0x7F)]; v >>= 7
        while v > 0 { out.insert(UInt8(v & 0x7F) | 0x80, at: 0); v >>= 7 }
        return out
    }
    static func metaText(_ type: UInt8, _ s: String) -> [UInt8] { let b = Array(s.utf8); return [0x00, 0xFF, type] + vlq(b.count) + b }
    static func track(_ body: Data) -> Data { var d = Data("MTrk".utf8); d.append(contentsOf: be32(body.count)); d.append(body); return d }
}

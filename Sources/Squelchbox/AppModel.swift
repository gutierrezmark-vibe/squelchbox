import SwiftUI
import AppKit
import UniformTypeIdentifiers
import SquelchCore
import SQDSP

@MainActor
final class ParamBox: ObservableObject, Identifiable {
    let id: Int
    let name: String
    let def: Float
    let steps: Int
    unowned let model: AppModel
    @Published var value: Float
    init(id: Int, model: AppModel) {
        self.id = id; self.model = model
        let i = SQCore.info(id)
        name = i.name; def = i.def; steps = i.steps
        value = model.core.param(id)
    }
    func set(_ v: Float) {
        if id >= SQP_LFO1 && id < SQP_LFO1 + Int(SQ_NLFO) * SQL_STRIDE { model.objectWillChange.send() }
        let c = max(0, min(1, v))
        let q = steps > 1 ? (c * Float(steps - 1)).rounded() / Float(steps - 1) : c
        if q != value { value = q; model.core.setParam(id, q); model.dirty = true }
    }
    var discrete: Int { steps <= 1 ? (value > 0.5 ? 1 : 0) : Int((value * Float(steps - 1)).rounded()) }
    func setDiscrete(_ v: Int) { set(steps <= 1 ? Float(v) : Float(v) / Float(steps - 1)) }
    var isOn: Bool { value > 0.5 }
    func toggle() { set(isOn ? 0 : 1) }
}

@MainActor
final class Playhead: ObservableObject {
    @Published var pos = [0, 0, 0, 0]
    @Published var curPat = [0, 0, 0, 0]
    @Published var queued = [-3, -3, -3, -3]
    @Published var playing = false
    @Published var recording = false
    @Published var bar = 0
    @Published var meters = [Float](repeating: 0, count: 10)
    @Published var compGR: Float = 0
    @Published var compIn: Float = -120
    @Published var compOut: Float = -120
    @Published var compTarget = -1
    @Published var grHistory = [Float](repeating: 0, count: 120)
    @Published var inHistory = [Float](repeating: -120, count: 120)
    @Published var dlyPeak: Float = 0
    @Published var dlyMs: Float = 0
    @Published var lfo: [Float] = [0, 0]
    @Published var pcfEnv: Float = 0
    @Published var midiActivity = false
    @Published var bpm: Double = 130
}

enum Clip { case synth(SynthPattern), drum(DrumPattern) }

struct Snapshot { var synth: [[SynthPattern]]; var drums: [[DrumPattern]]; var song: [[Int]] }

@MainActor
final class AppModel: ObservableObject {
    let core: SQCore
    let audio: AudioHost
    let midi: MIDIHost
    var params: [ParamBox] = []
    let playhead = Playhead()

    @Published var focus: Part = .bass1 { didSet { midi.focusSection = focus.rawValue } }
    @Published var selected = [0, 0, 0, 0]      // user's pattern selection (-1 = off)
    @Published var editPat = [0, 0, 0, 0]       // pattern shown in the editor
    @Published var bank = [0, 0, 0, 0]
    @Published var revision = 0
    @Published var shuffleOn = [false, false, false, false]
    @Published var mute = [false, false, false, false]
    @Published var solo = [false, false, false, false]
    @Published var scales: [ScaleSetting] = [ScaleSetting(enabled: false, root: 9, mask: Scales.all[1].mask), ScaleSetting(enabled: false, root: 9, mask: Scales.all[1].mask)]
    @Published var songMode = false
    @Published var loop = (on: false, start: 0, length: 4)
    @Published var bpm: Double = 130
    @Published var songLength = 0
    @Published var selectedDrum = [1, 1]
    @Published var flamMode = false
    @Published var acid = AcidOptions()
    @Published var grooves: [PatternTools.Groove] = [.electro, .acidHouse]
    @Published var learnParam: Int? = nil
    @Published var documentURL: URL?
    @Published var title = "Untitled"
    @Published var showExport = false
    @Published var showMIDI = false
    @Published var exportProgress: Double? = nil
    @Published var message: String? = nil
    @Published var extSync = false { didSet { midi.extSync = extSync } }
    @Published var clockOut = true { didSet { core.setMidiOut(notes: notesOut, clock: clockOut) } }
    @Published var notesOut = true { didSet { core.setMidiOut(notes: notesOut, clock: clockOut) } }
    var dirty = false
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var clip: Clip?
    private var timer: Timer?
    private var tapTimes: [Date] = []

    init() {
        core = SQCore(sampleRate: 48_000)
        audio = AudioHost(core: core)
        midi = MIDIHost(core: core)
        params = (0..<SQCore.paramCount).map { ParamBox(id: $0, model: self) }
        midi.onLearned = { [weak self] p, ch, cc in
            self?.learnParam = nil
            self?.flash("Mapped \(self?.paramLabel(p) ?? "") to Ch \(ch + 1) CC \(cc)")
        }
        midi.onProgramChange = { [weak self] sec, pat in self?.select(Part(rawValue: sec)!, pat) }
        if !restoreSession() { makeStarterSong() }
        refreshFromCore()
        dirty = false
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func p(_ id: Int) -> ParamBox { params[id] }
    func paramLabel(_ id: Int) -> String {
        let sec: String
        switch id {
        case 0..<10: sec = "BL1 "
        case 10..<20: sec = "BL2 "
        case 20..<48: sec = "DR8 "
        case 48..<80: sec = "DR9 "
        case 80..<104: sec = Part(rawValue: (id - 80) / 6)!.short + " "
        case SQP_COMP_THRESH...SQP_COMP_MASTER, SQP_COMP_MAKEUP...SQP_COMP_RELEASE: sec = "Comp "
        case SQP_DLY_ON...SQP_DLY_PAN, SQP_DLY_MODE...SQP_DLY_DUCK: sec = "Delay "
        case SQP_LFO1..<SQP_LFO2: sec = "LFO1 "
        case SQP_LFO2..<(SQP_LFO1 + Int(SQ_NLFO) * SQL_STRIDE): sec = "LFO2 "
        default: sec = ""
        }
        return sec + params[id].name
    }

    // MARK: polling

    private func tick() {
        let s = core.status()
        let ph = playhead
        let pos = [Int(s.pos.0), Int(s.pos.1), Int(s.pos.2), Int(s.pos.3)]
        let cur = [Int(s.curPat.0), Int(s.curPat.1), Int(s.curPat.2), Int(s.curPat.3)]
        let q = [Int(s.queuedPat.0), Int(s.queuedPat.1), Int(s.queuedPat.2), Int(s.queuedPat.3)]
        if ph.pos != pos { ph.pos = pos }
        if ph.curPat != cur { ph.curPat = cur }
        if ph.queued != q { ph.queued = q }
        if ph.playing != (s.playing != 0) { ph.playing = s.playing != 0 }
        if ph.recording != (s.recording != 0) { ph.recording = s.recording != 0 }
        if ph.bar != Int(s.bar) { ph.bar = Int(s.bar) }
        let pk = s.peak
        ph.meters = [pk.0.0, pk.1.0, pk.2.0, pk.3.0, pk.4.0, pk.4.1, 0, 0, 0, 0]
        // compressor ballistics for display: fast attack, ~20 dB/s fall
        ph.compGR = s.compGR < ph.compGR ? s.compGR : min(0, ph.compGR + max(0.7, (s.compGR - ph.compGR) * 0.25))
        ph.compIn = s.compInDb > ph.compIn ? s.compInDb : max(-120, ph.compIn - 0.7)
        ph.compOut = s.compOutDb > ph.compOut ? s.compOutDb : max(-120, ph.compOut - 0.7)
        if ph.compTarget != Int(s.compTarget) { ph.compTarget = Int(s.compTarget) }
        ph.grHistory.removeFirst(); ph.grHistory.append(s.compGR)
        ph.inHistory.removeFirst(); ph.inHistory.append(s.compInDb)
        ph.dlyPeak = s.dlyPeak
        ph.dlyMs = s.dlyTimeMs
        let lv = [s.lfoVal.0, s.lfoVal.1]
        if lv != ph.lfo { ph.lfo = lv }
        ph.pcfEnv = s.pcfEnv
        let act = midi.releaseStaleTouches()
        if act != ph.midiActivity { ph.midiActivity = act }
        if abs(ph.bpm - s.bpm) > 0.01 { ph.bpm = s.bpm; if extSync { bpm = s.bpm } }
        // params changed by MIDI / automation
        for b in params where b.value != core.param(b.id) { b.value = core.param(b.id) }
        // song mode: follow the engine's current pattern in the selector
        if (songMode || extSync) && ph.playing {
            for i in 0..<4 where cur[i] != selected[i] && q[i] == -3 && !ph.recording {
                selected[i] = cur[i]; if cur[i] >= 0 { editPat[i] = cur[i]; bank[i] = cur[i] / 8 }
            }
        }
        if Int(s.songLen) != songLength { songLength = Int(s.songLen) }
    }

    func flash(_ m: String) {
        message = m
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in if self?.message == m { self?.message = nil } }
    }

    // MARK: sync

    func refreshFromCore() {
        for b in params { b.value = core.param(b.id) }
        for i in 0..<4 {
            let c = core.currentPattern(i)
            selected[i] = c
            editPat[i] = max(0, c); bank[i] = max(0, c) / 8
            shuffleOn[i] = core.shuffleOn(i); mute[i] = core.mute(i); solo[i] = core.solo(i)
        }
        scales = [core.scale(0), core.scale(1)]
        songMode = core.songMode
        loop = core.loop
        bpm = core.bpm
        songLength = core.songLength
        revision += 1
    }

    // MARK: transport

    func togglePlay() { playhead.playing ? stop() : play() }
    func play() { core.play() }
    func stop() { core.stop(); core.setRecord(false) }
    func toggleRecord() {
        if !songMode {
            core.stop(); core.stop()          // second stop rewinds
            setSongMode(true)
        }
        core.setRecord(!playhead.recording)
        if !playhead.playing { core.play() }
    }
    func setSongMode(_ on: Bool) {
        if on && !songMode && !playhead.playing { core.locate(bar: 0) }   // pattern-mode step count is not a song position
        core.songMode = on; songMode = on; dirty = true
    }
    func setBPM(_ v: Double) { bpm = min(500, max(20, v)); core.bpm = bpm; dirty = true }
    func tapTempo() {
        let now = Date()
        tapTimes = tapTimes.filter { now.timeIntervalSince($0) < 2.5 } + [now]
        if tapTimes.count >= 2 {
            let iv = zip(tapTimes.dropFirst(), tapTimes).map { $0.timeIntervalSince($1) }
            setBPM((60 / (iv.reduce(0, +) / Double(iv.count)) * 10).rounded() / 10)
        }
    }
    func locate(bar: Int) { core.locate(bar: max(0, bar)) ; playhead.bar = max(0, bar) }
    func setLoop(on: Bool? = nil, start: Int? = nil, length: Int? = nil) {
        var l = core.loop
        if let on { l.on = on }; if let start { l.start = max(0, start) }; if let length { l.length = max(1, length) }
        core.loop = l; loop = l; dirty = true
    }

    // MARK: patterns

    func select(_ sec: Part, _ pat: Int) {
        let i = sec.rawValue
        selected[i] = pat
        if pat >= 0 { editPat[i] = pat; bank[i] = pat / 8 }
        core.selectPattern(i, pat)
        focus = sec
    }
    func setShuffle(_ sec: Part, _ on: Bool) { shuffleOn[sec.rawValue] = on; core.setShuffleOn(sec.rawValue, on); dirty = true }
    func setMute(_ sec: Part, _ on: Bool) { mute[sec.rawValue] = on; core.setMute(sec.rawValue, on) }
    func setSolo(_ sec: Part, _ on: Bool) { solo[sec.rawValue] = on; core.setSolo(sec.rawValue, on) }

    func synthPattern(_ sec: Part) -> SynthPattern { core.synthPattern(sec.rawValue, editPat[sec.rawValue]) }
    func drumPattern(_ sec: Part) -> DrumPattern { core.drumPattern(sec.machine, editPat[sec.rawValue]) }

    private func snapshot() -> Snapshot {
        Snapshot(synth: (0..<2).map { s in (0..<32).map { core.synthPattern(s, $0) } },
                 drums: (0..<2).map { m in (0..<32).map { core.drumPattern(m, $0) } },
                 song: (0..<max(1, core.songLength + 1)).map { b in (0..<4).map { core.songPattern(bar: b, sec: $0) } })
    }
    private func restore(_ s: Snapshot) {
        for k in 0..<2 { for i in 0..<32 { core.setSynthPattern(k, i, s.synth[k][i]); core.setDrumPattern(k, i, s.drums[k][i]) } }
        for (b, row) in s.song.enumerated() { for (sec, v) in row.enumerated() { core.setSongPattern(bar: b, sec: sec, v) } }
        revision += 1
    }
    func pushUndo() { undoStack.append(snapshot()); if undoStack.count > 60 { undoStack.removeFirst() }; redoStack.removeAll(); dirty = true }
    func undo() { guard let s = undoStack.popLast() else { return }; redoStack.append(snapshot()); restore(s) }
    func redo() { guard let s = redoStack.popLast() else { return }; undoStack.append(snapshot()); restore(s) }

    func editSynth(_ sec: Part, undoable: Bool = true, _ f: (inout SynthPattern) -> Void) {
        if undoable { pushUndo() }
        var p = synthPattern(sec); f(&p)
        core.setSynthPattern(sec.rawValue, editPat[sec.rawValue], p)
        revision += 1; dirty = true
    }
    func editDrum(_ sec: Part, undoable: Bool = true, _ f: (inout DrumPattern) -> Void) {
        if undoable { pushUndo() }
        var p = drumPattern(sec); f(&p)
        core.setDrumPattern(sec.machine, editPat[sec.rawValue], p)
        revision += 1; dirty = true
    }
    func setLength(_ sec: Part, _ l: Int) {
        core.setPatternLength(sec.rawValue, editPat[sec.rawValue], max(1, min(16, l))); revision += 1; dirty = true
    }

    func copyPattern(_ sec: Part) { clip = sec.isSynth ? .synth(synthPattern(sec)) : .drum(drumPattern(sec)); flash("Copied \(sec.short) \(patName(editPat[sec.rawValue]))") }
    func pastePattern(_ sec: Part) {
        switch clip {
        case .synth(let p)? where sec.isSynth: editSynth(sec) { $0 = p }
        case .drum(let p)? where !sec.isSynth: editDrum(sec) { $0 = p }
        default: NSSound.beep()
        }
    }
    func clearPattern(_ sec: Part) { sec.isSynth ? editSynth(sec) { $0 = SynthPattern() } : editDrum(sec) { $0 = DrumPattern() } }
    func shiftPattern(_ sec: Part, right: Bool, drumOnly: Bool = false) {
        if sec.isSynth { editSynth(sec) { $0 = PatternTools.shift($0, right: right) } }
        else { let inst = drumOnly ? selectedDrum[sec.machine] : nil; editDrum(sec) { $0 = PatternTools.shift($0, right: right, instrument: inst) } }
    }

    func auditionSynth(_ sec: Part, semitone: Int) {
        guard !playhead.playing else { return }
        let base = 36 + semitone
        core.liveNote(producer: 0, sec: sec.rawValue, note: base, velocity: 90)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [core] in core.liveNote(producer: 0, sec: sec.rawValue, note: base, velocity: 0) }
    }
    func auditionDrum(_ sec: Part, _ inst: Int) { if inst > 0 { core.liveNote(producer: 0, sec: sec.rawValue, note: inst, velocity: 100) } }

    func patName(_ p: Int) -> String { p < 0 ? "OFF" : "\(["A", "B", "C", "D"][p / 8])\(p % 8 + 1)" }

    // MARK: scale + generators

    func setScale(_ s: Int, _ sc: ScaleSetting) { scales[s] = sc; core.setScale(s, sc); dirty = true }

    func randomAcid(_ sec: Part, sound: Bool) {
        var r = SplitMix()
        let s = sec.rawValue
        var sc = scales[s]
        if !sc.enabled { sc = ScaleSetting(enabled: true, root: sc.root, mask: sc.mask) }
        editSynth(sec) { $0 = PatternTools.randomAcid(&r, scale: sc, options: acid) }
        if sound { for (k, v) in PatternTools.randomAcidSound(&r) { params[sec.synthBase + k].set(v) } }
    }
    func quantizePattern(_ sec: Part) {
        let sc = scales[sec.rawValue]
        guard sc.enabled else { flash("Turn Scale Lock on to choose a scale first"); return }
        editSynth(sec) { $0 = PatternTools.quantize($0, to: sc) }
    }
    func randomGroove(_ sec: Part) {
        var r = SplitMix()
        let g = grooves[sec.machine]
        editDrum(sec) { $0 = PatternTools.randomGroove(&r, machine: sec.machine, groove: g) }
    }

    /// One-click jam: new acid lines on both synths (shared key), grooves on both drum units, matching sounds.
    func acidJam() {
        pushUndo()
        var r = SplitMix()
        let roots = [9, 2, 4, 7, 0, 5, 11]
        let root = roots.randomElement(using: &r)!
        let modes = [Scales.all[1].mask, Scales.all[3].mask, Scales.all[4].mask, Scales.all[11].mask, Scales.all[14].mask]
        let sc = ScaleSetting(enabled: true, root: root, mask: modes.randomElement(using: &r)!)
        for s in 0..<2 {
            setScale(s, sc)
            var o = acid
            if s == 1 { o.density = max(0.3, o.density - 0.3); o.octaveRate = 0.55; o.slideRate = 0.35 }
            core.setSynthPattern(s, editPat[s], PatternTools.randomAcid(&r, scale: sc, options: o))
            for (k, v) in PatternTools.randomAcidSound(&r) { params[Part(rawValue: s)!.synthBase + k].set(v) }
        }
        let g = PatternTools.Groove.allCases
        for m in 0..<2 { core.setDrumPattern(m, editPat[2 + m], PatternTools.randomGroove(&r, machine: m, groove: g.randomElement(using: &r)!)) }
        params[SQP_PCF_PAT].setDiscrete(Int.random(in: 0..<Int(SQ_NPCF), using: &r))
        params[SQP_DLY_STEPS].setDiscrete([2, 2, 3, 5, 2].randomElement(using: &r)!)
        setBPM(Double(Int.random(in: 122...140, using: &r)))
        revision += 1
        flash("Acid jam in \(Scales.noteNames[root]) \(Scales.name(for: sc.mask))")
    }

    // MARK: routing rules (one PCF user, one compressor user)

    func toggleExclusive(_ sec: Part, _ off: Int) {
        let id = sec.mixParam(off)
        let turningOn = !params[id].isOn
        if turningOn && (off == SQM_PCF || off == SQM_COMP) {
            for s in Part.allCases where s != sec { params[s.mixParam(off)].set(0) }
            if off == SQM_COMP { params[SQP_COMP_MASTER].set(0) }
        }
        params[id].set(turningOn ? 1 : 0)
        if turningOn {
            if off == SQM_PCF { params[SQP_PCF_ON].set(1) }
            if off == SQM_DIST { params[SQP_DIST_ON].set(1) }
            if off == SQM_COMP { params[SQP_COMP_ON].set(1) }
        }
    }
    func toggleMasterComp() {
        let on = !params[SQP_COMP_MASTER].isOn
        if on { for s in Part.allCases { params[s.mixParam(SQM_COMP)].set(0) }; params[SQP_COMP_ON].set(1) }
        params[SQP_COMP_MASTER].set(on ? 1 : 0)
    }

    // MARK: LFOs

    func lfoParam(_ k: Int, _ off: Int) -> Int { SQP_LFO1 + k * SQL_STRIDE + off }
    func lfoDest(_ k: Int) -> Int? { let d = params[lfoParam(k, SQL_DEST)].discrete - 1; return d >= 0 ? d : nil }
    func lfoDepth(_ k: Int) -> Float { (params[lfoParam(k, SQL_DEPTH)].value - 0.5) * 2 }
    /// LFOs routed to a parameter, as (index, bipolar depth).
    func lfoSources(for id: Int) -> [(Int, Float)] { (0..<Int(SQ_NLFO)).compactMap { lfoDest($0) == id ? ($0, lfoDepth($0)) : nil } }
    func isModulatable(_ id: Int) -> Bool { sq_param_modulatable(Int32(id)) != 0 }
    func assignLFO(_ k: Int, to id: Int) {
        params[lfoParam(k, SQL_DEST)].setDiscrete(id + 1)
        if abs(lfoDepth(k)) < 0.05 { params[lfoParam(k, SQL_DEPTH)].set(0.75) }
        flash("LFO \(k + 1) → \(paramLabel(id))")
    }
    func clearLFO(_ k: Int) { params[lfoParam(k, SQL_DEST)].setDiscrete(0) }

    // MARK: MIDI learn / automation

    func startLearn(_ id: Int) { learnParam = id; midi.learnTarget = id; flash("Move a controller to map \(paramLabel(id))…") }
    func cancelLearn() { learnParam = nil; midi.learnTarget = nil }
    func clearMapping(_ id: Int) { var m = midi.mappings; for (k, v) in m where v == id { m.removeValue(forKey: k) }; midi.mappings = m; objectWillChange.send() }
    func touch(_ id: Int, _ on: Bool) { core.touch(id, on) }
    func clearAutomation(_ id: Int?) { core.clearAutomation(param: id); dirty = true; flash(id == nil ? "All automation cleared" : "Automation cleared for \(paramLabel(id!))") }

    // MARK: song editing

    func setSongCell(bar: Int, sec: Int, _ v: Int) {
        pushUndo()
        core.setSongPattern(bar: bar, sec: sec, v)
        if v != -2 && bar + 1 > core.songLength { core.songLength = bar + 1 }
        songLength = core.songLength; revision += 1
    }
    func insertBar(at: Int) { pushUndo(); core.insertBars(at: at, count: 1); songLength = core.songLength; revision += 1 }
    func deleteBar(at: Int) { pushUndo(); core.deleteBars(at: at, count: 1); songLength = core.songLength; revision += 1 }
    func clearSong() {
        pushUndo()
        for b in 0..<SQCore.maxBars { for s in 0..<4 { core.setSongPattern(bar: b, sec: s, -2) } }
        core.clearAutomation(); core.songLength = 0; songLength = 0; revision += 1
    }
    func appendCurrentBar() {
        let b = core.songLength
        pushUndo()
        for s in 0..<4 { core.setSongPattern(bar: b, sec: s, selected[s]) }
        core.songLength = b + 1; songLength = b + 1; revision += 1
    }

    // MARK: files

    func makeStarterSong() {
        core.resetSong()
        var r = SplitMix(seed: 1997)
        let sc = ScaleSetting(enabled: true, root: 9, mask: Scales.all[1].mask)
        core.setScale(0, sc); core.setScale(1, sc)
        core.setSynthPattern(0, 0, PatternTools.randomAcid(&r, scale: sc, options: acid))
        var o = acid; o.density = 0.4; o.octaveRate = 0.55; o.slideRate = 0.35
        core.setSynthPattern(1, 0, PatternTools.randomAcid(&r, scale: sc, options: o))
        core.setDrumPattern(0, 0, PatternTools.randomGroove(&r, machine: 0, groove: .electro))
        core.setDrumPattern(1, 0, PatternTools.randomGroove(&r, machine: 1, groove: .acidHouse))
        core.setParam(Part.drum8.mixParam(SQM_LEVEL), 0.5)
        core.setShuffleOn(2, true); core.setShuffleOn(3, true); core.setParam(SQP_SHUFFLE, 0.25)
        core.bpm = 130
        title = "Untitled"; documentURL = nil
    }

    func confirmDiscard() -> Bool {
        guard dirty else { return true }
        let a = NSAlert()
        a.messageText = "Discard unsaved changes to “\(title)”?"
        a.addButton(withTitle: "Discard"); a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    func newSong() {
        guard confirmDiscard() else { return }
        stop(); core.resetSong()
        for i in 0..<4 { core.setCurrentPatternDirect(i, 0) }
        title = "Untitled"; documentURL = nil; undoStack.removeAll(); redoStack.removeAll()
        refreshFromCore(); dirty = false
    }

    func openSong() {
        guard confirmDiscard() else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: "sqbox")!, UTType(filenameExtension: "rbs")!].compactMap { $0 }
        p.allowsOtherFileTypes = true
        guard p.runModal() == .OK, let url = p.url else { return }
        open(url)
    }

    func open(_ url: URL) {
        stop()
        do {
            if url.pathExtension.lowercased() == "rbs" {
                let rep = try RBSImport.load(url: url, into: core)
                title = rep.title; documentURL = nil
                flash("Imported \(rep.title) (\(Int(rep.bpm)) BPM). " + rep.notes.joined(separator: " "))
            } else {
                let d = try SongDocument.read(from: url)
                d.apply(to: core)
                if let m = d.midiMappings, !m.isEmpty { midi.mappings = Dictionary(uniqueKeysWithValues: m.compactMap { k, v in Int(k).map { ($0, v) } }) }
                title = d.title; documentURL = url
            }
            undoStack.removeAll(); redoStack.removeAll()
            refreshFromCore(); dirty = false
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func importRBS() {
        guard confirmDiscard() else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: "rbs") ?? .data]
        p.allowsOtherFileTypes = true
        p.message = "Choose a ReBirth song (.rbs) to import"
        guard p.runModal() == .OK, let url = p.url else { return }
        open(url)
    }

    func save(as: Bool = false) {
        var url = documentURL
        if url == nil || `as` {
            let p = NSSavePanel()
            p.allowedContentTypes = [UTType(filenameExtension: "sqbox") ?? .json]
            p.nameFieldStringValue = title + ".sqbox"
            guard p.runModal() == .OK, let u = p.url else { return }
            url = u
        }
        guard let url else { return }
        var d = SongDocument.capture(core, title: url.deletingPathExtension().lastPathComponent)
        d.midiMappings = Dictionary(uniqueKeysWithValues: midi.mappings.map { (String($0.key), $0.value) })
        do { try d.write(to: url); documentURL = url; title = d.title; dirty = false; flash("Saved \(url.lastPathComponent)") }
        catch { NSAlert(error: error).runModal() }
    }

    // session autosave (restored at next launch)
    static var sessionURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Squelchbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("session.sqbox")
    }
    func saveSession() { try? SongDocument.capture(core, title: title).write(to: Self.sessionURL) }
    func restoreSession() -> Bool {
        guard let d = try? SongDocument.read(from: Self.sessionURL) else { return false }
        d.apply(to: core); title = d.title
        return true
    }

    // MARK: export

    func exportAudio(_ o: ExportOptions) {
        let p = NSSavePanel()
        p.nameFieldStringValue = title + (o.stems ? " (stems)" : "") + "." + o.format.fileExtension
        guard p.runModal() == .OK, let url = p.url else { return }
        let src = core
        exportProgress = 0
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let urls = try Exporter.exportAudio(from: src, to: url, options: o) { v in
                    Task { @MainActor in self?.exportProgress = v }
                }
                await MainActor.run {
                    self?.exportProgress = nil
                    self?.flash("Exported \(urls.count) file\(urls.count == 1 ? "" : "s")")
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
            } catch {
                await MainActor.run { self?.exportProgress = nil; NSAlert(error: error).runModal() }
            }
        }
    }

    func exportMIDI(_ o: ExportOptions) {
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: "mid") ?? .midi]
        p.nameFieldStringValue = title + ".mid"
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try Exporter.exportMIDI(from: core, to: url, options: o); flash("Exported \(url.lastPathComponent)"); NSWorkspace.shared.activateFileViewerSelecting([url]) }
        catch { NSAlert(error: error).runModal() }
    }
}

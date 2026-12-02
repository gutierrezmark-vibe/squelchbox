import SwiftUI
import AppKit
import SquelchCore
import SQDSP

// MARK: - pattern selector (banks A–D × 1–8, length, shuffle, on/off)

struct PatternSelector: View {
    let sec: Part
    @EnvironmentObject var model: AppModel
    @ObservedObject var ph: Playhead
    var body: some View {
        let i = sec.rawValue
        let color = Theme.accent(sec)
        HStack(spacing: 6) {
            LED(on: model.selected[i] >= 0, color: color, label: "ON") {
                model.select(sec, model.selected[i] >= 0 ? -1 : model.editPat[i])
            }.help("Part on/off (off = silent pattern, recorded in songs)")
            HStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { b in
                    Button { model.bank[i] = b } label: {
                        Text(["A", "B", "C", "D"][b]).font(.system(size: 10, weight: .bold))
                            .frame(width: 18, height: 18)
                            .background(RoundedRectangle(cornerRadius: 3).fill(model.bank[i] == b ? color.opacity(0.35) : Theme.panelHi))
                            .foregroundColor(model.bank[i] == b ? .white : Theme.dim)
                    }.buttonStyle(.plain)
                }
            }
            HStack(spacing: 2) {
                ForEach(0..<8, id: \.self) { n in
                    let pat = model.bank[i] * 8 + n
                    let isSel = model.selected[i] == pat
                    let isPlaying = ph.playing && ph.curPat[i] == pat
                    let isQueued = ph.queued[i] == pat
                    Button { model.select(sec, pat) } label: {
                        Text("\(n + 1)").font(.system(size: 10, weight: .bold, design: .monospaced))
                            .frame(width: 18, height: 18)
                            .background(RoundedRectangle(cornerRadius: 3).fill(isSel ? color : Theme.panelHi))
                            .foregroundColor(isSel ? .black : Theme.text)
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(isQueued ? Color.white : (isPlaying && !isSel ? color : .clear), lineWidth: 1.5))
                    }.buttonStyle(.plain)
                }
            }
            Text(model.patName(model.selected[i])).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(color).frame(width: 28)
            HStack(spacing: 2) {
                let len = model.core.patternLength(i, model.editPat[i])
                Button { model.setLength(sec, len - 1) } label: { Image(systemName: "minus").font(.system(size: 8)) }.buttonStyle(.plain)
                Text("\(len)").font(.system(size: 10, design: .monospaced)).frame(width: 16)
                Button { model.setLength(sec, len + 1) } label: { Image(systemName: "plus").font(.system(size: 8)) }.buttonStyle(.plain)
                Text("STEPS").font(.system(size: 8)).foregroundColor(Theme.dim)
            }
            .padding(.horizontal, 4).padding(.vertical, 2).background(RoundedRectangle(cornerRadius: 4).fill(Theme.panelHi))
            .id(model.revision)
            LED(on: model.shuffleOn[i], color: color, label: "SHUF") { model.setShuffle(sec, !model.shuffleOn[i]) }
        }
    }
}

// MARK: - bass line synth

struct SynthPanel: View {
    let sec: Part
    @EnvironmentObject var model: AppModel
    var body: some View {
        let color = Theme.accent(sec)
        let b = sec.synthBase
        PanelBox(title: sec.title, color: color, focused: model.focus == sec) {
            HStack(spacing: 10) {
                Text(sec.title).font(.system(size: 12, weight: .heavy)).foregroundColor(color)
                PatternSelector(sec: sec, ph: model.playhead)
                Spacer()
            }
            HStack(alignment: .top, spacing: 12) {
                SynthGrid(sec: sec, ph: model.playhead).frame(width: 34 + 16 * 26, height: 13 * 10 + 4 * 13 + 4)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        VStack(spacing: 3) {
                            WaveSwitch(box: model.p(b + SQS_WAVE), color: color)
                            Text("WAVE").font(.system(size: 9, weight: .medium)).foregroundColor(Theme.dim)
                        }
                        Knob(box: model.p(b + SQS_TUNE), label: "TUNE", color: color) { v in let s = Int((v * 24).rounded()) - 12; return s > 0 ? "+\(s)" : "\(s)" }
                        Knob(box: model.p(b + SQS_CUTOFF), label: "CUTOFF", color: color)
                        Knob(box: model.p(b + SQS_RESO), label: "RESO", color: color)
                        Knob(box: model.p(b + SQS_ENVMOD), label: "ENV MOD", color: color)
                        Knob(box: model.p(b + SQS_DECAY), label: "DECAY", color: color)
                        Knob(box: model.p(b + SQS_ACCENT), label: "ACCENT", color: color)
                        Knob(box: model.p(b + SQS_DRIVE), label: "DRIVE", color: color)
                    }
                    ScaleRow(sec: sec)
                    HStack(spacing: 4) {
                        Chip(label: "🎲 ACID PATCH", help: "New acid line in the scale + new sound settings", color: color) { model.randomAcid(sec, sound: true) }
                        Chip(label: "ACID LINE", help: "New acid line in the scale (keeps the sound)") { model.randomAcid(sec, sound: false) }
                        Chip(label: "MUTATE", help: "Alter: reshuffle the existing pitches and switches") { var r = SplitMix(); model.editSynth(sec) { $0 = PatternTools.alter($0, &r, pitches: true, switches: true) } }
                        Menu {
                            Button("Random Pattern") { var r = SplitMix(); let sc = model.scales[sec.rawValue]; model.editSynth(sec) { $0 = PatternTools.randomPattern(&r, scale: sc.enabled ? sc : nil) } }
                            Button("Random Pitches") { var r = SplitMix(); let sc = model.scales[sec.rawValue]; model.editSynth(sec) { $0 = PatternTools.randomPitches($0, &r, scale: sc.enabled ? sc : nil) } }
                            Button("Random Accents/Slides/Octaves") { var r = SplitMix(); model.editSynth(sec) { $0 = PatternTools.randomAccentsEtc($0, &r) } }
                            Divider()
                            Button("Alter Pitches") { var r = SplitMix(); model.editSynth(sec) { $0 = PatternTools.alter($0, &r, pitches: true, switches: false) } }
                            Button("Alter Accents/Slides") { var r = SplitMix(); model.editSynth(sec) { $0 = PatternTools.alter($0, &r, pitches: false, switches: true) } }
                        } label: { Text("MORE").font(.system(size: 10, weight: .semibold)) }
                            .menuStyle(.borderlessButton).fixedSize()
                        Spacer().frame(width: 6)
                        Chip(label: "−1", help: "Transpose down a semitone") { let sc = model.scales[sec.rawValue]; model.editSynth(sec) { $0 = PatternTools.transpose($0, by: -1, scale: sc.enabled ? sc : nil) } }
                        Chip(label: "+1", help: "Transpose up a semitone") { let sc = model.scales[sec.rawValue]; model.editSynth(sec) { $0 = PatternTools.transpose($0, by: 1, scale: sc.enabled ? sc : nil) } }
                        Chip(label: "◀", help: "Shift pattern left") { model.shiftPattern(sec, right: false) }
                        Chip(label: "▶", help: "Shift pattern right") { model.shiftPattern(sec, right: true) }
                        Chip(label: "COPY") { model.copyPattern(sec) }
                        Chip(label: "PASTE") { model.pastePattern(sec) }
                        Chip(label: "CLEAR") { model.clearPattern(sec) }
                    }
                }
            }
        }
        .onTapGesture { model.focus = sec }
    }
}

struct WaveSwitch: View {
    @ObservedObject var box: ParamBox
    var color: Color
    var body: some View {
        Button { box.toggle() } label: {
            HStack(spacing: 0) {
                waveIcon(saw: true).frame(width: 18, height: 26).background(box.isOn ? Color.clear : color.opacity(0.35))
                waveIcon(saw: false).frame(width: 18, height: 26).background(box.isOn ? color.opacity(0.35) : Color.clear)
            }
            .background(Theme.panelHi).cornerRadius(4)
        }
        .buttonStyle(.plain).help("Saw / Square").contextMenu { ParamMenu(id: box.id) }
    }
    func waveIcon(saw: Bool) -> some View {
        Canvas { ctx, size in
            var p = Path()
            let w = size.width, h = size.height
            if saw { p.move(to: CGPoint(x: 3, y: h * 0.7)); p.addLine(to: CGPoint(x: w / 2, y: h * 0.3)); p.addLine(to: CGPoint(x: w / 2, y: h * 0.7)); p.addLine(to: CGPoint(x: w - 3, y: h * 0.3)) }
            else { p.move(to: CGPoint(x: 3, y: h * 0.7)); p.addLine(to: CGPoint(x: 3, y: h * 0.3)); p.addLine(to: CGPoint(x: w / 2, y: h * 0.3)); p.addLine(to: CGPoint(x: w / 2, y: h * 0.7)); p.addLine(to: CGPoint(x: w - 3, y: h * 0.7)) }
            ctx.stroke(p, with: .color(.white.opacity(0.85)), lineWidth: 1.3)
        }
    }
}

struct ScaleRow: View {
    let sec: Part
    @EnvironmentObject var model: AppModel
    var body: some View {
        let s = sec.rawValue
        let sc = model.scales[s]
        let color = Theme.accent(sec)
        HStack(spacing: 6) {
            LED(on: sc.enabled, color: color, label: "SCALE LOCK") { var n = sc; n.enabled.toggle(); model.setScale(s, n) }
                .help("Quantize playback, live MIDI input and generators to the scale")
            Picker("", selection: Binding(get: { sc.root }, set: { var n = sc; n.root = $0; model.setScale(s, n) })) {
                ForEach(0..<12, id: \.self) { Text(Scales.noteNames[$0]).tag($0) }
            }.frame(width: 58).labelsHidden()
            Picker("", selection: Binding(get: { sc.mask }, set: { var n = sc; n.mask = $0; model.setScale(s, n) })) {
                ForEach(Scales.all, id: \.mask) { Text($0.name).tag($0.mask) }
                if !Scales.all.contains(where: { $0.mask == sc.mask }) { Text("Custom").tag(sc.mask) }
            }.frame(width: 150).labelsHidden()
            Chip(label: "QUANTIZE", help: "Snap the pattern's notes to the scale") { model.quantizePattern(sec) }
            Spacer()
        }
        .controlSize(.small)
    }
}

/// Piano-roll style step editor: 13 pitch rows (C..C) + Down/Up/Accent/Slide switch rows.
struct SynthGrid: View {
    let sec: Part
    @EnvironmentObject var model: AppModel
    @ObservedObject var ph: Playhead
    @StateObject private var paint = Box<(row: Int, value: Bool)?>(nil)
    @StateObject private var lastCell = Box<(Int, Int)?>(nil)

    let labelW: CGFloat = 34, cellW: CGFloat = 26, cellH: CGFloat = 10, swH: CGFloat = 13
    let swNames = ["DOWN", "UP", "ACC", "SLIDE"]
    let swFlags: [StepFlags] = [.down, .up, .accent, .slide]

    var body: some View {
        let p = model.synthPattern(sec)
        let color = Theme.accent(sec)
        let sc = model.scales[sec.rawValue]
        let i = sec.rawValue
        let playingHere = ph.playing && ph.curPat[i] == model.editPat[i]
        let step = ph.pos[i]
        let _ = model.revision
        Canvas { ctx, size in
            let gridTop: CGFloat = 0
            let swTop = 13 * cellH + 4
            // rows
            for r in 0..<13 {
                let semi = 12 - r
                let y = gridTop + CGFloat(r) * cellH
                let black = [1, 3, 6, 8, 10].contains(semi % 12)
                let inScale = !sc.enabled || sc.contains(semi)
                let rowRect = CGRect(x: labelW, y: y, width: cellW * 16, height: cellH)
                ctx.fill(Path(rowRect), with: .color(black ? Color.black.opacity(0.35) : Color.white.opacity(0.03)))
                if sc.enabled && inScale { ctx.fill(Path(rowRect), with: .color(color.opacity(0.06))) }
                ctx.draw(Text(Scales.noteNames[semi % 12] + (semi == 12 ? "'" : "")).font(.system(size: 7, design: .monospaced)).foregroundColor(inScale ? Theme.text : Theme.dim.opacity(0.5)),
                         at: CGPoint(x: labelW - 12, y: y + cellH / 2))
            }
            for (k, n) in swNames.enumerated() {
                ctx.draw(Text(n).font(.system(size: 7, weight: .semibold)).foregroundColor(Theme.dim), at: CGPoint(x: labelW / 2 - 1, y: swTop + CGFloat(k) * swH + swH / 2))
            }
            // columns
            for s in 0..<16 {
                let x = labelW + CGFloat(s) * cellW
                let active = s < p.length
                if s % 4 == 0 { ctx.fill(Path(CGRect(x: x, y: 0, width: 0.7, height: swTop + 4 * swH)), with: .color(Color.white.opacity(0.18))) }
                if playingHere && s == step { ctx.fill(Path(CGRect(x: x, y: 0, width: cellW, height: swTop + 4 * swH)), with: .color(Color.white.opacity(0.10))) }
                if !active { ctx.fill(Path(CGRect(x: x, y: 0, width: cellW, height: swTop + 4 * swH)), with: .color(Color.black.opacity(0.45))) }
                // note
                let note = p.isNote(s)
                let r = 12 - Int(p.pitch[s])
                let rect = CGRect(x: x + 2, y: CGFloat(r) * cellH + 1, width: cellW - 4, height: cellH - 2)
                if note {
                    // slide tie to next column
                    if p.flags[s].contains(.slide) && s < 15 {
                        ctx.fill(Path(CGRect(x: x + cellW / 2, y: CGFloat(r) * cellH + cellH / 2 - 1, width: cellW, height: 2)), with: .color(color.opacity(0.6)))
                    }
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(p.flags[s].contains(.accent) ? Color.white : color))
                    let up = p.flags[s].contains(.up) && !p.flags[s].contains(.down), dn = p.flags[s].contains(.down) && !p.flags[s].contains(.up)
                    if up || dn { ctx.draw(Text(up ? "▲" : "▼").font(.system(size: 6)).foregroundColor(.black), at: CGPoint(x: rect.midX, y: rect.midY)) }
                } else {
                    ctx.stroke(Path(roundedRect: rect, cornerRadius: 2), with: .color(color.opacity(0.35)), lineWidth: 0.8)
                }
                // switch rows
                for (k, f) in swFlags.enumerated() {
                    let on = p.flags[s].contains(f)
                    let rr = CGRect(x: x + 4, y: swTop + CGFloat(k) * swH + 2, width: cellW - 8, height: swH - 4)
                    ctx.fill(Path(roundedRect: rr, cornerRadius: 2), with: .color(on ? (k == 2 ? Color.white : color.opacity(0.85)) : Color.white.opacity(0.07)))
                }
                ctx.draw(Text("\(s + 1)").font(.system(size: 6, design: .monospaced)).foregroundColor(Theme.dim), at: CGPoint(x: x + cellW / 2, y: swTop - 2))
            }
            _ = size
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in handle(g.location, began: paint.v == nil) }
            .onEnded { _ in paint.v = nil; lastCell.v = nil })
        .onTapGesture { model.focus = sec }
    }

    private func handle(_ pt: CGPoint, began: Bool) {
        let s = Int((pt.x - labelW) / cellW)
        guard s >= 0, s < 16 else { return }
        let swTop = 13 * cellH + 4
        model.focus = sec
        if pt.y < 13 * cellH {
            let r = max(0, min(12, Int(pt.y / cellH)))
            let pitch = 12 - r
            if let lc = lastCell.v, lc == (s, r) { return }
            lastCell.v = (s, r)
            let p = model.synthPattern(sec)
            if began {
                let turnOff = p.isNote(s) && Int(p.pitch[s]) == pitch
                paint.v = (-1, !turnOff)
                model.pushUndo()
            }
            let on = paint.v?.value ?? true
            model.editSynth(sec, undoable: false) { q in
                if on { q.pitch[s] = UInt8(pitch); q.flags[s].remove(.rest) } else { q.flags[s].insert(.rest) }
            }
            if on { model.auditionSynth(sec, semitone: model.synthPattern(sec).semitone(s)) }
        } else if pt.y >= swTop {
            let k = Int((pt.y - swTop) / swH)
            guard k >= 0, k < 4 else { return }
            if let lc = lastCell.v, lc == (s, 100 + k) { return }
            lastCell.v = (s, 100 + k)
            let f = swFlags[k]
            if began { paint.v = (k, !model.synthPattern(sec).flags[s].contains(f)); model.pushUndo() }
            guard let pv = paint.v, pv.row == k else { return }
            model.editSynth(sec, undoable: false) { q in if pv.value { q.flags[s].insert(f) } else { q.flags[s].remove(f) } }
        }
    }
}

// MARK: - drum units

struct DrumInfo {
    static let names8 = ["ACCENT", "BASS DRUM", "SNARE", "LOW TOM", "MID TOM", "HI TOM", "RIM SHOT", "CLAP", "COWBELL", "CYMBAL", "OPEN HAT", "CLOSED HAT"]
    static let alt8: [Int: String] = [3: "LOW CONGA", 4: "MID CONGA", 5: "HI CONGA", 6: "CLAVES", 7: "MARACAS"]
    static let names9 = ["ACCENT", "BASS DRUM", "SNARE", "LOW TOM", "MID TOM", "HI TOM", "RIM SHOT", "CLAP", "CLOSED HAT", "OPEN HAT", "CRASH", "RIDE"]
}

struct DrumPanel: View {
    let sec: Part
    @EnvironmentObject var model: AppModel
    var body: some View {
        let color = Theme.accent(sec)
        PanelBox(title: sec.title, color: color, focused: model.focus == sec) {
            HStack(spacing: 10) {
                Text(sec.title).font(.system(size: 12, weight: .heavy)).foregroundColor(color)
                PatternSelector(sec: sec, ph: model.playhead)
                Spacer()
            }
            HStack(alignment: .top, spacing: 12) {
                DrumGrid(sec: sec, ph: model.playhead).frame(width: 74 + 16 * 26, height: 12 * 14)
                VStack(alignment: .leading, spacing: 8) {
                    if sec == .drum8 { Drum8Knobs(color: color) } else { Drum9Knobs(color: color) }
                    DrumButtons(sec: sec)
                }
            }
        }
        .onTapGesture { model.focus = sec }
    }
}

struct DrumButtons: View {
    let sec: Part
    @EnvironmentObject var model: AppModel
    var body: some View {
        let color = Theme.accent(sec)
        let m = sec.machine
        HStack(spacing: 4) {
            Picker("", selection: Binding(get: { model.grooves[m] }, set: { model.grooves[m] = $0 })) {
                ForEach(PatternTools.Groove.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().frame(width: 100).controlSize(.small)
            Chip(label: "🎲 GROOVE", help: "Generate a full pattern in this style", color: color) { model.randomGroove(sec) }
            Chip(label: "RND DRUM", help: "Randomize the selected instrument row") { var r = SplitMix(); let inst = model.selectedDrum[m]; model.editDrum(sec) { $0 = PatternTools.randomDrum($0, &r, instrument: inst, machine: m) } }
            Chip(label: "MUTATE", help: "Alter: reshuffle all rows") { var r = SplitMix(); model.editDrum(sec) { $0 = PatternTools.alterDrum($0, &r, instrument: nil) } }
            Chip(label: "◀", help: "Shift pattern left (⌥: selected drum only)") { model.shiftPattern(sec, right: false, drumOnly: NSEvent.modifierFlags.contains(.option)) }
            Chip(label: "▶", help: "Shift pattern right (⌥: selected drum only)") { model.shiftPattern(sec, right: true, drumOnly: NSEvent.modifierFlags.contains(.option)) }
            Chip(label: "COPY") { model.copyPattern(sec) }
            Chip(label: "PASTE") { model.pastePattern(sec) }
            Chip(label: "CLEAR") { model.clearPattern(sec) }
            if sec == .drum9 { LED(on: model.flamMode, color: color, label: "FLAM") { model.flamMode.toggle() }.help("Clicks enter flams (or ⌥-click)") }
        }
    }
}

struct KnobGroup<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 3) {
            Text(title).font(.system(size: 8, weight: .bold)).foregroundColor(Theme.dim)
            HStack(spacing: 4) { content }
        }
        .padding(4).background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.18)))
    }
}

struct Drum8Knobs: View {
    var color: Color
    @EnvironmentObject var model: AppModel
    var body: some View {
        let k: CGFloat = 24
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                KnobGroup(title: "AC") { Knob(box: model.p(SQP8_AC), label: "LVL", size: k, color: color) }
                KnobGroup(title: "BD") { Knob(box: model.p(SQP8_BD_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP8_BD_TONE), label: "TONE", size: k, color: color); Knob(box: model.p(SQP8_BD_DECAY), label: "DEC", size: k, color: color) }
                KnobGroup(title: "SD") { Knob(box: model.p(SQP8_SD_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP8_SD_TONE), label: "TONE", size: k, color: color); Knob(box: model.p(SQP8_SD_SNAPPY), label: "SNAP", size: k, color: color) }
                KnobGroup(title: "LT/LC") { Knob(box: model.p(SQP8_LT_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP8_LT_TUNE), label: "TUNE", size: k, color: color) }
                KnobGroup(title: "MT/MC") { Knob(box: model.p(SQP8_MT_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP8_MT_TUNE), label: "TUNE", size: k, color: color) }
                KnobGroup(title: "HT/HC") { Knob(box: model.p(SQP8_HT_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP8_HT_TUNE), label: "TUNE", size: k, color: color) }
            }
            HStack(spacing: 6) {
                KnobGroup(title: "RS/CL") { Knob(box: model.p(SQP8_RS_LVL), label: "LVL", size: k, color: color) }
                KnobGroup(title: "CP/MA") { Knob(box: model.p(SQP8_CP_LVL), label: "LVL", size: k, color: color) }
                KnobGroup(title: "CB") { Knob(box: model.p(SQP8_CB_LVL), label: "LVL", size: k, color: color) }
                KnobGroup(title: "CY") { Knob(box: model.p(SQP8_CY_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP8_CY_TONE), label: "TONE", size: k, color: color); Knob(box: model.p(SQP8_CY_DECAY), label: "DEC", size: k, color: color) }
                KnobGroup(title: "OH") { Knob(box: model.p(SQP8_OH_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP8_OH_DECAY), label: "DEC", size: k, color: color) }
                KnobGroup(title: "CH") { Knob(box: model.p(SQP8_CH_LVL), label: "LVL", size: k, color: color) }
                VStack(alignment: .leading, spacing: 3) {
                    ParamLED(box: model.p(SQP8_SW_TOM), color: color, label: "CONGAS")
                    ParamLED(box: model.p(SQP8_SW_RS), color: color, label: "CLAVES")
                    ParamLED(box: model.p(SQP8_SW_CP), color: color, label: "MARACAS")
                }
            }
        }
    }
}

struct Drum9Knobs: View {
    var color: Color
    @EnvironmentObject var model: AppModel
    var body: some View {
        let k: CGFloat = 24
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                KnobGroup(title: "AC") { Knob(box: model.p(SQP9_AC), label: "LVL", size: k, color: color) }
                KnobGroup(title: "BD") { Knob(box: model.p(SQP9_BD_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP9_BD_TUNE), label: "TUNE", size: k, color: color); Knob(box: model.p(SQP9_BD_ATTACK), label: "ATK", size: k, color: color); Knob(box: model.p(SQP9_BD_DECAY), label: "DEC", size: k, color: color) }
                KnobGroup(title: "SD") { Knob(box: model.p(SQP9_SD_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP9_SD_TUNE), label: "TUNE", size: k, color: color); Knob(box: model.p(SQP9_SD_TONE), label: "TONE", size: k, color: color); Knob(box: model.p(SQP9_SD_SNAPPY), label: "SNAP", size: k, color: color) }
                KnobGroup(title: "FLAM") { Knob(box: model.p(SQP9_FLAM), label: "WIDTH", size: k, color: color) }
            }
            HStack(spacing: 6) {
                KnobGroup(title: "LT") { Knob(box: model.p(SQP9_LT_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP9_LT_TUNE), label: "TUNE", size: k, color: color); Knob(box: model.p(SQP9_LT_DECAY), label: "DEC", size: k, color: color) }
                KnobGroup(title: "MT") { Knob(box: model.p(SQP9_MT_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP9_MT_TUNE), label: "TUNE", size: k, color: color); Knob(box: model.p(SQP9_MT_DECAY), label: "DEC", size: k, color: color) }
                KnobGroup(title: "HT") { Knob(box: model.p(SQP9_HT_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP9_HT_TUNE), label: "TUNE", size: k, color: color); Knob(box: model.p(SQP9_HT_DECAY), label: "DEC", size: k, color: color) }
                KnobGroup(title: "RS·CP") { Knob(box: model.p(SQP9_RS_LVL), label: "RS", size: k, color: color); Knob(box: model.p(SQP9_CP_LVL), label: "CP", size: k, color: color) }
            }
            HStack(spacing: 6) {
                KnobGroup(title: "HATS") { Knob(box: model.p(SQP9_HH_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP9_CH_DECAY), label: "CH DEC", size: k, color: color); Knob(box: model.p(SQP9_OH_DECAY), label: "OH DEC", size: k, color: color) }
                KnobGroup(title: "CRASH") { Knob(box: model.p(SQP9_CC_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP9_CC_TUNE), label: "TUNE", size: k, color: color) }
                KnobGroup(title: "RIDE") { Knob(box: model.p(SQP9_RC_LVL), label: "LVL", size: k, color: color); Knob(box: model.p(SQP9_RC_TUNE), label: "TUNE", size: k, color: color) }
            }
        }
    }
}

struct DrumGrid: View {
    let sec: Part
    @EnvironmentObject var model: AppModel
    @ObservedObject var ph: Playhead
    @StateObject private var paintValue = Box<UInt8?>(nil)
    @StateObject private var lastCell = Box<(Int, Int)?>(nil)
    let labelW: CGFloat = 74, cellW: CGFloat = 26, cellH: CGFloat = 14

    func name(_ i: Int) -> String {
        if sec == .drum9 { return DrumInfo.names9[i] }
        let tom = model.p(SQP8_SW_TOM).isOn, rs = model.p(SQP8_SW_RS).isOn, cp = model.p(SQP8_SW_CP).isOn
        if (3...5).contains(i) && tom { return DrumInfo.alt8[i]! }
        if i == 6 && rs { return DrumInfo.alt8[6]! }
        if i == 7 && cp { return DrumInfo.alt8[7]! }
        return DrumInfo.names8[i]
    }

    var body: some View {
        let p = model.drumPattern(sec)
        let color = Theme.accent(sec)
        let i = sec.rawValue
        let playingHere = ph.playing && ph.curPat[i] == model.editPat[i]
        let step = ph.pos[i]
        let selInst = model.selectedDrum[sec.machine]
        let names = (0..<12).map { name($0) }
        let _ = model.revision
        Canvas { ctx, _ in
            for r in 0..<12 {
                let y = CGFloat(r) * cellH
                let sel = r == selInst
                ctx.fill(Path(CGRect(x: 0, y: y, width: labelW - 4, height: cellH - 1)), with: .color(sel ? color.opacity(0.25) : Color.white.opacity(0.03)))
                ctx.draw(Text(names[r]).font(.system(size: 8, weight: r == 0 ? .heavy : .semibold)).foregroundColor(sel ? .white : Theme.text),
                         at: CGPoint(x: 4, y: y + cellH / 2), anchor: .leading)
                for s in 0..<16 {
                    let x = labelW + CGFloat(s) * cellW
                    let v = p.cells[s][r]
                    let rect = CGRect(x: x + 2, y: y + 2, width: cellW - 4, height: cellH - 4)
                    let base = s % 4 == 0 ? Color.white.opacity(0.10) : Color.white.opacity(0.05)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(base))
                    if v > 0 {
                        let c: Color = r == 0 ? .white : (v == 2 ? .white : color)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(c.opacity(v == 2 ? 0.95 : 0.9)))
                        if v == 3 { ctx.draw(Text("F").font(.system(size: 7, weight: .bold)).foregroundColor(.black), at: CGPoint(x: rect.midX, y: rect.midY)) }
                        if v == 2 { ctx.stroke(Path(roundedRect: rect, cornerRadius: 2), with: .color(color), lineWidth: 1.5) }
                    }
                }
            }
            for s in 0..<16 {
                let x = labelW + CGFloat(s) * cellW
                if s >= p.length { ctx.fill(Path(CGRect(x: x, y: 0, width: cellW, height: 12 * cellH)), with: .color(Color.black.opacity(0.5))) }
                if playingHere && s == step { ctx.fill(Path(CGRect(x: x, y: 0, width: cellW, height: 12 * cellH)), with: .color(Color.white.opacity(0.12))) }
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in handle(g.location, began: paintValue.v == nil) }
            .onEnded { _ in paintValue.v = nil; lastCell.v = nil })
    }

    private func handle(_ pt: CGPoint, began: Bool) {
        let r = Int(pt.y / cellH)
        guard r >= 0, r < 12 else { return }
        model.focus = sec
        if pt.x < labelW {
            if began { model.selectedDrum[sec.machine] = r; model.auditionDrum(sec, r); paintValue.v = 255 }
            return
        }
        let s = Int((pt.x - labelW) / cellW)
        guard s >= 0, s < 16 else { return }
        if let lc = lastCell.v, lc == (s, r) { return }
        lastCell.v = (s, r)
        let cur = model.drumPattern(sec).cells[s][r]
        if began {
            let mods = NSEvent.modifierFlags
            var v: UInt8 = 1
            if sec == .drum9 && r > 0 {
                if mods.contains(.shift) { v = 2 }
                if mods.contains(.option) || model.flamMode { v = 3 }
            }
            paintValue.v = cur == v ? 0 : v
            model.pushUndo()
            model.selectedDrum[sec.machine] = r
        }
        guard let v = paintValue.v, v != 255 else { return }
        model.editDrum(sec, undoable: false) { $0.cells[s][r] = v }
        if v > 0 && !model.playhead.playing { model.auditionDrum(sec, r) }
    }
}

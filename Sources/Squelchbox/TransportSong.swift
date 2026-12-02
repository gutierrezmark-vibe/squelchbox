import SwiftUI
import SquelchCore
import SQDSP

struct TransportBar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ph: Playhead
    @StateObject private var bpmDrag = Box<Double?>(nil)
    var body: some View {
        HStack(spacing: 12) {
            Text("SQUELCHBOX").font(.system(size: 15, weight: .black, design: .rounded))
                .foregroundStyle(LinearGradient(colors: [Theme.accent(.bass1), Theme.accent(.bass2)], startPoint: .leading, endPoint: .trailing))
            HStack(spacing: 4) {
                TButton(symbol: "play.fill", on: ph.playing, color: .green) { model.play() }.keyboardShortcut(.space, modifiers: [])
                TButton(symbol: "stop.fill", on: false, color: .white) { model.stop() }
                TButton(symbol: "record.circle", on: ph.recording, color: Theme.rec) { model.toggleRecord() }.help("Record pattern changes and knob moves into the song")
            }
            Picker("", selection: Binding(get: { model.songMode }, set: { model.setSongMode($0) })) {
                Text("PATTERN").tag(false); Text("SONG").tag(true)
            }.pickerStyle(.segmented).frame(width: 150).labelsHidden()
            // tempo
            VStack(spacing: 0) {
                Text(String(format: "%.1f", model.extSync ? ph.bpm : model.bpm))
                    .font(.system(size: 18, weight: .bold, design: .monospaced)).foregroundColor(model.extSync ? .orange : Theme.text)
                    .gesture(DragGesture(minimumDistance: 1).onChanged { g in
                        if bpmDrag.v == nil { bpmDrag.v = model.bpm }
                        let fine = NSEvent.modifierFlags.contains(.option) ? 0.1 : 1.0
                        model.setBPM(((bpmDrag.v! - g.translation.height * 0.25 * fine) * 10).rounded() / 10)
                    }.onEnded { _ in bpmDrag.v = nil })
                    .help("Drag to change tempo (⌥ for fine)")
                Text(model.extSync ? "MIDI CLOCK" : "BPM").font(.system(size: 7, weight: .bold)).foregroundColor(Theme.dim)
            }
            .frame(width: 70).padding(.vertical, 2).background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.5)))
            Chip(label: "TAP", help: "Tap tempo") { model.tapTempo() }
            Knob(box: model.p(SQP_SHUFFLE), label: "SHUFFLE", size: 28, color: Theme.fx)
            // position
            HStack(spacing: 4) {
                Button { model.locate(bar: ph.bar - 10) } label: { Image(systemName: "backward.fill") }.buttonStyle(.plain)
                Button { model.locate(bar: ph.bar - 1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain)
                VStack(spacing: 0) {
                    Text(String(format: "%03d", ph.bar + 1)).font(.system(size: 16, weight: .bold, design: .monospaced))
                    Text("BAR").font(.system(size: 7, weight: .bold)).foregroundColor(Theme.dim)
                }.frame(width: 44)
                Button { model.locate(bar: ph.bar + 1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.plain)
                Button { model.locate(bar: ph.bar + 10) } label: { Image(systemName: "forward.fill") }.buttonStyle(.plain)
            }
            .font(.system(size: 10)).foregroundColor(Theme.text)
            .padding(.horizontal, 6).padding(.vertical, 2).background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.5)))
            .opacity(model.songMode ? 1 : 0.4)
            // loop
            HStack(spacing: 4) {
                LED(on: model.loop.on, color: .green, label: "LOOP") { model.setLoop(on: !model.loop.on) }
                StepperField(label: "START", value: model.loop.start + 1) { model.setLoop(start: $0 - 1) }
                StepperField(label: "LEN", value: model.loop.length) { model.setLoop(length: $0) }
            }.opacity(model.songMode ? 1 : 0.4)
            Spacer()
            if let m = model.message { Text(m).font(.system(size: 10)).foregroundColor(Theme.fx).lineLimit(1).truncationMode(.tail).frame(maxWidth: 300) }
            if let p = model.exportProgress { ProgressView(value: p).frame(width: 80) }
            Button { model.acidJam() } label: {
                Text("🎲 ACID JAM").font(.system(size: 11, weight: .black))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [Theme.accent(.bass1), Theme.accent(.drum9)], startPoint: .leading, endPoint: .trailing)))
                    .foregroundColor(.black)
            }.buttonStyle(.plain).help("New key, acid lines, drum grooves and sounds — instantly")
            HStack(spacing: 4) {
                Circle().fill(ph.midiActivity ? Color.green : Color.black.opacity(0.6)).frame(width: 8, height: 8)
                Text("MIDI").font(.system(size: 8, weight: .bold)).foregroundColor(Theme.dim)
            }
            .onTapGesture { model.showMIDI = true }
            Chip(label: "MIDI…") { model.showMIDI = true }
            Chip(label: "EXPORT…", color: Theme.fx) { model.showExport = true }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Theme.panel)
    }
}

struct TButton: View {
    var symbol: String; var on: Bool; var color: Color; var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .bold))
                .frame(width: 34, height: 26)
                .background(RoundedRectangle(cornerRadius: 5).fill(on ? color.opacity(0.85) : Theme.panelHi))
                .foregroundColor(on ? .black : color)
        }.buttonStyle(.plain)
    }
}

struct StepperField: View {
    var label: String; var value: Int; var set: (Int) -> Void
    var body: some View {
        HStack(spacing: 2) {
            Button { set(max(1, value - 1)) } label: { Image(systemName: "minus").font(.system(size: 7)) }.buttonStyle(.plain)
            VStack(spacing: 0) {
                Text("\(value)").font(.system(size: 10, weight: .bold, design: .monospaced))
                Text(label).font(.system(size: 6, weight: .bold)).foregroundColor(Theme.dim)
            }.frame(width: 26)
            Button { set(value + 1) } label: { Image(systemName: "plus").font(.system(size: 7)) }.buttonStyle(.plain)
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 4).fill(Theme.panelHi))
    }
}

/// Song arranger: bars × sections. Click = place the section's selected pattern, ⌥-click = clear, right-click = menu.
struct SongArranger: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ph: Playhead
    let cellW: CGFloat = 30, cellH: CGFloat = 20
    var body: some View {
        let bars = max(model.songLength + 16, 32)
        let _ = model.revision
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("SONG").font(.system(size: 11, weight: .heavy)).foregroundColor(Theme.fx)
                Text("\(model.songLength) bars").font(.system(size: 10, design: .monospaced)).foregroundColor(Theme.dim)
                Chip(label: "+ APPEND BAR", help: "Add a bar with the currently selected patterns") { model.appendCurrentBar() }
                Chip(label: "INSERT BAR", help: "Insert a bar at the song position") { model.insertBar(at: ph.bar) }
                Chip(label: "DELETE BAR", help: "Delete the bar at the song position") { model.deleteBar(at: ph.bar) }
                Chip(label: "CLEAR AUTOMATION") { model.clearAutomation(nil) }
                Chip(label: "CLEAR SONG", color: Theme.rec) { model.clearSong() }
                Spacer()
                Text("Click: place selected pattern · ⌥-click: clear · Right-click: choose").font(.system(size: 9)).foregroundColor(Theme.dim)
            }
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 2) {
                        Text("").frame(width: 40)
                        ForEach(0..<bars, id: \.self) { b in
                            Text("\(b + 1)").font(.system(size: 8, design: .monospaced))
                                .frame(width: cellW, height: 14)
                                .background(b == ph.bar ? Color.white.opacity(0.25) : (model.loop.on && b >= model.loop.start && b < model.loop.start + model.loop.length ? Color.green.opacity(0.25) : Color.clear))
                                .foregroundColor(b < model.songLength ? Theme.text : Theme.dim)
                                .onTapGesture { model.locate(bar: b) }
                        }
                    }
                    ForEach(Part.allCases, id: \.self) { s in
                        HStack(spacing: 2) {
                            Text(s.short).font(.system(size: 9, weight: .heavy)).foregroundColor(Theme.accent(s)).frame(width: 40, alignment: .leading)
                            ForEach(0..<bars, id: \.self) { b in SongCell(sec: s, bar: b, isNow: b == ph.bar) }
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.panel))
    }
}

struct SongCell: View {
    let sec: Part; let bar: Int; let isNow: Bool
    @EnvironmentObject var model: AppModel
    var body: some View {
        let v = model.core.songPattern(bar: bar, sec: sec.rawValue)
        let c = Theme.accent(sec)
        Text(v == -2 ? "·" : model.patName(v))
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .frame(width: 30, height: 20)
            .background(RoundedRectangle(cornerRadius: 3).fill(v >= 0 ? c.opacity(0.35) : (v == -1 ? Color.black.opacity(0.5) : Theme.panelHi)))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(isNow ? Color.white : Color.clear, lineWidth: 1))
            .foregroundColor(v >= 0 ? .white : Theme.dim)
            .onTapGesture {
                if NSEvent.modifierFlags.contains(.option) { model.setSongCell(bar: bar, sec: sec.rawValue, -2) }
                else { model.setSongCell(bar: bar, sec: sec.rawValue, model.selected[sec.rawValue]) }
            }
            .contextMenu {
                Button("Off") { model.setSongCell(bar: bar, sec: sec.rawValue, -1) }
                Button("Clear (continue previous)") { model.setSongCell(bar: bar, sec: sec.rawValue, -2) }
                ForEach(0..<4, id: \.self) { bk in
                    Menu("Bank \(["A", "B", "C", "D"][bk])") {
                        ForEach(0..<8, id: \.self) { n in Button("\(["A", "B", "C", "D"][bk])\(n + 1)") { model.setSongCell(bar: bar, sec: sec.rawValue, bk * 8 + n) } }
                    }
                }
            }
    }
}

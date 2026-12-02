import SwiftUI
import SquelchCore
import SQDSP

/// Two LFOs, each routable to any continuous knob (pick a destination here, or right-click a knob → Modulate with LFO).
struct LFOPanel: View {
    static let colors: [Color] = [Color(red: 0.7, green: 0.55, blue: 1.0), Color(red: 0.4, green: 1.0, blue: 0.75)]
    @EnvironmentObject var model: AppModel
    @ObservedObject var ph: Playhead
    var body: some View {
        PanelBox(title: "LFO", color: Theme.fx) {
            HStack {
                Text("MODULATION").font(.system(size: 11, weight: .heavy)).foregroundColor(Theme.fx)
                Spacer()
                Text("Right-click any knob → Modulate with LFO").font(.system(size: 8)).foregroundColor(Theme.dim)
            }
            ForEach(0..<Int(SQ_NLFO), id: \.self) { k in
                LFORow(k: k, ph: ph)
                if k < Int(SQ_NLFO) - 1 { Divider().background(Theme.line) }
            }
        }
    }
}

struct LFORow: View {
    let k: Int
    @EnvironmentObject var model: AppModel
    @ObservedObject var ph: Playhead

    func p(_ off: Int) -> ParamBox { model.p(model.lfoParam(k, off)) }

    var body: some View {
        let color = LFOPanel.colors[k]
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("LFO \(k + 1)").font(.system(size: 11, weight: .heavy)).foregroundColor(color)
                DestinationMenu(k: k, color: color)
                Spacer()
                WaveSelector(box: p(SQL_WAVE), color: color)
            }
            HStack(alignment: .center, spacing: 8) {
                LFOScope(wave: p(SQL_WAVE).discrete, value: ph.lfo[k], active: model.lfoDest(k) != nil, color: color)
                    .frame(width: 92, height: 46)
                VStack(spacing: 4) {
                    ModeSwitch(box: p(SQL_SYNC), a: "FREE", b: "SYNC")
                    if p(SQL_SYNC).isOn { DivisionStepper(box: p(SQL_DIV), color: color) }
                }
                if !p(SQL_SYNC).isOn {
                    Knob(box: p(SQL_RATE), label: "RATE", size: 28, color: color) { v in
                        let hz = 0.02 * pow(1000, Double(v)); return hz < 1 ? String(format: "%.2f Hz", hz) : String(format: "%.1f Hz", hz)
                    }
                }
                Knob(box: p(SQL_DEPTH), label: "DEPTH", size: 30, color: color) { v in
                    let d = Int(((v - 0.5) * 200).rounded()); return d > 0 ? "+\(d)%" : "\(d)%"
                }
                Knob(box: p(SQL_PHASE), label: "PHASE", size: 26, color: color) { v in "\(Int((v * 360).rounded()))°" }
            }
        }
    }
}

struct DestinationMenu: View {
    let k: Int
    let color: Color
    @EnvironmentObject var model: AppModel

    static let groups: [(String, ClosedRange<Int>)] = [
        ("Bass Line 1", 0...9), ("Bass Line 2", 10...19), ("Drum Unit 8", 20...47),
        ("Drum Unit 9", 48...79), ("Mixer", 80...103), ("Effects", 104...143),
    ]

    var body: some View {
        let dest = model.lfoDest(k)
        Menu {
            Button("None") { model.clearLFO(k) }
            Divider()
            ForEach(Self.groups, id: \.0) { g in
                Menu(g.0) {
                    ForEach(g.1.filter { model.isModulatable($0) }, id: \.self) { id in
                        Button((dest == id ? "✓ " : "") + model.paramLabel(id)) { model.assignLFO(k, to: id) }
                    }
                }
            }
        } label: {
            Text(dest.map { "→ " + model.paramLabel($0) } ?? "→ choose destination")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(dest == nil ? Theme.dim : color)
        }
        .menuStyle(.borderlessButton).fixedSize()
    }
}

struct WaveSelector: View {
    @ObservedObject var box: ParamBox
    var color: Color
    static let names = ["Sine", "Triangle", "Ramp up", "Ramp down", "Square", "Sample & hold", "Smooth random"]
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<7, id: \.self) { w in
                Button { box.setDiscrete(w) } label: {
                    LFOShape(wave: w).stroke(box.discrete == w ? Color.black : Theme.text.opacity(0.8), lineWidth: 1.2)
                        .frame(width: 18, height: 12).padding(3)
                        .background(RoundedRectangle(cornerRadius: 3).fill(box.discrete == w ? color : Theme.panelHi))
                }
                .buttonStyle(.plain).help(Self.names[w])
            }
        }
    }
}

/// One cycle of an LFO waveform, drawn into the given rect (random shapes use a fixed illustrative sequence).
struct LFOShape: Shape {
    var wave: Int
    static let rnd: [CGFloat] = [0.2, -0.7, 0.9, -0.1, 0.5, -0.9, 0.3]
    func path(in r: CGRect) -> Path {
        var p = Path()
        let n = 48
        func pt(_ t: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: r.minX + t * r.width, y: r.midY - v * r.height / 2) }
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n)
            let v: CGFloat
            switch wave {
            case 0: v = sin(t * 2 * .pi)
            case 1: v = t < 0.25 ? 4 * t : (t < 0.75 ? 2 - 4 * t : 4 * t - 4)
            case 2: v = 2 * t - 1
            case 3: v = 1 - 2 * t
            case 4: v = t < 0.5 ? 1 : -1
            case 5: v = Self.rnd[min(Self.rnd.count - 1, Int(t * CGFloat(Self.rnd.count - 1)))]
            default:
                let x = t * CGFloat(Self.rnd.count - 1), i0 = min(Self.rnd.count - 2, Int(x)), f = x - CGFloat(i0)
                let s = f * f * (3 - 2 * f); v = Self.rnd[i0] + (Self.rnd[i0 + 1] - Self.rnd[i0]) * s
            }
            i == 0 ? p.move(to: pt(t, v)) : p.addLine(to: pt(t, v))
        }
        return p
    }
}

/// Waveform with a live level bar: shows where the LFO is right now.
struct LFOScope: View {
    var wave: Int, value: Float, active: Bool, color: Color
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.45))
            LFOShape(wave: wave).stroke(color.opacity(active ? 0.45 : 0.2), lineWidth: 1.2).padding(.horizontal, 6).padding(.vertical, 8).padding(.trailing, 12)
            GeometryReader { g in
                let h = g.size.height - 8
                let y = 4 + h / 2 - CGFloat(value) * h / 2
                Rectangle().fill(Color.white.opacity(0.12)).frame(width: 6, height: h).position(x: g.size.width - 8, y: g.size.height / 2)
                Rectangle().fill(active ? color : Theme.dim).frame(width: 6, height: max(1, abs(y - g.size.height / 2)))
                    .position(x: g.size.width - 8, y: (y + g.size.height / 2) / 2)
                Rectangle().fill(Color.white.opacity(0.25)).frame(width: g.size.width - 20, height: 0.5).position(x: (g.size.width - 14) / 2, y: g.size.height / 2)
            }
            if !active {
                Text("NO DESTINATION").font(.system(size: 7, weight: .bold)).foregroundColor(Theme.dim).offset(x: -6, y: 16)
            }
        }
    }
}

struct DivisionStepper: View {
    @ObservedObject var box: ParamBox
    var color: Color
    var body: some View {
        HStack(spacing: 3) {
            Button { box.setDiscrete(max(0, box.discrete - 1)) } label: { Image(systemName: "chevron.left").font(.system(size: 8)) }.buttonStyle(.plain)
            Text(String(cString: sq_lfo_div_name(Int32(box.discrete))))
                .font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundColor(color).frame(width: 50)
            Button { box.setDiscrete(min(Int(SQ_NLFODIV) - 1, box.discrete + 1)) } label: { Image(systemName: "chevron.right").font(.system(size: 8)) }.buttonStyle(.plain)
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 4).fill(Theme.panelHi))
        .contextMenu { ParamMenu(id: box.id) }
    }
}

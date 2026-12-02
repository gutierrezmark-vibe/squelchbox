import SwiftUI
import SquelchCore
import SQDSP

struct MixerView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ph: Playhead
    var body: some View {
        PanelBox(title: "MIXER", color: Theme.fx) {
            Text("MIXER").font(.system(size: 11, weight: .heavy)).foregroundColor(Theme.fx)
            HStack(alignment: .top, spacing: 6) {
                ForEach(Part.allCases, id: \.self) { s in ChannelStrip(sec: s, level: ph.meters[s.rawValue]) }
                Divider().frame(height: 250)
                MasterStrip(l: ph.meters[4], r: ph.meters[5])
            }
        }
    }
}

struct ChannelStrip: View {
    let sec: Part
    var level: Float
    @EnvironmentObject var model: AppModel
    var body: some View {
        let c = Theme.accent(sec)
        let i = sec.rawValue
        VStack(spacing: 5) {
            Text(sec.short).font(.system(size: 10, weight: .heavy)).foregroundColor(c)
            VStack(spacing: 3) {
                StripToggle(box: model.p(sec.mixParam(SQM_DIST)), label: "DIST", color: Theme.fx) { model.toggleExclusive(sec, SQM_DIST) }
                StripToggle(box: model.p(sec.mixParam(SQM_PCF)), label: "PCF", color: Theme.fx) { model.toggleExclusive(sec, SQM_PCF) }
                StripToggle(box: model.p(sec.mixParam(SQM_COMP)), label: "COMP", color: Theme.fx) { model.toggleExclusive(sec, SQM_COMP) }
            }
            Knob(box: model.p(sec.mixParam(SQM_DELAY)), label: "DELAY", size: 26, color: c)
            Knob(box: model.p(sec.mixParam(SQM_PAN)), label: "PAN", size: 26, color: c) { v in
                let p = Int(((v - 0.5) * 200).rounded()); return p == 0 ? "C" : (p < 0 ? "L\(-p)" : "R\(p)")
            }
            HStack(spacing: 3) {
                Meter(level: level).frame(width: 5)
                Fader(box: model.p(sec.mixParam(SQM_LEVEL)), color: c).frame(width: 26)
            }
            .frame(height: 90)
            HStack(spacing: 2) {
                SmallToggle(on: model.mute[i], label: "M", color: .orange) { model.setMute(sec, !model.mute[i]) }
                SmallToggle(on: model.solo[i], label: "S", color: .yellow) { model.setSolo(sec, !model.solo[i]) }
            }
        }
        .frame(width: 52)
    }
}

struct StripToggle: View {
    @ObservedObject var box: ParamBox
    var label: String
    var color: Color
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label).font(.system(size: 8, weight: .bold))
                .frame(width: 40, height: 14)
                .background(RoundedRectangle(cornerRadius: 3).fill(box.isOn ? color : Theme.panelHi))
                .foregroundColor(box.isOn ? .black : Theme.dim)
        }.buttonStyle(.plain).contextMenu { ParamMenu(id: box.id) }
    }
}

struct SmallToggle: View {
    var on: Bool; var label: String; var color: Color; var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label).font(.system(size: 9, weight: .heavy)).frame(width: 18, height: 16)
                .background(RoundedRectangle(cornerRadius: 3).fill(on ? color : Theme.panelHi))
                .foregroundColor(on ? .black : Theme.dim)
        }.buttonStyle(.plain)
    }
}

struct MasterStrip: View {
    var l: Float; var r: Float
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 5) {
            Text("MASTER").font(.system(size: 10, weight: .heavy)).foregroundColor(Theme.text)
            StripToggle(box: model.p(SQP_COMP_MASTER), label: "COMP", color: Theme.fx) { model.toggleMasterComp() }
            Spacer().frame(height: 74)
            HStack(spacing: 3) {
                Meter(level: l).frame(width: 5)
                Meter(level: r).frame(width: 5)
                Fader(box: model.p(SQP_MASTER), color: .white).frame(width: 26)
            }.frame(height: 90)
            Text(String(format: "%.1f dB", 20 * log10(max(max(l, r), 1e-5)))).font(.system(size: 8, design: .monospaced)).foregroundColor(max(l, r) > 0.98 ? .red : Theme.dim)
        }.frame(width: 60)
    }
}

struct FXRack: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ph: Playhead
    var body: some View {
        VStack(spacing: 8) {
            PanelBox(title: "DIST", color: Theme.fx) {
                HStack(spacing: 10) {
                    FXTitle(name: "DISTORTION", box: model.p(SQP_DIST_ON))
                    Spacer()
                    Knob(box: model.p(SQP_DIST_AMT), label: "AMOUNT", size: 30)
                    Knob(box: model.p(SQP_DIST_SHAPE), label: "SHAPE", size: 30)
                }
            }
            PanelBox(title: "PCF", color: Theme.fx) {
                HStack(spacing: 8) {
                    FXTitle(name: "PATTERN FILTER", box: model.p(SQP_PCF_ON))
                    Spacer()
                    PCFPatternPicker(box: model.p(SQP_PCF_PAT), env: ph.pcfEnv)
                }
                HStack(spacing: 8) {
                    ModeSwitch(box: model.p(SQP_PCF_MODE), a: "LP", b: "BP")
                    Knob(box: model.p(SQP_PCF_FREQ), label: "FREQ", size: 28)
                    Knob(box: model.p(SQP_PCF_Q), label: "Q", size: 28)
                    Knob(box: model.p(SQP_PCF_AMT), label: "AMOUNT", size: 28)
                    Knob(box: model.p(SQP_PCF_DECAY), label: "DECAY", size: 28)
                }
            }
            PanelBox(title: "COMP", color: Theme.fx) {
                HStack(spacing: 10) {
                    FXTitle(name: "COMPRESSOR", box: model.p(SQP_COMP_ON))
                    Spacer()
                    VStack(spacing: 2) {
                        GeometryReader { g in
                            ZStack(alignment: .trailing) {
                                RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.6))
                                RoundedRectangle(cornerRadius: 2).fill(Color.orange).frame(width: g.size.width * CGFloat(min(1, -ph.compGR / 24)))
                            }
                        }.frame(width: 70, height: 6)
                        Text(String(format: "GR %.1f dB", ph.compGR)).font(.system(size: 8, design: .monospaced)).foregroundColor(Theme.dim)
                    }
                    Knob(box: model.p(SQP_COMP_THRESH), label: "THRESH", size: 30) { v in String(format: "%.0fdB", -42 + v * 42) }
                    Knob(box: model.p(SQP_COMP_RATIO), label: "RATIO", size: 30) { v in String(format: "%.1f:1", 1 + v * v * 19) }
                }
            }
            PanelBox(title: "DELAY", color: Theme.fx) {
                HStack(spacing: 8) {
                    FXTitle(name: "DELAY", box: model.p(SQP_DLY_ON))
                    Spacer()
                    StepsControl(box: model.p(SQP_DLY_STEPS))
                    ModeSwitch(box: model.p(SQP_DLY_TRIP), a: "1/16", b: "1/8T")
                    Knob(box: model.p(SQP_DLY_FB), label: "F.BACK", size: 30)
                    Knob(box: model.p(SQP_DLY_PAN), label: "PAN", size: 30)
                }
            }
        }
    }
}

struct FXTitle: View {
    let name: String
    @ObservedObject var box: ParamBox
    var body: some View {
        LED(on: box.isOn, color: Theme.fx, label: name) { box.toggle() }.contextMenu { ParamMenu(id: box.id) }
    }
}

struct ModeSwitch: View {
    @ObservedObject var box: ParamBox
    var a: String; var b: String
    var body: some View {
        HStack(spacing: 0) {
            seg(a, on: !box.isOn) { box.set(0) }
            seg(b, on: box.isOn) { box.set(1) }
        }.background(Theme.panelHi).cornerRadius(4).contextMenu { ParamMenu(id: box.id) }
    }
    func seg(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.system(size: 9, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 3)
                .background(on ? Theme.fx : Color.clear).foregroundColor(on ? .black : Theme.dim)
        }.buttonStyle(.plain)
    }
}

struct StepsControl: View {
    @ObservedObject var box: ParamBox
    var body: some View {
        HStack(spacing: 3) {
            Button { box.setDiscrete(max(0, box.discrete - 1)) } label: { Image(systemName: "minus").font(.system(size: 8)) }.buttonStyle(.plain)
            VStack(spacing: 0) {
                Text("\(box.discrete + 1)").font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundColor(Theme.fx)
                Text("STEPS").font(.system(size: 7)).foregroundColor(Theme.dim)
            }.frame(width: 30)
            Button { box.setDiscrete(min(31, box.discrete + 1)) } label: { Image(systemName: "plus").font(.system(size: 8)) }.buttonStyle(.plain)
        }
        .padding(4).background(RoundedRectangle(cornerRadius: 4).fill(Theme.panelHi))
        .contextMenu { ParamMenu(id: box.id) }
    }
}

struct PCFPatternPicker: View {
    @ObservedObject var box: ParamBox
    var env: Float
    var body: some View {
        let idx = box.discrete
        var lv = [Float](repeating: 0, count: 128)
        let len = Int(sq_pcf_pattern(Int32(idx), &lv, nil, 128))
        return HStack(spacing: 4) {
            Button { box.setDiscrete(max(0, idx - 1)) } label: { Image(systemName: "chevron.left").font(.system(size: 9)) }.buttonStyle(.plain)
            VStack(spacing: 1) {
                Text(String(format: "%02d", idx)).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundColor(Theme.fx)
                Text(category(idx)).font(.system(size: 7)).foregroundColor(Theme.dim)
            }.frame(width: 56)
            Canvas { ctx, size in
                let n = max(1, min(len, 128))
                let w = size.width / CGFloat(n)
                for i in 0..<n where lv[i] > 0 {
                    let h = size.height * CGFloat(lv[i])
                    ctx.fill(Path(CGRect(x: CGFloat(i) * w, y: size.height - h, width: max(1, w - 0.5), height: h)), with: .color(Theme.fx.opacity(0.8)))
                }
                ctx.fill(Path(CGRect(x: 0, y: 0, width: 3, height: size.height * CGFloat(1 - min(1, env)))), with: .color(.clear))
            }
            .frame(width: 70, height: 22).background(Color.black.opacity(0.4)).cornerRadius(3)
            Button { box.setDiscrete(min(Int(SQ_NPCF) - 1, idx + 1)) } label: { Image(systemName: "chevron.right").font(.system(size: 9)) }.buttonStyle(.plain)
        }
        .contextMenu { ParamMenu(id: box.id) }
    }
    func category(_ i: Int) -> String {
        switch i {
        case 0..<6: return "EVEN"
        case 6..<12: return "RHYTHM"
        case 12..<18: return "SWEEP"
        case 18..<22: return "RANDOM"
        case 22..<34: return "COMPLEX"
        case 34..<46: return "32NDS"
        default: return "MIXED"
        }
    }
}

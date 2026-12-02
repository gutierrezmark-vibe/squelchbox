import SwiftUI
import SquelchCore
import SQDSP

// MARK: - shared dB helpers

private func clampDb(_ v: Float, _ lo: Float, _ hi: Float) -> Float { max(lo, min(hi, v)) }
private func dbText(_ v: Float) -> String { v <= -119 ? "−∞" : String(format: "%+.1f", v) }

/// Vertical dB meter with a printed scale, a peak-hold line and a numeric readout.
struct ScaleMeter: View {
    var db: Float
    var label: String
    var minDb: Float = -48, maxDb: Float = 6
    var ticks: [Float] = [6, 0, -6, -12, -24, -36, -48]
    var gr = false                       // gain-reduction style: fills down from 0
    @StateObject private var hold = Box<(v: Float, t: Date)>((-120, .distantPast))

    var body: some View {
        let peak = updateHold()
        VStack(spacing: 3) {
            Text(label).font(.system(size: 8, weight: .heavy)).foregroundColor(Theme.dim)
            Canvas { ctx, size in
                let barW: CGFloat = 10
                let x0 = size.width - barW
                func y(_ d: Float) -> CGFloat { CGFloat((maxDb - clampDb(d, minDb, maxDb)) / (maxDb - minDb)) * size.height }
                ctx.fill(Path(roundedRect: CGRect(x: x0, y: 0, width: barW, height: size.height), cornerRadius: 2), with: .color(.black.opacity(0.6)))
                if gr {
                    let h = y(db)
                    ctx.fill(Path(CGRect(x: x0 + 1, y: 0, width: barW - 2, height: h)), with: .linearGradient(Gradient(colors: [.yellow, .orange, .red]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                } else {
                    let top = y(db)
                    ctx.fill(Path(CGRect(x: x0 + 1, y: top, width: barW - 2, height: size.height - top)),
                             with: .linearGradient(Gradient(stops: [.init(color: .red, location: 0), .init(color: .yellow, location: CGFloat(6 / (maxDb - minDb)) + 0.05), .init(color: .green, location: 0.45), .init(color: .green.opacity(0.7), location: 1)]),
                                                   startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                }
                // peak hold
                let py = y(peak)
                ctx.fill(Path(CGRect(x: x0, y: py - 0.75, width: barW, height: 1.5)), with: .color(.white))
                // scale
                for t in ticks where t >= minDb && t <= maxDb {
                    let ty = y(t)
                    ctx.fill(Path(CGRect(x: x0 - 3, y: ty - 0.25, width: 3, height: 0.5)), with: .color(Theme.dim))
                    ctx.draw(Text(t == 0 ? "0" : String(format: "%.0f", t)).font(.system(size: 7, design: .monospaced)).foregroundColor(t == 0 ? Theme.text : Theme.dim),
                             at: CGPoint(x: x0 - 5, y: ty), anchor: .trailing)
                }
            }
            .frame(width: 34)
            Text(dbText(gr ? peak : db)).font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(gr ? .orange : (db > -0.5 ? .red : Theme.text)).frame(width: 40)
        }
    }

    private func updateHold() -> Float {
        let now = Date()
        let better = gr ? db < hold.v.v : db > hold.v.v
        if better || now.timeIntervalSince(hold.v.t) > 1.5 {
            DispatchQueue.main.async { hold.v = (db, now) }
            return db
        }
        return hold.v.v
    }
}

// MARK: - compressor

struct CompressorPanel: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ph: Playhead

    var threshDb: Float { -42 + model.p(SQP_COMP_THRESH).value * 42 }
    var ratio: Float { let r = model.p(SQP_COMP_RATIO).value; return 1 + r * r * 19 }
    var makeupDb: Float { model.p(SQP_COMP_MAKEUP).value * 24 }

    var target: String {
        switch ph.compTarget {
        case 0...3: return "ON " + Part(rawValue: ph.compTarget)!.short
        case 4: return "ON MASTER (stereo)"
        default: return model.p(SQP_COMP_ON).isOn ? "NOT INSERTED — press COMP on a mixer strip or MASTER" : "BYPASSED"
        }
    }

    var body: some View {
        PanelBox(title: "COMP", color: Theme.fx) {
            HStack(spacing: 8) {
                FXTitle(name: "COMPRESSOR", box: model.p(SQP_COMP_ON))
                Text(target).font(.system(size: 8, weight: .bold)).foregroundColor(ph.compTarget >= 0 ? Theme.fx : Theme.dim).lineLimit(1)
                Spacer()
            }
            HStack(alignment: .top, spacing: 8) {
                TransferCurve(thresh: threshDb, ratio: ratio, makeup: makeupDb, liveIn: ph.compIn, active: ph.compTarget >= 0)
                    .frame(width: 118, height: 118)
                ScaleMeter(db: ph.compIn, label: "IN").frame(height: 140)
                ScaleMeter(db: ph.compGR, label: "GR", minDb: -24, maxDb: 0, ticks: [0, -3, -6, -9, -12, -18, -24], gr: true).frame(height: 140)
                ScaleMeter(db: ph.compOut, label: "OUT").frame(height: 140)
                GRHistory(gr: ph.grHistory, input: ph.inHistory, thresh: threshDb).frame(height: 118)
            }
            HStack(spacing: 10) {
                Knob(box: model.p(SQP_COMP_THRESH), label: "THRESH", size: 30) { v in String(format: "%.0f dB", -42 + v * 42) }
                Knob(box: model.p(SQP_COMP_RATIO), label: "RATIO", size: 30) { v in String(format: "%.1f:1", 1 + v * v * 19) }
                Knob(box: model.p(SQP_COMP_ATTACK), label: "ATTACK", size: 30) { v in let ms = 0.1 * pow(1000, v); return ms < 10 ? String(format: "%.1f ms", ms) : String(format: "%.0f ms", ms) }
                Knob(box: model.p(SQP_COMP_RELEASE), label: "RELEASE", size: 30) { v in String(format: "%.0f ms", 20 * pow(50, v)) }
                Knob(box: model.p(SQP_COMP_MAKEUP), label: "MAKEUP", size: 34, color: .green) { v in String(format: "+%.1f dB", v * 24) }
                VStack(spacing: 3) {
                    Chip(label: "AUTO", help: "Set makeup to the average gain reduction of the last 4 seconds", color: .green) { autoMakeup() }
                    Text(String(format: "avg GR %.1f", avgGR)).font(.system(size: 7, design: .monospaced)).foregroundColor(Theme.dim)
                }
            }
        }
    }

    var avgGR: Float {
        let active = ph.grHistory.filter { $0 < -0.05 }
        return active.isEmpty ? 0 : active.reduce(0, +) / Float(active.count)
    }

    func autoMakeup() {
        let gain = min(24, max(0, -avgGR))
        model.p(SQP_COMP_MAKEUP).set(gain / 24)
        model.flash(String(format: "Makeup set to +%.1f dB", gain))
    }
}

/// Input→output transfer curve: threshold, ratio, 6 dB soft knee and makeup, with the live operating point.
struct TransferCurve: View {
    var thresh: Float, ratio: Float, makeup: Float, liveIn: Float, active: Bool
    let lo: Float = -48, hi: Float = 6

    func out(_ x: Float) -> Float {
        let knee: Float = 6, over = x - thresh, slope = 1 / ratio - 1
        var gr: Float = 0
        if 2 * over < -knee { gr = 0 } else if 2 * abs(over) <= knee { let t = over + knee / 2; gr = slope * t * t / (2 * knee) } else { gr = slope * over }
        return x + gr + makeup
    }

    var body: some View {
        Canvas { ctx, size in
            func px(_ d: Float) -> CGFloat { CGFloat((clampDb(d, lo, hi) - lo) / (hi - lo)) * size.width }
            func py(_ d: Float) -> CGFloat { size.height - CGFloat((clampDb(d, lo, hi) - lo) / (hi - lo)) * size.height }
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4), with: .color(.black.opacity(0.45)))
            for g in stride(from: lo, through: hi, by: 6) {
                let a: Double = g == 0 ? 0.25 : 0.08
                ctx.fill(Path(CGRect(x: px(g), y: 0, width: 0.5, height: size.height)), with: .color(.white.opacity(a)))
                ctx.fill(Path(CGRect(x: 0, y: py(g), width: size.width, height: 0.5)), with: .color(.white.opacity(a)))
            }
            // unity
            var u = Path(); u.move(to: CGPoint(x: px(lo), y: py(lo))); u.addLine(to: CGPoint(x: px(hi), y: py(hi)))
            ctx.stroke(u, with: .color(.white.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            // threshold marker
            ctx.fill(Path(CGRect(x: px(thresh) - 0.5, y: 0, width: 1, height: size.height)), with: .color(Theme.fx.opacity(0.5)))
            ctx.draw(Text(String(format: "T %.0f", thresh)).font(.system(size: 7, weight: .bold)).foregroundColor(Theme.fx), at: CGPoint(x: min(px(thresh) + 2, size.width - 22), y: size.height - 7), anchor: .leading)
            // curve
            var c = Path()
            for i in 0...120 {
                let x = lo + (hi - lo) * Float(i) / 120
                let p = CGPoint(x: px(x), y: py(out(x)))
                i == 0 ? c.move(to: p) : c.addLine(to: p)
            }
            ctx.stroke(c, with: .color(active ? Theme.fx : Theme.dim), lineWidth: 2)
            // live point
            if active && liveIn > lo {
                let p = CGPoint(x: px(liveIn), y: py(out(liveIn)))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(.white))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(.orange))
            }
            ctx.draw(Text("IN →").font(.system(size: 7)).foregroundColor(Theme.dim), at: CGPoint(x: size.width - 4, y: size.height - 16), anchor: .trailing)
            ctx.draw(Text("OUT").font(.system(size: 7)).foregroundColor(Theme.dim), at: CGPoint(x: 4, y: 7), anchor: .leading)
        }
    }
}

/// Scrolling 4-second history: gain reduction (orange, from the top) over the input level (grey).
struct GRHistory: View {
    var gr: [Float]; var input: [Float]; var thresh: Float
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4), with: .color(.black.opacity(0.45)))
            let n = gr.count
            let w = size.width / CGFloat(max(1, n - 1))
            // input level (lower half, -48..0)
            var inp = Path()
            for i in 0..<n {
                let v = CGFloat((clampDb(input[i], -48, 0) + 48) / 48)
                let p = CGPoint(x: CGFloat(i) * w, y: size.height - v * size.height * 0.95)
                i == 0 ? inp.move(to: p) : inp.addLine(to: p)
            }
            ctx.stroke(inp, with: .color(.white.opacity(0.35)), lineWidth: 1)
            let ty = size.height - CGFloat((clampDb(thresh, -48, 0) + 48) / 48) * size.height * 0.95
            ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: ty)); $0.addLine(to: CGPoint(x: size.width, y: ty)) }, with: .color(Theme.fx.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            // gain reduction, hanging from the top, 0..-24 dB
            var g = Path()
            g.move(to: .zero)
            for i in 0..<n { g.addLine(to: CGPoint(x: CGFloat(i) * w, y: CGFloat(-clampDb(gr[i], -24, 0) / 24) * size.height)) }
            g.addLine(to: CGPoint(x: size.width, y: 0)); g.closeSubpath()
            ctx.fill(g, with: .color(.orange.opacity(0.55)))
            for d: Float in [-6, -12, -18] {
                let y = CGFloat(-d / 24) * size.height
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)), with: .color(.white.opacity(0.07)))
                ctx.draw(Text(String(format: "%.0f", d)).font(.system(size: 7, design: .monospaced)).foregroundColor(Theme.dim), at: CGPoint(x: size.width - 3, y: y + 5), anchor: .trailing)
            }
            ctx.draw(Text("GAIN REDUCTION · 4 s").font(.system(size: 7, weight: .bold)).foregroundColor(Theme.dim), at: CGPoint(x: 4, y: 7), anchor: .leading)
        }
    }
}

// MARK: - delay

struct DelayPanel: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ph: Playhead

    var isFree: Bool { model.p(SQP_DLY_MODE).isOn }
    var stepMs: Double { 60_000 / max(20, model.extSync ? ph.bpm : model.bpm) / 4 }
    var division: Int { model.p(SQP_DLY_TRIP).isOn ? 1 : (model.p(SQP_DLY_DOTTED).isOn ? 2 : 0) }
    var timeMs: Double {
        if isFree { return pow(2000, Double(model.p(SQP_DLY_MS).value)) }
        let mult = [1.0, 4.0 / 3.0, 1.5][division]
        return Double(model.p(SQP_DLY_STEPS).discrete + 1) * stepMs * mult
    }
    var timeLabel: String {
        let ms = String(format: timeMs < 100 ? "%.1f ms" : "%.0f ms", timeMs)
        if isFree { return ms + String(format: " · %.2f steps", timeMs / stepMs) }
        let n = model.p(SQP_DLY_STEPS).discrete + 1
        return ms + " · \(n) × " + ["1/16", "1/8T", "1/16 dotted"][division]
    }

    var body: some View {
        PanelBox(title: "DELAY", color: Theme.fx) {
            HStack(spacing: 8) {
                FXTitle(name: "DELAY", box: model.p(SQP_DLY_ON))
                ModeSwitch(box: model.p(SQP_DLY_MODE), a: "SYNC", b: "FREE")
                if isFree {
                    Knob(box: model.p(SQP_DLY_MS), label: "TIME", size: 28) { v in let ms = pow(2000, Double(v)); return String(format: ms < 100 ? "%.1f" : "%.0f", ms) + " ms" }
                } else {
                    StepsControl(box: model.p(SQP_DLY_STEPS))
                    DivisionSwitch(trip: model.p(SQP_DLY_TRIP), dotted: model.p(SQP_DLY_DOTTED))
                }
                Spacer()
                ParamLED(box: model.p(SQP_DLY_PINGPONG), color: Theme.fx, label: "PING-PONG")
            }
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    EchoDiagram(timeMs: timeMs, stepMs: stepMs, feedback: model.p(SQP_DLY_FB).value, ret: model.p(SQP_DLY_RETURN).value * 1.5,
                                pingpong: model.p(SQP_DLY_PINGPONG).isOn, spread: model.p(SQP_DLY_SPREAD).value,
                                hicut: model.p(SQP_DLY_HICUT).value, lowcut: model.p(SQP_DLY_LOWCUT).value, enabled: model.p(SQP_DLY_ON).isOn)
                        .frame(height: 84)
                    Text(timeLabel).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(Theme.fx)
                }
                ScaleMeter(db: 20 * log10(max(ph.dlyPeak, 1e-6)), label: "WET").frame(height: 104)
            }
            HStack(spacing: 8) {
                Knob(box: model.p(SQP_DLY_FB), label: "F.BACK", size: 28) { v in v >= 0.995 ? "∞" : "\(Int(v * 100))%" }
                Knob(box: model.p(SQP_DLY_LOWCUT), label: "LOW CUT", size: 28) { v in v < 0.01 ? "OFF" : String(format: "%.0f Hz", 20 * pow(50, v)) }
                Knob(box: model.p(SQP_DLY_HICUT), label: "HIGH CUT", size: 28) { v in v > 0.99 ? "OFF" : String(format: "%.1fk", pow(20, v)) }
                Knob(box: model.p(SQP_DLY_DRIVE), label: "DRIVE", size: 28)
                Knob(box: model.p(SQP_DLY_MOD), label: "MOD", size: 28) { v in String(format: "%.1f ms", v * 5) }
                Knob(box: model.p(SQP_DLY_RATE), label: "RATE", size: 28) { v in String(format: "%.2f Hz", 0.05 * pow(160, v)) }
            }
            HStack(spacing: 8) {
                Knob(box: model.p(SQP_DLY_SPREAD), label: "SPREAD", size: 28)
                Knob(box: model.p(SQP_DLY_DUCK), label: "DUCK", size: 28)
                Knob(box: model.p(SQP_DLY_RETURN), label: "RETURN", size: 28) { v in let g = v * 1.5; return g < 0.001 ? "−∞" : String(format: "%+.1f dB", 20 * log10(g)) }
                Knob(box: model.p(SQP_DLY_PAN), label: "PAN", size: 28) { v in let p = Int(((v - 0.5) * 200).rounded()); return p == 0 ? "C" : (p < 0 ? "L\(-p)" : "R\(p)") }
                Spacer()
                Text("Send from each mixer strip's DELAY knob").font(.system(size: 8)).foregroundColor(Theme.dim).multilineTextAlignment(.trailing).frame(width: 90)
            }
        }
    }
}

struct DivisionSwitch: View {
    @ObservedObject var trip: ParamBox
    @ObservedObject var dotted: ParamBox
    var body: some View {
        let sel = trip.isOn ? 1 : (dotted.isOn ? 2 : 0)
        HStack(spacing: 0) {
            ForEach(Array(["1/16", "1/8T", "1/16."].enumerated()), id: \.offset) { i, t in
                Button { trip.set(i == 1 ? 1 : 0); dotted.set(i == 2 ? 1 : 0) } label: {
                    Text(t).font(.system(size: 9, weight: .bold)).lineLimit(1).fixedSize().padding(.horizontal, 5).padding(.vertical, 3)
                        .background(sel == i ? Theme.fx : Color.clear).foregroundColor(sel == i ? .black : Theme.dim)
                }.buttonStyle(.plain)
            }
        }.background(Theme.panelHi).cornerRadius(4)
    }
}

/// Echo timeline: the dry hit and each repeat with its level (dB-scaled), left channel above, right below.
struct EchoDiagram: View {
    var timeMs: Double, stepMs: Double, feedback: Float, ret: Float
    var pingpong: Bool, spread: Float, hicut: Float, lowcut: Float, enabled: Bool

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4), with: .color(.black.opacity(0.45)))
            let barMs = stepMs * 16
            let span = min(max(timeMs * 7, barMs), barMs * 4)
            func x(_ ms: Double) -> CGFloat { 6 + CGFloat(ms / span) * (size.width - 12) }
            let mid = size.height / 2
            // grid: 16ths, beats, bars
            var t = 0.0, i = 0
            while t <= span {
                let strong = i % 16 == 0, beat = i % 4 == 0
                if stepMs * 4 / span * Double(size.width) > 6 || beat {
                    ctx.fill(Path(CGRect(x: x(t), y: 0, width: strong ? 1 : 0.5, height: size.height)), with: .color(.white.opacity(strong ? 0.3 : (beat ? 0.14 : 0.05))))
                }
                t += stepMs; i += 1
            }
            ctx.fill(Path(CGRect(x: 0, y: mid - 0.25, width: size.width, height: 0.5)), with: .color(.white.opacity(0.15)))
            ctx.draw(Text("L").font(.system(size: 7, weight: .bold)).foregroundColor(Theme.dim), at: CGPoint(x: size.width - 6, y: 7))
            ctx.draw(Text("R").font(.system(size: 7, weight: .bold)).foregroundColor(Theme.dim), at: CGPoint(x: size.width - 6, y: size.height - 7))
            func h(_ a: Float) -> CGFloat { CGFloat(max(0, (20 * log10(max(a, 1e-6)) + 48) / 54)) * (mid - 4) }
            // dry
            ctx.fill(Path(CGRect(x: x(0) - 1.5, y: mid - h(1), width: 3, height: h(1) * 2)), with: .color(.white.opacity(0.8)))
            guard enabled else {
                ctx.draw(Text("DELAY OFF").font(.system(size: 10, weight: .heavy)).foregroundColor(Theme.dim), at: CGPoint(x: size.width / 2, y: mid))
                return
            }
            // approximate per-pass loss from the feedback-loop filters
            let loss = Float(0.55 + 0.45 * Double(hicut)) * Float(1.0 - 0.35 * Double(lowcut))
            let colL = Color(red: 0.3, green: 0.85, blue: 1), colR = Color(red: 1, green: 0.4, blue: 0.7)
            var a = ret * loss
            for n in 1...64 {
                let tL = timeMs * Double(n)
                if tL > span || a < 0.004 { break }
                let hh = h(a)
                if pingpong {
                    let left = n % 2 == 1      // first repeat left, then bouncing right/left
                    ctx.fill(Path(roundedRect: CGRect(x: x(tL) - 2, y: left ? mid - hh : mid, width: 4, height: hh), cornerRadius: 1), with: .color(left ? colL : colR))
                } else {
                    let tR = tL * (1 + 0.12 * Double(spread))
                    ctx.fill(Path(roundedRect: CGRect(x: x(tL) - 2, y: mid - hh, width: 4, height: hh), cornerRadius: 1), with: .color(colL))
                    if tR <= span { ctx.fill(Path(roundedRect: CGRect(x: x(tR) - 2, y: mid, width: 4, height: hh), cornerRadius: 1), with: .color(colR)) }
                }
                a *= feedback * loss
            }
        }
    }
}

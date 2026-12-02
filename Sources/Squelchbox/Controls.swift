import SwiftUI
import AppKit
import SquelchCore
import SQDSP

enum Theme {
    static let bg = Color(red: 0.075, green: 0.078, blue: 0.09)
    static let panel = Color(red: 0.12, green: 0.125, blue: 0.14)
    static let panelHi = Color(red: 0.16, green: 0.165, blue: 0.185)
    static let line = Color.white.opacity(0.08)
    static let text = Color.white.opacity(0.88)
    static let dim = Color.white.opacity(0.45)
    static func accent(_ s: Part) -> Color {
        switch s {
        case .bass1: return Color(red: 0.71, green: 1.0, blue: 0.23)
        case .bass2: return Color(red: 0.23, green: 0.89, blue: 1.0)
        case .drum8: return Color(red: 1.0, green: 0.54, blue: 0.23)
        case .drum9: return Color(red: 1.0, green: 0.27, blue: 0.62)
        }
    }
    static let fx = Color(red: 1.0, green: 0.82, blue: 0.3)
    static let rec = Color(red: 1.0, green: 0.25, blue: 0.25)
}

struct Knob: View {
    @ObservedObject var box: ParamBox
    var label: String? = nil
    var size: CGFloat = 34
    var color: Color = Theme.fx
    var format: ((Float) -> String)? = nil
    @EnvironmentObject var model: AppModel
    @StateObject private var start = Box<Float?>(nil)
    @StateObject private var hover = Box<Bool>(false)

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle().fill(Theme.panelHi)
                Circle().stroke(Color.black.opacity(0.5), lineWidth: 1)
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Color.white.opacity(0.1), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135)).padding(3)
                Circle().trim(from: 0, to: CGFloat(box.value) * 0.75)
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135)).padding(3)
                Rectangle().fill(Theme.text).frame(width: 2, height: size * 0.28)
                    .offset(y: -size * 0.2)
                    .rotationEffect(.degrees(-135 + Double(box.value) * 270))
                if !model.lfoSources(for: box.id).isEmpty {
                    ModRing(id: box.id, base: box.value, size: size, ph: model.playhead)
                }
                if model.learnParam == box.id {
                    Circle().stroke(Color.yellow, lineWidth: 2).padding(-3)
                }
                if hover.v || start.v != nil {
                    Text(valueText).font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(.white)
                        .padding(2).background(Color.black.opacity(0.75)).cornerRadius(3).offset(y: size * 0.62).allowsHitTesting(false)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .onHover { hover.v = $0 }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if start.v == nil { start.v = box.value; model.touch(box.id, true) }
                    let fine: Float = NSEvent.modifierFlags.contains(.option) || NSEvent.modifierFlags.contains(.shift) ? 0.2 : 1
                    box.set(start.v! + Float(-g.translation.height) / 160 * fine)
                }
                .onEnded { _ in start.v = nil; model.touch(box.id, false) })
            .simultaneousGesture(TapGesture(count: 2).onEnded { box.set(box.def) })
            .contextMenu { ParamMenu(id: box.id) }
            .help(model.paramLabel(box.id) + (model.midi.mappingDescription(for: box.id).map { "  •  \($0)" } ?? ""))
            if let label {
                Text(label).font(.system(size: 9, weight: .medium)).foregroundColor(Theme.dim).lineLimit(1).fixedSize()
            }
        }
    }

    var valueText: String {
        if let format { return format(box.value) }
        if box.steps > 1 { return "\(box.discrete)" }
        return "\(Int((box.value * 100).rounded()))"
    }
}

struct ParamMenu: View {
    let id: Int
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button("MIDI Learn") { model.startLearn(id) }
        if model.isModulatable(id) {
            Divider()
            ForEach(0..<Int(SQ_NLFO), id: \.self) { k in
                if model.lfoDest(k) == id { Button("Remove LFO \(k + 1)") { model.clearLFO(k) } }
                else { Button("Modulate with LFO \(k + 1)") { model.assignLFO(k, to: id) } }
            }
        }
        if let m = model.midi.mappingDescription(for: id) { Button("Remove MIDI Mapping (\(m))") { model.clearMapping(id) } }
        Divider()
        Button("Reset to Default") { model.p(id).set(model.p(id).def) }
        if model.core.hasAutomation(id) { Button("Clear Automation") { model.clearAutomation(id) } }
    }
}

struct LED: View {
    var on: Bool
    var color: Color
    var label: String
    var width: CGFloat? = nil
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Circle().fill(on ? color : Color.black.opacity(0.6))
                    .overlay(Circle().stroke(Color.white.opacity(0.15), lineWidth: 0.5))
                    .shadow(color: on ? color.opacity(0.9) : .clear, radius: 3)
                    .frame(width: 7, height: 7)
                Text(label).font(.system(size: 9, weight: .semibold)).foregroundColor(on ? Theme.text : Theme.dim).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 5).padding(.vertical, 3)
            .frame(minWidth: width)
            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.panelHi))
        }
        .buttonStyle(.plain)
    }
}

struct ParamLED: View {
    @ObservedObject var box: ParamBox
    var color: Color = Theme.fx
    var label: String
    var action: (() -> Void)? = nil
    var body: some View {
        LED(on: box.isOn, color: color, label: label) { if let action { action() } else { box.toggle() } }
            .contextMenu { ParamMenu(id: box.id) }
    }
}

struct Chip: View {
    var label: String
    var help: String = ""
    var color: Color = Theme.text
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label).font(.system(size: 10, weight: .semibold)).foregroundColor(color)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(Theme.panelHi))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.line))
        }
        .buttonStyle(.plain).help(help)
    }
}

struct Meter: View {
    var level: Float
    var vertical = true
    var body: some View {
        GeometryReader { g in
            let db = 20 * log10(max(level, 1e-5))
            let f = CGFloat(max(0, min(1, (db + 48) / 48)))
            ZStack(alignment: vertical ? .bottom : .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.6))
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: [.green, .yellow, .red], startPoint: vertical ? .bottom : .leading, endPoint: vertical ? .top : .trailing))
                    .frame(width: vertical ? nil : g.size.width * f, height: vertical ? g.size.height * f : nil)
                    .mask(alignment: vertical ? .bottom : .leading) {
                        Rectangle().frame(width: vertical ? g.size.width : g.size.width * f, height: vertical ? g.size.height * f : g.size.height)
                    }
            }
        }
    }
}

struct Fader: View {
    @ObservedObject var box: ParamBox
    var color: Color
    @EnvironmentObject var model: AppModel
    @StateObject private var start = Box<Float?>(nil)
    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.6)).frame(width: 4)
                RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.7)).frame(width: 4, height: h * CGFloat(box.value))
                RoundedRectangle(cornerRadius: 3).fill(Theme.panelHi)
                    .overlay(Rectangle().fill(color).frame(height: 2))
                    .frame(width: 22, height: 12)
                    .offset(y: -(h - 12) * CGFloat(box.value))
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if start.v == nil { start.v = box.value; model.touch(box.id, true) }
                    box.set(start.v! + Float(-v.translation.height / max(1, h - 12)))
                }
                .onEnded { _ in start.v = nil; model.touch(box.id, false) })
            .simultaneousGesture(TapGesture(count: 2).onEnded { box.set(box.def) })
            .contextMenu { ParamMenu(id: box.id) }
        }
    }
}

struct PanelBox<Content: View>: View {
    var title: String
    var color: Color
    var focused: Bool = false
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            content
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(focused ? color.opacity(0.8) : Theme.line, lineWidth: focused ? 1.5 : 1))
    }
}

/// Local view state holder (stands in for @State, which needs the SwiftUI macro plugin that ships only with Xcode).
final class Box<T>: ObservableObject {
    @Published var v: T
    init(_ v: T) { self.v = v }
}


/// Live modulation display on a knob: a thin arc from the set value to the modulated value, and a dot at the modulated value.
struct ModRing: View {
    let id: Int
    let base: Float
    let size: CGFloat
    @ObservedObject var ph: Playhead
    @EnvironmentObject var model: AppModel
    var body: some View {
        let srcs = model.lfoSources(for: id)
        let eff = max(0, min(1, base + srcs.reduce(0) { $0 + ph.lfo[$1.0] * $1.1 * 0.5 }))
        let color = LFOPanel.colors[srcs.first?.0 ?? 0]
        let lo = CGFloat(min(base, eff)) * 0.75, hi = CGFloat(max(base, eff)) * 0.75
        ZStack {
            Circle().trim(from: lo, to: max(lo + 0.002, hi))
                .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(135)).padding(-1.5)
            Circle().fill(color).frame(width: 5, height: 5)
                .offset(y: -(size / 2 + 1.5))
                .rotationEffect(.degrees(-135 + Double(eff) * 270))
        }
        .allowsHitTesting(false)
    }
}

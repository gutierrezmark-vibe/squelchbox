import SwiftUI
import AppKit
import SquelchCore

@main
struct SquelchboxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Squelchbox") {
            ContentView()
                .environmentObject(model)
                .onAppear { delegate.model = model }
                .navigationTitle("Squelchbox — \(model.title)")
        }
        .defaultSize(width: 1500, height: 960)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Song") { model.newSong() }.keyboardShortcut("n")
                Button("Open…") { model.openSong() }.keyboardShortcut("o")
                Button("Import ReBirth Song (.rbs)…") { model.importRBS() }.keyboardShortcut("i", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { model.save() }.keyboardShortcut("s")
                Button("Save As…") { model.save(as: true) }.keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                Button("Export…") { model.showExport = true }.keyboardShortcut("e")
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.undo() }.keyboardShortcut("z")
                Button("Redo") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Copy Pattern") { model.copyPattern(model.focus) }.keyboardShortcut("c", modifiers: [.command, .option])
                Button("Paste Pattern") { model.pastePattern(model.focus) }.keyboardShortcut("v", modifiers: [.command, .option])
                Button("Clear Pattern") { model.clearPattern(model.focus) }.keyboardShortcut(.delete, modifiers: [.command])
                Button("Shift Pattern Left") { model.shiftPattern(model.focus, right: false) }.keyboardShortcut(.leftArrow, modifiers: [.command])
                Button("Shift Pattern Right") { model.shiftPattern(model.focus, right: true) }.keyboardShortcut(.rightArrow, modifiers: [.command])
                Divider()
                Button("Random Acid Patch (focused bass line)") { if model.focus.isSynth { model.randomAcid(model.focus, sound: true) } else { model.randomGroove(model.focus) } }.keyboardShortcut("r", modifiers: [.command, .option])
                Button("Quantize Pattern to Scale") { if model.focus.isSynth { model.quantizePattern(model.focus) } }.keyboardShortcut("q", modifiers: [.command, .option])
                Button("Acid Jam (everything)") { model.acidJam() }.keyboardShortcut("j")
                Toggle("Vintage Envelope (shorter decay)", isOn: Binding(get: { model.core.vintage }, set: { model.core.vintage = $0; model.objectWillChange.send() }))
            }
            CommandMenu("Transport") {
                Button(model.playhead.playing ? "Stop" : "Play") { model.togglePlay() }.keyboardShortcut(.space, modifiers: [])
                Button("Record") { model.toggleRecord() }.keyboardShortcut("r", modifiers: [.command])
                Button(model.songMode ? "Pattern Mode" : "Song Mode") { model.setSongMode(!model.songMode) }.keyboardShortcut("m", modifiers: [.command])
                Divider()
                Button("Tap Tempo") { model.tapTempo() }.keyboardShortcut("t", modifiers: [.command])
                Button("MIDI & Audio Settings…") { model.showMIDI = true }.keyboardShortcut(",", modifiers: [.command, .shift])
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NSWindow.allowsAutomaticWindowTabbing = false
    }
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { model?.saveSession() }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { if let u = urls.first { model?.open(u) } }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            TransportBar(ph: model.playhead)
            Divider().background(Theme.line)
            HStack(alignment: .top, spacing: 10) {
                ScrollView(.vertical) {
                    VStack(spacing: 10) {
                        SynthPanel(sec: .bass1)
                        SynthPanel(sec: .bass2)
                        DrumPanel(sec: .drum8)
                        DrumPanel(sec: .drum9)
                    }
                    .padding(10)
                }
                ScrollView(.vertical) {
                    VStack(spacing: 10) {
                        MixerView(ph: model.playhead)
                        FXRack(ph: model.playhead)
                    }
                    .padding(.vertical, 10).padding(.trailing, 10)
                }
                .frame(width: 420)
            }
            if model.songMode {
                SongArranger(ph: model.playhead).padding(.horizontal, 10).padding(.bottom, 10).frame(height: 170)
            }
        }
        .background(Theme.bg)
        .foregroundColor(Theme.text)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $model.showExport) { ExportSheet().environmentObject(model) }
        .sheet(isPresented: $model.showMIDI) { MIDISheet().environmentObject(model) }
        .onKeyPress(keys: ["1", "2", "3", "4", "5", "6", "7", "8"]) { press in
            guard let n = Int(press.characters), press.modifiers.isEmpty else { return .ignored }
            let s = model.focus
            model.select(s, model.bank[s.rawValue] * 8 + n - 1)
            return .handled
        }
        .onKeyPress(.upArrow) { model.focus = Part(rawValue: (model.focus.rawValue + 3) % 4)!; return .handled }
        .onKeyPress(.downArrow) { model.focus = Part(rawValue: (model.focus.rawValue + 1) % 4)!; return .handled }
        .onKeyPress(.escape) { if model.learnParam != nil { model.cancelLearn(); return .handled }; return .ignored }
        .focusable()
        .focusEffectDisabled()
    }
}

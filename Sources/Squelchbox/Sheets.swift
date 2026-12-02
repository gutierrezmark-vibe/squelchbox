import SwiftUI
import CoreMIDI
import SquelchCore
import SQDSP

struct ExportSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @StateObject private var o = Box<ExportOptions>(ExportOptions())
    @AppStorage("exportFormat") private var formatRaw = AudioExportFormat.wav24.rawValue
    @AppStorage("exportRate") private var rate = 48_000.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Export").font(.title2.bold())
            Form {
                Picker("Format", selection: $formatRaw) { ForEach(AudioExportFormat.allCases) { Text($0.rawValue).tag($0.rawValue) } }
                Picker("Sample rate", selection: $rate) {
                    Text("44.1 kHz").tag(44_100.0); Text("48 kHz").tag(48_000.0); Text("88.2 kHz").tag(88_200.0); Text("96 kHz").tag(96_000.0)
                }
                if model.songMode && model.songLength > 0 {
                    Toggle("Export the song arrangement (\(model.songLength) bars)", isOn: $o.v.useSong)
                }
                if !(model.songMode && model.songLength > 0 && o.v.useSong) {
                    Stepper("Length: \(o.v.bars) bar\(o.v.bars == 1 ? "" : "s") of the current patterns", value: $o.v.bars, in: 1...256)
                }
                Stepper(String(format: "Tail (delay / decay): %.1f s", o.v.tailSeconds), value: $o.v.tailSeconds, in: 0...10, step: 0.5)
                Toggle("Separate stems (one file per section)", isOn: $o.v.stems)
                Toggle("Normalize to −0.3 dBFS", isOn: $o.v.normalize)
            }
            .formStyle(.grouped)
            HStack {
                Button("Export MIDI File…") { o.v.format = fmt; o.v.sampleRate = rate; dismiss(); model.exportMIDI(o.v) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export Audio…") { o.v.format = fmt; o.v.sampleRate = rate; dismiss(); model.exportAudio(o.v) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 480)
    }
    var fmt: AudioExportFormat { AudioExportFormat(rawValue: formatRaw) ?? .wav24 }
}

struct MIDISheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @StateObject private var refresh = Box<Int>(0)
    @StateObject private var devices = Box<[AudioDevice]>(AudioHost.outputDevices())

    var body: some View {
        let midi = model.midi
        let _ = refresh.v
        VStack(alignment: .leading, spacing: 12) {
            Text("MIDI & Audio").font(.title2.bold())
            Form {
                Section("Inputs") {
                    Text(midi.sources().map(\.name).joined(separator: ", ").ifEmpty("No MIDI inputs found")).font(.caption).foregroundColor(.secondary)
                    Text("All inputs are merged. Other apps can also send to the virtual port “Squelchbox In”.").font(.caption2).foregroundColor(.secondary)
                    Toggle("Notes play the focused section (otherwise: Ch 1 BL1, Ch 2 BL2, Ch 10 DR8, Ch 11 DR9)", isOn: Binding(get: { midi.followFocus }, set: { midi.followFocus = $0; midi.saveSettings(); refresh.v += 1 }))
                    Toggle("Sync to external MIDI clock (start/stop/song position)", isOn: $model.extSync)
                    Text("Program Change on a section's channel selects patterns 1–32.").font(.caption2).foregroundColor(.secondary)
                }
                Section("Outputs") {
                    Toggle("Send sequenced notes (BL1 Ch 1, BL2 Ch 2, DR8 Ch 10, DR9 Ch 11)", isOn: $model.notesOut)
                    Toggle("Send MIDI clock + start/stop", isOn: $model.clockOut)
                    Picker("Also send to", selection: Binding(get: { midi.destination }, set: { midi.destination = $0; refresh.v += 1 })) {
                        Text("Only the virtual port “Squelchbox Out”").tag(MIDIEndpointRef(0))
                        ForEach(midi.destinations()) { Text($0.name).tag($0.id) }
                    }
                }
                Section("Controller mappings") {
                    Text("Right-click any knob → MIDI Learn. Defaults: CC74 cutoff, CC71 reso, CC79 env mod, CC75 decay, CC76 accent, CC77 tune, CC78 drive (Ch 1/2); CC7 level, CC10 pan, CC91 delay per section; effects on Ch 16 CC20–30.")
                        .font(.caption).foregroundColor(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(midi.mappings.sorted(by: { $0.key < $1.key }), id: \.key) { k, v in
                                HStack {
                                    Text("Ch \((k >> 8) + 1)  CC \(k & 0x7F)").font(.system(size: 11, design: .monospaced)).frame(width: 110, alignment: .leading)
                                    Text(model.paramLabel(v)).font(.system(size: 11))
                                    Spacer()
                                    Button { model.clearMapping(v); refresh.v += 1 } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain)
                                }
                            }
                        }
                    }.frame(height: 140)
                    HStack {
                        Button("Reset to defaults") { midi.mappings = MIDIHost.defaultMappings(); refresh.v += 1 }
                        Button("Clear all") { midi.mappings = [:]; refresh.v += 1 }
                    }
                }
                Section("Audio output") {
                    Picker("Device", selection: Binding(get: { model.audio.currentDevice }, set: { model.audio.selectDevice($0); refresh.v += 1 })) {
                        ForEach(devices.v) { Text($0.name).tag($0.id) }
                    }
                    Text(String(format: "%.0f Hz", model.audio.sampleRate) + (model.audio.lastError.map { " — \($0)" } ?? "")).font(.caption).foregroundColor(.secondary)
                }
            }
            .formStyle(.grouped)
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20).frame(width: 620, height: 680)
    }
}

extension String { func ifEmpty(_ s: String) -> String { isEmpty ? s : self } }

# Squelchbox

A native Apple-silicon (arm64) re-imagining of the 1997 software groovebox concept: two acid bass-line
synths, two analog-style drum machines, Distortion / Pattern-Controlled Filter / Compressor / Delay, pattern and
song modes. Clean-room: original DSP code, synthesized sounds (no samples), original UI.
How the original was analysed: `docs/REVERSE_ENGINEERING.md`.

## Build & run
```bash
./scripts/build_app.sh          # -> dist/Squelchbox.app (+ dist/sqrender CLI)
open dist/Squelchbox.app
```
Needs only the Xcode Command Line Tools (Swift 6.x, macOS 14+).

## What's in it
- **Bass Line 1/2** — saw/square oscillator, 24 dB resonant ladder filter, env mod, decay, accent (with the
  cumulative accent "sweep"), slide/glide, octave up/down, drive. Piano-roll step editor (click to set a note,
  click again for a rest, drag to paint), DOWN/UP/ACC/SLIDE rows.
- **Drum Unit 8 / 9** — fully synthesized kits (BD, SD, toms/congas, rim/claves, clap/maracas, cowbell, cymbal,
  hats, crash, ride), accent row, per-step accent and flams on Unit 9 (⇧-click accent, ⌥-click or FLAM for flams).
- 4 banks × 8 patterns per section, 1–16 steps, per-section shuffle, queued pattern changes.
- **Mixer** with Dist/PCF/Comp routing, delay sends, pan, mute/solo, meters. **PCF** with 54 preset envelope patterns.
- **Compressor** (insert on one section or the master): threshold, ratio, attack, release, **makeup gain** (0–24 dB,
  with an AUTO button that matches the recent average gain reduction), 6 dB soft knee. Display: transfer curve with
  the live operating point, IN / GR / OUT meters with dB scales and peak hold, and a 4-second gain-reduction history.
- **Delay** (send): tempo-synced (steps × 1/16, 1/8 triplet or dotted 1/16) or free time up to 2 s, ping-pong, stereo
  spread, low cut / high cut and drive inside the feedback loop, tape-style modulation (depth + rate), ducking under
  the dry signal, return level and pan. An echo timeline shows every repeat and its level per channel.
- **Two LFOs**, each routable to any continuous knob (synth, drums, mixer, effects): pick a destination in the LFO
  panel or right-click a knob → *Modulate with LFO*. Sine, triangle, ramps, square, sample & hold, smooth random;
  tempo-synced (1/32 to 8 bars, triplets, dotted; locked to the song position) or free 0.02–20 Hz; bipolar depth and
  phase. Modulated knobs show a live ring.
- **Song mode**: record pattern changes and knob moves in real time; arranger grid; loop; insert/delete bars.
- Undo/redo, copy/paste patterns, shift, transpose, random/alter (mutate), session autosave.

## Modern additions
- **Scale Lock / Quantize to Scale** per bass line (18 scales, any root): quantizes playback, live MIDI input,
  random/alter/transpose, and a QUANTIZE button conforms an existing pattern.
- **Acid generators**: 🎲 ACID PATCH (musical acid line in-scale + a matching sound), ACID LINE, 🎲 GROOVE
  (Acid House / Techno / Electro / Breaks / Minimal), and **ACID JAM** (new key, both lines, both kits, sounds,
  tempo — one click, ⌘J).
- **Export**: WAV 16/24/32f, AIFF, CAF, FLAC, Apple Lossless, AAC; 44.1–96 kHz; per-section stems; normalize;
  TPDF dither on 16-bit; Standard MIDI File (4 tracks, exactly as played incl. shuffle/slides/song).
- **MIDI**: all inputs merged + virtual "Squelchbox In/Out" ports; right-click any knob → MIDI Learn; default CC
  map (CC74 cutoff, 71 reso, 79 env mod, 75 decay, 76 accent, 77 tune, 78 drive on Ch 1/2; CC7/10/91 per section;
  effects on Ch 16 CC20–30); play the bass lines/drums from a keyboard (follows focus, or Ch 1/2/10/11);
  Program Change selects patterns; MIDI clock in (start/stop/song position) and clock + notes out.
- Import of legacy `.rbs` songs (patterns, lengths, tempo, synth knobs). Native format: `.sqbox` (JSON).

## Keys
Space play/stop · ⌘R record · ⌘M song/pattern · 1–8 pattern in focused section · ↑/↓ focus ·
⌘J acid jam · ⌥⌘R random patch · ⌥⌘Q quantize · ⌘E export · ⌘Z/⇧⌘Z undo/redo · double-click knob = default ·
⌥-drag = fine.

## Headless renderer
`dist/sqrender out.wav [--rbs song.rbs] [--bars 8] [--format flac24] [--midi out.mid] [--stems] [--diag]`

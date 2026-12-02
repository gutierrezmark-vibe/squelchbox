# ReBirth RB-338 — reverse-engineering notes

Target: `rebirth_iso_installation.iso` (231 MB, volume `RB338V20`, ReBirth 2.0.1, Oct 1998).
These notes drive a **clean-room** rebuild (Squelchbox). Nothing from the original
(code, bitmaps, samples, PCF tables, demo songs, manual text) ships in Squelchbox; the
findings below describe behaviour and the song-file layout for import compatibility.

## Disc layout (observed)
- Hybrid disc: ISO 9660 side (Windows) + Apple partition map with one `Apple_HFS`
  partition ("Toast 3.5 PPC Partition") starting at block 451333. The image is exactly
  451332 blocks long, so **the Mac partition was never captured**; only the Windows build
  is present.
- `Install ReBirth RB-338.EXE`: 16-bit NE stub of a **Wise** installer; payload is a
  sequence of raw-deflate streams. 51 streams recovered: `ReBirth RB-338.exe`
  (PE32 x86, 1.59 MB), ReWire DLL (`TopHat…`, registry key `Propellerhead Software\ReWire`),
  MSVCRT, an engine DLL (2.4 MB), WinHelp file, 232-page PDF manual, 17 demo `.rbs` songs,
  4 large data blobs (graphics/sounds, not used).
- `RB20FUL.DAT`: 128 MiB of high-entropy data behind a copyright header — the CD-check
  key file (copy protection). Not needed.

## Functional model (from manual + binary strings)
- Four sections: two bass-line synths ("303"), two drum machines ("808", "909").
- Each section: 4 banks × 8 patterns = 32 patterns; length 1–16 sixteenths; per-section
  shuffle switch, one global shuffle amount (~2 o'clock ≈ triplet feel); section on/off.
- Pattern changes are queued and take effect when the current pattern wraps.
- Synth step: pitch C..C (13 keys), note/rest, octave up, octave down (both = none),
  accent, slide (slide set on the note you slide *from*; consecutive slides tie into
  one legato phrase; sliding from a rest still glides).
- Synth knobs: waveform (saw/square), tune (±12 semitones), cutoff, resonance, env mod,
  decay, accent. Accented notes are louder, shorter and brighter; with accent knob at 0
  they are only shorter. A "vintage" switch shortens the filter decay.
- 808: AC BD SD LT MT HT RS CP CB CY OH CH with shared slots (toms↔congas, RS↔claves,
  CP↔maracas); CH chokes OH.
- 909: AC BD SD LT MT HT RS CP CH OH CC RC; per-step accent; flam mode with flam width;
  CH/OH share a level; CH chokes OH.
- Effects: Distortion (insert, amount + shape, available on every section, one control
  set), PCF (one insert: 2-pole LP/BP filter driven by preset envelope patterns, freq /
  Q / amount / decay; 0–5 even retrigs, 6–11 simple rhythms, 12–17 sweeps, 18–21 random,
  22–33 complex with dynamics, 34–45 32nd-note, 46+ mixed), Compressor (one insert:
  a section in mono or the master in stereo; threshold, ratio), Delay (send; length in
  16ths or 8th-note triplets up to 32, feedback, pan). Signal order: Dist → PCF → Comp,
  Delay last.
- Mixer per section: level, pan, delay send, Dist/PCF/Comp switches, mute (not automated).
- Song mode: records pattern changes and knob moves per bar; loop start/length; record;
  ±10-bar wind. Tempo 20–500 BPM.
- Edit functions: clear, copy/paste, shift pattern/drum left/right (always 16 steps),
  random pattern/pitches/accents/drum, alter (shuffle existing data), transpose ±12.
- MIDI: CC remote control with standard and "quick" mappings, MIDI clock + song position
  sync, export to AIFF/WAV.

## `.rbs` song file (observed; offsets big-endian)
IFF-like: `CAT ` + u32 size + form `RB40`, then chunks (`tag`, u32 len, payload, pad to even):

| chunk | len | content |
|---|---|---|
| `HEAD` | 256 | magic + copyright string |
| `GLOB` | 512 | `[2..5]` u32 **tempo × 1000** (e.g. 140000 = 140 BPM); mod name/URL |
| `USRI` | 712 | author + free-text song info |
| `CAT DEVL` | — | device state: `MIXR`(64, `[0]` master level), `DELY`(8), `PCF `(12), `DIST`(8), `COMP`(8), `303 `×2 (1097), `808 `(6238), `909 `(6239) |
| `CAT TRKL` | — | `TRAK` chunks: song automation (not decoded — **unknown**) |

`303 ` chunk: 9-byte header then 32 patterns × 34 bytes.
- Header (inferred): `[1]` selected pattern 0–31, `[2..7]` tune, cutoff, reso, env mod,
  decay, accent (0–127), `[8]` waveform.
- Pattern: `[0]` unused, `[1]` length (0 → 16), then 16 steps × 2 bytes `[pitch 0–12][flags]`.
- Flags: `0x10` rest, `0x08` octave down, `0x04` octave up (**observed**: transposed
  copies of one pattern move a wrapped pitch into these bits), `0x01` accent, `0x02` slide
  (**inferred** from frequency and next-note correlation; medium confidence).
- A pattern of all-zero bytes is a 16-note low-C line (ReBirth 1.0 default); `Clear`
  writes pitch 0 + `0x10`.

`808 ` chunk: 30-byte header (knobs), `909 `: 31-byte header; then 32 patterns × 194 bytes:
`[1]` length, then 16 steps × 12 bytes, one byte per instrument in panel order
(808: AC BD SD LT MT HT RS CP CB CY OH CH; 909: AC BD SD LT MT HT RS CP CH OH CC RC —
confirmed by per-column beat-position statistics: BD on downbeats, OH on off-beats,
CH evenly spread, crash on bar starts). 808 cells are 0/1; 909 cells are 0–3
(inferred: 1 hit, 2 accent, 3 flam).

## Unknowns
- `TRAK` automation encoding, PCF/DIST/COMP/DELY byte mapping, 808/909 header knob order.
  The importer brings in tempo, all patterns, lengths and synth knobs; mixer/FX use
  defaults.

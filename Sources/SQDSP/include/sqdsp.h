// Squelchbox DSP core — original clean-room implementation.
#ifndef SQDSP_H
#define SQDSP_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SQ_NSEC 4        // 0 = Bass 1, 1 = Bass 2, 2 = Drum 8, 3 = Drum 9
#define SQ_NPAT 32       // 4 banks x 8
#define SQ_NSTEP 16
#define SQ_NDRUM 12
#define SQ_MAXBARS 512
#define SQ_NPARAM 160
#define SQ_NPCF 54

// synth step flags
enum { SQ_ACCENT = 1, SQ_SLIDE = 2, SQ_UP = 4, SQ_DOWN = 8, SQ_REST = 16 };

typedef struct {
    uint8_t pitch[SQ_NSTEP];   // 0..12 (C..C)
    uint8_t flags[SQ_NSTEP];
    uint8_t length;            // 1..16
} SQSynthPattern;

typedef struct {
    uint8_t cell[SQ_NSTEP][SQ_NDRUM]; // 0 off, 1 hit, 2 accent (DR9), 3 flam (DR9)
    uint8_t length;
} SQDrumPattern;

// ---- parameter ids (all values normalised 0..1) ----
enum {
    // bass synths: base + offset (Bass 1 base 0, Bass 2 base 10)
    SQP_S1 = 0, SQP_S2 = 10,
    SQS_WAVE = 0, SQS_TUNE, SQS_CUTOFF, SQS_RESO, SQS_ENVMOD, SQS_DECAY, SQS_ACCENT, SQS_DRIVE,

    // drum 8 (20..44)
    SQP8_AC = 20, SQP8_BD_LVL, SQP8_BD_TONE, SQP8_BD_DECAY, SQP8_SD_LVL, SQP8_SD_TONE, SQP8_SD_SNAPPY,
    SQP8_LT_LVL, SQP8_LT_TUNE, SQP8_MT_LVL, SQP8_MT_TUNE, SQP8_HT_LVL, SQP8_HT_TUNE,
    SQP8_RS_LVL, SQP8_CP_LVL, SQP8_CB_LVL, SQP8_CY_LVL, SQP8_CY_TONE, SQP8_CY_DECAY,
    SQP8_OH_LVL, SQP8_OH_DECAY, SQP8_CH_LVL, SQP8_SW_TOM, SQP8_SW_RS, SQP8_SW_CP,

    // drum 9 (48..75)
    SQP9_AC = 48, SQP9_BD_LVL, SQP9_BD_TUNE, SQP9_BD_ATTACK, SQP9_BD_DECAY,
    SQP9_SD_LVL, SQP9_SD_TUNE, SQP9_SD_TONE, SQP9_SD_SNAPPY,
    SQP9_LT_LVL, SQP9_LT_TUNE, SQP9_LT_DECAY, SQP9_MT_LVL, SQP9_MT_TUNE, SQP9_MT_DECAY,
    SQP9_HT_LVL, SQP9_HT_TUNE, SQP9_HT_DECAY, SQP9_RS_LVL, SQP9_CP_LVL,
    SQP9_HH_LVL, SQP9_CH_DECAY, SQP9_OH_DECAY, SQP9_CC_LVL, SQP9_CC_TUNE, SQP9_RC_LVL, SQP9_RC_TUNE, SQP9_FLAM,

    // mixer: base + sec*stride + offset
    SQP_MIX = 80, SQM_STRIDE = 6,
    SQM_LEVEL = 0, SQM_PAN, SQM_DELAY, SQM_DIST, SQM_PCF, SQM_COMP,

    SQP_DIST_ON = 104, SQP_DIST_AMT, SQP_DIST_SHAPE,
    SQP_PCF_ON = 107, SQP_PCF_PAT, SQP_PCF_MODE, SQP_PCF_FREQ, SQP_PCF_Q, SQP_PCF_AMT, SQP_PCF_DECAY,
    SQP_COMP_ON = 114, SQP_COMP_THRESH, SQP_COMP_RATIO, SQP_COMP_MASTER,
    SQP_DLY_ON = 118, SQP_DLY_STEPS, SQP_DLY_TRIP, SQP_DLY_FB, SQP_DLY_PAN,
    SQP_MASTER = 123, SQP_SHUFFLE = 124,

    // compressor extras
    SQP_COMP_MAKEUP = 128, SQP_COMP_ATTACK, SQP_COMP_RELEASE,
    // delay extras
    SQP_DLY_MODE = 132,      // 0 = tempo sync, 1 = free (ms)
    SQP_DLY_MS, SQP_DLY_DOTTED, SQP_DLY_PINGPONG, SQP_DLY_SPREAD,
    SQP_DLY_LOWCUT, SQP_DLY_HICUT, SQP_DLY_DRIVE, SQP_DLY_MOD, SQP_DLY_RATE,
    SQP_DLY_RETURN, SQP_DLY_DUCK,   // 132..143

    // two LFOs: base + k*SQL_STRIDE + offset
    SQP_LFO1 = 144, SQP_LFO2 = 151, SQL_STRIDE = 7,
    SQL_WAVE = 0,    // 0 sine, 1 triangle, 2 ramp up, 3 ramp down, 4 square, 5 sample & hold, 6 smooth random
    SQL_SYNC,        // 1 = tempo sync
    SQL_DIV,         // sync division index (see sq_lfo_div_steps)
    SQL_RATE,        // free rate 0.02 * 1000^v Hz
    SQL_DEPTH,       // bipolar, 0.5 = none
    SQL_DEST,        // destination param id + 1 (0 = none), 161 steps
    SQL_PHASE,       // phase offset
};
#define SQ_NLFO 2
#define SQ_NLFODIV 14

typedef struct {
    const char *name;     // short label
    float def;            // default (normalised)
    int steps;            // 0 = continuous, otherwise number of discrete positions
    int used;
} SQParamInfo;

const SQParamInfo *sq_param_info(int id);

// ---- persistent song state (plain data; safe to memcpy) ----
typedef struct {
    float param[SQ_NPARAM];
    SQSynthPattern synth[2][SQ_NPAT];
    SQDrumPattern drum[2][SQ_NPAT];
    int8_t curPat[SQ_NSEC];          // -1 = section off
    uint8_t shuffleOn[SQ_NSEC];
    uint8_t mute[SQ_NSEC];
    uint8_t solo[SQ_NSEC];
    double bpm;
    int songMode;
    int songLen;
    int loopOn, loopStart, loopLen;
    uint8_t scaleOn[2], scaleRoot[2];
    uint16_t scaleMask[2];
    uint8_t vintage;
    int16_t songPat[SQ_MAXBARS][SQ_NSEC];               // -2 = no entry, -1 = off
    uint8_t autom[SQ_MAXBARS][SQ_NSTEP][SQ_NPARAM];     // 255 = no event, else 0..127
} SQState;

typedef struct SQEngine SQEngine;

typedef struct {
    int playing, recording;
    int globalStep;           // song position in 16ths
    int bar;
    int pos[SQ_NSEC];         // current step per section
    int curPat[SQ_NSEC];
    int queuedPat[SQ_NSEC];   // -3 = none
    float peak[SQ_NSEC + 1][2];  // sections (mono in [0]) + master L/R
    float compGR;             // dB of gain reduction this block (<= 0)
    float compInDb;           // detector level this block (dBFS, -120 when idle)
    float compOutDb;          // in + GR + makeup
    int compTarget;           // -1 none, 0..3 section, 4 master
    float dlyPeak;            // delay return peak (linear)
    float dlyTimeMs;          // current left delay time
    float lfoVal[SQ_NLFO];    // current LFO outputs, -1..1
    float pcfEnv;
    double bpm;
    int extSync;
    int songLen;
} SQStatus;

// lifecycle
SQEngine *sq_create(double sampleRate);
void sq_destroy(SQEngine *e);
void sq_set_sample_rate(SQEngine *e, double sr);
SQState *sq_state(SQEngine *e);
void sq_state_defaults(SQState *s);
void sq_copy_state(SQEngine *dst, const SQEngine *src);
void sq_reset_runtime(SQEngine *e);

// audio
void sq_render(SQEngine *e, float *left, float *right, int frames);

// transport
void sq_play(SQEngine *e);
void sq_stop(SQEngine *e);
void sq_set_record(SQEngine *e, int on);
void sq_locate(SQEngine *e, int bar);
void sq_set_ext_sync(SQEngine *e, int on);

// realtime controls (main or MIDI thread)
void sq_set_param(SQEngine *e, int id, float v);
float sq_get_param(SQEngine *e, int id);
void sq_touch(SQEngine *e, int id, int touching);
void sq_select_pattern(SQEngine *e, int sec, int pat);   // queued in pattern mode; -1 = off
void sq_stem_mask(SQEngine *e, int mask);                 // bit per section (0 = all)

// live input — producer 0 = UI thread, producer 1 = MIDI thread
void sq_live_note(SQEngine *e, int producer, int sec, int note, int vel); // vel 0 = note off; sec 0/1 synth, 2/3 drum (note = instrument 0..11)
void sq_midi_clock(SQEngine *e, int type, int value);  // type: 0 tick, 1 start, 2 stop, 3 continue, 4 song position (16ths)

void sq_get_status(SQEngine *e, SQStatus *out);

// outgoing MIDI events produced by the sequencer (drained by the host)
typedef struct { uint8_t status, d1, d2, pad; } SQMidiOut;
int sq_drain_midi(SQEngine *e, SQMidiOut *out, int max);
void sq_set_midi_out(SQEngine *e, int notesOn, int clockOn);

// scale helpers
int sq_quantize(int note, int root, uint16_t mask);

// LFO helpers
float sq_lfo_div_steps(int idx);            // period of a sync division in 16th steps
const char *sq_lfo_div_name(int idx);
int sq_param_modulatable(int id);           // 1 if an LFO may target this parameter

// PCF preset pattern access (for UI drawing): returns length in 32nds and fills levels (0 = no trigger)
int sq_pcf_pattern(int idx, float *levels, float *attacks, int max);

// ---- flat state accessors (access.c) ----
int sq_synth_pitch(SQEngine *e, int s, int pat, int step);
int sq_synth_flags(SQEngine *e, int s, int pat, int step);
void sq_set_synth_step(SQEngine *e, int s, int pat, int step, int pitch, int flags);
int sq_drum_cell(SQEngine *e, int m, int pat, int step, int inst);
void sq_set_drum_cell(SQEngine *e, int m, int pat, int step, int inst, int v);
int sq_pattern_length(SQEngine *e, int sec, int pat);
void sq_set_pattern_length(SQEngine *e, int sec, int pat, int len);
int sq_song_pat(SQEngine *e, int bar, int sec);
void sq_set_song_pat(SQEngine *e, int bar, int sec, int v);
int sq_autom(SQEngine *e, int bar, int step, int p);
void sq_set_autom(SQEngine *e, int bar, int step, int p, int v);
void sq_clear_autom(SQEngine *e, int p);
int sq_has_autom(SQEngine *e, int p);
void sq_song_insert_bars(SQEngine *e, int at, int n);
void sq_song_delete_bars(SQEngine *e, int at, int n);
int sq_cur_pat(SQEngine *e, int sec);
int sq_get_shuffle_on(SQEngine *e, int sec);
void sq_set_shuffle_on(SQEngine *e, int sec, int on);
int sq_get_mute(SQEngine *e, int sec);
void sq_set_mute(SQEngine *e, int sec, int on);
int sq_get_solo(SQEngine *e, int sec);
void sq_set_solo(SQEngine *e, int sec, int on);
double sq_get_bpm(SQEngine *e);
void sq_set_bpm(SQEngine *e, double bpm);
int sq_get_song_mode(SQEngine *e);
void sq_set_song_mode(SQEngine *e, int on);
int sq_get_song_len(SQEngine *e);
void sq_set_song_len(SQEngine *e, int n);
void sq_get_loop(SQEngine *e, int *on, int *start, int *len);
void sq_set_loop(SQEngine *e, int on, int start, int len);
void sq_get_scale(SQEngine *e, int s, int *on, int *root, int *mask);
void sq_set_scale(SQEngine *e, int s, int on, int root, int mask);
int sq_get_vintage(SQEngine *e);
void sq_set_vintage(SQEngine *e, int on);
void sq_set_cur_pat_direct(SQEngine *e, int sec, int pat);
void sq_reset_state(SQEngine *e);

#ifdef __cplusplus
}
#endif
#endif

// Flat accessors so Swift does not have to deal with fixed-size C arrays (imported as tuples).
#include "sqdsp.h"
#include <string.h>

#define ST(e) sq_state(e)
static int okp(int pat) { return pat >= 0 && pat < SQ_NPAT; }
static int oks(int step) { return step >= 0 && step < SQ_NSTEP; }

int sq_synth_pitch(SQEngine *e, int s, int pat, int step) { return (s >= 0 && s < 2 && okp(pat) && oks(step)) ? ST(e)->synth[s][pat].pitch[step] : 0; }
int sq_synth_flags(SQEngine *e, int s, int pat, int step) { return (s >= 0 && s < 2 && okp(pat) && oks(step)) ? ST(e)->synth[s][pat].flags[step] : SQ_REST; }
void sq_set_synth_step(SQEngine *e, int s, int pat, int step, int pitch, int flags) {
    if (!(s >= 0 && s < 2 && okp(pat) && oks(step))) return;
    if (pitch < 0) pitch = 0;
    if (pitch > 12) pitch = 12;
    ST(e)->synth[s][pat].pitch[step] = (uint8_t)pitch;
    ST(e)->synth[s][pat].flags[step] = (uint8_t)(flags & 0x1F);
}
int sq_drum_cell(SQEngine *e, int m, int pat, int step, int inst) {
    return (m >= 0 && m < 2 && okp(pat) && oks(step) && inst >= 0 && inst < SQ_NDRUM) ? ST(e)->drum[m][pat].cell[step][inst] : 0;
}
void sq_set_drum_cell(SQEngine *e, int m, int pat, int step, int inst, int v) {
    if (m >= 0 && m < 2 && okp(pat) && oks(step) && inst >= 0 && inst < SQ_NDRUM) ST(e)->drum[m][pat].cell[step][inst] = (uint8_t)v;
}
int sq_pattern_length(SQEngine *e, int sec, int pat) {
    if (!okp(pat) || sec < 0 || sec >= SQ_NSEC) return 16;
    int l = sec < 2 ? ST(e)->synth[sec][pat].length : ST(e)->drum[sec - 2][pat].length;
    return (l < 1 || l > 16) ? 16 : l;
}
void sq_set_pattern_length(SQEngine *e, int sec, int pat, int len) {
    if (!okp(pat) || sec < 0 || sec >= SQ_NSEC) return;
    if (len < 1) len = 1;
    if (len > 16) len = 16;
    if (sec < 2) ST(e)->synth[sec][pat].length = (uint8_t)len; else ST(e)->drum[sec - 2][pat].length = (uint8_t)len;
}
int sq_song_pat(SQEngine *e, int bar, int sec) { return (bar >= 0 && bar < SQ_MAXBARS && sec >= 0 && sec < SQ_NSEC) ? ST(e)->songPat[bar][sec] : -2; }
void sq_set_song_pat(SQEngine *e, int bar, int sec, int v) { if (bar >= 0 && bar < SQ_MAXBARS && sec >= 0 && sec < SQ_NSEC) ST(e)->songPat[bar][sec] = (int16_t)v; }
int sq_autom(SQEngine *e, int bar, int step, int p) { return (bar >= 0 && bar < SQ_MAXBARS && oks(step) && p >= 0 && p < SQ_NPARAM) ? ST(e)->autom[bar][step][p] : 255; }
void sq_set_autom(SQEngine *e, int bar, int step, int p, int v) { if (bar >= 0 && bar < SQ_MAXBARS && oks(step) && p >= 0 && p < SQ_NPARAM) ST(e)->autom[bar][step][p] = (uint8_t)v; }
void sq_clear_autom(SQEngine *e, int p) {
    if (p < 0) { memset(ST(e)->autom, 255, sizeof ST(e)->autom); return; }
    for (int b = 0; b < SQ_MAXBARS; b++) for (int s = 0; s < SQ_NSTEP; s++) ST(e)->autom[b][s][p] = 255;
}
int sq_has_autom(SQEngine *e, int p) {
    for (int b = 0; b < SQ_MAXBARS; b++) for (int s = 0; s < SQ_NSTEP; s++) if (ST(e)->autom[b][s][p] != 255) return 1;
    return 0;
}
void sq_song_insert_bars(SQEngine *e, int at, int n) {
    SQState *s = ST(e);
    if (at < 0 || at >= SQ_MAXBARS || n <= 0) return;
    for (int b = SQ_MAXBARS - 1; b >= at + n; b--) {
        memcpy(s->songPat[b], s->songPat[b - n], sizeof s->songPat[b]);
        memcpy(s->autom[b], s->autom[b - n], sizeof s->autom[b]);
    }
    for (int b = at; b < at + n && b < SQ_MAXBARS; b++) {
        for (int k = 0; k < SQ_NSEC; k++) s->songPat[b][k] = at > 0 ? s->songPat[at - 1][k] : -2;
        memset(s->autom[b], 255, sizeof s->autom[b]);
    }
    s->songLen += n;
    if (s->songLen > SQ_MAXBARS) s->songLen = SQ_MAXBARS;
}
void sq_song_delete_bars(SQEngine *e, int at, int n) {
    SQState *s = ST(e);
    if (at < 0 || at >= SQ_MAXBARS || n <= 0) return;
    for (int b = at; b < SQ_MAXBARS; b++) {
        int src = b + n;
        if (src < SQ_MAXBARS) { memcpy(s->songPat[b], s->songPat[src], sizeof s->songPat[b]); memcpy(s->autom[b], s->autom[src], sizeof s->autom[b]); }
        else { for (int k = 0; k < SQ_NSEC; k++) s->songPat[b][k] = -2; memset(s->autom[b], 255, sizeof s->autom[b]); }
    }
    s->songLen -= n;
    if (s->songLen < 0) s->songLen = 0;
}

int sq_cur_pat(SQEngine *e, int sec) { return ST(e)->curPat[sec & 3]; }
int sq_get_shuffle_on(SQEngine *e, int sec) { return ST(e)->shuffleOn[sec & 3]; }
void sq_set_shuffle_on(SQEngine *e, int sec, int on) { ST(e)->shuffleOn[sec & 3] = (uint8_t)on; }
int sq_get_mute(SQEngine *e, int sec) { return ST(e)->mute[sec & 3]; }
void sq_set_mute(SQEngine *e, int sec, int on) { ST(e)->mute[sec & 3] = (uint8_t)on; }
int sq_get_solo(SQEngine *e, int sec) { return ST(e)->solo[sec & 3]; }
void sq_set_solo(SQEngine *e, int sec, int on) { ST(e)->solo[sec & 3] = (uint8_t)on; }
double sq_get_bpm(SQEngine *e) { return ST(e)->bpm; }
void sq_set_bpm(SQEngine *e, double bpm) { if (bpm < 20) bpm = 20; if (bpm > 500) bpm = 500; ST(e)->bpm = bpm; }
int sq_get_song_mode(SQEngine *e) { return ST(e)->songMode; }
void sq_set_song_mode(SQEngine *e, int on) { ST(e)->songMode = on; }
int sq_get_song_len(SQEngine *e) { return ST(e)->songLen; }
void sq_set_song_len(SQEngine *e, int n) { ST(e)->songLen = n < 0 ? 0 : (n > SQ_MAXBARS ? SQ_MAXBARS : n); }
void sq_get_loop(SQEngine *e, int *on, int *start, int *len) { *on = ST(e)->loopOn; *start = ST(e)->loopStart; *len = ST(e)->loopLen; }
void sq_set_loop(SQEngine *e, int on, int start, int len) { ST(e)->loopOn = on; ST(e)->loopStart = start < 0 ? 0 : start; ST(e)->loopLen = len < 1 ? 1 : len; }
void sq_get_scale(SQEngine *e, int s, int *on, int *root, int *mask) { *on = ST(e)->scaleOn[s & 1]; *root = ST(e)->scaleRoot[s & 1]; *mask = ST(e)->scaleMask[s & 1]; }
void sq_set_scale(SQEngine *e, int s, int on, int root, int mask) { ST(e)->scaleOn[s & 1] = (uint8_t)on; ST(e)->scaleRoot[s & 1] = (uint8_t)(root % 12); ST(e)->scaleMask[s & 1] = (uint16_t)mask; }
int sq_get_vintage(SQEngine *e) { return ST(e)->vintage; }
void sq_set_vintage(SQEngine *e, int on) { ST(e)->vintage = (uint8_t)on; }
void sq_set_cur_pat_direct(SQEngine *e, int sec, int pat) { ST(e)->curPat[sec & 3] = (int8_t)pat; }
void sq_reset_state(SQEngine *e) { sq_state_defaults(ST(e)); }

// Squelchbox engine: sequencer, bass voices, drum voices, effects, mixer.
// Original implementation (virtual-analog / modelled synthesis, no samples).
#include "sqdsp.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <stdatomic.h>

#define PI_F 3.14159265358979f
#define TWO_PI_F 6.28318530717959f

static inline float clampf(float x, float a, float b) { return x < a ? a : (x > b ? b : x); }
static inline float softclip(float x) {
    float a = fabsf(x);
    if (a <= 0.8f) return x;
    float y = 0.8f + 0.2f * tanhf((a - 0.8f) / 0.2f);
    return x < 0 ? -y : y;
}
static inline float mtof(float n) { return 440.f * powf(2.f, (n - 69.f) / 12.f); }
static inline float decay_coef(float tau, float sr) { return tau <= 0 ? 0.f : expf(-1.f / (tau * sr)); }

typedef struct { uint32_t s; } Rng;
static inline float rnd(Rng *r) {
    r->s ^= r->s << 13; r->s ^= r->s >> 17; r->s ^= r->s << 5;
    return (float)(int32_t)r->s * (1.0f / 2147483648.0f);
}

// ---------- TPT state-variable filter ----------
typedef struct { float ic1, ic2; } SVF;
typedef struct { float lp, bp, hp; } SVFOut;
static inline float svf_g(float fc, float sr) { fc = clampf(fc, 8.f, sr * 0.47f); return tanf(PI_F * fc / sr); }
static inline SVFOut svf_tick(SVF *f, float x, float g, float k) {
    float a1 = 1.f / (1.f + g * (g + k)), a2 = g * a1, a3 = g * a2;
    float v3 = x - f->ic2;
    float v1 = a1 * f->ic1 + a2 * v3;
    float v2 = f->ic2 + a2 * f->ic1 + a3 * v3;
    f->ic1 = 2.f * v1 - f->ic1; f->ic2 = 2.f * v2 - f->ic2;
    SVFOut o = { v2, v1, x - k * v1 - v2 };
    return o;
}

static inline float polyblep(float t, float dt) {
    if (t < dt) { t /= dt; return t + t - t * t - 1.f; }
    if (t > 1.f - dt) { t = (t - 1.f) / dt; return t * t + t + t + 1.f; }
    return 0.f;
}

// ---------- PCF preset patterns (generated procedurally) ----------
#define PCF_MAX 128
typedef struct { int len; float lvl[PCF_MAX]; float atk[PCF_MAX]; } PcfPat;
static PcfPat g_pcf[SQ_NPCF];
static int g_pcf_built = 0;

static float lcg01(uint32_t *s) { *s = *s * 1664525u + 1013904223u; return (float)(*s >> 8) / 16777216.f; }

static void pcf_hits16(PcfPat *p, int len16, const int *hits, int n, float lvl) {
    p->len = len16 * 2;
    for (int i = 0; i < n; i++) if (hits[i] < len16) { p->lvl[hits[i] * 2] = lvl; p->atk[hits[i] * 2] = 0; }
}

static void pcf_build(void) {
    if (g_pcf_built) return;
    memset(g_pcf, 0, sizeof g_pcf);
    // 0..5: even retriggers (whole, half, quarter, 8th, 16th, 32nd)
    const int iv[6] = { 32, 16, 8, 4, 2, 1 };
    for (int i = 0; i < 6; i++) { PcfPat *p = &g_pcf[i]; p->len = 32; for (int t = 0; t < 32; t += iv[i]) p->lvl[t] = 1.f; }
    // 6..11: simple rhythms (16th grid)
    { int h[] = { 0, 3, 6, 9, 12 };            pcf_hits16(&g_pcf[6], 16, h, 5, 1); }
    { int h[] = { 0, 3, 8, 11 };               pcf_hits16(&g_pcf[7], 16, h, 4, 1); }
    { int h[] = { 2, 6, 10, 14 };              pcf_hits16(&g_pcf[8], 16, h, 4, 1); }
    { int h[] = { 0, 2, 3, 6, 8, 10, 11, 14 }; pcf_hits16(&g_pcf[9], 16, h, 8, 1); }
    { int h[] = { 0, 4, 7, 10, 12 };           pcf_hits16(&g_pcf[10], 16, h, 5, 1); }
    { int h[] = { 0, 3, 6, 8, 11, 14 };        pcf_hits16(&g_pcf[11], 16, h, 6, 1); }
    // 12..17: sweeps, one trigger per 16th with ramped levels
    for (int i = 0; i < 6; i++) {
        PcfPat *p = &g_pcf[12 + i];
        int bars = (i < 2) ? 1 : (i < 5 ? 2 : 4);
        int n = 16 * bars; p->len = n * 2;
        for (int s = 0; s < n; s++) {
            float x = (float)s / (float)(n - 1);
            float l = (i == 0 || i == 2) ? x : (i == 1 || i == 3) ? 1.f - x : (x < 0.5f ? 2 * x : 2 - 2 * x);
            p->lvl[s * 2] = 0.12f + 0.88f * l;
            p->atk[s * 2] = 0.3f;
        }
    }
    // 18..21: random sweeps
    for (int i = 0; i < 4; i++) {
        PcfPat *p = &g_pcf[18 + i]; uint32_t seed = 0x51EDu + (uint32_t)i * 977u;
        int n = 32; p->len = n * 2;
        float prev = 0.5f;
        for (int s = 0; s < n; s++) {
            if (i == 3 && (s & 1)) continue;
            float r = lcg01(&seed);
            float l = (i == 1) ? prev + (r - 0.5f) * 0.5f : r;
            l = clampf(l, 0.08f, 1.f); prev = l;
            p->lvl[s * 2] = l; p->atk[s * 2] = (i == 2) ? lcg01(&seed) * 0.8f : 0.15f;
        }
    }
    // 22..33: complex rhythms with dynamics and attacks; some odd lengths
    const int lens[12] = { 16, 16, 32, 16, 12, 16, 24, 32, 14, 16, 20, 32 };
    for (int i = 0; i < 12; i++) {
        PcfPat *p = &g_pcf[22 + i]; uint32_t seed = 0xC0DEu + (uint32_t)i * 7919u;
        int n = lens[i]; p->len = n * 2;
        for (int s = 0; s < n; s++) {
            float w = (s % 4 == 0) ? 0.95f : (s % 2 == 0 ? 0.6f : 0.35f);
            if (lcg01(&seed) < w) {
                p->lvl[s * 2] = clampf(w * (0.55f + 0.5f * lcg01(&seed)), 0.15f, 1.f);
                p->atk[s * 2] = (lcg01(&seed) < 0.3f) ? 0.4f + 0.5f * lcg01(&seed) : 0.f;
            }
        }
        if (p->lvl[0] == 0) p->lvl[0] = 1.f;
    }
    // 34..45: 32nd-note patterns
    for (int i = 0; i < 12; i++) {
        PcfPat *p = &g_pcf[34 + i]; uint32_t seed = 0xBEEFu + (uint32_t)i * 4099u;
        p->len = 32;
        for (int t = 0; t < 32; t++) {
            float l;
            switch (i % 6) {
                case 0: l = (t & 1) ? 0.45f : 1.f; break;
                case 1: l = 0.25f + 0.75f * (float)(t % 8) / 7.f; break;
                case 2: l = 1.f - 0.8f * (float)(t % 8) / 7.f; break;
                case 3: l = (t % 4 == 0) ? 1.f : 0.3f; break;
                case 4: l = ((t / 4) % 2) ? 0.f : 0.9f; break;
                default: l = 0.2f + 0.8f * lcg01(&seed); break;
            }
            if (i >= 6 && lcg01(&seed) < 0.25f) l = 0;
            if (t == 0 && l == 0) l = 1.f;
            p->lvl[t] = l;
        }
    }
    // 46..53: mixed variations
    for (int i = 0; i < 8; i++) {
        PcfPat *p = &g_pcf[46 + i]; uint32_t seed = 0xFACEu + (uint32_t)i * 6007u;
        p->len = 64;
        for (int t = 0; t < 64; t++) {
            int beat = t / 8;
            int dense = ((beat + i) % 3) == 0;
            int hit = dense ? 1 : (t % 4 == 0);
            if (hit && lcg01(&seed) < 0.85f) {
                p->lvl[t] = (t % 8 == 0) ? 1.f : 0.3f + 0.6f * lcg01(&seed);
                p->atk[t] = (i & 1) && (t % 8 == 4) ? 0.6f : 0.f;
            }
        }
        p->lvl[0] = 1.f;
    }
    g_pcf_built = 1;
}

int sq_pcf_pattern(int idx, float *levels, float *attacks, int max) {
    pcf_build();
    if (idx < 0) idx = 0;
    if (idx >= SQ_NPCF) idx = SQ_NPCF - 1;
    PcfPat *p = &g_pcf[idx];
    int n = p->len < max ? p->len : max;
    for (int i = 0; i < n; i++) { if (levels) levels[i] = p->lvl[i]; if (attacks) attacks[i] = p->atk[i]; }
    return p->len;
}

// ---------- bass voice ----------
typedef struct {
    double ph;
    float logF, logTarget; int gliding;
    float amp, ampDec; int gate; float gateOffIn;
    float fenv, fdec;
    float accEnv, accDec, accCap; int accent;
    float s[4];
    float hpX, hpY;
    int prevSlide, prevWasNote; float prevLog;
    int curMidi;          // note currently sounding for MIDI out (-1 none)
    int liveNote, liveHeld;
    float lpOut;
} Bass;

// ---------- drum voice ----------
typedef struct {
    int active; float t; float vel;
    float env, env2, env3, dec, dec2, dec3;
    float pe, pdec;
    float ph[6];
    SVF f1, f2, f3;
    int choke;
    float flamIn, flamVel;
    float aux;
} DVoice;

// ---------- SPSC queues ----------
typedef struct { uint8_t type, sec, a, b; } SQEv;
#define QN 512
typedef struct { SQEv buf[QN]; _Atomic int head, tail; } EvQueue;
static void q_push(EvQueue *q, SQEv ev) {
    int h = atomic_load_explicit(&q->head, memory_order_relaxed);
    int n = (h + 1) % QN;
    if (n == atomic_load_explicit(&q->tail, memory_order_acquire)) return;
    q->buf[h] = ev;
    atomic_store_explicit(&q->head, n, memory_order_release);
}
static int q_pop(EvQueue *q, SQEv *ev) {
    int t = atomic_load_explicit(&q->tail, memory_order_relaxed);
    if (t == atomic_load_explicit(&q->head, memory_order_acquire)) return 0;
    *ev = q->buf[t];
    atomic_store_explicit(&q->tail, (t + 1) % QN, memory_order_release);
    return 1;
}
#define MQN 2048
typedef struct { SQMidiOut buf[MQN]; _Atomic int head, tail; } MidiQueue;

enum { EV_NOTE = 1, EV_CLOCK = 2 };

struct SQEngine {
    SQState st;
    double sr;
    Rng rng;
    Bass bass[2];
    DVoice dv[2][SQ_NDRUM];
    // sequencer
    int playing, recording, extSync;
    int gs;                       // next global step to play
    double stepCounter;           // samples until next step
    double sps;                   // samples per step
    int pos[SQ_NSEC];
    int queued[SQ_NSEC];
    float pendIn[SQ_NSEC]; int pendPos[SQ_NSEC]; int pendActive[SQ_NSEC];
    int touched[SQ_NPARAM];
    int stemMask;
    // pcf
    int pcfTick; double pcfCounter; float pcfEnv, pcfTarget, pcfAtkCoef; int pcfAttacking;
    SVF pcfF;
    // dist
    float distLP[SQ_NSEC];
    // comp
    float compEnv, compGain;
    float cAtt, cRel, cMakeup, cT, cR;         // per-block compressor coefficients
    float cInMax, cGRmin;                        // per-block metering
    // delay
    float *dbufL, *dbufR; int dlen, dw; float dTime, dTimeR;
    SVF dHP[2], dLP[2];
    double dLfo; float duckEnv; float dlyPeak;
    // ext sync
    int tickCount, firstTick; double samplesSinceTick, spt;
    double sampleClock;
    // midi out
    int midiNotes, midiClock; double clockCounter;
    MidiQueue mq;
    EvQueue q[2];
    // meters
    float peak[SQ_NSEC + 1][2];
    float compGRdb;
    int compTarget;
    // LFOs
    float mod[SQ_NPARAM];          // per-parameter modulation offset (normalised)
    double lfoPh[SQ_NLFO];
    float lfoVal[SQ_NLFO], lfoRndA[SQ_NLFO], lfoRndB[SQ_NLFO];
    long lfoCycle[SQ_NLFO];
    int lfoCount;
    SQStatus status;
};

static void mq_push(SQEngine *e, uint8_t st, uint8_t d1, uint8_t d2) {
    MidiQueue *q = &e->mq;
    int h = atomic_load_explicit(&q->head, memory_order_relaxed);
    int n = (h + 1) % MQN;
    if (n == atomic_load_explicit(&q->tail, memory_order_acquire)) return;
    q->buf[h].status = st; q->buf[h].d1 = d1; q->buf[h].d2 = d2; q->buf[h].pad = 0;
    atomic_store_explicit(&q->head, n, memory_order_release);
}

int sq_drain_midi(SQEngine *e, SQMidiOut *out, int max) {
    MidiQueue *q = &e->mq; int n = 0;
    while (n < max) {
        int t = atomic_load_explicit(&q->tail, memory_order_relaxed);
        if (t == atomic_load_explicit(&q->head, memory_order_acquire)) break;
        out[n++] = q->buf[t];
        atomic_store_explicit(&q->tail, (t + 1) % MQN, memory_order_release);
    }
    return n;
}

void sq_set_midi_out(SQEngine *e, int notesOn, int clockOn) { e->midiNotes = notesOn; e->midiClock = clockOn; }

static inline float P(SQEngine *e, int id) {
    float v = e->st.param[id] + e->mod[id];
    return v < 0.f ? 0.f : (v > 1.f ? 1.f : v);
}
static inline int PI_(SQEngine *e, int id) {
    const SQParamInfo *pi = sq_param_info(id);
    if (pi->steps <= 1) return P(e, id) > 0.5f;
    return (int)lrintf(P(e, id) * (float)(pi->steps - 1));
}

// ---------------- state ----------------
void sq_state_defaults(SQState *s) {
    memset(s, 0, sizeof *s);
    for (int i = 0; i < SQ_NPARAM; i++) s->param[i] = sq_param_info(i)->def;
    for (int k = 0; k < 2; k++)
        for (int p = 0; p < SQ_NPAT; p++) {
            SQSynthPattern *sp = &s->synth[k][p]; sp->length = 16;
            for (int i = 0; i < SQ_NSTEP; i++) { sp->pitch[i] = 0; sp->flags[i] = SQ_REST; }
            s->drum[k][p].length = 16;
        }
    for (int i = 0; i < SQ_NSEC; i++) s->curPat[i] = 0;
    s->bpm = 130.0;
    s->loopStart = 0; s->loopLen = 4;
    for (int b = 0; b < SQ_MAXBARS; b++) for (int i = 0; i < SQ_NSEC; i++) s->songPat[b][i] = -2;
    memset(s->autom, 255, sizeof s->autom);
    s->scaleMask[0] = s->scaleMask[1] = 0x0AB5;  // natural minor relative to root
    // put the second synth a bit brighter and the PCF/comp off by default
    s->param[SQP_S2 + SQS_CUTOFF] = 0.45f;
    s->param[SQP_MIX + 1 * SQM_STRIDE + SQM_PAN] = 0.62f;
    s->param[SQP_MIX + 0 * SQM_STRIDE + SQM_PAN] = 0.4f;
    s->param[SQP_MIX + 0 * SQM_STRIDE + SQM_DELAY] = 0.25f;
}

void sq_reset_runtime(SQEngine *e) {
    memset(e->bass, 0, sizeof e->bass);
    memset(e->dv, 0, sizeof e->dv);
    for (int i = 0; i < 2; i++) { e->bass[i].curMidi = -1; e->bass[i].liveNote = -1; e->bass[i].logF = logf(65.f); e->bass[i].logTarget = e->bass[i].logF; }
    e->playing = 0; e->recording = 0; e->gs = 0; e->stepCounter = 0;
    for (int i = 0; i < SQ_NSEC; i++) { e->pos[i] = 0; e->queued[i] = -3; e->pendActive[i] = 0; e->distLP[i] = 0; }
    memset(e->touched, 0, sizeof e->touched);
    e->pcfTick = 0; e->pcfCounter = 0; e->pcfEnv = 0; e->pcfTarget = 0; e->pcfAttacking = 0;
    memset(&e->pcfF, 0, sizeof e->pcfF);
    e->compEnv = 0; e->compGain = 1;
    if (e->dbufL) memset(e->dbufL, 0, sizeof(float) * (size_t)e->dlen);
    if (e->dbufR) memset(e->dbufR, 0, sizeof(float) * (size_t)e->dlen);
    e->dw = 0; e->dTime = -1; e->dTimeR = -1;
    memset(e->dHP, 0, sizeof e->dHP); memset(e->dLP, 0, sizeof e->dLP);
    e->dLfo = 0; e->duckEnv = 0; e->dlyPeak = 0;
    e->cInMax = -120.f; e->cGRmin = 0.f; e->compTarget = -1;
    memset(e->mod, 0, sizeof e->mod);
    for (int k = 0; k < SQ_NLFO; k++) { e->lfoPh[k] = 0; e->lfoVal[k] = 0; e->lfoRndA[k] = 0; e->lfoRndB[k] = 0; e->lfoCycle[k] = -1; }
    e->lfoCount = 0;
    e->tickCount = 0; e->firstTick = 0; e->samplesSinceTick = 0; e->spt = 0;
    memset(e->peak, 0, sizeof e->peak);
}

void sq_set_sample_rate(SQEngine *e, double sr) {
    e->sr = sr;
    free(e->dbufL); free(e->dbufR);
    e->dlen = (int)(sr * 24.0) + 4;
    e->dbufL = (float *)calloc((size_t)e->dlen, sizeof(float));
    e->dbufR = (float *)calloc((size_t)e->dlen, sizeof(float));
    e->dw = 0; e->dTime = -1; e->dTimeR = -1;
}

SQEngine *sq_create(double sr) {
    pcf_build();
    SQEngine *e = (SQEngine *)calloc(1, sizeof(SQEngine));
    e->rng.s = 0x9E3779B9u;
    sq_state_defaults(&e->st);
    sq_set_sample_rate(e, sr);
    sq_reset_runtime(e);
    e->midiNotes = 1; e->midiClock = 1;
    return e;
}

void sq_destroy(SQEngine *e) { if (!e) return; free(e->dbufL); free(e->dbufR); free(e); }
SQState *sq_state(SQEngine *e) { return &e->st; }
void sq_copy_state(SQEngine *dst, const SQEngine *src) { memcpy(&dst->st, &src->st, sizeof(SQState)); }
void sq_stem_mask(SQEngine *e, int mask) { e->stemMask = mask; }

void sq_set_param(SQEngine *e, int id, float v) { if (id >= 0 && id < SQ_NPARAM) e->st.param[id] = clampf(v, 0.f, 1.f); }
float sq_get_param(SQEngine *e, int id) { return (id >= 0 && id < SQ_NPARAM) ? e->st.param[id] : 0.f; }
void sq_touch(SQEngine *e, int id, int on) { if (id >= 0 && id < SQ_NPARAM) e->touched[id] = on; }

// ---------------- bass synth ----------------
static void bass_midi_off(SQEngine *e, int s) {
    Bass *b = &e->bass[s];
    if (b->curMidi >= 0) { if (e->midiNotes) mq_push(e, (uint8_t)(0x80 | s), (uint8_t)b->curMidi, 0); b->curMidi = -1; }
}

static void bass_trigger(SQEngine *e, int s, int note, int accent, int slideIn, float fromLog, int tieGate, double gateLen) {
    Bass *b = &e->bass[s];
    int base = s ? SQP_S2 : SQP_S1;
    float target = logf(mtof((float)note));
    int legato = slideIn && b->gate;
    if (slideIn) {
        if (!legato) b->logF = fromLog;
        b->logTarget = target; b->gliding = 1;
    } else {
        b->logF = target; b->logTarget = target; b->gliding = 0;
    }
    float sr = (float)e->sr;
    if (!legato) {
        b->fenv = 1.f;
        float dk = P(e, base + SQS_DECAY);
        float tau = accent ? 0.2f : (0.2f + dk * dk * 1.8f) * (e->st.vintage ? 0.6f : 1.f);
        b->fdec = decay_coef(tau, sr);
        b->amp = 1.f;
        b->ampDec = decay_coef(accent ? 0.9f : 3.5f, sr);
    }
    b->accent = accent;
    if (accent) {
        b->accEnv = 1.f; b->accDec = decay_coef(0.2f, sr);
        b->accCap = clampf(b->accCap + 0.35f, 0.f, 1.2f);
    }
    // MIDI out
    int old = b->curMidi;
    if (e->midiNotes) mq_push(e, (uint8_t)(0x90 | s), (uint8_t)note, (uint8_t)(accent ? 127 : 96));
    b->curMidi = note;
    if (old >= 0 && old != note && e->midiNotes) mq_push(e, (uint8_t)(0x80 | s), (uint8_t)old, 0);
    else if (old == note && legato) { /* same note tied: nothing */ }
    b->gate = 1;
    b->gateOffIn = tieGate ? -1.f : (float)gateLen;
}

static int synth_note_for(SQEngine *e, int s, int pitch, int flags) {
    int oct = 0;
    if ((flags & SQ_UP) && !(flags & SQ_DOWN)) oct = 12;
    if ((flags & SQ_DOWN) && !(flags & SQ_UP)) oct = -12;
    int note = 36 + pitch + oct;
    if (e->st.scaleOn[s]) note = sq_quantize(note, e->st.scaleRoot[s], e->st.scaleMask[s]);
    int base = s ? SQP_S2 : SQP_S1;
    note += (int)lrintf((P(e, base + SQS_TUNE) - 0.5f) * 24.f);
    if (note < 0) note = 0;
    if (note > 127) note = 127;
    return note;
}

static void synth_step(SQEngine *e, int s, int pos) {
    Bass *b = &e->bass[s];
    int cp = e->st.curPat[s];
    if (cp < 0) { if (b->gate) { b->gate = 0; bass_midi_off(e, s); } b->prevSlide = 0; b->prevWasNote = 0; return; }
    SQSynthPattern *p = &e->st.synth[s][cp];
    int fl = p->flags[pos], pitch = p->pitch[pos] > 12 ? 12 : p->pitch[pos];
    int note = synth_note_for(e, s, pitch, fl);
    float lg = logf(mtof((float)note));
    if (fl & SQ_REST) {
        if (b->gate) { b->gate = 0; bass_midi_off(e, s); }
        b->prevWasNote = 0; b->prevSlide = (fl & SQ_SLIDE) != 0; b->prevLog = lg;
        return;
    }
    int slideIn = b->prevSlide;
    float from = b->prevWasNote ? b->logF : b->prevLog;
    if (slideIn && !b->prevWasNote) b->gate = 0;  // glide from a rest: retrigger
    bass_trigger(e, s, note, (fl & SQ_ACCENT) != 0, slideIn, from, (fl & SQ_SLIDE) != 0, e->sps * 0.55);
    b->prevSlide = (fl & SQ_SLIDE) != 0; b->prevWasNote = 1; b->prevLog = lg;
}

static float bass_tick(SQEngine *e, int s) {
    Bass *b = &e->bass[s];
    if (!b->gate && b->amp < 1e-5f) { b->amp = 0; return 0.f; }
    int base = s ? SQP_S2 : SQP_S1;
    float sr = (float)e->sr;
    if (b->gate && b->gateOffIn > 0) {
        b->gateOffIn -= 1.f;
        if (b->gateOffIn <= 0) { b->gate = 0; bass_midi_off(e, s); }
    }
    if (b->gliding) {
        b->logF += (b->logTarget - b->logF) * (1.f - expf(-1.f / (0.038f * sr)));
        if (fabsf(b->logTarget - b->logF) < 1e-4f) { b->logF = b->logTarget; b->gliding = 0; }
    }
    float f = expf(b->logF);
    float dt = f / sr;
    b->ph += dt; if (b->ph >= 1.0) b->ph -= 1.0;
    float t = (float)b->ph;
    float osc;
    if (PI_(e, base + SQS_WAVE)) {
        float sq = t < 0.5f ? 1.f : -1.f;
        sq += polyblep(t, dt);
        float t2 = t + 0.5f; if (t2 >= 1.f) t2 -= 1.f;
        sq -= polyblep(t2, dt);
        osc = sq * 0.8f;
    } else {
        osc = (2.f * t - 1.f) - polyblep(t, dt);
    }
    // envelopes
    b->fenv *= b->fdec;
    b->accEnv *= b->accDec;
    b->accCap *= 0.99997f;
    if (b->gate) b->amp *= b->ampDec; else b->amp *= decay_coef(0.004f, sr);
    float cut = P(e, base + SQS_CUTOFF), res = P(e, base + SQS_RESO), em = P(e, base + SQS_ENVMOD), ac = P(e, base + SQS_ACCENT);
    float accOct = b->accent ? ac * (b->accEnv * 1.6f + b->accCap * 1.1f) : 0.f;
    float oct = cut * 5.6f + em * 4.6f * b->fenv - em * 0.9f + accOct;
    float fc = 110.f * exp2f(oct);
    fc = clampf(fc, 20.f, sr * 0.42f);
    // ZDF 4-pole ladder
    float g = tanf(PI_F * fc / sr);
    float G = g / (1.f + g);
    float k = res * 4.15f;
    float S = 0;
    S = b->s[0] * (1.f - G); S = S * G + b->s[1] * (1.f - G); S = S * G + b->s[2] * (1.f - G); S = S * G + b->s[3] * (1.f - G);
    // note: S computed as G^3 B1 + G^2 B2 + G B3 + B4 with B_i = (1-G)s_i
    float G4 = G * G * G * G;
    float in = osc * 0.9f;
    float y4 = (G4 * in + S) / (1.f + k * G4);
    float u = tanhf(in - k * y4);
    float x = u;
    for (int i = 0; i < 4; i++) {
        float v = (x - b->s[i]) * G;
        float y = v + b->s[i];
        b->s[i] = y + v;
        x = y;
    }
    float out = x * (1.f + res * 1.2f);
    // DC / low cut
    float hp = out - b->hpX + 0.995f * b->hpY; b->hpX = out; b->hpY = hp;
    float accGain = b->accent ? (1.f + ac * 0.85f) : 1.f;
    float y = hp * b->amp * accGain;
    float drv = P(e, base + SQS_DRIVE);
    if (drv > 0.001f) { float d = 1.f + drv * 12.f; y = tanhf(y * d) / tanhf(d) * (1.f - drv * 0.2f); }
    return y * 0.55f;
}

static void bass_live(SQEngine *e, int s, int note, int vel) {
    Bass *b = &e->bass[s];
    if (vel > 0) {
        if (e->st.scaleOn[s]) note = sq_quantize(note, e->st.scaleRoot[s], e->st.scaleMask[s]);
        int legato = b->liveHeld > 0 && b->gate;
        bass_trigger(e, s, note, vel >= 100, legato, b->logF, 1, 0);
        b->liveNote = note; b->liveHeld++;
    } else {
        if (b->liveHeld > 0) b->liveHeld--;
        if (b->liveHeld == 0) { b->gate = 0; bass_midi_off(e, s); b->liveNote = -1; }
    }
}

// ---------------- drums ----------------
static const float k808Metal[6] = { 205.3f, 304.4f, 369.6f, 522.7f, 540.0f, 800.0f };
static const float k909Metal[6] = { 263.0f, 400.0f, 421.0f, 474.0f, 587.0f, 845.0f };
static const float kRideMetal[6] = { 316.0f, 483.0f, 612.0f, 749.0f, 911.0f, 1180.0f };
static const uint8_t kGM8[SQ_NDRUM] = { 0, 36, 38, 41, 45, 48, 37, 39, 56, 49, 46, 42 };
static const uint8_t kGM8alt[SQ_NDRUM] = { 0, 36, 38, 64, 63, 62, 75, 70, 56, 49, 46, 42 };
static const uint8_t kGM9[SQ_NDRUM] = { 0, 36, 38, 41, 45, 48, 37, 39, 42, 46, 49, 51 };

static inline float metal(DVoice *v, const float *fr, float mul, float sr) {
    float s = 0;
    for (int i = 0; i < 6; i++) {
        v->ph[i] += fr[i] * mul / sr; if (v->ph[i] >= 1.f) v->ph[i] -= 1.f;
        s += v->ph[i] < 0.5f ? 1.f : -1.f;
    }
    return s * (1.f / 6.f);
}

static void drum_trigger(SQEngine *e, int m, int i, float vel) {
    DVoice *v = &e->dv[m][i];
    float sr = (float)e->sr;
    memset(v, 0, sizeof *v);
    v->active = 1; v->vel = vel; v->env = 1; v->env2 = 1; v->env3 = 1; v->pe = 1;
    if (m == 0) {
        switch (i) {
            case 1: v->dec = decay_coef(0.08f + P(e, SQP8_BD_DECAY) * 0.9f, sr); v->pdec = decay_coef(0.012f, sr); v->dec2 = decay_coef(0.0015f, sr); break;
            case 2: v->dec = decay_coef(0.07f, sr); v->dec2 = decay_coef(0.045f, sr); v->dec3 = decay_coef(0.09f + P(e, SQP8_SD_SNAPPY) * 0.08f, sr); break;
            case 3: case 4: case 5: {
                int conga = PI_(e, SQP8_SW_TOM);
                float taus[3] = { 0.32f, 0.26f, 0.2f }, ctau[3] = { 0.16f, 0.13f, 0.1f };
                v->dec = decay_coef(conga ? ctau[i - 3] : taus[i - 3], sr); v->pdec = decay_coef(0.05f, sr); v->dec2 = decay_coef(0.04f, sr);
            } break;
            case 6: v->dec = decay_coef(PI_(e, SQP8_SW_RS) ? 0.028f : 0.007f, sr); v->dec2 = decay_coef(0.013f, sr); break;
            case 7: v->dec = decay_coef(0.0035f, sr); v->dec2 = decay_coef(PI_(e, SQP8_SW_CP) ? 0.028f : 0.13f, sr); break;
            case 8: v->dec = decay_coef(0.012f, sr); v->dec2 = decay_coef(0.14f, sr); break;
            case 9: v->dec = decay_coef(0.25f + P(e, SQP8_CY_DECAY) * 1.6f, sr); v->dec2 = decay_coef(0.05f, sr); break;
            case 10: v->dec = decay_coef(0.06f + P(e, SQP8_OH_DECAY) * 0.55f, sr); break;
            case 11: v->dec = decay_coef(0.032f, sr); break;
        }
    } else {
        switch (i) {
            case 1: v->dec = decay_coef(0.12f + P(e, SQP9_BD_DECAY) * 0.85f, sr); v->pdec = decay_coef(0.022f, sr); v->dec2 = decay_coef(0.0012f, sr); break;
            case 2: v->dec = decay_coef(0.065f, sr); v->pdec = decay_coef(0.015f, sr); v->dec3 = decay_coef(0.05f + P(e, SQP9_SD_TONE) * 0.25f, sr); break;
            case 3: case 4: case 5: {
                int dk = i == 3 ? SQP9_LT_DECAY : (i == 4 ? SQP9_MT_DECAY : SQP9_HT_DECAY);
                float sc[3] = { 1.2f, 1.0f, 0.85f };
                v->dec = decay_coef((0.08f + P(e, dk) * 0.5f) * sc[i - 3], sr); v->pdec = decay_coef(0.035f, sr); v->dec2 = decay_coef(0.015f, sr);
            } break;
            case 6: v->dec = decay_coef(0.009f, sr); v->dec2 = decay_coef(0.018f, sr); break;
            case 7: v->dec = decay_coef(0.003f, sr); v->dec2 = decay_coef(0.17f, sr); break;
            case 8: v->dec = decay_coef(0.018f + P(e, SQP9_CH_DECAY) * 0.11f, sr); break;
            case 9: v->dec = decay_coef(0.08f + P(e, SQP9_OH_DECAY) * 0.8f, sr); break;
            case 10: v->dec = decay_coef(1.1f, sr); v->dec2 = decay_coef(0.04f, sr); break;
            case 11: v->dec = decay_coef(1.5f, sr); v->dec2 = decay_coef(0.02f, sr); break;
        }
    }
}

static float drum_tick(SQEngine *e, int m, int i, DVoice *v) {
    float sr = (float)e->sr;
    float out = 0, t = v->t;
    v->t += 1.f / sr;
    if (v->flamIn > 0) { v->flamIn -= 1.f; if (v->flamIn <= 0) { float fv = v->flamVel; drum_trigger(e, m, i, fv); return 0; } }
    if (v->choke) v->env *= decay_coef(0.006f, sr);
    if (m == 0) {
        switch (i) {
            case 1: { // bass drum: sine with slight pitch drop + click
                float f = 49.f * (1.f + 0.55f * v->pe); v->pe *= v->pdec;
                v->ph[0] += f / sr; if (v->ph[0] >= 1) v->ph[0] -= 1;
                float click = v->env2 * P(e, SQP8_BD_TONE) * 0.7f; v->env2 *= v->dec2;
                out = (sinf(TWO_PI_F * v->ph[0]) * v->env + click) * P(e, SQP8_BD_LVL) * 1.25f;
                v->env *= v->dec;
            } break;
            case 2: { // snare: two tones + noise
                float tn = P(e, SQP8_SD_TONE);
                v->ph[0] += 180.f / sr; if (v->ph[0] >= 1) v->ph[0] -= 1;
                v->ph[1] += 330.f / sr; if (v->ph[1] >= 1) v->ph[1] -= 1;
                float body = sinf(TWO_PI_F * v->ph[0]) * v->env * (0.75f - tn * 0.35f) + sinf(TWO_PI_F * v->ph[1]) * v->env2 * (0.35f + tn * 0.4f);
                SVFOut n = svf_tick(&v->f1, rnd(&e->rng), svf_g(1800.f + tn * 3500.f, sr), 1.2f);
                out = (body * 0.7f + n.hp * v->env3 * P(e, SQP8_SD_SNAPPY) * 1.2f) * P(e, SQP8_SD_LVL);
                v->env *= v->dec; v->env2 *= v->dec2; v->env3 *= v->dec3;
            } break;
            case 3: case 4: case 5: {
                int conga = PI_(e, SQP8_SW_TOM);
                int lv = i == 3 ? SQP8_LT_LVL : (i == 4 ? SQP8_MT_LVL : SQP8_HT_LVL);
                int tu = lv + 1;
                float tb[3] = { 88.f, 128.f, 178.f }, cb[3] = { 205.f, 300.f, 420.f };
                float f = (conga ? cb[i - 3] : tb[i - 3]) * (0.78f + 0.5f * P(e, tu)) * (1.f + (conga ? 0.05f : 0.16f) * v->pe);
                v->pe *= v->pdec;
                v->ph[0] += f / sr; if (v->ph[0] >= 1) v->ph[0] -= 1;
                float n = conga ? 0 : svf_tick(&v->f1, rnd(&e->rng), svf_g(900.f, sr), 1.5f).lp * v->env2 * 0.4f;
                out = (sinf(TWO_PI_F * v->ph[0]) * v->env + n) * P(e, lv);
                v->env *= v->dec; v->env2 *= v->dec2;
            } break;
            case 6: {
                if (PI_(e, SQP8_SW_RS)) { // claves
                    v->ph[0] += 2500.f / sr; if (v->ph[0] >= 1) v->ph[0] -= 1;
                    out = sinf(TWO_PI_F * v->ph[0]) * v->env * 0.8f;
                } else { // rim
                    v->ph[0] += 1700.f / sr; if (v->ph[0] >= 1) v->ph[0] -= 1;
                    v->ph[1] += 480.f / sr; if (v->ph[1] >= 1) v->ph[1] -= 1;
                    float s = sinf(TWO_PI_F * v->ph[0]) * v->env + sinf(TWO_PI_F * v->ph[1]) * v->env2 * 0.8f;
                    out = svf_tick(&v->f1, s, svf_g(350.f, sr), 1.f).hp * 1.1f;
                }
                out *= P(e, SQP8_RS_LVL);
                v->env *= v->dec; v->env2 *= v->dec2;
            } break;
            case 7: {
                if (PI_(e, SQP8_SW_CP)) { // maracas
                    float a = clampf(t / 0.002f, 0.f, 1.f);
                    out = svf_tick(&v->f1, rnd(&e->rng), svf_g(6500.f, sr), 1.0f).hp * a * v->env2 * 0.7f;
                } else { // clap: three bursts and a tail
                    float burst = 0;
                    for (int k = 0; k < 3; k++) { float tt = t - (float)k * 0.0105f; if (tt >= 0) burst += expf(-tt / 0.0035f); }
                    float tail = t > 0.03f ? v->env2 * 0.65f : 0.f;
                    if (t > 0.03f) v->env2 *= v->dec2;
                    float n = svf_tick(&v->f1, rnd(&e->rng), svf_g(1100.f, sr), 0.6f).bp;
                    out = n * (burst * 1.1f + tail) * 1.6f;
                    if (t > 0.03f && v->env2 < 1e-4f) v->env = 0; else v->env = 1;
                }
                out *= P(e, SQP8_CP_LVL);
            } break;
            case 8: { // cowbell
                float s = 0;
                v->ph[0] += 540.f / sr; if (v->ph[0] >= 1) v->ph[0] -= 1;
                v->ph[1] += 800.f / sr; if (v->ph[1] >= 1) v->ph[1] -= 1;
                s = (v->ph[0] < 0.5f ? 1.f : -1.f) + (v->ph[1] < 0.5f ? 1.f : -1.f);
                float bp = svf_tick(&v->f1, s, svf_g(830.f, sr), 0.7f).bp;
                out = bp * (v->env * 0.55f + v->env2 * 0.45f) * 0.6f * P(e, SQP8_CB_LVL);
                v->env *= v->dec; v->env2 *= v->dec2; v->env = v->env > v->env2 ? v->env : v->env2;
            } break;
            case 9: { // cymbal
                float s = metal(v, k808Metal, 1.f, sr);
                float tn = P(e, SQP8_CY_TONE);
                float lo = svf_tick(&v->f1, s, svf_g(3440.f, sr), 0.8f).bp;
                float hi = svf_tick(&v->f2, s, svf_g(7100.f, sr), 0.8f).bp;
                out = (lo * (1.f - tn) * v->env2 + hi * (0.4f + tn) * v->env) * 1.8f * P(e, SQP8_CY_LVL);
                v->env *= v->dec; v->env2 *= v->dec2; v->env2 = v->env2 > v->env * 0.4f ? v->env2 : v->env * 0.4f;
            } break;
            case 10: case 11: { // hats
                float s = metal(v, k808Metal, 1.f, sr);
                SVFOut b = svf_tick(&v->f1, s, svf_g(9500.f, sr), 1.0f);
                float h = svf_tick(&v->f2, b.bp, svf_g(7000.f, sr), 1.2f).hp;
                out = h * v->env * 3.4f * P(e, i == 10 ? SQP8_OH_LVL : SQP8_CH_LVL);
                v->env *= v->dec;
            } break;
        }
    } else {
        switch (i) {
            case 1: { // 909 kick: swept sine, shaped, with click
                float base = 46.f + P(e, SQP9_BD_TUNE) * 24.f;
                float f = base * (1.f + 2.6f * v->pe); v->pe *= v->pdec;
                v->ph[0] += f / sr; if (v->ph[0] >= 1) v->ph[0] -= 1;
                float s = tanhf(1.8f * sinf(TWO_PI_F * v->ph[0])) * v->env;
                float click = (rnd(&e->rng) * 0.6f + 1.f) * v->env2 * P(e, SQP9_BD_ATTACK) * 0.9f;
                click = svf_tick(&v->f1, click, svf_g(2500.f, sr), 1.f).hp;
                out = (s * 0.95f + click) * P(e, SQP9_BD_LVL) * 1.15f;
                v->env *= v->dec; v->env2 *= v->dec2;
            } break;
            case 2: {
                float tu = 0.75f + 0.55f * P(e, SQP9_SD_TUNE);
                float pm = 1.f + 0.3f * v->pe; v->pe *= v->pdec;
                v->ph[0] += 185.f * tu * pm / sr; if (v->ph[0] >= 1) v->ph[0] -= 1;
                v->ph[1] += 330.f * tu * pm / sr; if (v->ph[1] >= 1) v->ph[1] -= 1;
                float tri0 = 1.f - 4.f * fabsf(v->ph[0] - 0.5f), tri1 = 1.f - 4.f * fabsf(v->ph[1] - 0.5f);
                float body = (tri0 * 0.6f + tri1 * 0.4f) * v->env;
                SVFOut n = svf_tick(&v->f1, rnd(&e->rng), svf_g(5200.f, sr), 0.9f);
                float noise = (n.lp * 0.6f + n.hp * 0.6f) * v->env3;
                float sn = P(e, SQP9_SD_SNAPPY);
                out = (body * (1.f - 0.45f * sn) + noise * sn * 1.4f) * P(e, SQP9_SD_LVL);
                v->env *= v->dec; v->env3 *= v->dec3;
            } break;
            case 3: case 4: case 5: {
                int lv = i == 3 ? SQP9_LT_LVL : (i == 4 ? SQP9_MT_LVL : SQP9_HT_LVL);
                float tb[3] = { 95.f, 135.f, 190.f };
                float f = tb[i - 3] * (0.75f + 0.6f * P(e, lv + 1)) * (1.f + 0.6f * v->pe); v->pe *= v->pdec;
                v->ph[0] += f / sr; if (v->ph[0] >= 1) v->ph[0] -= 1;
                float n = svf_tick(&v->f1, rnd(&e->rng), svf_g(1400.f, sr), 1.2f).lp * v->env2 * 0.5f;
                out = (tanhf(1.4f * sinf(TWO_PI_F * v->ph[0])) * v->env * 0.8f + n) * P(e, lv);
                v->env *= v->dec; v->env2 *= v->dec2;
            } break;
            case 6: {
                v->ph[0] += 1650.f / sr; if (v->ph[0] >= 1) v->ph[0] -= 1;
                v->ph[1] += 460.f / sr; if (v->ph[1] >= 1) v->ph[1] -= 1;
                float s = sinf(TWO_PI_F * v->ph[0]) * v->env + sinf(TWO_PI_F * v->ph[1]) * v->env2 * 0.7f + rnd(&e->rng) * v->env * 0.3f;
                out = svf_tick(&v->f1, s, svf_g(420.f, sr), 1.f).hp * P(e, SQP9_RS_LVL);
                v->env *= v->dec; v->env2 *= v->dec2;
            } break;
            case 7: {
                float burst = 0;
                for (int k = 0; k < 4; k++) { float tt = t - (float)k * 0.009f; if (tt >= 0) burst += expf(-tt / 0.003f); }
                float tail = t > 0.03f ? v->env2 * 0.7f : 0.f;
                if (t > 0.03f) v->env2 *= v->dec2;
                float n = svf_tick(&v->f1, rnd(&e->rng), svf_g(1250.f, sr), 0.75f).bp;
                out = n * (burst + tail) * 1.7f * P(e, SQP9_CP_LVL);
                if (t > 0.03f && v->env2 < 1e-4f) v->env = 0; else v->env = 1;
            } break;
            case 8: case 9: {
                float s = metal(v, k909Metal, 2.0f, sr) * 0.7f + rnd(&e->rng) * 0.35f;
                float h = svf_tick(&v->f1, s, svf_g(7800.f, sr), 1.1f).hp;
                out = h * v->env * 1.5f * P(e, SQP9_HH_LVL);
                v->env *= v->dec;
            } break;
            case 10: {
                float mul = 0.85f + 0.3f * P(e, SQP9_CC_TUNE);
                float s = metal(v, k909Metal, 2.4f * mul, sr) * 0.6f + rnd(&e->rng) * 0.5f;
                float h = svf_tick(&v->f1, s, svf_g(4800.f * mul, sr), 1.1f).hp;
                float b = svf_tick(&v->f2, s, svf_g(8200.f * mul, sr), 0.8f).bp;
                out = (h * 0.8f + b * 0.6f) * (v->env * 0.8f + v->env2 * 0.6f) * 1.1f * P(e, SQP9_CC_LVL);
                v->env *= v->dec; v->env2 *= v->dec2;
            } break;
            case 11: {
                float mul = 0.85f + 0.3f * P(e, SQP9_RC_TUNE);
                float s = 0;
                for (int k = 0; k < 6; k++) { v->ph[k] += kRideMetal[k] * 3.1f * mul / sr; if (v->ph[k] >= 1) v->ph[k] -= 1; s += sinf(TWO_PI_F * v->ph[k]) + (v->ph[k] < 0.5f ? 0.35f : -0.35f); }
                s = s / 6.f + rnd(&e->rng) * 0.12f;
                float b = svf_tick(&v->f1, s, svf_g(6200.f * mul, sr), 1.3f).bp;
                float h = svf_tick(&v->f2, s, svf_g(9000.f, sr), 1.f).hp;
                out = (b * 1.8f + h * 0.6f) * (v->env * 0.7f + v->env2 * 0.4f) * P(e, SQP9_RC_LVL);
                v->env *= v->dec; v->env2 *= v->dec2;
            } break;
        }
    }
    out *= v->vel;
    if (v->env < 1e-5f && v->flamIn <= 0) v->active = 0;
    return out;
}

static void drum_hit(SQEngine *e, int m, int i, float vel, int flam) {
    int sec = 2 + m;
    if (m == 0 && i == 11) e->dv[0][10].choke = 1;      // CH chokes OH
    if (m == 1 && i == 8) e->dv[1][9].choke = 1;
    if (flam) {
        float ft = (0.004f + P(e, SQP9_FLAM) * 0.045f) * (float)e->sr;
        drum_trigger(e, m, i, vel * 0.55f);
        e->dv[m][i].flamIn = ft; e->dv[m][i].flamVel = vel;
    } else {
        drum_trigger(e, m, i, vel);
    }
    if (e->midiNotes) {
        uint8_t note = m == 0 ? ((i >= 3 && i <= 5 && PI_(e, SQP8_SW_TOM)) || (i == 6 && PI_(e, SQP8_SW_RS)) || (i == 7 && PI_(e, SQP8_SW_CP)) ? kGM8alt[i] : kGM8[i]) : kGM9[i];
        uint8_t ch = (uint8_t)(9 + m);
        uint8_t v = (uint8_t)clampf(vel * 100.f, 1.f, 127.f);
        mq_push(e, (uint8_t)(0x90 | ch), note, v);
        mq_push(e, (uint8_t)(0x80 | ch), note, 0);
    }
    (void)sec;
}

static void drum_step(SQEngine *e, int m, int pos) {
    int sec = 2 + m;
    int cp = e->st.curPat[sec];
    if (cp < 0) return;
    SQDrumPattern *p = &e->st.drum[m][cp];
    const uint8_t *c = p->cell[pos];
    float acc = c[0] ? P(e, m == 0 ? SQP8_AC : SQP9_AC) * 0.5f : 0.f;
    // trigger OH before CH so that CH can choke it on the same step
    static const int order8[] = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 };
    static const int order9[] = { 1, 2, 3, 4, 5, 6, 7, 9, 8, 10, 11 };
    const int *ord = m == 0 ? order8 : order9;
    for (int k = 0; k < 11; k++) {
        int i = ord[k];
        uint8_t v = c[i];
        if (!v) continue;
        float vel = 0.72f + acc + ((m == 1 && v == 2) ? 0.22f : 0.f);
        drum_hit(e, m, i, vel, m == 1 && v == 3);
    }
}

// ---------------- sequencer ----------------
static int sec_len(SQEngine *e, int sec) {
    int cp = e->st.curPat[sec];
    if (cp < 0) return 16;
    int l = sec < 2 ? e->st.synth[sec][cp].length : e->st.drum[sec - 2][cp].length;
    return (l < 1 || l > 16) ? 16 : l;
}

static void fire(SQEngine *e, int sec, int pos) {
    if (sec < 2) synth_step(e, sec, pos);
    else drum_step(e, sec - 2, pos);
}

static void do_step(SQEngine *e) {
    SQState *s = &e->st;
    int gs = e->gs;
    if (s->songMode) {
        int bar = gs / 16, sib = gs % 16;
        if (sib == 0) {
            if (s->loopOn && s->loopLen > 0 && bar >= s->loopStart + s->loopLen) { bar = s->loopStart; gs = bar * 16; }
            else if (!e->recording && !s->loopOn && s->songLen > 0 && bar >= s->songLen) {
                e->playing = 0;
                for (int k = 0; k < 2; k++) if (e->bass[k].gate) { e->bass[k].gate = 0; bass_midi_off(e, k); }
                if (e->midiClock) mq_push(e, 0xFC, 0, 0);
                return;
            }
            if (bar >= SQ_MAXBARS) bar = SQ_MAXBARS - 1;
            for (int sec = 0; sec < SQ_NSEC; sec++) {
                if (!e->recording && s->songPat[bar][sec] != -2) s->curPat[sec] = (int8_t)s->songPat[bar][sec];
                if (e->queued[sec] != -3) { s->curPat[sec] = (int8_t)e->queued[sec]; e->queued[sec] = -3; }
                if (e->recording) s->songPat[bar][sec] = s->curPat[sec];
                e->pos[sec] = 0;
            }
            if (e->recording && bar + 1 > s->songLen) s->songLen = bar + 1;
        }
        // automation
        if (bar < SQ_MAXBARS) {
            uint8_t *a = s->autom[bar][sib];
            for (int p = 0; p < SQ_NPARAM; p++) {
                if (e->recording && e->touched[p]) a[p] = (uint8_t)lrintf(clampf(s->param[p], 0, 1) * 127.f);
                else if (a[p] != 255) s->param[p] = (float)a[p] / 127.f;
            }
        }
    }
    float shuffle = P(e, SQP_SHUFFLE);
    for (int sec = 0; sec < SQ_NSEC; sec++) {
        int pos = e->pos[sec];
        if (pos >= sec_len(e, sec)) pos = 0;
        if (pos == 0 && e->queued[sec] != -3) { s->curPat[sec] = (int8_t)e->queued[sec]; e->queued[sec] = -3; }
        float delay = (s->shuffleOn[sec] && (gs & 1)) ? shuffle * 0.5f * (float)e->sps : 0.f;
        if (delay < 1.f) fire(e, sec, pos);
        else { e->pendIn[sec] = delay; e->pendPos[sec] = pos; e->pendActive[sec] = 1; }
        e->pos[sec] = pos + 1;
        if (e->pos[sec] >= sec_len(e, sec)) e->pos[sec] = 0;
    }
    e->gs = gs + 1;
}

void sq_play(SQEngine *e) {
    if (e->playing) return;
    e->playing = 1; e->stepCounter = 0; e->pcfCounter = 0; e->clockCounter = 0;
    if (!e->st.songMode) { for (int i = 0; i < SQ_NSEC; i++) e->pos[i] = 0; e->gs = 0; e->pcfTick = 0; }
    else { e->gs = (e->gs / 16) * 16; e->pcfTick = 0; }
    for (int k = 0; k < 2; k++) { e->bass[k].prevSlide = 0; e->bass[k].prevWasNote = 0; }
    if (e->midiClock && !e->extSync) mq_push(e, e->gs == 0 ? 0xFA : 0xFB, 0, 0);
}

void sq_stop(SQEngine *e) {
    if (!e->playing) {
        // second stop: go to loop start / song start
        int bar = e->gs / 16;
        if (e->st.loopOn && bar > e->st.loopStart) e->gs = e->st.loopStart * 16; else e->gs = 0;
        return;
    }
    e->playing = 0;
    for (int i = 0; i < SQ_NSEC; i++) e->pendActive[i] = 0;
    for (int k = 0; k < 2; k++) if (e->bass[k].gate) { e->bass[k].gate = 0; bass_midi_off(e, k); }
    if (e->midiClock && !e->extSync) mq_push(e, 0xFC, 0, 0);
    e->recording = 0;
}

void sq_set_record(SQEngine *e, int on) { e->recording = on; }
void sq_locate(SQEngine *e, int bar) { if (bar < 0) bar = 0; if (bar >= SQ_MAXBARS) bar = SQ_MAXBARS - 1; e->gs = bar * 16; for (int i = 0; i < SQ_NSEC; i++) e->pos[i] = 0; }
void sq_set_ext_sync(SQEngine *e, int on) { e->extSync = on; e->firstTick = 0; e->tickCount = 0; }

void sq_select_pattern(SQEngine *e, int sec, int pat) {
    if (sec < 0 || sec >= SQ_NSEC) return;
    if (pat < -1 || pat >= SQ_NPAT) return;
    if (!e->playing) { e->st.curPat[sec] = (int8_t)pat; e->pos[sec] = 0; e->queued[sec] = -3; }
    else e->queued[sec] = pat;
}

void sq_live_note(SQEngine *e, int producer, int sec, int note, int vel) {
    SQEv ev = { EV_NOTE, (uint8_t)sec, (uint8_t)note, (uint8_t)vel };
    q_push(&e->q[producer ? 1 : 0], ev);
}

void sq_midi_clock(SQEngine *e, int type, int value) {
    SQEv ev = { EV_CLOCK, (uint8_t)type, (uint8_t)(value & 0xFF), (uint8_t)((value >> 8) & 0xFF) };
    q_push(&e->q[1], ev);
}

static void handle_clock(SQEngine *e, int type, int value) {
    if (!e->extSync) return;
    switch (type) {
        case 0: // tick
            if (e->samplesSinceTick > 0 && e->samplesSinceTick < e->sr) {
                double m = e->samplesSinceTick;
                e->spt = e->spt <= 0 ? m : e->spt * 0.9 + m * 0.1;
                e->st.bpm = e->sr * 60.0 / (e->spt * 24.0);
            }
            e->samplesSinceTick = 0;
            if (!e->playing) return;
            if (e->firstTick) { e->firstTick = 0; e->tickCount = 0; }
            if (e->tickCount % 6 == 0) {
                e->sps = e->spt > 0 ? e->spt * 6.0 : e->sps;
                do_step(e);
            }
            if (e->tickCount % 3 == 0) {
                // pcf 32nd tick handled in render via pcfCounter in internal mode; drive here for ext sync
                e->pcfCounter = 0;
            }
            e->tickCount++;
            break;
        case 1: e->gs = 0; for (int i = 0; i < SQ_NSEC; i++) e->pos[i] = 0; e->playing = 1; e->firstTick = 1; e->pcfTick = 0; break;
        case 2: e->playing = 0; for (int k = 0; k < 2; k++) if (e->bass[k].gate) { e->bass[k].gate = 0; bass_midi_off(e, k); } break;
        case 3: e->playing = 1; e->firstTick = 1; break;
        case 4: e->gs = value; for (int i = 0; i < SQ_NSEC; i++) e->pos[i] = (value % 16) % sec_len(e, i); break;
    }
}

// ---------------- effects ----------------
static inline float dist_proc(SQEngine *e, int sec, float x) {
    float amt = P(e, SQP_DIST_AMT), shape = P(e, SQP_DIST_SHAPE);
    float d = x * (1.f + amt * amt * 40.f);
    float a = tanhf(d);
    float b = (tanhf(1.6f * d + 0.6f) - tanhf(0.6f)) * 0.8f;
    float fold = sinf(d * 0.9f);
    float y;
    if (shape < 0.5f) y = a * (1.f - shape * 2.f) + b * shape * 2.f;
    else y = b * (2.f - shape * 2.f) + fold * (shape * 2.f - 1.f);
    // tame fizz
    e->distLP[sec] += (y - e->distLP[sec]) * 0.55f;
    return e->distLP[sec] * (0.75f - amt * 0.2f);
}

static void pcf_trigger_tick(SQEngine *e) {
    int idx = PI_(e, SQP_PCF_PAT);
    PcfPat *p = &g_pcf[idx];
    if (p->len <= 0) return;
    int t = e->pcfTick % p->len;
    float l = p->lvl[t];
    if (l > 0) {
        float a = p->atk[t];
        e->pcfTarget = l;
        if (a <= 0.001f) { e->pcfEnv = l; e->pcfAttacking = 0; }
        else { e->pcfAttacking = 1; e->pcfAtkCoef = 1.f - expf(-1.f / ((float)e->sps * 0.5f * a * 0.8f + 1.f)); }
    }
    e->pcfTick++;
}

static inline float pcf_proc(SQEngine *e, float x) {
    float sr = (float)e->sr;
    float dk = P(e, SQP_PCF_DECAY);
    if (e->pcfAttacking) {
        e->pcfEnv += (e->pcfTarget - e->pcfEnv) * e->pcfAtkCoef;
        if (e->pcfEnv >= e->pcfTarget * 0.98f) e->pcfAttacking = 0;
    } else e->pcfEnv *= decay_coef(0.008f + dk * dk * 1.6f, sr);
    float oct = P(e, SQP_PCF_FREQ) * 8.2f + P(e, SQP_PCF_AMT) * 6.f * e->pcfEnv;
    float fc = 55.f * exp2f(oct);
    float q = P(e, SQP_PCF_Q);
    float k = 2.f - q * 1.93f;
    SVFOut o = svf_tick(&e->pcfF, x, svf_g(fc, sr), k);
    return PI_(e, SQP_PCF_MODE) ? o.bp * (0.8f + k * 0.5f) : o.lp;
}

// Feed-forward peak compressor with soft knee; attack/release/makeup are set once per block.
static void comp_setup(SQEngine *e) {
    float sr = (float)e->sr;
    float atkMs = 0.1f * powf(1000.f, P(e, SQP_COMP_ATTACK));
    float relMs = 20.f * powf(50.f, P(e, SQP_COMP_RELEASE));
    e->cAtt = 1.f - expf(-1.f / (atkMs * 0.001f * sr));
    e->cRel = 1.f - expf(-1.f / (relMs * 0.001f * sr));
    e->cT = -42.f + P(e, SQP_COMP_THRESH) * 42.f;
    e->cR = 1.f + P(e, SQP_COMP_RATIO) * P(e, SQP_COMP_RATIO) * 19.f;
    e->cMakeup = powf(10.f, P(e, SQP_COMP_MAKEUP) * 24.f / 20.f);
}

static inline float comp_gain(SQEngine *e, float level) {
    e->compEnv += (level - e->compEnv) * (level > e->compEnv ? e->cAtt : e->cRel);
    float db = 20.f * log10f(e->compEnv + 1e-9f);
    const float knee = 6.f;
    float over = db - e->cT, slope = 1.f / e->cR - 1.f, gr;
    if (2.f * over < -knee) gr = 0.f;
    else if (2.f * fabsf(over) <= knee) { float t = over + knee * 0.5f; gr = slope * t * t / (2.f * knee); }
    else gr = slope * over;
    if (db > e->cInMax) e->cInMax = db;
    if (gr < e->cGRmin) e->cGRmin = gr;
    float g = powf(10.f, gr / 20.f);
    e->compGain += (g - e->compGain) * 0.35f;
    return e->compGain * e->cMakeup;
}

static inline float dly_shape(SQEngine *e, int ch, float x, float gHP, float gLP, float dg) {
    x = svf_tick(&e->dHP[ch], x, gHP, 1.4142f).hp;
    x = svf_tick(&e->dLP[ch], x, gLP, 1.4142f).lp;
    return tanhf(x * dg) / dg;
}

static inline float dly_read(const float *buf, int len, int w, float delay) {
    float rp = (float)w - delay;
    while (rp < 0) rp += (float)len;
    int i0 = (int)rp; float fr = rp - (float)i0; int i1 = i0 + 1; if (i1 >= len) i1 = 0;
    if (i0 >= len) i0 -= len;
    return buf[i0] * (1.f - fr) + buf[i1] * fr;
}

// ---------------- LFOs ----------------
// Tempo-synced LFOs lock to the song position while the internal clock runs, so they restart identically on every play.
static void lfo_update(SQEngine *e, int nsamples) {
    memset(e->mod, 0, sizeof e->mod);
    for (int k = 0; k < SQ_NLFO; k++) {
        const float *pr = &e->st.param[SQP_LFO1 + k * SQL_STRIDE];     // raw values: LFOs are not modulated
        int wave = (int)lrintf(pr[SQL_WAVE] * 6.f);
        int sync = pr[SQL_SYNC] > 0.5f;
        float depth = (pr[SQL_DEPTH] - 0.5f) * 2.f;
        int dest = (int)lrintf(pr[SQL_DEST] * (float)SQ_NPARAM) - 1;
        double ph; long cycle;
        if (sync) {
            double period = sq_lfo_div_steps((int)lrintf(pr[SQL_DIV] * (SQ_NLFODIV - 1)));
            if (e->playing && !e->extSync) {
                double pos = (double)e->gs - e->stepCounter / e->sps;   // song position in 16ths
                double x = pos / period + pr[SQL_PHASE];
                cycle = (long)floor(x); ph = x - floor(x);
                e->lfoPh[k] = ph;
            } else {
                e->lfoPh[k] += (double)nsamples / (period * e->sps);
                cycle = e->lfoCycle[k] + (e->lfoPh[k] >= 1.0);
                e->lfoPh[k] -= floor(e->lfoPh[k]);
                ph = e->lfoPh[k] + pr[SQL_PHASE]; ph -= floor(ph);
            }
        } else {
            double hz = 0.02 * pow(1000.0, pr[SQL_RATE]);
            e->lfoPh[k] += (double)nsamples * hz / e->sr;
            cycle = e->lfoCycle[k] + (e->lfoPh[k] >= 1.0);
            e->lfoPh[k] -= floor(e->lfoPh[k]);
            ph = e->lfoPh[k] + pr[SQL_PHASE]; ph -= floor(ph);
        }
        if (cycle != e->lfoCycle[k]) {                     // new cycle: next random value
            e->lfoCycle[k] = cycle;
            e->lfoRndA[k] = e->lfoRndB[k];
            e->lfoRndB[k] = rnd(&e->rng);
        }
        float t = (float)ph, v;
        switch (wave) {
            case 0: v = sinf(TWO_PI_F * t); break;
            case 1: v = t < 0.25f ? 4.f * t : (t < 0.75f ? 2.f - 4.f * t : 4.f * t - 4.f); break;
            case 2: v = 2.f * t - 1.f; break;
            case 3: v = 1.f - 2.f * t; break;
            case 4: v = t < 0.5f ? 1.f : -1.f; break;
            case 5: v = e->lfoRndB[k]; break;
            default: { float s = t * t * (3.f - 2.f * t); v = e->lfoRndA[k] + (e->lfoRndB[k] - e->lfoRndA[k]) * s; } break;
        }
        e->lfoVal[k] = v;
        if (dest >= 0 && dest < SQ_NPARAM && sq_param_modulatable(dest)) e->mod[dest] += v * depth * 0.5f;
    }
}

// ---------------- render ----------------
void sq_get_status(SQEngine *e, SQStatus *out) { *out = e->status; }

void sq_render(SQEngine *e, float *L, float *R, int frames) {
    SQState *s = &e->st;
    float sr = (float)e->sr;
    // input queues
    SQEv ev;
    for (int qi = 0; qi < 2; qi++)
        while (q_pop(&e->q[qi], &ev)) {
            if (ev.type == EV_NOTE) {
                if (ev.sec < 2) bass_live(e, ev.sec, ev.a, ev.b);
                else if (ev.b > 0 && ev.a >= 1 && ev.a < SQ_NDRUM) drum_hit(e, ev.sec - 2, ev.a, 0.5f + (float)ev.b / 254.f, 0);
            } else if (ev.type == EV_CLOCK) {
                handle_clock(e, ev.sec, ev.a | (ev.b << 8));
            }
        }
    if (!e->extSync) {
        double bpm = s->bpm < 20 ? 20 : (s->bpm > 500 ? 500 : s->bpm);
        e->sps = e->sr * 60.0 / bpm / 4.0;
    } else if (e->sps <= 0) e->sps = e->sr * 60.0 / 130.0 / 4.0;

    int anySolo = s->solo[0] | s->solo[1] | s->solo[2] | s->solo[3];
    float secGain[SQ_NSEC], panL[SQ_NSEC], panR[SQ_NSEC], send[SQ_NSEC];
    int useDist[SQ_NSEC], pcfSec = -1, compSec = -1;
    int distOn = PI_(e, SQP_DIST_ON), pcfOn = PI_(e, SQP_PCF_ON), compOn = PI_(e, SQP_COMP_ON);
    int compMaster = compOn && PI_(e, SQP_COMP_MASTER);
    for (int k = 0; k < SQ_NSEC; k++) {
        int b = SQP_MIX + k * SQM_STRIDE;
        float lv = P(e, b + SQM_LEVEL);
        float g = lv * lv * 1.4f;
        int audible = !s->mute[k] && (!anySolo || s->solo[k]);
        if (e->stemMask && !(e->stemMask & (1 << k))) audible = 0;
        secGain[k] = audible ? g : 0.f;
        float pan = P(e, b + SQM_PAN);
        panL[k] = cosf(pan * PI_F * 0.5f) * 1.4142f; panR[k] = sinf(pan * PI_F * 0.5f) * 1.4142f;
        send[k] = P(e, b + SQM_DELAY);
        useDist[k] = distOn && PI_(e, b + SQM_DIST);
        if (pcfOn && pcfSec < 0 && PI_(e, b + SQM_PCF)) pcfSec = k;
        if (compOn && !compMaster && compSec < 0 && PI_(e, b + SQM_COMP)) compSec = k;
    }
    int dlyOn = PI_(e, SQP_DLY_ON);
    float dTarget;
    if (PI_(e, SQP_DLY_MODE)) dTarget = 0.001f * powf(2000.f, P(e, SQP_DLY_MS)) * sr;
    else {
        double mult = PI_(e, SQP_DLY_TRIP) ? 4.0 / 3.0 : (PI_(e, SQP_DLY_DOTTED) ? 1.5 : 1.0);
        dTarget = (float)((PI_(e, SQP_DLY_STEPS) + 1) * e->sps * mult);
    }
    float maxD = (float)(e->dlen - 4) - 0.01f * sr;
    int pingpong = PI_(e, SQP_DLY_PINGPONG);
    float spread = P(e, SQP_DLY_SPREAD);
    if (dTarget < 16.f) dTarget = 16.f;
    if (dTarget > maxD / 1.13f) dTarget = maxD / 1.13f;
    float dTargetR = pingpong ? dTarget : dTarget * (1.f + 0.12f * spread);
    if (e->dTime < 0) e->dTime = dTarget;
    if (e->dTimeR < 0) e->dTimeR = dTargetR;
    float fb = P(e, SQP_DLY_FB);
    float gHP = svf_g(20.f * powf(50.f, P(e, SQP_DLY_LOWCUT)), sr);
    float gLP = svf_g(1000.f * powf(20.f, P(e, SQP_DLY_HICUT)), sr);
    float dg = 1.f + P(e, SQP_DLY_DRIVE) * 7.f;
    float modDepth = P(e, SQP_DLY_MOD) * 0.005f * sr;
    float lfoInc = 0.05f * powf(160.f, P(e, SQP_DLY_RATE)) / sr;
    float ret = P(e, SQP_DLY_RETURN) * 1.5f;
    float duck = P(e, SQP_DLY_DUCK);
    float duckAtt = 1.f - expf(-1.f / (0.005f * sr)), duckRel = 1.f - expf(-1.f / (0.25f * sr));
    float blockDly = 0;
    comp_setup(e);
    e->cInMax = -120.f; e->cGRmin = 0.f;
    float dpan = P(e, SQP_DLY_PAN);
    float dL = cosf(dpan * PI_F * 0.5f) * 1.4142f, dR = sinf(dpan * PI_F * 0.5f) * 1.4142f;
    float master = P(e, SQP_MASTER); master = master * master * 1.3f;
    float blockPeak[SQ_NSEC + 1][2]; memset(blockPeak, 0, sizeof blockPeak);

    for (int n = 0; n < frames; n++) {
        if (++e->lfoCount >= 32) { lfo_update(e, e->lfoCount); e->lfoCount = 0; }
        if (e->playing && !e->extSync) {
            if (e->stepCounter <= 0) { do_step(e); e->stepCounter += e->sps; }
            e->stepCounter -= 1.0;
            if (e->midiClock) {
                if (e->clockCounter <= 0) { mq_push(e, 0xF8, 0, 0); e->clockCounter += e->sps / 6.0; }
                e->clockCounter -= 1.0;
            }
        }
        if (e->playing) {
            if (e->pcfCounter <= 0) { pcf_trigger_tick(e); e->pcfCounter += e->sps * 0.5; }
            e->pcfCounter -= 1.0;
            for (int k = 0; k < SQ_NSEC; k++)
                if (e->pendActive[k]) { e->pendIn[k] -= 1.f; if (e->pendIn[k] <= 0) { e->pendActive[k] = 0; fire(e, k, e->pendPos[k]); } }
        }
        e->samplesSinceTick += 1.0;

        float sec[SQ_NSEC];
        sec[0] = bass_tick(e, 0);
        sec[1] = bass_tick(e, 1);
        for (int m = 0; m < 2; m++) {
            float acc = 0;
            for (int i = 1; i < SQ_NDRUM; i++) if (e->dv[m][i].active) acc += drum_tick(e, m, i, &e->dv[m][i]);
            sec[2 + m] = acc * 0.6f;
        }
        float mixL = 0, mixR = 0, dsend = 0;
        for (int k = 0; k < SQ_NSEC; k++) {
            float x = sec[k];
            if (useDist[k]) x = dist_proc(e, k, x);
            if (k == pcfSec) x = pcf_proc(e, x);
            if (k == compSec) x *= comp_gain(e, fabsf(x));
            float ax = fabsf(x);
            if (ax > blockPeak[k][0]) blockPeak[k][0] = ax;
            x *= secGain[k];
            mixL += x * panL[k]; mixR += x * panR[k];
            dsend += x * send[k];
        }
        if (pcfSec < 0 && pcfOn) pcf_proc(e, 0.f);   // keep envelope running
        // delay
        e->dTime += (dTarget - e->dTime) * 0.0004f;
        e->dTimeR += (dTargetR - e->dTimeR) * 0.0004f;
        e->dLfo += lfoInc; if (e->dLfo >= 1.0) e->dLfo -= 1.0;
        float ph = (float)e->dLfo * TWO_PI_F;
        float tapL = dly_read(e->dbufL, e->dlen, e->dw, e->dTime + modDepth * (0.5f + 0.5f * sinf(ph)));
        float tapR = dly_read(e->dbufR, e->dlen, e->dw, e->dTimeR + modDepth * (0.5f + 0.5f * sinf(ph + 1.5708f)));
        float in = dlyOn ? dsend : 0.f;
        float inL, inR;
        if (pingpong) { inL = in + tapR * fb; inR = tapL * fb; }
        else { inL = in + tapL * fb; inR = in + tapR * fb; }
        e->dbufL[e->dw] = dly_shape(e, 0, inL, gHP, gLP, dg);
        e->dbufR[e->dw] = dly_shape(e, 1, inR, gHP, gLP, dg);
        if (++e->dw >= e->dlen) e->dw = 0;
        float ain = fabsf(in);
        e->duckEnv += (ain - e->duckEnv) * (ain > e->duckEnv ? duckAtt : duckRel);
        float wet = ret * (1.f - duck * fminf(1.f, e->duckEnv * 4.f));
        if (dlyOn) {
            float oL = tapL * wet, oR = tapR * wet;
            mixL += oL * dL; mixR += oR * dR;
            float pk = fmaxf(fabsf(oL), fabsf(oR));
            if (pk > blockDly) blockDly = pk;
        }
        if (compMaster) {
            float g = comp_gain(e, fmaxf(fabsf(mixL), fabsf(mixR)));
            mixL *= g; mixR *= g;
        }
        mixL *= master; mixR *= master;
        if (fabsf(mixL) > blockPeak[SQ_NSEC][0]) blockPeak[SQ_NSEC][0] = fabsf(mixL);
        if (fabsf(mixR) > blockPeak[SQ_NSEC][1]) blockPeak[SQ_NSEC][1] = fabsf(mixR);
        // protect the output from runaway values
        if (!(mixL == mixL) || !(mixR == mixR)) { mixL = mixR = 0; sq_reset_runtime(e); }
        L[n] = softclip(mixL);
        R[n] = softclip(mixR);
    }
    float fall = expf(-(float)frames / (0.25f * sr));
    for (int k = 0; k <= SQ_NSEC; k++)
        for (int c = 0; c < 2; c++) {
            float v = blockPeak[k][c];
            e->peak[k][c] = v > e->peak[k][c] ? v : e->peak[k][c] * fall;
        }
    SQStatus *st = &e->status;
    st->playing = e->playing; st->recording = e->recording;
    st->globalStep = e->gs > 0 ? e->gs - 1 : 0; st->bar = st->globalStep / 16;
    for (int k = 0; k < SQ_NSEC; k++) {
        int p = e->pos[k] - 1; if (p < 0) p = sec_len(e, k) - 1;
        st->pos[k] = p; st->curPat[k] = s->curPat[k]; st->queuedPat[k] = e->queued[k];
    }
    memcpy(st->peak, e->peak, sizeof st->peak);
    e->compTarget = compOn ? (compMaster ? 4 : compSec) : -1;
    e->dlyPeak = blockDly > e->dlyPeak ? blockDly : e->dlyPeak * fall;
    st->compGR = e->compTarget >= 0 ? e->cGRmin : 0.f;
    st->compInDb = e->compTarget >= 0 ? e->cInMax : -120.f;
    st->compOutDb = st->compInDb + st->compGR + P(e, SQP_COMP_MAKEUP) * 24.f;
    st->compTarget = e->compTarget;
    st->dlyPeak = e->dlyPeak;
    st->dlyTimeMs = (float)(e->dTime / e->sr * 1000.0);
    for (int k = 0; k < SQ_NLFO; k++) st->lfoVal[k] = e->lfoVal[k];
    st->pcfEnv = e->pcfEnv; st->bpm = s->bpm; st->extSync = e->extSync; st->songLen = s->songLen;
}

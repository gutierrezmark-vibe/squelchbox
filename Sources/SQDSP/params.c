#include "sqdsp.h"
#include <string.h>

static SQParamInfo g_info[SQ_NPARAM];
static int g_init = 0;

static void def(int id, const char *n, float d, int steps) {
    g_info[id].name = n; g_info[id].def = d; g_info[id].steps = steps; g_info[id].used = 1;
}

static void init_info(void) {
    if (g_init) return;
    memset(g_info, 0, sizeof g_info);
    for (int s = 0; s < 2; s++) {
        int b = s ? SQP_S2 : SQP_S1;
        def(b + SQS_WAVE, "Wave", 0, 2);
        def(b + SQS_TUNE, "Tune", 0.5f, 25);
        def(b + SQS_CUTOFF, "Cutoff", 0.35f, 0);
        def(b + SQS_RESO, "Reso", 0.7f, 0);
        def(b + SQS_ENVMOD, "Env Mod", 0.55f, 0);
        def(b + SQS_DECAY, "Decay", 0.4f, 0);
        def(b + SQS_ACCENT, "Accent", 0.7f, 0);
        def(b + SQS_DRIVE, "Drive", 0.0f, 0);
    }
    def(SQP8_AC, "Accent", 0.6f, 0);
    def(SQP8_BD_LVL, "BD Level", 0.85f, 0); def(SQP8_BD_TONE, "BD Tone", 0.4f, 0); def(SQP8_BD_DECAY, "BD Decay", 0.5f, 0);
    def(SQP8_SD_LVL, "SD Level", 0.75f, 0); def(SQP8_SD_TONE, "SD Tone", 0.5f, 0); def(SQP8_SD_SNAPPY, "Snappy", 0.5f, 0);
    def(SQP8_LT_LVL, "LT Level", 0.7f, 0); def(SQP8_LT_TUNE, "LT Tune", 0.5f, 0);
    def(SQP8_MT_LVL, "MT Level", 0.7f, 0); def(SQP8_MT_TUNE, "MT Tune", 0.5f, 0);
    def(SQP8_HT_LVL, "HT Level", 0.7f, 0); def(SQP8_HT_TUNE, "HT Tune", 0.5f, 0);
    def(SQP8_RS_LVL, "RS Level", 0.6f, 0); def(SQP8_CP_LVL, "CP Level", 0.7f, 0); def(SQP8_CB_LVL, "CB Level", 0.55f, 0);
    def(SQP8_CY_LVL, "CY Level", 0.55f, 0); def(SQP8_CY_TONE, "CY Tone", 0.5f, 0); def(SQP8_CY_DECAY, "CY Decay", 0.5f, 0);
    def(SQP8_OH_LVL, "OH Level", 0.6f, 0); def(SQP8_OH_DECAY, "OH Decay", 0.4f, 0); def(SQP8_CH_LVL, "CH Level", 0.6f, 0);
    def(SQP8_SW_TOM, "Toms/Congas", 0, 2); def(SQP8_SW_RS, "Rim/Claves", 0, 2); def(SQP8_SW_CP, "Clap/Maracas", 0, 2);

    def(SQP9_AC, "Accent", 0.6f, 0);
    def(SQP9_BD_LVL, "BD Level", 0.85f, 0); def(SQP9_BD_TUNE, "BD Tune", 0.4f, 0);
    def(SQP9_BD_ATTACK, "BD Attack", 0.5f, 0); def(SQP9_BD_DECAY, "BD Decay", 0.45f, 0);
    def(SQP9_SD_LVL, "SD Level", 0.75f, 0); def(SQP9_SD_TUNE, "SD Tune", 0.5f, 0);
    def(SQP9_SD_TONE, "SD Tone", 0.5f, 0); def(SQP9_SD_SNAPPY, "Snappy", 0.55f, 0);
    def(SQP9_LT_LVL, "LT Level", 0.7f, 0); def(SQP9_LT_TUNE, "LT Tune", 0.5f, 0); def(SQP9_LT_DECAY, "LT Decay", 0.5f, 0);
    def(SQP9_MT_LVL, "MT Level", 0.7f, 0); def(SQP9_MT_TUNE, "MT Tune", 0.5f, 0); def(SQP9_MT_DECAY, "MT Decay", 0.5f, 0);
    def(SQP9_HT_LVL, "HT Level", 0.7f, 0); def(SQP9_HT_TUNE, "HT Tune", 0.5f, 0); def(SQP9_HT_DECAY, "HT Decay", 0.5f, 0);
    def(SQP9_RS_LVL, "RS Level", 0.6f, 0); def(SQP9_CP_LVL, "CP Level", 0.7f, 0);
    def(SQP9_HH_LVL, "HH Level", 0.6f, 0); def(SQP9_CH_DECAY, "CH Decay", 0.3f, 0); def(SQP9_OH_DECAY, "OH Decay", 0.45f, 0);
    def(SQP9_CC_LVL, "Crash Lvl", 0.5f, 0); def(SQP9_CC_TUNE, "Crash Tune", 0.5f, 0);
    def(SQP9_RC_LVL, "Ride Lvl", 0.5f, 0); def(SQP9_RC_TUNE, "Ride Tune", 0.5f, 0);
    def(SQP9_FLAM, "Flam", 0.4f, 0);

    static const char *mixNames[] = { "Level", "Pan", "Delay", "Dist", "PCF", "Comp" };
    static const float mixDef[] = { 0.75f, 0.5f, 0.0f, 0, 0, 0 };
    static const int mixSteps[] = { 0, 0, 0, 2, 2, 2 };
    for (int s = 0; s < SQ_NSEC; s++)
        for (int k = 0; k < SQM_STRIDE; k++)
            def(SQP_MIX + s * SQM_STRIDE + k, mixNames[k], mixDef[k], mixSteps[k]);

    def(SQP_DIST_ON, "Dist On", 0, 2); def(SQP_DIST_AMT, "Amount", 0.4f, 0); def(SQP_DIST_SHAPE, "Shape", 0.3f, 0);
    def(SQP_PCF_ON, "PCF On", 0, 2); def(SQP_PCF_PAT, "Pattern", 0, SQ_NPCF); def(SQP_PCF_MODE, "LP/BP", 0, 2);
    def(SQP_PCF_FREQ, "Freq", 0.45f, 0); def(SQP_PCF_Q, "Q", 0.4f, 0); def(SQP_PCF_AMT, "Amount", 0.5f, 0);
    def(SQP_PCF_DECAY, "Decay", 0.3f, 0);
    def(SQP_COMP_ON, "Comp On", 0, 2); def(SQP_COMP_THRESH, "Threshold", 0.6f, 0); def(SQP_COMP_RATIO, "Ratio", 0.3f, 0);
    def(SQP_COMP_MASTER, "Master Comp", 0, 2);
    def(SQP_DLY_ON, "Delay On", 1, 2); def(SQP_DLY_STEPS, "Steps", 2.0f / 31.0f, 32); def(SQP_DLY_TRIP, "Triplet", 0, 2);
    def(SQP_DLY_FB, "Feedback", 0.35f, 0); def(SQP_DLY_PAN, "Pan", 0.5f, 0);
    def(SQP_MASTER, "Master", 0.8f, 0); def(SQP_SHUFFLE, "Shuffle", 0.0f, 0);
    def(SQP_COMP_MAKEUP, "Makeup", 0.0f, 0);          // 0..+24 dB
    def(SQP_COMP_ATTACK, "Attack", 0.566f, 0);        // 0.1 * 1000^v ms  (default 5 ms)
    def(SQP_COMP_RELEASE, "Release", 0.458f, 0);      // 20 * 50^v ms     (default 120 ms)
    def(SQP_DLY_MODE, "Sync/Free", 0, 2);
    def(SQP_DLY_MS, "Time", 0.78f, 0);                // 2000^v ms        (default 375 ms)
    def(SQP_DLY_DOTTED, "Dotted", 0, 2);
    def(SQP_DLY_PINGPONG, "Ping-Pong", 0, 2);
    def(SQP_DLY_SPREAD, "Spread", 0.2f, 0);
    def(SQP_DLY_LOWCUT, "Low Cut", 0.0f, 0);          // 20 * 50^v Hz
    def(SQP_DLY_HICUT, "High Cut", 1.0f, 0);          // 1000 * 20^v Hz
    def(SQP_DLY_DRIVE, "Drive", 0.0f, 0);
    def(SQP_DLY_MOD, "Mod", 0.0f, 0);
    def(SQP_DLY_RATE, "Rate", 0.3f, 0);               // 0.05 * 160^v Hz
    def(SQP_DLY_RETURN, "Return", 0.6667f, 0);        // x1.5 -> 1.0 at default
    def(SQP_DLY_DUCK, "Duck", 0.0f, 0);
    for (int k = 0; k < SQ_NLFO; k++) {
        int bse = SQP_LFO1 + k * SQL_STRIDE;
        def(bse + SQL_WAVE, "Wave", 0, 7);
        def(bse + SQL_SYNC, "Sync", 1, 2);
        def(bse + SQL_DIV, "Division", (k == 0 ? 10.f : 5.f) / (SQ_NLFODIV - 1), SQ_NLFODIV);
        def(bse + SQL_RATE, "Rate", 0.566f, 0);
        def(bse + SQL_DEPTH, "Depth", 0.75f, 0);
        def(bse + SQL_DEST, "Destination", 0, SQ_NPARAM + 1);
        def(bse + SQL_PHASE, "Phase", 0, 0);
    }
    g_init = 1;
}

const SQParamInfo *sq_param_info(int id) {
    init_info();
    if (id < 0 || id >= SQ_NPARAM) return &g_info[SQ_NPARAM - 1];
    return &g_info[id];
}

int sq_quantize(int note, int root, uint16_t mask) {
    if ((mask & 0xFFF) == 0) return note;
    for (int d = 0; d < 12; d++) {
        int down = note - d, up = note + d;
        if (mask & (1u << (((down - root) % 12 + 12) % 12))) return down;
        if (mask & (1u << (((up - root) % 12 + 12) % 12))) return up;
    }
    return note;
}

static const float kDivSteps[SQ_NLFODIV] = { 0.5f, 2.f / 3.f, 1.f, 4.f / 3.f, 2.f, 3.f, 8.f / 3.f, 4.f, 6.f, 8.f, 16.f, 32.f, 64.f, 128.f };
static const char *kDivNames[SQ_NLFODIV] = { "1/32", "1/16T", "1/16", "1/8T", "1/8", "1/8.", "1/4T", "1/4", "1/4.", "1/2", "1 BAR", "2 BARS", "4 BARS", "8 BARS" };
float sq_lfo_div_steps(int i) { return kDivSteps[i < 0 ? 0 : (i >= SQ_NLFODIV ? SQ_NLFODIV - 1 : i)]; }
const char *sq_lfo_div_name(int i) { return kDivNames[i < 0 ? 0 : (i >= SQ_NLFODIV ? SQ_NLFODIV - 1 : i)]; }

int sq_param_modulatable(int id) {
    const SQParamInfo *p = sq_param_info(id);
    if (!p->used || p->steps != 0) return 0;               // continuous knobs only
    if (id == SQP_MASTER || id == SQP_SHUFFLE) return 0;
    if (id >= SQP_LFO1 && id < SQP_LFO1 + SQ_NLFO * SQL_STRIDE) return 0;
    return 1;
}

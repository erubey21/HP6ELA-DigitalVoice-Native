/* SPDX-License-Identifier: GPL-3.0-or-later
 * Motor común de vocoders MBE sobre mbelib-neo (véase dv_vocoder.h). Solo usa la API pública de mbelib-neo 2.6.15. */
#define _POSIX_C_SOURCE 200809L
#include "dvcodec/dv_vocoder.h"
#include <mbelib-neo/mbelib.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static const int AMBE_LENS[4] = {24, 23, 11, 14};
static const int IMBE_LENS[8] = {23, 23, 23, 23, 15, 15, 15, 7};
#define CEIL_F 0.8912509f   /* −1 dBFS */
#define DVV_PI 3.14159265358979323846

static uint64_t now_ns(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (uint64_t)t.tv_sec * 1000000000ull + (uint64_t)t.tv_nsec; }
static int valid(dvv_kind k) { return k == DVV_DSTAR_2400 || k == DVV_AMBE2450 || k == DVV_IMBE4400; }

int dvv_param_bits(dvv_kind k) { return !valid(k) ? 0 : k == DVV_IMBE4400 ? 88 : 49; }
int dvv_param_bytes(dvv_kind k) { return (dvv_param_bits(k) + 7) / 8; }
int dvv_fec_bits(dvv_kind k) { return !valid(k) ? 0 : k == DVV_IMBE4400 ? 144 : 72; }
int dvv_fec_bytes(dvv_kind k) { return dvv_fec_bits(k) / 8; }
const char* dvv_kind_name(dvv_kind k) {
    switch (k) { case DVV_DSTAR_2400: return "AMBE 2400 (D-STAR)"; case DVV_AMBE2450: return "AMBE+2 2450";
                 case DVV_IMBE4400: return "IMBE 4400"; default: return "?"; }
}
const char* dvv_library_version(void) { return "mbelib-neo 2.6.15 (ee5c8c34)"; }
#define CEIL_I 29203        /* floor(0,8912509 × 32767) */
int16_t dvv_output_ceiling(void) { return CEIL_I; }

/* ---- empaquetado ---- */
static void pack_bits(const char* d, int n, uint8_t* out) {
    memset(out, 0, (size_t)((n + 7) / 8));
    for (int i = 0; i < n; i++) if (d[i]) out[i / 8] |= (uint8_t)(0x80u >> (i % 8));
}
static void unpack_bits(const uint8_t* in, int n, char* d) {
    for (int i = 0; i < n; i++) d[i] = (char)((in[i / 8] >> (7 - i % 8)) & 1);
}
/* Planos de mbelib (bit k de la fila = bit de peso k) ↔ vectores de código MSB primero, concatenados. */
static void planes_to_fec(const char* planes, int rows, int width, const int* lens, uint8_t* out) {
    char bits[144]; int o = 0;
    for (int r = 0; r < rows; r++) for (int k = 0; k < lens[r]; k++) bits[o++] = planes[r * width + (lens[r] - 1 - k)];
    pack_bits(bits, o, out);
}
static void fec_to_planes(const uint8_t* in, int rows, int width, const int* lens, char* planes) {
    char bits[144]; int total = 0;
    for (int r = 0; r < rows; r++) total += lens[r];
    unpack_bits(in, total, bits);
    memset(planes, 0, (size_t)(rows * width));
    int o = 0;
    for (int r = 0; r < rows; r++) for (int k = 0; k < lens[r]; k++) planes[r * width + (lens[r] - 1 - k)] = bits[o++];
}

/* ---- codificador ---- */
struct dvv_encoder { dvv_kind kind; void* ctx; mbe_parms cur, prev, enh; dvv_stats st; };

dvv_encoder* dvv_encoder_create(dvv_kind k) {
    if (!valid(k)) return NULL;
    dvv_encoder* e = calloc(1, sizeof *e);
    if (!e) return NULL;
    e->kind = k;
    e->ctx = k == DVV_DSTAR_2400 ? (void*)mbe_ambe2400EncoderAlloc() : k == DVV_AMBE2450 ? (void*)mbe_ambe2450EncoderAlloc()
                                                                                      : (void*)mbe_imbe4400EncoderAlloc();
    if (!e->ctx) { free(e); return NULL; }
    mbe_initMbeParms(&e->cur, &e->prev, &e->enh);
    return e;
}
void dvv_encoder_free(dvv_encoder* e) {
    if (!e) return;
    if (e->kind == DVV_DSTAR_2400) mbe_ambe2400EncoderFree(e->ctx);
    else if (e->kind == DVV_AMBE2450) mbe_ambe2450EncoderFree(e->ctx);
    else mbe_imbe4400EncoderFree(e->ctx);
    free(e);
}
void dvv_encoder_reset(dvv_encoder* e) {
    if (!e) return;
    if (e->kind == DVV_DSTAR_2400) mbe_ambe2400EncoderReset(e->ctx);
    else if (e->kind == DVV_AMBE2450) mbe_ambe2450EncoderReset(e->ctx);
    else mbe_imbe4400EncoderReset(e->ctx);
    mbe_initMbeParms(&e->cur, &e->prev, &e->enh);
}
const dvv_stats* dvv_encoder_stats(const dvv_encoder* e) { return e ? &e->st : NULL; }

int dvv_encode(dvv_encoder* e, const int16_t pcm[DVV_SAMPLES], uint8_t* params, uint8_t* fec) {
    if (!e || !pcm) return -1;
    uint64_t t0 = now_ns();
    short in[DVV_SAMPLES];
    for (int i = 0; i < DVV_SAMPLES; i++) { in[i] = pcm[i]; if (pcm[i] >= 32767 || pcm[i] <= -32767) e->st.input_clipped++; }
    char d[88]; int rc;
    if (e->kind == DVV_DSTAR_2400) rc = mbe_encodeAmbe2400ParmsShort(e->ctx, in, d, &e->cur, &e->prev);
    else if (e->kind == DVV_AMBE2450) rc = mbe_encodeAmbe2450ParmsShort(e->ctx, in, d, &e->cur, &e->prev);
    else rc = mbe_encodeImbe4400ParmsShort(e->ctx, in, d, &e->cur, &e->prev);
    if (rc < 0) return rc;
    if (e->kind == DVV_AMBE2450 && rc == MBE_AMBE2450_FRAME_TONE) e->st.tone_frames++;
    mbe_moveMbeParms(&e->cur, &e->prev);
    if (params) pack_bits(d, dvv_param_bits(e->kind), params);
    if (fec) {
        if (e->kind == DVV_IMBE4400) {
            char fr[8][23]; mbe_encodeImbe7200x4400Frame(d, fr);
            planes_to_fec(&fr[0][0], 8, 23, IMBE_LENS, fec);
        } else {
            char fr[4][24];
            if (e->kind == DVV_DSTAR_2400) mbe_encodeAmbe3600x2400Frame(d, fr); else mbe_encodeAmbe3600x2450Frame(d, fr);
            planes_to_fec(&fr[0][0], 4, 24, AMBE_LENS, fec);
        }
    }
    uint64_t dt = now_ns() - t0;
    e->st.frames++; e->st.total_ns += dt; if (dt > e->st.max_ns) e->st.max_ns = dt;
    return 0;
}

/* ---- decodificador ---- */
struct dvv_decoder { dvv_kind kind; mbe_parms cur, prev, enh; float env; dvv_stats st; };

dvv_decoder* dvv_decoder_create(dvv_kind k) {
    if (!valid(k)) return NULL;
    dvv_decoder* d = calloc(1, sizeof *d);
    if (!d) return NULL;
    d->kind = k; d->env = 1.0f;
    mbe_initMbeParms(&d->cur, &d->prev, &d->enh);
    return d;
}
void dvv_decoder_free(dvv_decoder* d) { free(d); }
void dvv_decoder_reset(dvv_decoder* d) { if (d) { mbe_initMbeParms(&d->cur, &d->prev, &d->enh); d->env = 1.0f; } }
const dvv_stats* dvv_decoder_stats(const dvv_decoder* d) { return d ? &d->st : NULL; }

/* Limitador de pico por trama: escala de mbelib (×7/32768) → [−1, 1); techo −1 dBFS; ataque inmediato. */
static int limit_out(dvv_decoder* d, const float* f, int16_t* out) {
    float x[DVV_SAMPLES], peak = 0.0f; int over = 0;
    for (int i = 0; i < DVV_SAMPLES; i++) {
        float v = f[i] * (7.0f / 32768.0f);
        if (v != v) v = 0.0f;                              /* NaN */
        x[i] = v; float a = fabsf(v); if (a > peak) peak = a; if (a > CEIL_F) over++;
    }
    float g = d->env * 1.0593f;                            /* liberación +0,5 dB por trama */
    if (g > 1.0f) g = 1.0f;
    if (peak * g > CEIL_F) g = CEIL_F / peak;
    d->env = g;
    for (int i = 0; i < DVV_SAMPLES; i++) {
        long y = lrintf(x[i] * g * 32767.0f);
        out[i] = (int16_t)(y > CEIL_I ? CEIL_I : y < -CEIL_I ? -CEIL_I : y);
    }
    int limited = g < 0.9999f;
    if (limited) d->st.limited_frames++;
    d->st.limited_samples += (uint64_t)over;
    return limited;
}

static void account(dvv_decoder* d, const mbe_process_result* r, dvv_frame_info* info, uint64_t t0, int limited) {
    d->st.fec_errors += (uint64_t)(r->total_errors > 0 ? r->total_errors : 0);
    int rep = (r->flags & MBE_PROCESS_FLAG_REPEAT) != 0, mute = (r->flags & MBE_PROCESS_FLAG_MUTE) != 0;
    if (rep) d->st.repeats++;
    if (mute) d->st.mutes++;
    if (r->flags & MBE_PROCESS_FLAG_ERASURE) d->st.erasures++;
    uint64_t dt = now_ns() - t0;
    d->st.frames++; d->st.total_ns += dt; if (dt > d->st.max_ns) d->st.max_ns = dt;
    if (info) { memset(info, 0, sizeof *info); info->errors = r->total_errors; info->flags = r->flags; info->repeated = rep; info->muted = mute; info->limited = limited; }
}

int dvv_decode_fec(dvv_decoder* d, const uint8_t* fec, int16_t pcm[DVV_SAMPLES], dvv_frame_info* info) {
    if (!d || !fec || !pcm) return -1;
    uint64_t t0 = now_ns();
    float f[DVV_SAMPLES]; mbe_process_result r; mbe_initProcessResult(&r);
    char p[88]; int rc;
    if (d->kind == DVV_IMBE4400) {
        char fr[8][23]; fec_to_planes(fec, 8, 23, IMBE_LENS, &fr[0][0]);
        rc = mbe_processImbe7200x4400Framef(f, &r, fr, p, &d->cur, &d->prev, &d->enh);
    } else {
        char fr[4][24]; fec_to_planes(fec, 4, 24, AMBE_LENS, &fr[0][0]);
        rc = d->kind == DVV_DSTAR_2400 ? mbe_processAmbe3600x2400Framef(f, &r, fr, p, &d->cur, &d->prev, &d->enh)
                                       : mbe_processAmbe3600x2450Framef(f, &r, fr, p, &d->cur, &d->prev, &d->enh);
    }
    if (rc < 0) return rc;
    account(d, &r, info, t0, limit_out(d, f, pcm));
    return 0;
}

int dvv_decode_params(dvv_decoder* d, const uint8_t* params, int16_t pcm[DVV_SAMPLES], dvv_frame_info* info) {
    if (!d || !params || !pcm) return -1;
    uint64_t t0 = now_ns();
    float f[DVV_SAMPLES]; mbe_process_result r; mbe_initProcessResult(&r);
    char p[88]; unpack_bits(params, dvv_param_bits(d->kind), p);
    int rc = d->kind == DVV_IMBE4400 ? mbe_processImbe4400Dataf(f, &r, p, &d->cur, &d->prev, &d->enh)
           : d->kind == DVV_DSTAR_2400 ? mbe_processAmbe2400Dataf(f, &r, p, &d->cur, &d->prev, &d->enh)
                                       : mbe_processAmbe2450Dataf(f, &r, p, &d->cur, &d->prev, &d->enh);
    if (rc < 0) return rc;
    account(d, &r, info, t0, limit_out(d, f, pcm));
    return 0;
}

int dvv_conceal(dvv_decoder* d, int16_t pcm[DVV_SAMPLES], dvv_frame_info* info) {
    if (!d || !pcm) return -1;
    uint64_t t0 = now_ns();
    float f[DVV_SAMPLES];
    mbe_useLastMbeParms(&d->cur, &d->prev);
    d->cur.repeatCount++;
    int muted = mbe_isMaxFrameRepeat(&d->cur) || mbe_requiresMuting(&d->cur);
    if (muted) mbe_synthesizeComfortNoisef(f); else mbe_synthesizeSpeechf(f, &d->cur, &d->prev);
    mbe_moveMbeParms(&d->cur, &d->prev);
    int limited = limit_out(d, f, pcm);
    d->st.concealed++; if (muted) d->st.mutes++;
    uint64_t dt = now_ns() - t0;
    d->st.frames++; d->st.total_ns += dt; if (dt > d->st.max_ns) d->st.max_ns = dt;
    if (info) { memset(info, 0, sizeof *info); info->concealed = 1; info->muted = muted; info->repeated = !muted; info->limited = limited; }
    return 0;
}

int dvv_dstar_fec_to_dv(const uint8_t fec[9], uint8_t dv[9]) {
    if (!fec || !dv) return -1;
    char fr[4][24]; fec_to_planes(fec, 4, 24, AMBE_LENS, &fr[0][0]);
    return mbe_encodeDStarDVData(fr, dv) < 0 ? -1 : 0;
}
int dvv_dstar_dv_to_fec(const uint8_t dv[9], uint8_t fec[9]) {
    if (!fec || !dv) return -1;
    char fr[4][24];
    if (mbe_decodeDStarDVData(dv, fr) < 0) return -1;
    planes_to_fec(&fr[0][0], 4, 24, AMBE_LENS, fec);
    return 0;
}

/* Señal sintética de voz (armónicos con F0 variable y envolvente silábica), determinista. */
static void synth(int n, int16_t* out, double* phase, int frame) {
    for (int i = 0; i < n; i++) {
        double t = (frame * n + i) / 8000.0;
        double f0 = 120.0 + 40.0 * sin(2 * DVV_PI * 0.7 * t);
        double envl = 0.5 + 0.5 * sin(2 * DVV_PI * 3.0 * t);
        *phase += 2 * DVV_PI * f0 / 8000.0;
        double s = 0;
        for (int h = 1; h <= 12; h++) s += sin(h * *phase) / h * (h < 4 ? 1.0 : 0.6);
        out[i] = (int16_t)(6000.0 * envl * s);
    }
}

int dvv_benchmark(dvv_kind k, int frames, double* enc_avg, double* dec_avg, double* enc_max, double* dec_max) {
    dvv_encoder* e = dvv_encoder_create(k); dvv_decoder* d = dvv_decoder_create(k);
    if (!e || !d || frames <= 0) { dvv_encoder_free(e); dvv_decoder_free(d); return -1; }
    int16_t pcm[DVV_SAMPLES], out[DVV_SAMPLES]; uint8_t fec[18]; double ph = 0;
    for (int f = 0; f < frames; f++) {
        synth(DVV_SAMPLES, pcm, &ph, f);
        if (dvv_encode(e, pcm, NULL, fec) < 0 || dvv_decode_fec(d, fec, out, NULL) < 0) { dvv_encoder_free(e); dvv_decoder_free(d); return -1; }
    }
    if (enc_avg) *enc_avg = (double)e->st.total_ns / (double)e->st.frames;
    if (dec_avg) *dec_avg = (double)d->st.total_ns / (double)d->st.frames;
    if (enc_max) *enc_max = (double)e->st.max_ns;
    if (dec_max) *dec_max = (double)d->st.max_ns;
    dvv_encoder_free(e); dvv_decoder_free(d);
    return 0;
}

/* ---- IMBE 7200x4400 air interleave (TIA-102.BABA): bit i of the FEC frame goes to air position IMBE_AIR[i]. ---- */
static const uint8_t IMBE_AIR[144] = {
    0,  7, 12, 19, 24, 31, 36, 43, 48, 55, 60, 67, 72, 79, 84, 91,  96, 103, 108, 115, 120, 127, 132, 139,
    1,  6, 13, 18, 25, 30, 37, 42, 49, 54, 61, 66, 73, 78, 85, 90,  97, 102, 109, 114, 121, 126, 133, 138,
    2,  9, 14, 21, 26, 33, 38, 45, 50, 57, 62, 69, 74, 81, 86, 93,  98, 105, 110, 117, 122, 129, 134, 141,
    3,  8, 15, 20, 27, 32, 39, 44, 51, 56, 63, 68, 75, 80, 87, 92,  99, 104, 111, 116, 123, 128, 135, 140,
    4, 11, 16, 23, 28, 35, 40, 47, 52, 59, 64, 71, 76, 83, 88, 95, 100, 107, 112, 119, 124, 131, 136, 143,
    5, 10, 17, 22, 29, 34, 41, 46, 53, 58, 65, 70, 77, 82, 89, 94, 101, 106, 113, 118, 125, 130, 137, 142};

void dvv_imbe_fec_to_air(const uint8_t fec[18], uint8_t air[18]) {
    if (!fec || !air) return;
    uint8_t tmp[18] = {0};
    for (int i = 0; i < 144; i++)
        if ((fec[i >> 3] >> (7 - (i & 7))) & 1) tmp[IMBE_AIR[i] >> 3] |= (uint8_t)(0x80u >> (IMBE_AIR[i] & 7));
    memcpy(air, tmp, 18);
}

void dvv_imbe_air_to_fec(const uint8_t air[18], uint8_t fec[18]) {
    if (!fec || !air) return;
    uint8_t tmp[18] = {0};
    for (int i = 0; i < 144; i++)
        if ((air[IMBE_AIR[i] >> 3] >> (7 - (IMBE_AIR[i] & 7))) & 1) tmp[i >> 3] |= (uint8_t)(0x80u >> (i & 7));
    memcpy(fec, tmp, 18);
}

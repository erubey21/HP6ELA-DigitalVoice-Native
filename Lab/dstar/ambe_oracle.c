// SPDX-License-Identifier: GPL-3.0-or-later
// Phase I lab: checks the D-STAR AMBE 2400 path (mbelib-neo through dv_vocoder) against frames that a DVSI AMBE chip
// produced: the voice announcement files of ircDDBGateway (Data/*.ambe, "AMBE" + 9-byte DV frames in network/air
// order; Data/*.indx gives the frame position of every word). A wrong interleave, scrambler or bit order makes the
// Golay codes fail on almost every frame, so the FEC error rate is a strong structural check; the word index gives an
// independent check of the decoded speech envelope; re-encoding the decoded audio and comparing the pitch, voicing and
// gain codes with the chip's own codes checks the encoder's quantisers against the chip.
//
// Usage: ambe_oracle <file.ambe> <file.indx> <out.wav> [--negative]
//   --negative  negative control: every DV frame is rotated by one byte before decoding (must fail).
// Output: lines "KEY value" plus a verdict line "VEREDICTO OK|FALLO".
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "dvcodec/dv_vocoder.h"
#include "mbelib-neo/mbelib.h"

typedef struct { char word[64]; int start, len; } entry;

static int read_file(const char* p, uint8_t** buf, size_t* n) {
    FILE* f = fopen(p, "rb"); if (!f) return -1;
    fseek(f, 0, SEEK_END); long l = ftell(f); fseek(f, 0, SEEK_SET);
    *buf = malloc((size_t)l); if (!*buf) { fclose(f); return -1; }
    *n = fread(*buf, 1, (size_t)l, f); fclose(f); return 0;
}

static void write_wav(const char* p, const int16_t* s, size_t n) {
    FILE* f = fopen(p, "wb"); if (!f) return;
    uint32_t data = (uint32_t)(n * 2), riff = 36 + data, sr = 8000, br = 16000, fmt = 16;
    uint16_t pcm = 1, ch = 1, ba = 2, bits = 16;
    fwrite("RIFF", 1, 4, f); fwrite(&riff, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fmt, 4, 1, f);
    fwrite(&pcm, 2, 1, f); fwrite(&ch, 2, 1, f); fwrite(&sr, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&ba, 2, 1, f);
    fwrite(&bits, 2, 1, f); fwrite("data", 1, 4, f); fwrite(&data, 4, 1, f); fwrite(s, 2, n, f); fclose(f);
}

static int cmpd(const void* a, const void* b) { double x = *(const double*)a, y = *(const double*)b; return (x > y) - (x < y); }
static double median(double* v, int n) { if (n == 0) return 0; qsort(v, (size_t)n, sizeof(double), cmpd); return v[n / 2]; }
static int code(const char* d, const int* idx, int n) { int v = 0; for (int i = 0; i < n; i++) v = (v << 1) | (d[idx[i]] & 1); return v; }
static const int B0[] = {0, 1, 2, 3, 4, 5, 48};       /* pitch (mbelib-neo ambe2400_decode_b0) */
static const int B1[] = {38, 39, 40, 41};             /* voicing */
static const int B2[] = {6, 7, 8, 9, 42, 43};         /* gain */

/* 49 parameter bits of one DV frame (NULL if the frame is not valid); errors = corrected FEC errors. */
static int params_of(const uint8_t dv[9], char d[49], int* errors) {
    char fr[4][24]; mbe_process_result r; mbe_initProcessResult(&r);
    if (mbe_decodeDStarDVData(dv, fr) < 0) return -1;
    if (mbe_decodeAmbe3600x2400Frame(fr, d, &r) < 0) return -1;
    *errors = r.total_errors;
    return 0;
}

int main(int argc, char** argv) {
    if (argc < 4) { fprintf(stderr, "uso: %s archivo.ambe archivo.indx salida.wav [--negative]\n", argv[0]); return 2; }
    int negative = argc > 4 && strcmp(argv[4], "--negative") == 0;
    uint8_t* buf; size_t n;
    if (read_file(argv[1], &buf, &n) < 0 || n < 13 || memcmp(buf, "AMBE", 4) != 0) { fprintf(stderr, "archivo AMBE no válido\n"); return 2; }
    int frames = (int)((n - 4) / 9);
    const uint8_t* dv = buf + 4;

    entry* idx = calloc(256, sizeof *idx); int nidx = 0;
    FILE* fi = fopen(argv[2], "r");
    if (fi) { while (nidx < 256 && fscanf(fi, "%63s %d %d", idx[nidx].word, &idx[nidx].start, &idx[nidx].len) == 3) nidx++; fclose(fi); }

    /* 1. FEC structure */
    int frame_errors = 0, bad = 0, total_err = 0, hist[8] = {0};
    char (*hw)[49] = calloc((size_t)frames, 49);
    uint8_t* in = malloc((size_t)frames * 9);
    for (int i = 0; i < frames; i++) {
        uint8_t* f = in + i * 9; memcpy(f, dv + i * 9, 9);
        if (negative) { uint8_t t = f[0]; memmove(f, f + 1, 8); f[8] = t; }
        int e = 0;
        if (params_of(f, hw[i], &e) < 0) { bad++; continue; }
        total_err += e; if (e > 0) frame_errors++; hist[e > 7 ? 7 : e]++;
    }

    /* 2. decode to PCM with the production path (DV → FEC frame → dv_vocoder) */
    dvv_decoder* dec = dvv_decoder_create(DVV_DSTAR_2400);
    int16_t* pcm = calloc((size_t)frames * DVV_SAMPLES, 2);
    for (int i = 0; i < frames; i++) {
        uint8_t fec[9]; dvv_frame_info info;
        if (dvv_dstar_dv_to_fec(in + i * 9, fec) < 0) continue;
        dvv_decode_fec(dec, fec, pcm + (size_t)i * DVV_SAMPLES, &info);
    }
    const dvv_stats* ds = dvv_decoder_stats(dec);
    write_wav(argv[3], pcm, (size_t)frames * DVV_SAMPLES);

    /* 3. speech envelope against the word index: energy inside the indexed words vs. the gaps between them */
    double* rms = calloc((size_t)frames, sizeof(double));
    for (int i = 0; i < frames; i++) {
        double s = 0; for (int k = 0; k < DVV_SAMPLES; k++) { double v = pcm[(size_t)i * DVV_SAMPLES + k]; s += v * v; }
        rms[i] = sqrt(s / DVV_SAMPLES);
    }
    char* inword = calloc((size_t)frames, 1);
    for (int w = 0; w < nidx; w++) for (int k = 0; k < idx[w].len; k++) {
        int f = idx[w].start + k; if (f >= 0 && f < frames) inword[f] = 1;
    }
    /* Medians in dBFS (robust: the index does not list every word of every file, so a few "gap" frames hold speech).
     * Margins of 3 frames around each word stay out of both sets (index boundaries are approximate). */
    double* vin = calloc((size_t)frames, sizeof(double)); double* vgap = calloc((size_t)frames, sizeof(double));
    int nin = 0, ngap = 0, words_ok = 0;
    for (int i = 0; i < frames; i++) {
        int near = 0; for (int d = -3; d <= 3; d++) { int j = i + d; if (j >= 0 && j < frames && inword[j] != inword[i]) near = 1; }
        if (near) continue;
        double db = 20 * log10(rms[i] / 32768.0 + 1e-9);
        if (inword[i]) vin[nin++] = db; else vgap[ngap++] = db;
    }
    for (int w = 0; w < nidx; w++) {
        double peak = -200;
        for (int k = 0; k < idx[w].len; k++) { int f = idx[w].start + k; if (f < frames) { double db = 20 * log10(rms[f] / 32768.0 + 1e-9); if (db > peak) peak = db; } }
        if (peak > -30) words_ok++;                                    /* every indexed word reaches speech level */
    }
    double word_db = median(vin, nin), gap_db = median(vgap, ngap);

    /* 4. encoder: re-encode the decoded audio and compare its codes with the chip's codes (voiced frames, lag 0..3) */
    dvv_encoder* enc = dvv_encoder_create(DVV_DSTAR_2400);
    char (*ours)[49] = calloc((size_t)frames, 49);
    for (int i = 0; i < frames; i++) {
        uint8_t fec[9], dv2[9]; int e;
        if (dvv_encode(enc, pcm + (size_t)i * DVV_SAMPLES, NULL, fec) < 0) continue;
        if (dvv_dstar_fec_to_dv(fec, dv2) < 0) continue;
        params_of(dv2, ours[i], &e);
    }
    int best_lag = 0; double best = -1; int best_n = 0, best_b1 = 0, best_b2 = 0;
    for (int lag = 0; lag <= 3; lag++) {
        int cnt = 0, p_ok = 0, v_ok = 0, g_ok = 0;
        for (int i = 0; i + lag < frames; i++) {
            if (!inword[i]) continue;
            int b0h = code(hw[i], B0, 7), b0o = code(ours[i + lag], B0, 7);
            if (b0h >= 120 || b0o >= 120) continue;                    /* silence/tone/erasure codes */
            cnt++;
            if (abs(b0h - b0o) <= 2) p_ok++;
            if (abs(code(hw[i], B1, 4) - code(ours[i + lag], B1, 4)) <= 2) v_ok++;
            if (abs(code(hw[i], B2, 6) - code(ours[i + lag], B2, 6)) <= 3) g_ok++;
        }
        double r = cnt ? (double)p_ok / cnt : 0;
        if (r > best) { best = r; best_lag = lag; best_n = cnt; best_b1 = v_ok; best_b2 = g_ok; }
    }

    printf("ARCHIVO %s\nTRAMAS %d\nCONTROL_NEGATIVO %s\n", argv[1], frames, negative ? "si" : "no");
    printf("TRAMAS_NO_VALIDAS %d\nTRAMAS_CON_ERRORES_FEC %d\nERRORES_FEC_TOTALES %d\n", bad, frame_errors, total_err);
    printf("HISTOGRAMA_ERRORES 0:%d 1:%d 2:%d 3:%d 4:%d 5:%d 6:%d 7+:%d\n", hist[0], hist[1], hist[2], hist[3], hist[4], hist[5], hist[6], hist[7]);
    printf("DECODIFICADOR repeticiones %llu silencios %llu\n", (unsigned long long)ds->repeats, (unsigned long long)ds->mutes);
    printf("PALABRAS %d con_voz %d\nMEDIANA_PALABRAS_DBFS %.1f\nMEDIANA_PAUSAS_DBFS %.1f\nCONTRASTE_DB %.1f\n", nidx, words_ok, word_db, gap_db, word_db - gap_db);
    printf("CODIFICADOR retardo %d tramas_comparadas %d tono_ok %.3f sonoridad_ok %.3f ganancia_ok %.3f\n", best_lag, best_n,
           best, best_n ? (double)best_b1 / best_n : 0, best_n ? (double)best_b2 / best_n : 0);

    double err_rate = frames ? (double)frame_errors / frames : 1;
    int ok;
    if (!negative)
        ok = bad == 0 && err_rate < 0.02 && nidx > 0 && words_ok == nidx && word_db - gap_db > 30 && best > 0.90;
    else
        ok = err_rate > 0.5;                                           /* the rotated frames must break the codes */
    printf("VEREDICTO %s\n", ok ? "OK" : "FALLO");
    return ok ? 0 : 1;
}

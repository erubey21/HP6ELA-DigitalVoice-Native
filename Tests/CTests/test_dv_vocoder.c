/* SPDX-License-Identifier: GPL-3.0-or-later
 * Pruebas del motor común de vocoders (mbelib-neo): formatos, contextos independientes, limitador, tramas
 * irrecuperables, ocultación de pérdidas, D-STAR DV y rendimiento. Sin red; deterministas. */
#include "dvcodec/dv_vocoder.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int fails = 0, checks = 0;
#define CHECK(c) do { checks++; if (!(c)) { fails++; fprintf(stderr, "FALLO %s:%d: %s\n", __FILE__, __LINE__, #c); } } while (0)

#define NF 150
static int16_t voice[NF][DVV_SAMPLES];

static void make_voice(double gain) {
    double ph = 0;
    for (int f = 0; f < NF; f++) for (int i = 0; i < DVV_SAMPLES; i++) {
        double t = (f * DVV_SAMPLES + i) / 8000.0;
        double f0 = 110.0 + 50.0 * sin(6.2831853 * 0.6 * t);
        double env = 0.55 + 0.45 * sin(6.2831853 * 2.5 * t);
        ph += 6.2831853 * f0 / 8000.0;
        double s = 0; for (int h = 1; h <= 14; h++) s += sin(h * ph) / h;
        double v = gain * env * s;
        voice[f][i] = (int16_t)(v > 32767 ? 32767 : v < -32768 ? -32768 : v);
    }
}
static double energy(const int16_t* x, int n) { double s = 0; for (int i = 0; i < n; i++) s += (double)x[i] * x[i]; return s; }

static void test_formats(void) {
    CHECK(dvv_param_bits(DVV_DSTAR_2400) == 49 && dvv_param_bytes(DVV_DSTAR_2400) == 7 && dvv_fec_bytes(DVV_DSTAR_2400) == 9);
    CHECK(dvv_param_bits(DVV_AMBE2450) == 49 && dvv_fec_bits(DVV_AMBE2450) == 72);
    CHECK(dvv_param_bits(DVV_IMBE4400) == 88 && dvv_param_bytes(DVV_IMBE4400) == 11 && dvv_fec_bytes(DVV_IMBE4400) == 18);
    CHECK(dvv_param_bits((dvv_kind)9) == 0 && dvv_encoder_create((dvv_kind)9) == NULL && dvv_decoder_create((dvv_kind)0) == NULL);
}

/* Ida y vuelta por FEC y por parámetros: 0 errores, salida con energía, sin recorte. */
static void test_roundtrip(dvv_kind k) {
    dvv_encoder* e = dvv_encoder_create(k); dvv_decoder* d1 = dvv_decoder_create(k); dvv_decoder* d2 = dvv_decoder_create(k);
    double ein = 0, eout = 0; int errs = 0, over = 0;
    for (int f = 0; f < NF; f++) {
        uint8_t p[11], fec[18]; int16_t a[DVV_SAMPLES], b[DVV_SAMPLES]; dvv_frame_info ia, ib;
        CHECK(dvv_encode(e, voice[f], p, fec) == 0);
        CHECK(dvv_decode_fec(d1, fec, a, &ia) == 0);
        CHECK(dvv_decode_params(d2, p, b, &ib) == 0);
        errs += ia.errors;
        for (int i = 0; i < DVV_SAMPLES; i++) over += abs(a[i]) > dvv_output_ceiling();
        if (f >= 10) { ein += energy(voice[f], DVV_SAMPLES); eout += energy(a, DVV_SAMPLES); }
    }
    double db = 10 * log10(eout / ein);
    printf("  %-20s canal limpio: errores FEC %d, nivel %+.2f dB, tramas %llu, %.3f ms/trama dec\n", dvv_kind_name(k), errs, db,
           (unsigned long long)dvv_decoder_stats(d1)->frames, dvv_decoder_stats(d1)->total_ns / 1e6 / (double)dvv_decoder_stats(d1)->frames);
    CHECK(errs == 0);
    CHECK(over == 0);
    CHECK(db > -6 && db < 6);    /* cordura con señal sintética; el criterio acústico es la campaña con voz */
    CHECK(dvv_encoder_stats(e)->frames == NF && dvv_decoder_stats(d1)->frames == NF);
    dvv_encoder_free(e); dvv_decoder_free(d1); dvv_decoder_free(d2);
}

/* Dos flujos intercalados en dos contextos dan lo mismo que cada flujo decodificado por separado. */
static void test_independent_contexts(dvv_kind k) {
    static uint8_t fa[NF][18], fb[NF][18];
    dvv_encoder* ea = dvv_encoder_create(k); dvv_encoder* eb = dvv_encoder_create(k);
    for (int f = 0; f < NF; f++) { int16_t inv[DVV_SAMPLES]; for (int i = 0; i < DVV_SAMPLES; i++) inv[i] = (int16_t)(voice[NF - 1 - f][i] / 2);
        dvv_encode(ea, voice[f], NULL, fa[f]); dvv_encode(eb, inv, NULL, fb[f]); }
    dvv_decoder* sa = dvv_decoder_create(k); dvv_decoder* sb = dvv_decoder_create(k);
    dvv_decoder* ia = dvv_decoder_create(k); dvv_decoder* ib = dvv_decoder_create(k);
    int same = 1;
    for (int f = 0; f < NF; f++) {
        int16_t x1[DVV_SAMPLES], x2[DVV_SAMPLES], y1[DVV_SAMPLES], y2[DVV_SAMPLES];
        dvv_decode_fec(ia, fa[f], y1, NULL); dvv_decode_fec(ib, fb[f], y2, NULL);   /* intercalados */
        dvv_decode_fec(sa, fa[f], x1, NULL);
        same &= memcmp(x1, y1, sizeof x1) == 0;
        dvv_decode_fec(sb, fb[f], x2, NULL);
        same &= memcmp(x2, y2, sizeof x2) == 0;
    }
    CHECK(same);
    dvv_encoder_free(ea); dvv_encoder_free(eb);
    dvv_decoder_free(sa); dvv_decoder_free(sb); dvv_decoder_free(ia); dvv_decoder_free(ib);
}

/* Entrada saturada y canal con muchos errores: la salida nunca supera −1 dBFS y se cuentan repeticiones/silencios. */
static void test_saturation_and_bad_frames(dvv_kind k) {
    make_voice(40000.0);   /* fuertemente saturada a la entrada */
    dvv_encoder* e = dvv_encoder_create(k); dvv_decoder* d = dvv_decoder_create(k);
    srand(99); int over = 0;
    for (int f = 0; f < NF; f++) {
        uint8_t fec[18]; int16_t y[DVV_SAMPLES];
        dvv_encode(e, voice[f], NULL, fec);
        if (f >= 50 && f < 90) for (int b = 0; b < dvv_fec_bytes(k); b++) fec[b] ^= (uint8_t)rand();  /* ~50 % de bits erróneos */
        CHECK(dvv_decode_fec(d, fec, y, NULL) == 0);
        for (int i = 0; i < DVV_SAMPLES; i++) over += abs(y[i]) > dvv_output_ceiling();
    }
    const dvv_stats* s = dvv_decoder_stats(d);
    printf("  %-20s saturación+ráfaga de errores: entrada recortada %llu, limitadas %llu tramas, repeticiones %llu, silencios %llu, errores FEC %llu\n",
           dvv_kind_name(k), (unsigned long long)dvv_encoder_stats(e)->input_clipped, (unsigned long long)s->limited_frames,
           (unsigned long long)s->repeats, (unsigned long long)s->mutes, (unsigned long long)s->fec_errors);
    CHECK(over == 0);
    CHECK(dvv_encoder_stats(e)->input_clipped > 0);
    CHECK(s->fec_errors > 0);
    CHECK(s->repeats + s->mutes > 0);
    dvv_encoder_free(e); dvv_decoder_free(d);
    make_voice(6000.0);
}

/* Pérdida de paquetes: primero se repite (con energía), después ruido de confort de bajo nivel. */
static void test_conceal(dvv_kind k) {
    dvv_encoder* e = dvv_encoder_create(k); dvv_decoder* d = dvv_decoder_create(k);
    int16_t y[DVV_SAMPLES]; uint8_t fec[18]; dvv_frame_info info;
    for (int f = 0; f < 40; f++) { dvv_encode(e, voice[f], NULL, fec); dvv_decode_fec(d, fec, y, NULL); }
    int repeated = 0, muted = 0; double elast = 0;
    for (int f = 0; f < 20; f++) {
        CHECK(dvv_conceal(d, y, &info) == 0);
        repeated += info.repeated; muted += info.muted;
        if (f == 19) elast = energy(y, DVV_SAMPLES) / DVV_SAMPLES;
    }
    printf("  %-20s 20 tramas perdidas: %d repetidas, %d silenciadas, RMS final %.1f\n", dvv_kind_name(k), repeated, muted, sqrt(elast));
    CHECK(repeated >= 1);
    CHECK(muted >= 1);
    CHECK(sqrt(elast) < 200.0);      /* tras el máximo de repeticiones solo queda ruido de confort */
    CHECK(dvv_decoder_stats(d)->concealed == 20);
    /* el flujo continúa después de la pérdida */
    dvv_encode(e, voice[41], NULL, fec); CHECK(dvv_decode_fec(d, fec, y, &info) == 0);
    dvv_decoder_reset(d); CHECK(dvv_decode_fec(d, fec, y, &info) == 0);
    dvv_encoder_free(e); dvv_decoder_free(d);
}

static void test_dstar_dv(void) {
    dvv_encoder* e = dvv_encoder_create(DVV_DSTAR_2400);
    dvv_decoder* a = dvv_decoder_create(DVV_DSTAR_2400); dvv_decoder* b = dvv_decoder_create(DVV_DSTAR_2400);
    int same = 1, ident = 1;
    for (int f = 0; f < NF; f++) {
        uint8_t fec[9], dv[9], back[9]; int16_t x[DVV_SAMPLES], y[DVV_SAMPLES];
        dvv_encode(e, voice[f], NULL, fec);
        CHECK(dvv_dstar_fec_to_dv(fec, dv) == 0);
        CHECK(dvv_dstar_dv_to_fec(dv, back) == 0);
        ident &= memcmp(fec, back, 9) == 0;
        dvv_decode_fec(a, fec, x, NULL); dvv_decode_fec(b, back, y, NULL);
        same &= memcmp(x, y, sizeof x) == 0;
    }
    CHECK(ident && same);
    dvv_encoder_free(e); dvv_decoder_free(a); dvv_decoder_free(b);
}

int main(void) {
    make_voice(6000.0);
    test_formats();
    dvv_kind kinds[3] = {DVV_DSTAR_2400, DVV_AMBE2450, DVV_IMBE4400};
    for (int i = 0; i < 3; i++) {
        test_roundtrip(kinds[i]); test_independent_contexts(kinds[i]);
        test_saturation_and_bad_frames(kinds[i]); test_conceal(kinds[i]);
    }
    test_dstar_dv();
    for (int i = 0; i < 3; i++) {
        double ea, da, em, dm;
        CHECK(dvv_benchmark(kinds[i], 250, &ea, &da, &em, &dm) == 0);
        printf("  rendimiento %-20s cod %.3f ms (máx %.3f) · dec %.3f ms (máx %.3f) por trama de 20 ms\n",
               dvv_kind_name(kinds[i]), ea / 1e6, em / 1e6, da / 1e6, dm / 1e6);
    }
    printf("test_dv_vocoder: %d comprobaciones, %d fallos\n", checks, fails);
    return fails ? 1 : 0;
}

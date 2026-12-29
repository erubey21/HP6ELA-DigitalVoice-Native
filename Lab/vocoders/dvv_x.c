// Herramienta de laboratorio sobre el MOTOR DE PRODUCCIÓN (Sources/CDVCodec/dv_vocoder.c), no sobre mbelib-neo directo.
// dvv_x enc  dstar|ambe2450|imbe < pcm  > tramas FEC empaquetadas (9 o 18 bytes)
// dvv_x encp dstar|ambe2450|imbe < pcm  > parámetros empaquetados (7 u 11 bytes)
// dvv_x dec  dstar|ambe2450|imbe < FEC  > pcm (decodificador con limitador)  · estadística JSON por stderr
// dvv_x dv                       < pcm  > D-STAR DV de 9 bytes
// dvv_x bits                     < bytes> 1 byte por bit (MSB primero)     dvv_x pack < 1 byte por bit > bytes
// SPDX-License-Identifier: GPL-3.0-or-later
#include "dvcodec/dv_vocoder.h"
#include <stdio.h>
#include <string.h>

static dvv_kind kind(const char* s) {
    return !strcmp(s, "dstar") ? DVV_DSTAR_2400 : !strcmp(s, "ambe2450") ? DVV_AMBE2450 : !strcmp(s, "imbe") ? DVV_IMBE4400 : (dvv_kind)0;
}
int main(int argc, char** argv) {
    if (argc < 2) return 2;
    const char* m = argv[1];
    if (!strcmp(m, "bits")) { int c; while ((c = getchar()) != EOF) for (int i = 7; i >= 0; i--) putchar((c >> i) & 1); return 0; }
    if (!strcmp(m, "pack")) { int c, n = 0, b = 0; while ((c = getchar()) != EOF) { b = (b << 1) | (c & 1); if (++n == 8) { putchar(b); n = b = 0; } } return 0; }
    if (!strcmp(m, "dv")) {
        dvv_encoder* e = dvv_encoder_create(DVV_DSTAR_2400); int16_t pcm[DVV_SAMPLES]; uint8_t fec[9], dv[9];
        while (fread(pcm, 2, DVV_SAMPLES, stdin) == DVV_SAMPLES) { dvv_encode(e, pcm, NULL, fec); dvv_dstar_fec_to_dv(fec, dv); fwrite(dv, 1, 9, stdout); }
        dvv_encoder_free(e); return 0;
    }
    if (argc < 3 || !kind(argv[2])) return 2;
    dvv_kind k = kind(argv[2]);
    if (!strcmp(m, "enc") || !strcmp(m, "encp")) {
        dvv_encoder* e = dvv_encoder_create(k); int16_t pcm[DVV_SAMPLES]; uint8_t p[11], f[18];
        while (fread(pcm, 2, DVV_SAMPLES, stdin) == DVV_SAMPLES) {
            if (dvv_encode(e, pcm, p, f) < 0) return 1;
            if (m[3] == 'p') fwrite(p, 1, (size_t)dvv_param_bytes(k), stdout); else fwrite(f, 1, (size_t)dvv_fec_bytes(k), stdout);
        }
        dvv_encoder_free(e); return 0;
    }
    if (!strcmp(m, "dec")) {
        dvv_decoder* d = dvv_decoder_create(k); uint8_t f[18]; int16_t pcm[DVV_SAMPLES]; size_t n = (size_t)dvv_fec_bytes(k);
        while (fread(f, 1, n, stdin) == n) { if (dvv_decode_fec(d, f, pcm, NULL) < 0) return 1; fwrite(pcm, 2, DVV_SAMPLES, stdout); }
        const dvv_stats* s = dvv_decoder_stats(d);
        fprintf(stderr, "{\"tramas\":%llu,\"errores_fec\":%llu,\"repeticiones\":%llu,\"silencios\":%llu,\"tramas_limitadas\":%llu,\"ns_medio\":%.0f}\n",
                (unsigned long long)s->frames, (unsigned long long)s->fec_errors, (unsigned long long)s->repeats, (unsigned long long)s->mutes,
                (unsigned long long)s->limited_frames, s->frames ? (double)s->total_ns / (double)s->frames : 0.0);
        dvv_decoder_free(d); return 0;
    }
    return 2;
}

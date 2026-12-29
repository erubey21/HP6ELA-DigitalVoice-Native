/* SPDX-License-Identifier: GPL-3.0-or-later — envoltorio Codec 2: formato y continuidad (no calidad). */
#include "dvcodec/m17_voice.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
int main(void) {
    int fails = 0;
    for (int r = 0; r < 2; r++) {
        m17v_rate rate = r ? M17V_1600 : M17V_3200;
        m17v *e = m17v_create(rate), *d = m17v_create(rate);
        if (!e || !d) { printf("FALLO crear %d\n", rate); return 1; }
        int16_t pcm[M17V_SAMPLES], out[M17V_SAMPLES]; uint8_t pay[16]; double ein = 0, eout = 0;
        for (int f = 0; f < 50; f++) {
            for (int i = 0; i < M17V_SAMPLES; i++) { double t = (f * M17V_SAMPLES + i) / 8000.0; pcm[i] = (int16_t)(6000 * sin(2 * M_PI * 220 * t) + 3000 * sin(2 * M_PI * 660 * t)); }
            if (m17v_encode(e, pcm, pay) || m17v_decode(d, pay, out)) fails++;
            if (rate == M17V_1600) for (int i = 8; i < 16; i++) fails += pay[i] != 0;
            if (f >= 5) for (int i = 0; i < M17V_SAMPLES; i++) { ein += (double)pcm[i] * pcm[i]; eout += (double)out[i] * out[i]; }
        }
        double db = 10 * log10(eout / ein);
        printf("m17v %d: nivel salida/entrada %.2f dB\n", rate, db);
        /* Solo cordura: Codec 2 modela voz, no tonos puros (medido: -6,8 dB en 3200 y -8,3 dB en 1600 con este
         * par de tonos). El criterio de nivel se evalúa con voz en la campaña acústica, no aquí. */
        if (!(db > -20 && db < 6)) fails++;
        m17v_destroy(e); m17v_destroy(d);
    }
    if (m17v_create((m17v_rate)700) != NULL) fails++;
    printf("test_m17_voice: %d fallos\n", fails);
    return fails != 0;
}

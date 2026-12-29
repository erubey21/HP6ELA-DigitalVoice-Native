/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "dvcodec/m17_voice.h"
#include <codec2/codec2.h>
#include <stdlib.h>
#include <string.h>

struct m17v { struct CODEC2* c2; int mode; };

m17v* m17v_create(m17v_rate mode) {
    int c2mode = mode == M17V_3200 ? CODEC2_MODE_3200 : mode == M17V_1600 ? CODEC2_MODE_1600 : -1;
    if (c2mode < 0) return NULL;
    m17v* v = calloc(1, sizeof *v);
    if (!v) return NULL;
    v->c2 = codec2_create(c2mode);
    if (!v->c2) { free(v); return NULL; }
    /* Comprobación de supuestos de formato con la propia biblioteca, no con constantes copiadas. */
    int spf = codec2_samples_per_frame(v->c2), bpf = codec2_bytes_per_frame(v->c2);
    if ((mode == M17V_3200 && (spf != 160 || bpf != 8)) || (mode == M17V_1600 && (spf != 320 || bpf != 8))) {
        codec2_destroy(v->c2); free(v); return NULL;
    }
    v->mode = mode;
    return v;
}
void m17v_destroy(m17v* v) { if (v) { codec2_destroy(v->c2); free(v); } }
int m17v_mode(const m17v* v) { return v ? v->mode : 0; }

int m17v_encode(m17v* v, const int16_t pcm[M17V_SAMPLES], uint8_t out[M17V_PAYLOAD]) {
    if (!v || !pcm || !out) return -1;
    short tmp[M17V_SAMPLES];
    memcpy(tmp, pcm, sizeof tmp);
    if (v->mode == M17V_3200) { codec2_encode(v->c2, out, tmp); codec2_encode(v->c2, out + 8, tmp + 160); }
    else { codec2_encode(v->c2, out, tmp); memset(out + 8, 0, 8); }
    return 0;
}
int m17v_decode(m17v* v, const uint8_t in[M17V_PAYLOAD], int16_t pcm[M17V_SAMPLES]) {
    if (!v || !in || !pcm) return -1;
    if (v->mode == M17V_3200) { codec2_decode(v->c2, pcm, in); codec2_decode(v->c2, pcm + 160, in + 8); }
    else codec2_decode(v->c2, pcm, in);
    return 0;
}
const char* m17v_codec2_version(void) { return "codec2 1.2.0"; }

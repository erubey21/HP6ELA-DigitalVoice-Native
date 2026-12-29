/*
 * HP6ELA Digital Voice Native — voz M17 con Codec 2 (contexto independiente por flujo).
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Codec 2 (drowe67/codec2, LGPL-2.1) se enlaza estáticamente; véase LEGAL-DEPENDENCIES.md.
 * Carga útil M17 por trama de 40 ms (16 bytes):
 *   3200: dos tramas Codec 2 de 20 ms (160 muestras, 8 bytes cada una).
 *   1600: una trama Codec 2 de 40 ms (320 muestras, 8 bytes) + 8 bytes de datos (aquí, ceros).
 */
#ifndef DVCODEC_M17_VOICE_H
#define DVCODEC_M17_VOICE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
#define M17V_SAMPLES 320          /* 40 ms a 8 kHz */
#define M17V_PAYLOAD 16
typedef struct m17v m17v;
typedef enum { M17V_3200 = 3200, M17V_1600 = 1600 } m17v_rate;
m17v* m17v_create(m17v_rate mode);    /* NULL si el modo no es válido o falta memoria */
void m17v_destroy(m17v* v);
int m17v_mode(const m17v* v);
/* pcm: 320 muestras de 16 bits a 8 kHz. Devuelve 0 o -1. */
int m17v_encode(m17v* v, const int16_t pcm[M17V_SAMPLES], uint8_t payload[M17V_PAYLOAD]);
int m17v_decode(m17v* v, const uint8_t payload[M17V_PAYLOAD], int16_t pcm[M17V_SAMPLES]);
const char* m17v_codec2_version(void);
#ifdef __cplusplus
}
#endif
#endif

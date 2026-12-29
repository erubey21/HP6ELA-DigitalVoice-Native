/*
 * HP6ELA Digital Voice Native — motor común de vocoders MBE sobre mbelib-neo 2.6.15 (fase C).
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Capas (no se mezclan):
 *   1. PCM: 160 muestras int16 a 8 kHz (20 ms).
 *   2. Parámetros del vocoder: 49 bits (AMBE 2400 y AMBE+2 2450) u 88 bits (IMBE 4400), en el orden natural de
 *      mbelib/DSD/MMDVM, empaquetados MSB primero (7 u 11 bytes). Validado frente a blip25-vocoder.
 *   3. Trama con FEC: 72 bits (AMBE) o 144 bits (IMBE) como vectores de código c0..cN concatenados, MSB primero
 *      (9 o 18 bytes). Validado bit a bit frente a blip25 (AMBE+2, IMBE) y MMDVMHost (D-STAR).
 *   4. Trama de protocolo (ráfaga DMR, FICH YSF, LICH NXDN, LDU P25…): NO está aquí; cada protocolo la construye
 *      con su propio entrelazado. Única excepción documentada: los 9 bytes DV de D-STAR (dvv_dstar_*).
 *
 * Cada codificador y cada decodificador es un contexto independiente (un flujo, un hablante). No hay estado global.
 * No es seguro entre hilos: cada contexto pertenece a una sola cola.
 *
 * Decodificación:
 *   - salida en coma flotante de mbelib-neo → limitador propio a −1 dBFS (ataque inmediato, liberación +0,5 dB por
 *     trama) → int16 redondeado: sin recorte digital aunque la FEC falle;
 *   - las tramas que la FEC no puede corregir las trata mbelib-neo como DVSI (repetición y, al superar el máximo,
 *     silencio con ruido de confort); aquí se cuentan;
 *   - pérdida de paquetes (trama que no llegó): dvv_conceal() repite los últimos parámetros y, superado el máximo
 *     de repeticiones, entrega ruido de confort.
 */
#ifndef DVCODEC_DV_VOCODER_H
#define DVCODEC_DV_VOCODER_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

#define DVV_SAMPLES 160

typedef enum { DVV_DSTAR_2400 = 1, DVV_AMBE2450 = 2, DVV_IMBE4400 = 3 } dvv_kind;

int dvv_param_bits(dvv_kind k);   /* 49, 49, 88; 0 si no es válido */
int dvv_param_bytes(dvv_kind k);  /* 7, 7, 11 */
int dvv_fec_bits(dvv_kind k);     /* 72, 72, 144 */
int dvv_fec_bytes(dvv_kind k);    /* 9, 9, 18 */
const char* dvv_kind_name(dvv_kind k);
const char* dvv_library_version(void);

typedef struct {
    uint64_t frames;            /* tramas procesadas (codificadas o decodificadas) */
    uint64_t total_ns;          /* tiempo de proceso acumulado */
    uint64_t max_ns;            /* peor trama */
    uint64_t fec_errors;        /* errores corregidos por la FEC (decodificador) */
    uint64_t repeats;           /* tramas repetidas por errores irrecuperables (mbelib-neo) */
    uint64_t mutes;             /* tramas silenciadas / ruido de confort (mbelib-neo) */
    uint64_t erasures;          /* tramas de borrado */
    uint64_t concealed;         /* tramas perdidas en la red, ocultadas con dvv_conceal() */
    uint64_t limited_frames;    /* tramas en las que actuó el limitador */
    uint64_t limited_samples;   /* muestras que habrían superado −1 dBFS */
    uint64_t input_clipped;     /* codificador: muestras de entrada a fondo de escala */
    uint64_t tone_frames;       /* codificador AMBE+2: tramas de tono */
} dvv_stats;

typedef struct {
    int errors;                 /* errores corregidos en esta trama */
    unsigned flags;             /* MBE_PROCESS_FLAG_* de mbelib-neo */
    int repeated, muted, limited, concealed;
} dvv_frame_info;

/* ---- codificador ---- */
typedef struct dvv_encoder dvv_encoder;
dvv_encoder* dvv_encoder_create(dvv_kind k);
void dvv_encoder_free(dvv_encoder* e);
void dvv_encoder_reset(dvv_encoder* e);          /* nueva transmisión */
/* params: dvv_param_bytes(k) bytes; fec: dvv_fec_bytes(k) bytes (cualquiera puede ser NULL). 0 o <0 si error. */
int dvv_encode(dvv_encoder* e, const int16_t pcm[DVV_SAMPLES], uint8_t* params, uint8_t* fec);
const dvv_stats* dvv_encoder_stats(const dvv_encoder* e);

/* ---- decodificador ---- */
typedef struct dvv_decoder dvv_decoder;
dvv_decoder* dvv_decoder_create(dvv_kind k);
void dvv_decoder_free(dvv_decoder* d);
void dvv_decoder_reset(dvv_decoder* d);          /* nuevo flujo */
int dvv_decode_fec(dvv_decoder* d, const uint8_t* fec, int16_t pcm[DVV_SAMPLES], dvv_frame_info* info);
int dvv_decode_params(dvv_decoder* d, const uint8_t* params, int16_t pcm[DVV_SAMPLES], dvv_frame_info* info);
int dvv_conceal(dvv_decoder* d, int16_t pcm[DVV_SAMPLES], dvv_frame_info* info);
const dvv_stats* dvv_decoder_stats(const dvv_decoder* d);
/* Techo del limitador en int16 (−1 dBFS): ninguna muestra decodificada lo supera. */
int16_t dvv_output_ceiling(void);

/* ---- D-STAR: 9 bytes DV en orden de aire (entrelazado y aleatorizador incluidos) ---- */
int dvv_dstar_fec_to_dv(const uint8_t fec[9], uint8_t dv[9]);
int dvv_dstar_dv_to_fec(const uint8_t dv[9], uint8_t fec[9]);

/* ---- IMBE 7200x4400: air interleave of the 144-bit FEC frame (TIA-102.BABA). Shared by P25 LDUs and YSF VW VCHs.
 * fec: c0..c7 concatenated, MSB first, whitened (dvv_encode / dvv_decode_fec layout); air: interleaved order. ---- */
void dvv_imbe_fec_to_air(const uint8_t fec[18], uint8_t air[18]);
void dvv_imbe_air_to_fec(const uint8_t air[18], uint8_t fec[18]);

/* ---- rendimiento: codifica y decodifica `frames` tramas de una señal sintética; tiempos medios en ns ---- */
int dvv_benchmark(dvv_kind k, int frames, double* enc_ns_avg, double* dec_ns_avg, double* enc_ns_max, double* dec_ns_max);

#ifdef __cplusplus
}
#endif
#endif

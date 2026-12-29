/*
 * HP6ELA Digital Voice Native — capa DMR (ETSI TS 102 361-1) para la fase D.
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Ráfaga de 264 bits (33 bytes, MSB primero):
 *   0..107  carga 1 · 108..155 sincronismo o EMB+señalización embebida · 156..263 carga 2
 * Datos (cabecera / terminador de voz): info 196 bits = 0..97 + 166..263; tipo de ranura (Golay 20,8) = 98..107 + 156..165.
 * Voz: tres tramas AMBE+2 de 72 bits: 0..71, 72..107+156..191, 192..263. Dentro de cada trama, los bits de los vectores
 * de código c0 (24), c1 (23), c2+c3 (25) van en las posiciones de las tablas A/B/C (las de MMDVMHost AMBEFEC).
 * La trama FEC que entra y sale aquí es la del motor dv_vocoder (vectores de código c0..c3 concatenados, MSB primero).
 *
 * Constantes de los códigos Golay (20,8) y QR (16,7): bases lineales obtenidas de las tablas de codificación de
 * MMDVMHost (comprobada la linealidad sobre las 256/128 palabras); el resto (Hamming, BPTC 196,96, RS 12,9 sobre GF(256),
 * suma de 5 bits, LC embebido, entrelazados) se implementa aquí y se contrasta en el laboratorio contra MMDVMHost (C++)
 * y contra dmr_utils3 del servidor ADN 2.7.1 (Python).
 */
#ifndef DVDMR_DMR_H
#define DVDMR_DMR_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

#define DMR_BURST_BYTES 33
#define DMR_FEC_BYTES 9            /* una trama AMBE+2 con FEC: 72 bits */
#define DMRD_BYTES 55              /* DMRD con BER y RSSI */
#define DMRD_MIN_BYTES 53

enum { DMR_DT_VOICE_LC_HEADER = 1, DMR_DT_TERMINATOR_WITH_LC = 2 };
enum { DMR_SYNC_NONE = 0, DMR_SYNC_BS_VOICE = 1, DMR_SYNC_BS_DATA = 2 };
enum { DMR_FLCO_GROUP = 0x00, DMR_FLCO_PRIVATE = 0x03 };

/* ---- códigos de bloque (expuestos para las pruebas) ---- */
uint32_t dmr_golay2087_encode(uint8_t value);                 /* palabra de 20 bits: valor(8) · paridad(12) */
int dmr_golay2087_decode(uint32_t word20, uint8_t* value);    /* corrige hasta 3 errores; devuelve errores o -1 */
uint16_t dmr_qr1676_encode(uint8_t value7);                   /* palabra de 16 bits: valor(7) · paridad(9) */
int dmr_qr1676_decode(uint16_t word16, uint8_t* value7);      /* corrige hasta 2 errores; devuelve errores o -1 */
void dmr_rs129_parity(const uint8_t data9[9], uint8_t parity3[3]);
uint8_t dmr_csum5(const uint8_t lc9[9]);
void dmr_bptc19696_encode(const uint8_t in12[12], uint8_t out196[196]);       /* un bit por byte, ya entrelazado */
int dmr_bptc19696_decode(const uint8_t in196[196], uint8_t out12[12]);        /* devuelve bits corregidos o -1 */

/* ---- Link Control ---- */
typedef struct {
    uint8_t flco;        /* 0x00 grupo, 0x03 privada */
    uint8_t fid;
    uint8_t options;
    uint32_t dst, src;   /* 24 bits */
} dmr_lc;
void dmr_lc_pack(const dmr_lc* lc, uint8_t lc9[9]);
void dmr_lc_unpack(const uint8_t lc9[9], dmr_lc* lc);

/* Cabecera de voz (dtype 1) o terminador con LC (dtype 2): LC + RS(12,9) con máscara → BPTC → tipo de ranura → sincronismo de datos BS. */
void dmr_lc_encode_full(const uint8_t lc9[9], int dtype, uint8_t cc, uint8_t burst[DMR_BURST_BYTES]);
/* 0 = LC válido (RS correcto); -1 = irrecuperable. dtype/cc salen del tipo de ranura. */
int dmr_lc_decode_full(const uint8_t burst[DMR_BURST_BYTES], uint8_t lc9[9], int* dtype, uint8_t* cc, int* corrected_bits);

/* LC embebido: 4 fragmentos de 32 bits (ráfagas B, C, D, E). */
void dmr_emb_lc_encode(const uint8_t lc9[9], uint8_t frags[4][4]);
int dmr_emb_lc_decode(const uint8_t frags[4][4], uint8_t lc9[9]);   /* 0 válido (Hamming + paridad + suma de 5 bits) */

/* EMB (QR 16,7): CC, PI, LCSS en los bits 108..115 y 148..155. */
void dmr_emb_put(uint8_t cc, int pi, int lcss, uint8_t burst[DMR_BURST_BYTES]);
int dmr_emb_get(const uint8_t burst[DMR_BURST_BYTES], uint8_t* cc, int* pi, int* lcss);

int dmr_sync_type(const uint8_t burst[DMR_BURST_BYTES]);    /* tolera hasta 4 bits erróneos */
void dmr_sync_put(int type, uint8_t burst[DMR_BURST_BYTES]);

/* ---- voz ---- */
/* n = 0 (A, sincronismo de voz) … 5 (F). frag = fragmento de LC embebido para B–E (NULL en A y F). */
void dmr_burst_build_voice(const uint8_t fec[3][DMR_FEC_BYTES], int n, uint8_t cc, const uint8_t frag[4], uint8_t burst[DMR_BURST_BYTES]);
void dmr_burst_parse_voice(const uint8_t burst[DMR_BURST_BYTES], uint8_t fec[3][DMR_FEC_BYTES]);
void dmr_burst_get_embedded(const uint8_t burst[DMR_BURST_BYTES], uint8_t frag[4]);

/* ---- DMRD (Homebrew) ---- */
enum { DMRD_FT_VOICE = 0, DMRD_FT_VOICE_SYNC = 1, DMRD_FT_DATA_SYNC = 2 };
typedef struct {
    uint8_t seq;
    uint32_t src, dst, repeater;
    int slot;              /* 1 o 2 */
    int private_call;
    int frame_type;        /* DMRD_FT_* */
    int dtype_or_n;        /* datos: tipo; voz: número de ráfaga 0..5 */
    uint32_t stream;
    uint8_t burst[DMR_BURST_BYTES];
    int ber, rssi;         /* -1 si el paquete no los trae */
} dmrd_packet;
int dmrd_parse(const uint8_t* p, size_t n, dmrd_packet* out);       /* 0 o -1 */
size_t dmrd_build(const dmrd_packet* in, uint8_t out[DMRD_BYTES]);  /* 55 */

/* ---- flujo de transmisión: cabecera, supertramas A–F con LC embebido, terminador ---- */
typedef struct {
    dmr_lc lc; uint8_t lc9[9]; uint8_t frags[4][4];
    uint8_t cc; int slot; uint32_t repeater, stream; uint8_t seq; int n; uint32_t bursts;
} dmr_tx_stream;
void dmr_tx_begin(dmr_tx_stream* s, const dmr_lc* lc, uint8_t cc, int slot, uint32_t repeater, uint32_t stream);
size_t dmr_tx_header(dmr_tx_stream* s, uint8_t out[DMRD_BYTES]);
size_t dmr_tx_voice(dmr_tx_stream* s, const uint8_t fec[3][DMR_FEC_BYTES], uint8_t out[DMRD_BYTES]);
size_t dmr_tx_terminator(dmr_tx_stream* s, uint8_t out[DMRD_BYTES]);

/* ---- seguimiento de secuencia en recepción ---- */
typedef struct { uint32_t stream; int active; uint8_t last_seq; uint32_t received, lost, duplicates, late; } dmr_rx_track;
/* Devuelve el número de ráfagas perdidas antes de esta (≥ 0) o -1 si es duplicada o tardía (se descarta). */
int dmr_rx_track_packet(dmr_rx_track* t, uint32_t stream, uint8_t seq);

#ifdef __cplusplus
}
#endif
#endif

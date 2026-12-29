/*
 * HP6ELA Digital Voice Native — NXDN: tramas de red y protocolo de reflector (fase E).
 *
 * Referencias (véase Documentation/SOURCES.md): NXDNClients/NXDNGateway (NXDNNetwork.cpp, Voice.cpp, NXDNCRC.cpp) y
 * MMDVMHost (NXDNControl.cpp, NXDNAudio.cpp, NXDNLICH.cpp, NXDNSACCH.cpp, NXDNDefines.h).
 *
 * El reflector NXDN (NXDNReflector/NXDNGateway) transporta la capa 3 SIN la codificación de radio:
 *   NXDNP + indicativo(10) + TG(2, BE)                          17 B  sondeo / respuesta
 *   NXDNU + indicativo(10) + TG(2, BE)                          17 B  desenlace
 *   NXDND + src(2) + dst(2) + flags(1) + trama(33)              43 B  datos
 *     flags: 0x01 grupo · 0x02 datos · 0x04 cabecera · 0x08 terminador
 *   trama(33): [0] LICH · [1..4] SACCH (estructura/RAN + 18 bits + CRC6) · [5..18] y [19..32] dos mitades de
 *              14 B: FACCH1 (capa 3, 10 B + CRC12) o dos tramas AMBE+2 de 49 bits sin FEC (98 bits).
 * Los 49 bits por trama AMBE+2 coinciden con los parámetros de mbelib-neo (a12|b12|c25, MSB primero): la red
 * NXDN no lleva FEC de vocoder; se decodifican con dvv_decode_params(). Verificado bit a bit contra
 * CNXDNAudio en Lab/nxdn/xcheck_nxdn.cpp.
 *
 * Sin AppKit ni dependencias de plataforma (apto para iOS).
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#ifndef DVNXDN_NXDN_H
#define DVNXDN_NXDN_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NXDN_NET_FRAME_BYTES 33
#define NXDND_BYTES          43
#define NXDNP_BYTES          17
#define NXDN_CALLSIGN_LEN    10
#define NXDN_PARAM_BYTES     7          /* 49 bits AMBE+2 (parámetros de mbelib-neo) */
#define NXDN_VOICE_PER_FRAME 4          /* 4 × 20 ms = 80 ms por trama NXDN */
#define NXDN_FRAME_MS        80

/* LICH */
#define NXDN_RFCT_RDCH        2
#define NXDN_USC_SACCH_NS     0
#define NXDN_USC_UDCH         1
#define NXDN_USC_SACCH_SS     2
#define NXDN_USC_SACCH_IDLE   3
#define NXDN_STEAL_FACCH      0         /* ambas mitades FACCH1 */
#define NXDN_STEAL_FACCH1_1   1         /* primera mitad FACCH1, segunda voz */
#define NXDN_STEAL_FACCH1_2   2         /* primera voz, segunda FACCH1 */
#define NXDN_STEAL_NONE       3         /* ambas mitades voz */

/* Capa 3 */
#define NXDN_MSG_VCALL   0x01
#define NXDN_MSG_TX_REL  0x08
#define NXDN_MSG_IDLE    0x10

#define NXDN_FLAG_GROUP   0x01
#define NXDN_FLAG_DATA    0x02
#define NXDN_FLAG_HEADER  0x04
#define NXDN_FLAG_TRAILER 0x08

/* ---- CRC (MMDVMHost NXDNCRC) ---- */
uint8_t nxdn_crc6(const uint8_t* in, unsigned nbits);
uint16_t nxdn_crc12(const uint8_t* in, unsigned nbits);
void nxdn_crc6_put(uint8_t* in, unsigned nbits);             /* añade 6 bits tras nbits */
int nxdn_crc6_check(const uint8_t* in, unsigned nbits);
void nxdn_crc12_put(uint8_t* in, unsigned nbits);
int nxdn_crc12_check(const uint8_t* in, unsigned nbits);

/* ---- LICH ---- */
typedef struct { uint8_t rfct, usc, option, direction; } nxdn_lich;
uint8_t nxdn_lich_raw(const nxdn_lich* l);                   /* con paridad */
int nxdn_lich_parse(uint8_t raw, nxdn_lich* l);              /* 1 si la paridad es correcta */

/* ---- trama de red (33 B) ---- */
typedef enum { NXDNF_INVALID = 0, NXDNF_HEADER, NXDNF_TRAILER, NXDNF_VOICE, NXDNF_DATA, NXDNF_OTHER } nxdnf_kind;

typedef struct {
    nxdnf_kind kind;
    nxdn_lich lich;
    int lich_ok;
    uint8_t structure;                 /* SACCH: 3 = 1/4 … 0 = 4/4 (superbloque) */
    uint8_t ran;
    int sacch_ok;                      /* CRC6 del SACCH (solo voz en superbloque) */
    uint8_t sacch18[3];                /* 18 bits de capa 3 transportados por este SACCH */
    int facch_ok;                      /* al menos una copia de FACCH1 con CRC12 válido */
    uint8_t msg;                       /* tipo de mensaje de capa 3 (FACCH1) */
    int grp;
    uint16_t src, dst;
    int nvoice;                        /* tramas AMBE+2 presentes (0, 2 o 4) */
    uint8_t voice[NXDN_VOICE_PER_FRAME][NXDN_PARAM_BYTES];
} nxdnf_info;

int nxdnf_parse(const uint8_t f[NXDN_NET_FRAME_BYTES], nxdnf_info* out);

/* Cabecera (VCALL) o terminador (TX_REL), como NXDNGateway Voice::createHeader/createTrailer. */
void nxdnf_build_header(uint8_t f[NXDN_NET_FRAME_BYTES], uint16_t src, uint16_t dst, int grp, int trailer, uint8_t ran);
/* Voz en superbloque: sf = 0..3 (posición), 4 tramas de 49 bits. Como NXDNGateway Voice::createVoice. */
void nxdnf_build_voice(uint8_t f[NXDN_NET_FRAME_BYTES], unsigned sf, uint16_t src, uint16_t dst, int grp, uint8_t ran,
                       const uint8_t voice[NXDN_VOICE_PER_FRAME][NXDN_PARAM_BYTES]);

/* ---- red del reflector ---- */
typedef enum { NXDNN_INVALID = 0, NXDNN_POLL, NXDNN_UNLINK, NXDNN_DATA } nxdnn_type;

typedef struct {
    nxdnn_type type;
    char callsign[NXDN_CALLSIGN_LEN + 1];   /* sondeo/desenlace */
    uint16_t tg;                            /* sondeo/desenlace */
    uint16_t src, dst;                      /* datos */
    uint8_t flags;
    const uint8_t* frame;                   /* 33 B dentro del datagrama */
} nxdnn_packet;

nxdnn_type nxdnn_parse(const uint8_t* d, size_t n, nxdnn_packet* p);
void nxdnn_build_poll(uint8_t out[NXDNP_BYTES], const char* callsign, uint16_t tg);
void nxdnn_build_unlink(uint8_t out[NXDNP_BYTES], const char* callsign, uint16_t tg);
/* flags calculados como NXDNGateway CNXDNNetwork::writeData. */
void nxdnn_build_data(uint8_t out[NXDND_BYTES], uint16_t src, uint16_t dst, int grp, const uint8_t frame[NXDN_NET_FRAME_BYTES]);

#ifdef __cplusplus
}
#endif
#endif

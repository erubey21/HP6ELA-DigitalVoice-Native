/*
 * HP6ELA Digital Voice Native — núcleo YSF (System Fusion) DN, fase E (0.5.0).
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Implementación propia a partir de la estructura documentada en MMDVMHost (g4klx, e7757d2b: YSFFICH, YSFPayload,
 * YSFConvolution, CRC, Golay24128) y YSF2DMR (MMDVM_CM 7328c9e: correspondencia VCH ↔ AMBE+2). Contrastada bit a bit
 * con esas implementaciones en Lab/ysf/xcheck_ysf.cpp. Sin dependencias del sistema: portable a iOS.
 *
 * Trama YSF (120 bytes = 960 bits):  sync (5 B: D4 71 C9 63 4D) · FICH (25 B) · carga (90 B = 5 × 18 B)
 *   FICH: 32 bits + CRC-16 CCITT (invertida) → 4 × Golay (24,12) → convolucional K=5 r=1/2 (100 bits + 4 de cola)
 *         → entrelazado 20 × 5 dibits.
 *   Cabecera / terminador (FI 0 / 2): CSD1 (destino 10 + origen 10) y CSD2 (bajada 10 + subida 10), cada uno con
 *         blanqueo, CRC-16 y convolucional; 9 B de cada 18 van a CSD1 y 9 a CSD2.
 *   Comunicaciones en V/D modo 2 (DN, DT 2): 5 × (DCH 40 bits + VCH 104 bits).
 *         DCH: 10 B (según FN: 0 destino, 1 origen, 2 bajada, 3 subida…) con blanqueo, CRC y convolucional.
 *         VCH: los 49 bits de AMBE+2 (a 12, b 12, c 25) como 27 bits triplicados + 22 bits + 1 de relleno,
 *              blanqueo y entrelazado 26 × 4. Son los mismos 49 bits de información que una trama AMBE+2 de DMR.
 *   V/D modo 1 (DT 0): 5 × (DCH 72 bits + VCH 72 bits); el VCH es una trama AMBE+2 de 72 bits con FEC (DMR).
 *   Voz FR (DT 3, «VW», IMBE) y datos FR (DT 1): no implementados en 0.5.0 (se informan, no se decodifican).
 *
 * Paquete de red de reflector (YSFReflector / YSFGateway):
 *   YSFP + indicativo(10)  (14 B) sondeo cada 5 s; el reflector responde YSFP + nombre(10)
 *   YSFU + indicativo(10)  (14 B) desconexión
 *   YSFD + pasarela(10) + origen(10) + destino(10) + contador (1 B: (n & 0x7F) << 1 | fin) + trama (120 B)  (155 B)
 *   YSFS / YSFI: estado e información (se reconocen y se ignoran).
 *   YSFO + indicativo(10) + opciones(36)  (50 B) opciones de la estación (YSFGateway «Options=»); pYSFReflector3 toma
 *   el primer campo «nn» antes de «;» como DG-ID (sala) inicial de la estación. Solo se envía si el operador lo configura.
 *
 * Bits MSB primero dentro de cada byte (bit 0 = 0x80 del byte 0), como MMDVMHost.
 */
#ifndef DVYSF_YSF_H
#define DVYSF_YSF_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

#define YSF_FRAME_BYTES     120
#define YSF_SYNC_BYTES      5
#define YSF_FICH_BYTES      25
#define YSF_PAYLOAD_BYTES   90
#define YSF_CALLSIGN_LEN    10
#define YSFD_BYTES          155
#define YSFP_BYTES          14
#define YSFO_BYTES          50
#define YSF_OPTIONS_LEN     36
#define YSF_VCH_PER_FRAME   5
#define YSF_IMBE_FEC_BYTES  18   /* VW: IMBE 7200x4400 frame with FEC (dv_vocoder layout); one VCH = 18 bytes on air */
#define YSF_AMBE_FEC_BYTES  9    /* trama AMBE+2 con FEC: c0(24) c1(23) c2+c3(25), formato del motor dv_vocoder */

/* FI (tipo de trama) */
#define YSF_FI_HEADER         0
#define YSF_FI_COMMUNICATIONS 1
#define YSF_FI_TERMINATOR     2
#define YSF_FI_TEST           3
/* DT (tipo de datos) */
#define YSF_DT_VD_MODE1   0
#define YSF_DT_DATA_FR    1
#define YSF_DT_VD_MODE2   2
#define YSF_DT_VOICE_FR   3

typedef struct {
    uint8_t fi;     /* 2 bits */
    uint8_t cs;     /* 2 bits: secuencia de indicativo */
    uint8_t cm;     /* 2 bits: 0 grupo, 3 individual */
    uint8_t bn;     /* 2 bits */
    uint8_t bt;     /* 2 bits */
    uint8_t fn;     /* 3 bits: número de trama */
    uint8_t ft;     /* 3 bits: total de tramas − 1 */
    uint8_t dev;    /* 1 bit */
    uint8_t mr;     /* 3 bits: ruta de mensaje */
    uint8_t voip;   /* 1 bit */
    uint8_t dt;     /* 2 bits */
    uint8_t sql;    /* 1 bit */
    uint8_t sq;     /* 7 bits: código de silenciador / DG-ID */
} ysf_fich;

/* --- códigos (expuestos para las pruebas y el contraste) --- */
void ysf_crc16_add(uint8_t* buf, size_t len);              /* los 2 últimos bytes reciben la CRC */
int ysf_crc16_check(const uint8_t* buf, size_t len);       /* 1 si es correcta */
uint32_t ysf_golay24128_encode(uint32_t data12);           /* palabra de 24 bits: datos(12) · paridad(11) · par(1) */
int ysf_golay24128_decode(uint32_t code24, uint32_t* data12); /* corrige ≤3; errores corregidos o −1 */
uint32_t ysf_golay23127_encode(uint32_t data12);           /* palabra de 23 bits: datos(12) · paridad(11) */
uint32_t ysf_ambe_prng(uint32_t a12);                      /* 23 bits de aleatorización de c1 (AMBE+2) */
void ysf_conv_encode(const uint8_t* in, uint8_t* out, unsigned nbits);   /* out: 2·nbits bits */
/* Viterbi de decisión dura sobre 2·npairs bits (MSB primero); escribe nbits ≤ npairs bits. Devuelve la métrica. */
unsigned ysf_viterbi_decode(const uint8_t* in, unsigned npairs, uint8_t* out, unsigned nbits);

/* --- trama --- */
void ysf_sync_put(uint8_t frame[YSF_FRAME_BYTES]);
int ysf_sync_check(const uint8_t frame[YSF_FRAME_BYTES]);  /* bits distintos del sincronismo (0 = perfecto) */
void ysf_fich_encode(const ysf_fich* f, uint8_t frame[YSF_FRAME_BYTES]);
int ysf_fich_decode(const uint8_t frame[YSF_FRAME_BYTES], ysf_fich* f);  /* 1 válido (Golay y CRC), 0 no */
void ysf_fich_default_dn(ysf_fich* f, uint8_t fi, uint8_t fn, uint8_t dgid);   /* valores de MMDVM/YSF2DMR para DN */

/* Cabecera y terminador: csd1 = destino(10)+origen(10); csd2 = bajada(10)+subida(10). */
void ysf_csd_encode(uint8_t frame[YSF_FRAME_BYTES], const uint8_t csd1[20], const uint8_t csd2[20]);
int ysf_csd_decode(const uint8_t frame[YSF_FRAME_BYTES], uint8_t csd1[20], uint8_t csd2[20]); /* bit0 CSD1 válido, bit1 CSD2 */

/* V/D modo 2 */
void ysf_vd2_dch_encode(uint8_t frame[YSF_FRAME_BYTES], const uint8_t dch[10]);
int ysf_vd2_dch_decode(const uint8_t frame[YSF_FRAME_BYTES], uint8_t dch[10]);   /* 1 si la CRC es correcta */
void ysf_vd2_vch_put(uint8_t frame[YSF_FRAME_BYTES], int idx, const uint8_t fec[YSF_AMBE_FEC_BYTES]);
/* Devuelve los tripletes corregidos por mayoría (0..27) y la trama AMBE+2 con FEC equivalente. */
int ysf_vd2_vch_get(const uint8_t frame[YSF_FRAME_BYTES], int idx, uint8_t fec[YSF_AMBE_FEC_BYTES]);
/* V/D modo 1: el VCH ya es una trama AMBE+2 con FEC (disposición A/B/C de DMR). */
/* Voice FR («VW», DT 3): VCH idx 0..4 at payload offset 18·idx, IMBE air interleave (same as P25). The first
 * communications frame of a header-less call (FN 0, FT 1) carries data in VCH 0..2 and voice only in 3..4. */
void ysf_vw_vch_put(uint8_t frame[YSF_FRAME_BYTES], int idx, const uint8_t fec[YSF_IMBE_FEC_BYTES]);
void ysf_vw_vch_get(const uint8_t frame[YSF_FRAME_BYTES], int idx, uint8_t fec[YSF_IMBE_FEC_BYTES]);
int ysf_vw_first_vch(const ysf_fich* f);   /* 3 for FN 0 / FT 1, otherwise 0 */
void ysf_vd1_vch_get(const uint8_t frame[YSF_FRAME_BYTES], int idx, uint8_t fec[YSF_AMBE_FEC_BYTES]);

/* --- red de reflector --- */
typedef enum { YSFN_INVALID = 0, YSFN_POLL, YSFN_UNLINK, YSFN_DATA, YSFN_STATUS, YSFN_INFO, YSFN_OPTIONS } ysfn_type;
typedef struct {
    ysfn_type type;
    char gateway[YSF_CALLSIGN_LEN + 1];  /* YSFD: pasarela; YSFP/YSFU: indicativo o nombre del reflector */
    char src[YSF_CALLSIGN_LEN + 1];
    char dst[YSF_CALLSIGN_LEN + 1];
    uint8_t counter;                     /* 7 bits */
    int end;                             /* bit de fin de transmisión */
    const uint8_t* frame;                /* apunta dentro del datagrama (120 B) */
} ysfn_packet;
ysfn_type ysfn_parse(const uint8_t* d, size_t n, ysfn_packet* p);
void ysfn_build_poll(uint8_t out[YSFP_BYTES], const char* callsign);
void ysfn_build_unlink(uint8_t out[YSFP_BYTES], const char* callsign);
/* Options packet as YSFGateway CYSFNetwork::setOptions: callsign field + options text space-padded to 36 bytes
 * (longer text is truncated; non-printable bytes become spaces). */
void ysfn_build_options(uint8_t out[YSFO_BYTES], const char* callsign, const char* options);
void ysfn_build_data(uint8_t out[YSFD_BYTES], const char* gateway, const char* src, const char* dst,
                     uint8_t counter, int end, const uint8_t frame[YSF_FRAME_BYTES]);
void ysf_callsign_field(uint8_t out[YSF_CALLSIGN_LEN], const char* s);   /* mayúsculas, relleno con espacios */

/* ---------------------------------------------------------------- FCS network (phase G, native-0.7.0)
 * FCS carries the same 120-byte YSF frames (sync + FICH + payload) without the 35-byte YSFD header. Layout as in
 * G4KLX YSFClients b709e418 YSFGateway/FCSNetwork.cpp (interoperability reference; implemented independently):
 *   PING   25 B: "PING" + callsign (6 B, space padded) + room (8 B, e.g. "FCS00290") + 7 × 0x00, every 800 ms
 *   reply   7 or 10 B from the server; 10 B while linking confirms the link, 7 B also asks for the station info
 *   INFO  100 B: "%9u%9u%-6.6s%-12.12s%7u" (RX Hz, TX Hz, locator, software, ID) + spaces
 *   DATA  130 B: 120 B YSF frame + 1 B (YSFD byte 34: counter/end) + room (8 B) + 1 B space
 *   CLOSE  11 B: "CLOSE      " (sent three times when unlinking)
 * Servers: <first 6 chars of the room, lower case>.xreflector.net, UDP 62500. */
#define FCS_PORT            62500
#define FCS_PING_BYTES      25
#define FCS_INFO_BYTES      100
#define FCS_DATA_BYTES      130
#define FCS_CLOSE_BYTES     11
#define FCS_ROOM_LEN        8           /* "FCSnnnmm" */
#define FCS_CALL_LEN        6
/* Room "FCSnnnmm" (3 letters + 5 digits, case-insensitive): 1 if valid; out gets the upper-case form. */
int fcs_room_normalize(const char* in, char out[FCS_ROOM_LEN + 1]);
/* "FCS002-90" style name of a valid room (YSFGateway m_print). */
void fcs_room_print(const char room[FCS_ROOM_LEN + 1], char out[FCS_ROOM_LEN + 2]);
/* "fcs002.xreflector.net" for a valid room. */
void fcs_room_host(const char room[FCS_ROOM_LEN + 1], char* out, size_t cap);
void fcsn_build_ping(uint8_t out[FCS_PING_BYTES], const char* callsign, const char room[FCS_ROOM_LEN + 1]);
void fcsn_build_info(uint8_t out[FCS_INFO_BYTES], uint32_t rx_hz, uint32_t tx_hz, const char* locator, const char* software, uint32_t id);
void fcsn_build_close(uint8_t out[FCS_CLOSE_BYTES]);
/* YSFD (155 B) → FCS DATA (130 B), as CFCSNetwork::write. */
void fcsn_data_from_ysfd(uint8_t out[FCS_DATA_BYTES], const uint8_t ysfd[YSFD_BYTES], const char room[FCS_ROOM_LEN + 1]);
/* FCS DATA (130 B) → YSFD (155 B), as CFCSNetwork::read: "YSFD", the room name ("FCS002-90") as gateway, spaces for
 * source/destination (the source callsign then comes from the CSD of the header) and the given counter byte. */
void fcsn_ysfd_from_data(uint8_t out[YSFD_BYTES], const uint8_t data[FCS_DATA_BYTES], const char room[FCS_ROOM_LEN + 1], uint8_t counter);

#ifdef __cplusplus
}
#endif
#endif

/*
 * HP6ELA Digital Voice Native — núcleo de protocolo M17 sobre IP (cliente de reflector).
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Fuentes de formato (no se copió código):
 *   - M17_spec 9ae2874: direcciones base-40, CRC 0x5935/0xFFFF, LSD (DST, SRC, TYPE, META), TYPE.
 *   - mrefd bdbfda4 Packet-Description.md y packet.cpp/protocol.cpp: paquetes IP
 *     "M17 " (54 B), CONN/LSTN (11 B), ACKN/NACK (4 B), PING/PONG (10 B), DISC (10 B; acuse de 4 B).
 * El núcleo no hace E/S ni reserva memoria: el llamador aporta el reloj (ms monótonos) y el socket.
 */
#ifndef DVPROTO_M17_H
#define DVPROTO_M17_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define M17_ADDR_LEN          6
#define M17_CALLSIGN_MAX      9      /* caracteres codificables (más '#' inicial en el rango extendido) */
#define M17_STREAM_PKT_LEN    54
#define M17_PAYLOAD_LEN       16
#define M17_META_LEN          14
#define M17_FN_LAST           0x8000u
#define M17_FN_MASK           0x7FFFu
#define M17_MAX_DATAGRAM      1500

/* ---------- direcciones ---------- */
typedef enum {
    M17_ADDR_STANDARD = 0,
    M17_ADDR_HASH = 1,       /* "#XXXX" (rango extendido 40^9 .. 40^9+40^8-1), p. ej. #PARROT */
    M17_ADDR_BROADCAST = 2,  /* @ALL = 0xFFFFFFFFFFFF */
    M17_ADDR_INVALID = -1
} m17_addr_kind;

/* Codifica un indicativo (A-Z, a-z, 0-9, espacio, '-', '/', '.'). Devuelve el tipo o M17_ADDR_INVALID
 * (cadena vacía, demasiado larga o carácter no representable). No se sustituyen caracteres en silencio. */
m17_addr_kind m17_addr_encode(const char* callsign, uint8_t out[M17_ADDR_LEN]);
/* Decodifica a texto (out >= 11 bytes). Recorta espacios finales. Devuelve el tipo o M17_ADDR_INVALID
 * (dirección 0 reservada o fuera de los rangos decodificables). */
m17_addr_kind m17_addr_decode(const uint8_t in[M17_ADDR_LEN], char out[11]);

/* ---------- CRC M17 ---------- */
uint16_t m17_crc16(const uint8_t* data, size_t len);

/* ---------- TYPE ---------- */
typedef enum { M17_TYPE_SPEC = 0, M17_TYPE_MREFD_V3 = 1 } m17_type_layout;
typedef enum { M17_PAYLOAD_RESERVED = 0, M17_PAYLOAD_DATA, M17_PAYLOAD_C2_3200, M17_PAYLOAD_C2_1600, M17_PAYLOAD_PACKET } m17_payload;
typedef struct {
    m17_type_layout layout;
    int is_stream;
    m17_payload payload;
    int encrypted;          /* cualquier cifrado o aleatorizador: el cliente no lo reproduce */
    int is_signed;
    unsigned can;
} m17_type_info;
m17_type_info m17_type_decode(uint16_t type);
/* TYPE que transmite este cliente: diseño de M17_spec (bit0 = stream), sin cifrado, META vacío. */
uint16_t m17_type_voice(m17_payload payload, unsigned can);

/* ---------- paquetes ---------- */
typedef struct {
    uint8_t dst[M17_ADDR_LEN];
    uint8_t src[M17_ADDR_LEN];
    uint16_t type;
    uint8_t meta[M17_META_LEN];
} m17_lsd;

typedef struct {
    uint16_t sid;
    m17_lsd lsd;
    uint16_t fn;                       /* incluye M17_FN_LAST */
    uint8_t payload[M17_PAYLOAD_LEN];
} m17_stream_frame;

typedef enum {
    M17_PKT_INVALID = 0,
    M17_PKT_STREAM,
    M17_PKT_PACKET_MODE,  /* "M17P": se reconoce y se ignora en esta versión */
    M17_PKT_CONN,
    M17_PKT_LSTN,
    M17_PKT_ACKN,
    M17_PKT_NACK,
    M17_PKT_PING,
    M17_PKT_PONG,
    M17_PKT_DISC,         /* 10 B, con dirección */
    M17_PKT_DISC_ACK      /* 4 B */
} m17_pkt_kind;

typedef enum {
    M17_PARSE_OK = 0,
    M17_PARSE_TOO_SHORT = -1,
    M17_PARSE_TOO_LONG = -2,
    M17_PARSE_BAD_MAGIC = -3,
    M17_PARSE_BAD_LENGTH = -4,
    M17_PARSE_BAD_CRC = -5,
    M17_PARSE_BAD_FIELD = -6
} m17_parse_status;

typedef struct {
    m17_pkt_kind kind;
    uint8_t addr[M17_ADDR_LEN];   /* CONN/LSTN/PING/PONG/DISC */
    char module;                  /* CONN/LSTN */
    m17_stream_frame stream;      /* STREAM */
} m17_packet;

m17_parse_status m17_parse(const uint8_t* buf, size_t len, m17_packet* out);
/* Constructores: devuelven la longitud escrita o 0 si cap es insuficiente o los argumentos no son válidos. */
size_t m17_build_link(uint8_t* buf, size_t cap, const uint8_t addr[M17_ADDR_LEN], char module, int listen_only);
size_t m17_build_pong(uint8_t* buf, size_t cap, const uint8_t addr[M17_ADDR_LEN]);
size_t m17_build_disc(uint8_t* buf, size_t cap, const uint8_t addr[M17_ADDR_LEN]);
size_t m17_build_stream(uint8_t* buf, size_t cap, const m17_stream_frame* f);

const char* m17_parse_status_text(m17_parse_status s);

#ifdef __cplusplus
}
#endif
#endif

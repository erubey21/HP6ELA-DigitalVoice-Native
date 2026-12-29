/* SPDX-License-Identifier: GPL-3.0-or-later
 * Codificación de direcciones, CRC, TYPE y paquetes IP M17. Véase m17.h para las fuentes. */
#include "dvproto/m17.h"
#include <string.h>

#define B40_9  262144000000000ull  /* 40^9 = 0xEE6B28000000 */
#define B40_8  6553600000000ull    /* 40^8 */

static int char_val(char c) {
    if (c >= 'A' && c <= 'Z') return c - 'A' + 1;
    if (c >= 'a' && c <= 'z') return c - 'a' + 1;
    if (c >= '0' && c <= '9') return c - '0' + 27;
    switch (c) { case ' ': return 0; case '-': return 37; case '/': return 38; case '.': return 39; default: return -1; }
}

static void put48(uint64_t v, uint8_t out[6]) { for (int i = 5; i >= 0; i--) { out[i] = (uint8_t)(v & 0xFF); v >>= 8; } }
static uint64_t get48(const uint8_t in[6]) { uint64_t v = 0; for (int i = 0; i < 6; i++) v = (v << 8) | in[i]; return v; }

m17_addr_kind m17_addr_encode(const char* cs, uint8_t out[M17_ADDR_LEN]) {
    if (!cs || !out || !*cs) return M17_ADDR_INVALID;
    if (!strcmp(cs, "@ALL")) { put48(0xFFFFFFFFFFFFull, out); return M17_ADDR_BROADCAST; }
    int hash = cs[0] == '#';
    const char* p = cs + hash;
    size_t n = strlen(p), max = hash ? 8 : 9;
    while (n && p[n - 1] == ' ') n--;                 /* los espacios finales no aportan valor */
    if (n == 0 || n > max) return M17_ADDR_INVALID;
    uint64_t v = 0;
    for (size_t i = n; i-- > 0;) {
        int cv = char_val(p[i]);
        if (cv < 0) return M17_ADDR_INVALID;
        v = v * 40u + (uint64_t)cv;
    }
    if (v == 0) return M17_ADDR_INVALID;               /* solo espacios: dirección reservada */
    if (hash) v += B40_9;
    put48(v, out);
    return hash ? M17_ADDR_HASH : M17_ADDR_STANDARD;
}

m17_addr_kind m17_addr_decode(const uint8_t in[M17_ADDR_LEN], char out[11]) {
    static const char alpha[] = " ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-/.";
    memset(out, 0, 11);
    uint64_t v = get48(in);
    if (v == 0xFFFFFFFFFFFFull) { memcpy(out, "@ALL", 5); return M17_ADDR_BROADCAST; }
    if (v == 0) return M17_ADDR_INVALID;
    m17_addr_kind k = M17_ADDR_STANDARD;
    int i = 0;
    if (v >= B40_9) {
        if (v >= B40_9 + B40_8) return M17_ADDR_INVALID;  /* rango extendido de aplicación: no decodificable */
        v -= B40_9; out[i++] = '#'; k = M17_ADDR_HASH;
        if (v == 0) return M17_ADDR_INVALID;
    }
    while (v && i < 10) { out[i++] = alpha[v % 40u]; v /= 40u; }
    while (i > 0 && out[i - 1] == ' ') out[--i] = 0;
    return k;
}

uint16_t m17_crc16(const uint8_t* d, size_t n) {
    uint16_t crc = 0xFFFF;
    for (size_t i = 0; i < n; i++) {
        crc ^= (uint16_t)d[i] << 8;
        for (int b = 0; b < 8; b++) crc = (crc & 0x8000) ? (uint16_t)((crc << 1) ^ 0x5935) : (uint16_t)(crc << 1);
    }
    return crc;
}

m17_type_info m17_type_decode(uint16_t t) {
    m17_type_info r; memset(&r, 0, sizeof r);
    if (t & 0xF000u) {   /* diseño "V3" que acepta mrefd (frametype.cpp): carga útil en el nibble alto */
        r.layout = M17_TYPE_MREFD_V3;
        switch (t >> 12) { case 1: r.payload = M17_PAYLOAD_DATA; break; case 2: r.payload = M17_PAYLOAD_C2_3200; break;
                           case 3: r.payload = M17_PAYLOAD_C2_1600; break; case 15: r.payload = M17_PAYLOAD_PACKET; break;
                           default: r.payload = M17_PAYLOAD_RESERVED; }
        r.is_stream = r.payload != M17_PAYLOAD_PACKET;
        r.encrypted = ((t >> 9) & 0x7u) != 0;          /* conservador: cualquier valor distinto de 0 */
        r.is_signed = (t >> 8) & 1u;                    /* posición no confirmada en mrefd; solo informativo */
        r.can = t & 0xFu;
        return r;
    }
    r.layout = M17_TYPE_SPEC;                           /* M17_spec: bit0 P/S, 1-2 datos, 3-4 cifrado, 5-6 subtipo, 7-10 CAN, 11 firmado */
    r.is_stream = t & 1u;
    unsigned dt = (t >> 1) & 3u;
    if (!r.is_stream) r.payload = M17_PAYLOAD_PACKET;
    else r.payload = dt == 1 ? M17_PAYLOAD_DATA : dt == 2 ? M17_PAYLOAD_C2_3200 : dt == 3 ? M17_PAYLOAD_C2_1600 : M17_PAYLOAD_RESERVED;
    r.encrypted = ((t >> 3) & 3u) != 0;
    r.can = (t >> 7) & 0xFu;
    r.is_signed = (t >> 11) & 1u;
    return r;
}

uint16_t m17_type_voice(m17_payload p, unsigned can) {
    unsigned dt = p == M17_PAYLOAD_C2_1600 ? 3u : 2u;
    return (uint16_t)(1u | (dt << 1) | ((can & 0xFu) << 7));
}

static uint16_t be16(const uint8_t* p) { return (uint16_t)((p[0] << 8) | p[1]); }
static void wbe16(uint8_t* p, uint16_t v) { p[0] = (uint8_t)(v >> 8); p[1] = (uint8_t)v; }

m17_parse_status m17_parse(const uint8_t* b, size_t n, m17_packet* o) {
    if (!b || !o) return M17_PARSE_BAD_FIELD;
    memset(o, 0, sizeof *o);
    if (n < 4) return M17_PARSE_TOO_SHORT;
    if (n > M17_MAX_DATAGRAM) return M17_PARSE_TOO_LONG;
    if (!memcmp(b, "M17 ", 4)) {
        if (n != M17_STREAM_PKT_LEN) return M17_PARSE_BAD_LENGTH;
        if (m17_crc16(b, 52) != be16(b + 52)) return M17_PARSE_BAD_CRC;
        m17_stream_frame* f = &o->stream;
        f->sid = be16(b + 4);
        memcpy(f->lsd.dst, b + 6, 6); memcpy(f->lsd.src, b + 12, 6);
        f->lsd.type = be16(b + 18); memcpy(f->lsd.meta, b + 20, 14);
        f->fn = be16(b + 34); memcpy(f->payload, b + 36, 16);
        if (f->sid == 0) return M17_PARSE_BAD_FIELD;
        o->kind = M17_PKT_STREAM; return M17_PARSE_OK;
    }
    if (!memcmp(b, "M17P", 4)) {
        if (n < 38 || n > 859) return M17_PARSE_BAD_LENGTH;
        o->kind = M17_PKT_PACKET_MODE; return M17_PARSE_OK;
    }
    int conn = !memcmp(b, "CONN", 4), lstn = !memcmp(b, "LSTN", 4);
    if (conn || lstn) {
        if (n != 11) return M17_PARSE_BAD_LENGTH;
        if (b[10] < 'A' || b[10] > 'Z') return M17_PARSE_BAD_FIELD;
        memcpy(o->addr, b + 4, 6); o->module = (char)b[10];
        o->kind = conn ? M17_PKT_CONN : M17_PKT_LSTN; return M17_PARSE_OK;
    }
    if (!memcmp(b, "ACKN", 4)) { if (n != 4) return M17_PARSE_BAD_LENGTH; o->kind = M17_PKT_ACKN; return M17_PARSE_OK; }
    if (!memcmp(b, "NACK", 4)) { if (n != 4) return M17_PARSE_BAD_LENGTH; o->kind = M17_PKT_NACK; return M17_PARSE_OK; }
    int ping = !memcmp(b, "PING", 4), pong = !memcmp(b, "PONG", 4);
    if (ping || pong) {
        if (n != 10) return M17_PARSE_BAD_LENGTH;
        memcpy(o->addr, b + 4, 6); o->kind = ping ? M17_PKT_PING : M17_PKT_PONG; return M17_PARSE_OK;
    }
    if (!memcmp(b, "DISC", 4)) {
        if (n == 4) { o->kind = M17_PKT_DISC_ACK; return M17_PARSE_OK; }
        if (n != 10) return M17_PARSE_BAD_LENGTH;
        memcpy(o->addr, b + 4, 6); o->kind = M17_PKT_DISC; return M17_PARSE_OK;
    }
    return M17_PARSE_BAD_MAGIC;
}

size_t m17_build_link(uint8_t* b, size_t cap, const uint8_t a[6], char module, int listen_only) {
    if (!b || !a || cap < 11 || module < 'A' || module > 'Z') return 0;
    memcpy(b, listen_only ? "LSTN" : "CONN", 4); memcpy(b + 4, a, 6); b[10] = (uint8_t)module;
    return 11;
}
static size_t build10(uint8_t* b, size_t cap, const char* magic, const uint8_t a[6]) {
    if (!b || !a || cap < 10) return 0;
    memcpy(b, magic, 4); memcpy(b + 4, a, 6); return 10;
}
size_t m17_build_pong(uint8_t* b, size_t cap, const uint8_t a[6]) { return build10(b, cap, "PONG", a); }
size_t m17_build_disc(uint8_t* b, size_t cap, const uint8_t a[6]) { return build10(b, cap, "DISC", a); }

size_t m17_build_stream(uint8_t* b, size_t cap, const m17_stream_frame* f) {
    if (!b || !f || cap < M17_STREAM_PKT_LEN || f->sid == 0) return 0;
    memcpy(b, "M17 ", 4); wbe16(b + 4, f->sid);
    memcpy(b + 6, f->lsd.dst, 6); memcpy(b + 12, f->lsd.src, 6);
    wbe16(b + 18, f->lsd.type); memcpy(b + 20, f->lsd.meta, 14);
    wbe16(b + 34, f->fn); memcpy(b + 36, f->payload, 16);
    wbe16(b + 52, m17_crc16(b, 52));
    return M17_STREAM_PKT_LEN;
}

const char* m17_parse_status_text(m17_parse_status s) {
    switch (s) {
        case M17_PARSE_OK: return "ok"; case M17_PARSE_TOO_SHORT: return "demasiado corto";
        case M17_PARSE_TOO_LONG: return "demasiado largo"; case M17_PARSE_BAD_MAGIC: return "tipo desconocido";
        case M17_PARSE_BAD_LENGTH: return "longitud no válida"; case M17_PARSE_BAD_CRC: return "CRC incorrecto";
        default: return "campo no válido";
    }
}

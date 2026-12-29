/*
 * HP6ELA Digital Voice Native — NXDN: tramas de red y protocolo de reflector. Véase nxdn.h.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include "dvnxdn/nxdn.h"

#include <string.h>

static inline int rb(const uint8_t* p, unsigned i) { return (p[i >> 3] >> (7 - (i & 7))) & 1; }
static inline void wb(uint8_t* p, unsigned i, int b) {
    if (b) p[i >> 3] |= (uint8_t)(0x80u >> (i & 7)); else p[i >> 3] &= (uint8_t)~(0x80u >> (i & 7));
}

/* ------------------------------------------------------------------ CRC */
uint8_t nxdn_crc6(const uint8_t* in, unsigned nbits) {
    uint8_t crc = 0x3F;
    for (unsigned i = 0; i < nbits; i++) {
        int b1 = rb(in, i), b2 = (crc & 0x20) != 0;
        crc = (uint8_t)(crc << 1);
        if (b1 ^ b2) crc ^= 0x27;
    }
    return crc & 0x3F;
}
uint16_t nxdn_crc12(const uint8_t* in, unsigned nbits) {
    uint16_t crc = 0x0FFF;
    for (unsigned i = 0; i < nbits; i++) {
        int b1 = rb(in, i), b2 = (crc & 0x0800) != 0;
        crc = (uint16_t)(crc << 1);
        if (b1 ^ b2) crc ^= 0x080F;
    }
    return crc & 0x0FFF;
}
void nxdn_crc6_put(uint8_t* in, unsigned nbits) {
    uint8_t c = nxdn_crc6(in, nbits);
    for (unsigned i = 0; i < 6; i++) wb(in, nbits + i, (c >> (5 - i)) & 1);
}
int nxdn_crc6_check(const uint8_t* in, unsigned nbits) {
    uint8_t c = 0;
    for (unsigned i = 0; i < 6; i++) c = (uint8_t)((c << 1) | rb(in, nbits + i));
    return c == nxdn_crc6(in, nbits);
}
void nxdn_crc12_put(uint8_t* in, unsigned nbits) {
    uint16_t c = nxdn_crc12(in, nbits);
    for (unsigned i = 0; i < 12; i++) wb(in, nbits + i, (c >> (11 - i)) & 1);
}
int nxdn_crc12_check(const uint8_t* in, unsigned nbits) {
    uint16_t c = 0;
    for (unsigned i = 0; i < 12; i++) c = (uint16_t)((c << 1) | rb(in, nbits + i));
    return c == nxdn_crc12(in, nbits);
}

/* ------------------------------------------------------------------ LICH */
static int lich_parity(uint8_t raw) { uint8_t t = raw & 0xF0; return t == 0x80 || t == 0xB0; }   /* CNXDNLICH::getParity */

uint8_t nxdn_lich_raw(const nxdn_lich* l) {
    uint8_t r = (uint8_t)(((l->rfct & 3) << 6) | ((l->usc & 3) << 4) | ((l->option & 3) << 2) | ((l->direction & 1) << 1));
    return (uint8_t)(r | (lich_parity(r) ? 1 : 0));
}
int nxdn_lich_parse(uint8_t raw, nxdn_lich* l) {
    if (l) { l->rfct = (raw >> 6) & 3; l->usc = (raw >> 4) & 3; l->option = (raw >> 2) & 3; l->direction = (raw >> 1) & 1; }
    return (raw & 1) == (lich_parity(raw) ? 1 : 0);
}

/* ------------------------------------------------------------------ trama de red */
static void layer3_fields(const uint8_t* l3, nxdnf_info* o) {
    o->msg = l3[0] & 0x3F;
    o->grp = (l3[2] & 0x20) != 0;
    o->src = (uint16_t)((l3[3] << 8) | l3[4]);
    o->dst = (uint16_t)((l3[5] << 8) | l3[6]);
}

static void voice_half(const uint8_t* half, uint8_t out[2][NXDN_PARAM_BYTES]) {
    for (int k = 0; k < 2; k++) {
        memset(out[k], 0, NXDN_PARAM_BYTES);
        for (unsigned i = 0; i < 49; i++) wb(out[k], i, rb(half, (unsigned)k * 49u + i));
    }
}
static void voice_half_put(uint8_t* half, const uint8_t a[NXDN_PARAM_BYTES], const uint8_t b[NXDN_PARAM_BYTES]) {
    memset(half, 0, 14);
    for (unsigned i = 0; i < 49; i++) { wb(half, i, rb(a, i)); wb(half, 49 + i, rb(b, i)); }
}

int nxdnf_parse(const uint8_t f[NXDN_NET_FRAME_BYTES], nxdnf_info* o) {
    if (!f || !o) return 0;
    memset(o, 0, sizeof *o);
    o->lich_ok = nxdn_lich_parse(f[0], &o->lich);
    o->structure = (f[1] >> 6) & 3;
    o->ran = f[1] & 0x3F;
    if (!o->lich_ok) { o->kind = NXDNF_INVALID; return 0; }
    if (o->lich.usc == NXDN_USC_UDCH) { o->kind = NXDNF_DATA; return 1; }   /* datos (no voz): no se procesan */

    int facch_half[2] = {0, 0};
    if (o->lich.usc == NXDN_USC_SACCH_NS) { facch_half[0] = facch_half[1] = 1; }
    else {
        switch (o->lich.option) {
        case NXDN_STEAL_FACCH: facch_half[0] = facch_half[1] = 1; break;
        case NXDN_STEAL_FACCH1_1: facch_half[0] = 1; break;
        case NXDN_STEAL_FACCH1_2: facch_half[1] = 1; break;
        default: break;
        }
        o->sacch_ok = nxdn_crc6_check(f + 1, 26);
        for (unsigned i = 0; i < 18; i++) wb(o->sacch18, i, rb(f + 1, 8 + i));
    }
    for (int h = 0; h < 2; h++) {
        const uint8_t* half = f + 5 + 14 * h;
        if (facch_half[h]) {
            if (!o->facch_ok && nxdn_crc12_check(half, 80)) { o->facch_ok = 1; layer3_fields(half, o); }
        } else {
            uint8_t v[2][NXDN_PARAM_BYTES];
            voice_half(half, v);
            memcpy(o->voice[2 * h], v[0], NXDN_PARAM_BYTES);
            memcpy(o->voice[2 * h + 1], v[1], NXDN_PARAM_BYTES);
        }
    }
    o->nvoice = (facch_half[0] ? 0 : 2) + (facch_half[1] ? 0 : 2);
    if (o->lich.usc == NXDN_USC_SACCH_NS) {
        if (!o->facch_ok) { o->kind = NXDNF_OTHER; return 1; }
        o->kind = o->msg == NXDN_MSG_VCALL ? NXDNF_HEADER : o->msg == NXDN_MSG_TX_REL ? NXDNF_TRAILER : NXDNF_OTHER;
        return 1;
    }
    o->kind = NXDNF_VOICE;
    return 1;
}

static const uint8_t SACCH_IDLE[3] = {NXDN_MSG_IDLE, 0x00, 0x00};

void nxdnf_build_header(uint8_t f[NXDN_NET_FRAME_BYTES], uint16_t src, uint16_t dst, int grp, int trailer, uint8_t ran) {
    memset(f, 0, NXDN_NET_FRAME_BYTES);
    nxdn_lich l = {NXDN_RFCT_RDCH, NXDN_USC_SACCH_NS, NXDN_STEAL_FACCH, 1};
    f[0] = nxdn_lich_raw(&l);                                         /* 0x83 */
    f[1] = (uint8_t)(ran & 0x3F);                                      /* estructura 0 (única) */
    for (unsigned i = 0; i < 18; i++) wb(f + 1, 8 + i, rb(SACCH_IDLE, i));
    nxdn_crc6_put(f + 1, 26);
    f[5] = trailer ? NXDN_MSG_TX_REL : NXDN_MSG_VCALL;
    f[6] = 0x00;
    f[7] = grp ? 0x20 : 0x00;
    f[8] = (uint8_t)(src >> 8); f[9] = (uint8_t)src;
    f[10] = (uint8_t)(dst >> 8); f[11] = (uint8_t)dst;
    nxdn_crc12_put(f + 5, 80);
    memcpy(f + 19, f + 5, 12);
}

void nxdnf_build_voice(uint8_t f[NXDN_NET_FRAME_BYTES], unsigned sf, uint16_t src, uint16_t dst, int grp, uint8_t ran,
                       const uint8_t voice[NXDN_VOICE_PER_FRAME][NXDN_PARAM_BYTES]) {
    memset(f, 0, NXDN_NET_FRAME_BYTES);
    sf &= 3;
    nxdn_lich l = {NXDN_RFCT_RDCH, NXDN_USC_SACCH_SS, NXDN_STEAL_NONE, 1};
    f[0] = nxdn_lich_raw(&l);                                         /* 0xAE */
    f[1] = (uint8_t)(((3u - sf) << 6) | (ran & 0x3F));                 /* 0xC1, 0x81, 0x41, 0x01 con RAN 1 */
    uint8_t sacch[9] = {0};                                           /* mensaje VCALL de 72 bits en 4 partes de 18 */
    sacch[0] = NXDN_MSG_VCALL; sacch[2] = grp ? 0x20 : 0x00;
    sacch[3] = (uint8_t)(src >> 8); sacch[4] = (uint8_t)src;
    sacch[5] = (uint8_t)(dst >> 8); sacch[6] = (uint8_t)dst;
    for (unsigned j = 0; j < 18; j++) wb(f, 16 + j, rb(sacch, j + sf * 18));
    nxdn_crc6_put(f + 1, 26);
    voice_half_put(f + 5, voice[0], voice[1]);
    voice_half_put(f + 19, voice[2], voice[3]);
}

/* ------------------------------------------------------------------ red */
static void field10(uint8_t* out, const char* s) {
    size_t n = s ? strlen(s) : 0;
    for (size_t i = 0; i < NXDN_CALLSIGN_LEN; i++) {
        char c = i < n ? s[i] : ' ';
        if (c >= 'a' && c <= 'z') c = (char)(c - 32);
        if ((unsigned char)c < 0x20 || (unsigned char)c >= 0x7F) c = ' ';
        out[i] = (uint8_t)c;
    }
}
static void build17(uint8_t out[NXDNP_BYTES], char t, const char* callsign, uint16_t tg) {
    memcpy(out, "NXDN", 4); out[4] = (uint8_t)t;
    field10(out + 5, callsign);
    out[15] = (uint8_t)(tg >> 8); out[16] = (uint8_t)tg;
}
void nxdnn_build_poll(uint8_t out[NXDNP_BYTES], const char* c, uint16_t tg) { build17(out, 'P', c, tg); }
void nxdnn_build_unlink(uint8_t out[NXDNP_BYTES], const char* c, uint16_t tg) { build17(out, 'U', c, tg); }

void nxdnn_build_data(uint8_t out[NXDND_BYTES], uint16_t src, uint16_t dst, int grp, const uint8_t d[NXDN_NET_FRAME_BYTES]) {
    memcpy(out, "NXDND", 5);
    out[5] = (uint8_t)(src >> 8); out[6] = (uint8_t)src;
    out[7] = (uint8_t)(dst >> 8); out[8] = (uint8_t)dst;
    uint8_t fl = grp ? NXDN_FLAG_GROUP : 0;
    if (d[0] == 0x81 || d[0] == 0x83) {
        fl |= d[5] == 0x01 ? NXDN_FLAG_HEADER : 0;
        fl |= d[5] == 0x08 ? NXDN_FLAG_TRAILER : 0;
    } else if ((d[0] & 0xF0) == 0x90) {
        fl |= NXDN_FLAG_DATA;
        if (d[0] == 0x90 || d[0] == 0x92 || d[0] == 0x9C || d[0] == 0x9E) {
            fl |= d[2] == 0x09 ? NXDN_FLAG_HEADER : 0;
            fl |= d[2] == 0x08 ? NXDN_FLAG_TRAILER : 0;
        }
    }
    out[9] = fl;
    memcpy(out + 10, d, NXDN_NET_FRAME_BYTES);
}

nxdnn_type nxdnn_parse(const uint8_t* d, size_t n, nxdnn_packet* p) {
    nxdnn_packet tmp; if (!p) p = &tmp;
    memset(p, 0, sizeof *p);
    if (!d || n < 5 || memcmp(d, "NXDN", 4) != 0) return NXDNN_INVALID;
    if ((d[4] == 'P' || d[4] == 'U') && n == NXDNP_BYTES) {
        memcpy(p->callsign, d + 5, NXDN_CALLSIGN_LEN);
        for (int i = 0; i < NXDN_CALLSIGN_LEN; i++) if ((unsigned char)p->callsign[i] < 0x20 || (unsigned char)p->callsign[i] >= 0x7F) p->callsign[i] = ' ';
        for (int i = NXDN_CALLSIGN_LEN - 1; i >= 0 && p->callsign[i] == ' '; i--) p->callsign[i] = 0;
        p->tg = (uint16_t)((d[15] << 8) | d[16]);
        p->type = d[4] == 'P' ? NXDNN_POLL : NXDNN_UNLINK;
        return p->type;
    }
    if (d[4] == 'D' && n == NXDND_BYTES) {
        p->src = (uint16_t)((d[5] << 8) | d[6]);
        p->dst = (uint16_t)((d[7] << 8) | d[8]);
        p->flags = d[9];
        p->frame = d + 10;
        p->type = NXDNN_DATA;
        return p->type;
    }
    return NXDNN_INVALID;
}

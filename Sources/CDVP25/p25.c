/*
 * HP6ELA Digital Voice Native — P25 phase 1 network records (phase F). See p25.h.
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Record templates: header bytes of each record type as used on the P25Gateway/P25Reflector network (DFSI record
 * layout). Reimplemented from the protocol description; cross-checked byte for byte against MMDVMHost CP25Network,
 * P25Parrot and P25Reflector in Lab/p25.
 */
#include "dvp25/p25.h"

#include <string.h>

/* Length and IMBE offset of each voice record, indexed by position 0..17. */
static const uint8_t REC_TYPE[P25_RECORDS] = {0x62, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6A,
                                              0x6B, 0x6C, 0x6D, 0x6E, 0x6F, 0x70, 0x71, 0x72, 0x73};
static const uint8_t REC_LEN[P25_RECORDS] = {22, 14, 17, 17, 17, 17, 17, 17, 16, 22, 14, 17, 17, 17, 17, 17, 17, 16};
static const uint8_t REC_IMBE[P25_RECORDS] = {10, 1, 5, 5, 5, 5, 5, 5, 4, 10, 1, 5, 5, 5, 5, 5, 5, 4};

/* Fixed header bytes (positions 1..9 for 0x62/0x6B; 1..3 for the rest) and the trailing byte. */
static const uint8_t HDR_62[9] = {0x02, 0x02, 0x0C, 0x0B, 0x12, 0x64, 0x00, 0x00, 0x80};
static const uint8_t HDR_67[3] = {0xF0, 0x9D, 0x6A};
static const uint8_t HDR_68[3] = {0x19, 0xD4, 0x26};
static const uint8_t HDR_69[3] = {0xE0, 0xEB, 0x7B};
static const uint8_t HDR_71[3] = {0xAC, 0xB8, 0xA4};
static const uint8_t HDR_72[3] = {0x9B, 0xDC, 0x75};

static int index_of(uint8_t record) {
    if (record >= 0x62 && record <= 0x73) return record - 0x62;
    return -1;
}

size_t p25n_record_length(uint8_t record) {
    int i = index_of(record);
    if (i >= 0) return REC_LEN[i];
    if (record == 0x80) return P25_END_BYTES;
    if (record == 0xF0 || record == 0xF1) return P25_POLL_BYTES;
    return 0;
}

uint8_t p25n_record_for_index(int index) { return (index >= 0 && index < P25_RECORDS) ? REC_TYPE[index] : 0; }

void p25_callsign_field(uint8_t out[P25_CALLSIGN_LEN], const char* s) {
    memset(out, ' ', P25_CALLSIGN_LEN);
    for (int i = 0; s && s[i] && i < P25_CALLSIGN_LEN; i++) {
        char c = s[i];
        if (c >= 'a' && c <= 'z') c = (char)(c - 32);
        out[i] = (uint8_t)c;
    }
}

static uint32_t id24(const uint8_t* b) { return ((uint32_t)b[0] << 16) | ((uint32_t)b[1] << 8) | b[2]; }

p25n_type p25n_parse(const uint8_t* d, size_t n, p25n_packet* p) {
    if (!p) return P25N_INVALID;
    memset(p, 0, sizeof *p);
    p->index = -1;
    if (!d || n == 0) return P25N_INVALID;
    p->record = d[0];
    if (d[0] == 0xF0 || d[0] == 0xF1) {
        if (n < P25_POLL_BYTES) return P25N_INVALID;
        memcpy(p->callsign, d + 1, P25_CALLSIGN_LEN);
        p->callsign[P25_CALLSIGN_LEN] = 0;
        for (int i = P25_CALLSIGN_LEN - 1; i >= 0 && (p->callsign[i] == ' ' || p->callsign[i] == 0); i--) p->callsign[i] = 0;
        return p->type = (d[0] == 0xF0 ? P25N_POLL : P25N_UNLINK);
    }
    if (d[0] == 0x80) {
        if (n < P25_END_BYTES) return P25N_INVALID;
        return p->type = P25N_END;
    }
    int i = index_of(d[0]);
    if (i < 0 || n < REC_LEN[i]) return P25N_INVALID;
    p->index = i;
    p->imbe = d + REC_IMBE[i];
    switch (d[0]) {
    case 0x64: p->has_lc = 1; p->lcf = d[1]; p->mfid = d[2]; break;
    case 0x65: p->has_dst = 1; p->dst = id24(d + 1); break;
    case 0x66: p->has_src = 1; p->src = id24(d + 1); break;
    case 0x6D: case 0x6E: case 0x6F:
        p->has_mi = 1; p->mi_part = d[0] - 0x6D; p->mi[0] = d[1]; p->mi[1] = d[2]; p->mi[2] = d[3]; break;
    case 0x70: p->has_alg = 1; p->algid = d[1]; p->kid = (uint16_t)((d[2] << 8) | d[3]); break;
    default: break;
    }
    return p->type = P25N_VOICE;
}

static void build_cs(uint8_t out[P25_POLL_BYTES], uint8_t type, const char* callsign) {
    out[0] = type;
    p25_callsign_field(out + 1, callsign);
}
void p25n_build_poll(uint8_t out[P25_POLL_BYTES], const char* callsign) { build_cs(out, 0xF0, callsign); }
void p25n_build_unlink(uint8_t out[P25_POLL_BYTES], const char* callsign) { build_cs(out, 0xF1, callsign); }

void p25n_build_end(uint8_t out[P25_END_BYTES]) {
    memset(out, 0, P25_END_BYTES);
    out[0] = 0x80;
}

size_t p25n_build_voice(int index, const uint8_t imbe[P25_IMBE_BYTES], uint32_t dst, uint32_t src,
                        uint8_t out[P25_MAX_RECORD]) {
    if (index < 0 || index >= P25_RECORDS || !out) return 0;
    size_t len = REC_LEN[index];
    memset(out, 0, P25_MAX_RECORD);
    uint8_t t = REC_TYPE[index];
    out[0] = t;
    switch (t) {
    case 0x62: case 0x6B: memcpy(out + 1, HDR_62, sizeof HDR_62); break;
    case 0x64: out[1] = P25_LCF_GROUP; out[2] = 0x00; break;                          /* LCF, MFId */
    case 0x65: out[1] = (uint8_t)(dst >> 16); out[2] = (uint8_t)(dst >> 8); out[3] = (uint8_t)dst; break;
    case 0x66: out[1] = (uint8_t)(src >> 16); out[2] = (uint8_t)(src >> 8); out[3] = (uint8_t)src; break;
    case 0x67: memcpy(out + 1, HDR_67, 3); break;
    case 0x68: memcpy(out + 1, HDR_68, 3); break;
    case 0x69: memcpy(out + 1, HDR_69, 3); break;
    case 0x70: out[1] = P25_ALGID_CLEAR; out[2] = 0; out[3] = 0; break;               /* ALGID, KID (clear) */
    case 0x71: memcpy(out + 1, HDR_71, 3); break;
    case 0x72: memcpy(out + 1, HDR_72, 3); break;
    case 0x6A: case 0x73: out[3] = 0x02; break;                                          /* LSD1, LSD2 = 0 */
    default: break;                                                                      /* 0x63/0x6C/0x6D..0x6F */
    }
    if (imbe) memcpy(out + REC_IMBE[index], imbe, P25_IMBE_BYTES);
    if (len == 17 || len == 14) out[len - 1] = 0x02;    /* trailing status byte of 14/17-byte records */
    return len;
}

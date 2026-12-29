/*
 * HP6ELA Digital Voice Native — D-STAR header, slow data and reflector network packets (phase I).
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include "dvdstar/dstar.h"
#include <ctype.h>
#include <string.h>

const uint8_t dstar_sync_bytes[3] = {0x55, 0x2D, 0x16};
const uint8_t dstar_end_ambe[9] = {0x55, 0xC8, 0x7A, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00};
const uint8_t dstar_end_slow[3] = {0x25, 0x1A, 0xC6};
const uint8_t dstar_silence_ambe[9] = {0x9E, 0x8D, 0x32, 0x88, 0x26, 0x1A, 0x3F, 0x61, 0xE8};
static const uint8_t SCRAMBLER[3] = {0x70, 0x4F, 0x93};
static const uint8_t DSVT_HEADER[12] = {'D', 'S', 'V', 'T', 0x10, 0x00, 0x00, 0x00, 0x20, 0x00, 0x01, 0x02};
static const uint8_t DSVT_VOICE[12] = {'D', 'S', 'V', 'T', 0x20, 0x00, 0x00, 0x00, 0x20, 0x00, 0x01, 0x02};
/* ircDDBGateway END_PATTERN_BYTES: the DPlus end packet carries the silence frame and these 6 bytes. */
static const uint8_t DPLUS_END_PATTERN[6] = {0x55, 0x55, 0x55, 0x55, 0xC8, 0x7A};

/* ------------------------------------------------------------------ CRC */
uint16_t dstar_crc(const uint8_t* d, size_t n) {
    uint16_t crc = 0xFFFF;
    for (size_t i = 0; i < n; i++) {
        crc ^= d[i];
        for (int b = 0; b < 8; b++) crc = (crc & 1) ? (uint16_t)((crc >> 1) ^ 0x8408) : (uint16_t)(crc >> 1);
    }
    return (uint16_t)~crc;
}

/* ------------------------------------------------------------------ fields */
void dstar_field(char* dst, const char* src, size_t len) {
    size_t i = 0;
    for (; src && src[i] && i < len; i++) {
        unsigned char c = (unsigned char)src[i];
        dst[i] = (c >= 0x20 && c < 0x7F) ? (char)toupper(c) : ' ';
    }
    for (; i < len; i++) dst[i] = ' ';
    dst[len] = 0;
}

void dstar_callsign_module(char dst[DSTAR_CALL_LEN + 1], const char* call, char module) {
    char tmp[DSTAR_CALL_LEN + 1];
    dstar_field(tmp, call, DSTAR_CALL_LEN - 1);
    memcpy(dst, tmp, DSTAR_CALL_LEN - 1);
    dst[DSTAR_CALL_LEN - 1] = (module >= 'a' && module <= 'z') ? (char)(module - 32) : (module ? module : ' ');
    dst[DSTAR_CALL_LEN] = 0;
}

void dstar_header_make(dstar_header* h, const char* mycall, const char* suffix, char local_module,
                       const char* reflector, char reflector_module) {
    memset(h, 0, sizeof *h);
    dstar_callsign_module(h->rpt2, reflector, reflector_module);
    dstar_callsign_module(h->rpt1, mycall, local_module);
    dstar_field(h->ur, "CQCQCQ", DSTAR_CALL_LEN);
    dstar_field(h->my, mycall, DSTAR_CALL_LEN);
    dstar_field(h->suffix, suffix, DSTAR_SUFFIX_LEN);
    h->crc_ok = 1;
}

static void put_fields(const dstar_header* h, uint8_t* o) {
    o[0] = h->flag[0]; o[1] = h->flag[1]; o[2] = h->flag[2];
    memcpy(o + 3, h->rpt2, 8); memcpy(o + 11, h->rpt1, 8); memcpy(o + 19, h->ur, 8); memcpy(o + 27, h->my, 8);
    memcpy(o + 35, h->suffix, 4);
}

void dstar_header_pack(const dstar_header* h, uint8_t out[DSTAR_HEADER_BYTES]) {
    put_fields(h, out);
    uint16_t c = dstar_crc(out, 39);
    out[39] = (uint8_t)(c & 0xFF);
    out[40] = (uint8_t)(c >> 8);
}

static void get_field(char* dst, const uint8_t* src, size_t len) {
    for (size_t i = 0; i < len; i++) { uint8_t c = src[i]; dst[i] = (c >= 0x20 && c < 0x7F) ? (char)c : '?'; }
    dst[len] = 0;
}

int dstar_header_unpack(const uint8_t* in, int with_crc, dstar_header* h) {
    memset(h, 0, sizeof *h);
    h->flag[0] = in[0]; h->flag[1] = in[1]; h->flag[2] = in[2];
    get_field(h->rpt2, in + 3, 8); get_field(h->rpt1, in + 11, 8); get_field(h->ur, in + 19, 8); get_field(h->my, in + 27, 8);
    get_field(h->suffix, in + 35, 4);
    uint16_t c = dstar_crc(in, 39);
    if (with_crc) {
        h->crc = (uint16_t)(in[39] | (in[40] << 8));
        h->crc_ok = h->crc == c;
    } else {
        h->crc = c;
        h->crc_ok = 1;
    }
    return h->crc_ok;
}

static int plausible_field(const char* s, size_t len) {
    for (size_t i = 0; i < len; i++) {
        char c = s[i];
        if (!(isupper((unsigned char)c) || isdigit((unsigned char)c) || c == ' ' || c == '/' || c == '-' || c == '.')) return 0;
    }
    return 1;
}

int dstar_header_plausible(const dstar_header* h) {
    return plausible_field(h->my, 8) && plausible_field(h->rpt1, 8) && plausible_field(h->rpt2, 8) && plausible_field(h->ur, 8)
        && h->my[0] != ' ';
}

/* ------------------------------------------------------------------ slow data RX */
void dstar_slow_rx_reset(dstar_slow_rx* s) {
    memset(s, 0, sizeof *s);
    memset(s->text, ' ', DSTAR_TEXT_LEN);
    s->text[DSTAR_TEXT_LEN] = 0;
    s->last_seq = -1;
}

static void slow_block(dstar_slow_rx* s, const uint8_t b[6]) {
    s->blocks++;
    uint8_t type = b[0] & 0xF0, len = b[0] & 0x0F;
    if (type != 0x50) {
        /* header fragments are sent back to back: anything else between them restarts the collection */
        if (!s->hdr_ok) s->hdr_len = 0;
    }
    switch (type) {
    case 0x40:
        if (len < 4) {
            for (int i = 0; i < 5; i++) { uint8_t c = b[1 + i]; s->text[len * 5 + i] = (c >= 0x20 && c < 0x7F) ? (char)c : ' '; }
            s->text_blocks |= (uint8_t)(1u << len);
            if (s->text_blocks == 0x0F) s->text_complete = 1;
        } else s->unknown_blocks++;
        break;
    case 0x50:
        if (s->hdr_ok) break;
        if (len > 5) len = 5;
        if (s->hdr_len + len > (int)sizeof s->hdr) s->hdr_len = 0;
        memcpy(s->hdr + s->hdr_len, b + 1, len);
        s->hdr_len += len;
        /* slide over the collected bytes until 41 of them carry a valid CRC (the start is unknown on late entry) */
        while (s->hdr_len >= DSTAR_HEADER_BYTES) {
            dstar_header h;
            if (dstar_header_unpack(s->hdr, 1, &h) && dstar_header_plausible(&h)) { s->header = h; s->hdr_ok = 1; break; }
            memmove(s->hdr, s->hdr + 1, (size_t)(s->hdr_len - 1));
            s->hdr_len--;
        }
        break;
    case 0x30:
        for (int i = 0; i < len && i < 5; i++) {
            uint8_t c = b[1 + i];
            if (s->gps_len >= DSTAR_GPS_LEN) s->gps_len = 0;
            s->gps[s->gps_len++] = (c >= 0x20 && c < 0x7F) ? (char)c : (c == '\r' || c == '\n' ? ' ' : '.');
            s->gps[s->gps_len] = 0;
        }
        break;
    case 0xC0:
        s->squelch = b[1];
        break;
    case 0x60:          /* 0x66 filler */
        break;
    default:
        s->unknown_blocks++;
        break;
    }
}

int dstar_slow_rx_frame(dstar_slow_rx* s, int seq, const uint8_t slow[3]) {
    if (seq <= 0 || seq >= DSTAR_FRAMES) { s->have_half = 0; s->last_seq = seq; return 0; }
    uint8_t d[3] = {(uint8_t)(slow[0] ^ SCRAMBLER[0]), (uint8_t)(slow[1] ^ SCRAMBLER[1]), (uint8_t)(slow[2] ^ SCRAMBLER[2])};
    int done = 0;
    if (seq % 2 == 1) {
        memcpy(s->half, d, 3); s->have_half = 1;
    } else if (s->have_half && s->last_seq == seq - 1) {
        uint8_t b[6]; memcpy(b, s->half, 3); memcpy(b + 3, d, 3);
        slow_block(s, b);
        s->have_half = 0; done = 1;
    } else {
        s->have_half = 0;                 /* lost first half: drop the block */
    }
    s->last_seq = seq;
    return done;
}

/* ------------------------------------------------------------------ slow data TX */
void dstar_slow_tx_init(dstar_slow_tx* s, const dstar_header* h, const char* text) {
    memset(s, 0, sizeof *s);
    int p = 0;
    if (text && text[0]) {
        char t[DSTAR_TEXT_LEN + 1];
        dstar_field(t, text, DSTAR_TEXT_LEN);
        for (int blk = 0; blk < 4; blk++) {
            s->stream[p++] = (uint8_t)(0x40 | blk);
            memcpy(s->stream + p, t + blk * 5, 5); p += 5;
        }
    }
    if (h) {
        uint8_t hb[DSTAR_HEADER_BYTES];
        dstar_header_pack(h, hb);
        for (int off = 0; off < DSTAR_HEADER_BYTES; off += 5) {
            int n = DSTAR_HEADER_BYTES - off < 5 ? DSTAR_HEADER_BYTES - off : 5;
            s->stream[p++] = (uint8_t)(0x50 | n);
            memcpy(s->stream + p, hb + off, (size_t)n);
            for (int i = n; i < 5; i++) s->stream[p + i] = 0x66;
            p += 5;
        }
    }
    s->len = p;
    s->pos = 0;
}

void dstar_slow_tx_frame(dstar_slow_tx* s, int seq, uint8_t out[3]) {
    if (seq % DSTAR_FRAMES == 0) { memcpy(out, dstar_sync_bytes, 3); return; }
    uint8_t d[3] = {0x66, 0x66, 0x66};
    if (s->len > 0) {
        memcpy(d, s->stream + s->pos, 3);
        s->pos += 3;
        if (s->pos >= s->len) s->pos = 0;
    }
    for (int i = 0; i < 3; i++) out[i] = d[i] ^ SCRAMBLER[i];
}

/* ------------------------------------------------------------------ packets */
static void field_n(uint8_t* dst, const char* src, size_t n) {
    char tmp[32]; dstar_field(tmp, src, n); memcpy(dst, tmp, n);
}

static void trim_copy(char* dst, const uint8_t* src, size_t n) {
    get_field(dst, src, n);
    size_t l = strlen(dst);
    while (l > 0 && dst[l - 1] == ' ') dst[--l] = 0;
}

static int parse_dsvt(const uint8_t* d, size_t n, dsn_packet* o) {
    if (n == 56 && memcmp(d, DSVT_HEADER, 4) == 0 && d[4] == 0x10) {
        o->type = DSN_HEADER; o->has_header = 1;
        o->stream[0] = d[12]; o->stream[1] = d[13];
        dstar_header_unpack(d + 15, 1, &o->header);
        return 1;
    }
    if (n == 27 && memcmp(d, DSVT_VOICE, 4) == 0 && d[4] == 0x20) {
        o->type = DSN_VOICE;
        o->stream[0] = d[12]; o->stream[1] = d[13];
        o->seq = d[14] & 0x1F; o->last = (d[14] & 0x40) != 0;
        o->ambe = d + 15; o->slow = d + 24;
        return o->seq < DSTAR_FRAMES;
    }
    return 0;
}

dsn_type dsn_parse(dstar_proto p, const uint8_t* d, size_t n, dsn_packet* o) {
    memset(o, 0, sizeof *o);
    o->type = DSN_INVALID;
    if (!d || n == 0) return DSN_INVALID;
    switch (p) {
    case DSTAR_DEXTRA:
        if (parse_dsvt(d, n, o)) return o->type;
        o->type = DSN_INVALID;
        if (n == 14 && memcmp(d + 10, "ACK", 3) == 0) { o->type = DSN_ACK; trim_copy(o->peer, d, 8); }
        else if (n == 14 && memcmp(d + 10, "NAK", 3) == 0) { o->type = DSN_NAK; trim_copy(o->peer, d, 8); }
        else if (n == 12 && memcmp(d, "DISCONNECTED", 12) == 0) o->type = DSN_DISCONNECTED;
        else if (n == 11 && d[9] == ' ') o->type = DSN_UNLINK;
        else if (n == 11 && d[10] == 0 && dstar_valid_module((char)d[8]) && dstar_valid_module((char)d[9])
                 && (memcmp(d, "XRF", 3) == 0 || memcmp(d, "XLX", 3) == 0)) { o->type = DSN_ACK; trim_copy(o->peer, d, 8); }
        else if (n == 9) { o->type = DSN_KEEPALIVE; trim_copy(o->peer, d, 8); }
        return o->type;
    case DSTAR_DPLUS:
        if (n >= 3 && d[1] == 0x80 && ((d[0] == 0x3A && n == 58) || (d[0] == 0x1D && n == 29) || (d[0] == 0x20 && n == 32))) {
            if (d[0] == 0x20) {
                /* last packet: 17 + 15 bytes; only the sequence flag matters */
                if (memcmp(d + 2, DSVT_VOICE, 4) != 0 || d[6] != 0x20) return DSN_INVALID;
                o->type = DSN_VOICE; o->stream[0] = d[14]; o->stream[1] = d[15];
                o->seq = d[16] & 0x1F; o->last = 1; o->ambe = d + 17; o->slow = d + 26;
                return o->seq < DSTAR_FRAMES ? DSN_VOICE : DSN_INVALID;
            }
            if (parse_dsvt(d + 2, n - 2, o)) return o->type;
            o->type = DSN_INVALID;
            return DSN_INVALID;
        }
        if (n == 5 && d[0] == 0x05 && d[1] == 0x00 && d[2] == 0x18 && d[3] == 0x00) {
            o->type = d[4] == 0x01 ? DSN_DPLUS_CONNECTED : d[4] == 0x00 ? DSN_UNLINK : DSN_INVALID;
            return o->type;
        }
        if (n == 8 && d[0] == 0x08 && d[1] == 0xC0 && d[2] == 0x04 && d[3] == 0x00) {
            o->type = memcmp(d + 4, "OKRW", 4) == 0 ? DSN_DPLUS_OK : DSN_DPLUS_BUSY;
            return o->type;
        }
        if (n == 3 && d[0] == 0x03 && d[1] == 0x60 && d[2] == 0x00) { o->type = DSN_KEEPALIVE; return o->type; }
        return DSN_INVALID;
    case DSTAR_DCS:
        if (n >= 100 && memcmp(d, "0001", 4) == 0) {
            o->type = DSN_VOICE; o->has_header = 1;
            dstar_header_unpack(d + 4, 0, &o->header);
            o->stream[0] = d[43]; o->stream[1] = d[44];
            o->seq = d[45] & 0x1F; o->last = (d[45] & 0x40) != 0;
            o->ambe = d + 46; o->slow = d + 55;
            o->dcs_counter = (uint32_t)d[58] | ((uint32_t)d[59] << 8) | ((uint32_t)d[60] << 16);
            if (d[63] == 0x21) trim_copy(o->dcs_text, d + 64, DSTAR_TEXT_LEN);
            if (o->seq >= DSTAR_FRAMES) o->type = DSN_INVALID;
            return o->type;
        }
        if (n == 14 && memcmp(d + 10, "ACK", 3) == 0) { o->type = DSN_ACK; trim_copy(o->peer, d, 8); return o->type; }
        if (n == 14 && memcmp(d + 10, "NAK", 3) == 0) { o->type = DSN_NAK; trim_copy(o->peer, d, 8); return o->type; }
        if (n == 19 || (n == 11 && d[9] == ' ')) { o->type = DSN_UNLINK; return o->type; }
        if (n == 22 || n == 17 || n == 15 || n == 9) { o->type = DSN_KEEPALIVE; trim_copy(o->peer, d, 8); return o->type; }
        return DSN_INVALID;
    }
    return DSN_INVALID;
}

static const char* DCS_HTML =
    "<table border=\"0\" width=\"95%\"><tr><td width=\"4%\"><img border=\"0\" src=dongle.jpg></td>"
    "<td width=\"96%\"><font size=\"2\"><b>DONGLE</b> HP6ELA Digital Voice Native</font></td></tr></table>";

static void link_head(uint8_t* o, const char* mycall, char local_module, char second) {
    char c[DSTAR_CALL_LEN + 1];
    dstar_field(c, mycall, DSTAR_CALL_LEN - 1);
    memcpy(o, c, DSTAR_CALL_LEN - 1);
    o[7] = ' ';
    o[8] = (uint8_t)(local_module ? local_module : ' ');
    o[9] = (uint8_t)second;
    o[10] = 0x00;
}

size_t dsn_build_link(dstar_proto p, const char* mycall, char local_module, const char* reflector, char reflector_module,
                      uint8_t* out, size_t cap) {
    switch (p) {
    case DSTAR_DEXTRA:
        if (cap < 11) return 0;
        link_head(out, mycall, local_module, reflector_module);
        return 11;
    case DSTAR_DCS:
        if (cap < 519) return 0;
        memset(out, 0, 519);
        link_head(out, mycall, local_module, reflector_module);
        field_n(out + 11, reflector, 7);
        out[18] = ' ';
        memcpy(out + 19, DCS_HTML, strlen(DCS_HTML));
        return 519;
    case DSTAR_DPLUS:
        if (cap < 5) return 0;
        out[0] = 0x05; out[1] = 0x00; out[2] = 0x18; out[3] = 0x00; out[4] = 0x01;
        return 5;
    }
    return 0;
}

size_t dsn_build_dplus_login(const char* mycall, uint8_t out[28]) {
    memset(out, 0, 28);
    out[0] = 0x1C; out[1] = 0xC0; out[2] = 0x04; out[3] = 0x00;
    char c[DSTAR_CALL_LEN + 1];
    dstar_field(c, mycall, DSTAR_CALL_LEN);
    for (int i = 0; i < DSTAR_CALL_LEN && c[i] != ' '; i++) out[4 + i] = (uint8_t)c[i];
    memcpy(out + 20, "DV019999", 8);
    return 28;
}

size_t dsn_build_unlink(dstar_proto p, const char* mycall, char local_module, const char* reflector, char reflector_module,
                        uint8_t* out, size_t cap) {
    (void)reflector_module;
    switch (p) {
    case DSTAR_DEXTRA:
        if (cap < 11) return 0;
        link_head(out, mycall, local_module, ' ');
        return 11;
    case DSTAR_DCS:
        if (cap < 19) return 0;
        link_head(out, mycall, local_module, ' ');
        field_n(out + 11, reflector, 7);
        out[18] = ' ';
        return 19;
    case DSTAR_DPLUS:
        if (cap < 5) return 0;
        out[0] = 0x05; out[1] = 0x00; out[2] = 0x18; out[3] = 0x00; out[4] = 0x00;
        return 5;
    }
    return 0;
}

size_t dsn_build_keepalive(dstar_proto p, const char* mycall, char local_module, const char* reflector, char reflector_module,
                           uint8_t* out, size_t cap) {
    char c[DSTAR_CALL_LEN + 1];
    switch (p) {
    case DSTAR_DEXTRA:
        if (cap < 9) return 0;
        dstar_field(c, mycall, DSTAR_CALL_LEN);
        memcpy(out, c, 8); out[8] = 0x00;
        return 9;
    case DSTAR_DPLUS:
        if (cap < 3) return 0;
        out[0] = 0x03; out[1] = 0x60; out[2] = 0x00;
        return 3;
    case DSTAR_DCS:
        if (cap < 17) return 0;
        dstar_callsign_module(c, mycall, local_module);
        memcpy(out, c, 8);
        out[8] = 0x00;
        dstar_callsign_module(c, reflector, reflector_module);
        memcpy(out + 9, c, 8);
        return 17;
    }
    return 0;
}

size_t dsn_build_header(dstar_proto p, const uint8_t stream[2], const dstar_header* h, uint8_t* out, size_t cap) {
    size_t off = p == DSTAR_DPLUS ? 2 : 0;
    if (p == DSTAR_DCS || cap < 56 + off) return 0;
    if (off) { out[0] = 0x3A; out[1] = 0x80; }
    memcpy(out + off, DSVT_HEADER, 12);
    out[off + 12] = stream[0]; out[off + 13] = stream[1];
    out[off + 14] = 0x80;
    dstar_header_pack(h, out + off + 15);
    return 56 + off;
}

size_t dsn_build_voice(dstar_proto p, const uint8_t stream[2], int seq, int last, const uint8_t ambe[9], const uint8_t slow[3],
                       const dstar_header* h, uint32_t counter, const char* text, uint8_t* out, size_t cap) {
    uint8_t s = (uint8_t)((seq % DSTAR_FRAMES) | (last ? 0x40 : 0));
    switch (p) {
    case DSTAR_DEXTRA:
    case DSTAR_DPLUS: {
        size_t off = p == DSTAR_DPLUS ? 2 : 0;
        size_t total = p == DSTAR_DPLUS ? (last ? 32 : 29) : 27;
        if (cap < total) return 0;
        if (off) { out[0] = last ? 0x20 : 0x1D; out[1] = 0x80; }
        memcpy(out + off, DSVT_VOICE, 12);
        out[off + 12] = stream[0]; out[off + 13] = stream[1];
        out[off + 14] = s;
        if (!last) { memcpy(out + off + 15, ambe, 9); memcpy(out + off + 24, slow, 3); }
        else if (p == DSTAR_DEXTRA) { memcpy(out + 15, dstar_end_ambe, 9); memcpy(out + 24, dstar_end_slow, 3); }
        else { memcpy(out + 17, dstar_silence_ambe, 9); memcpy(out + 26, DPLUS_END_PATTERN, 6); }
        return total;
    }
    case DSTAR_DCS: {
        if (cap < 100 || !h) return 0;
        memset(out, 0, 100);
        memcpy(out, "0001", 4);
        put_fields(h, out + 4);
        out[43] = stream[0]; out[44] = stream[1];
        out[45] = s;
        if (!last) { memcpy(out + 46, ambe, 9); memcpy(out + 55, slow, 3); }
        else { memcpy(out + 46, dstar_end_ambe, 9); memcpy(out + 55, dstar_end_slow, 3); }
        out[58] = (uint8_t)(counter & 0xFF); out[59] = (uint8_t)((counter >> 8) & 0xFF); out[60] = (uint8_t)((counter >> 16) & 0xFF);
        out[61] = 0x01; out[62] = 0x00; out[63] = 0x21;
        char t[DSTAR_TEXT_LEN + 1];
        dstar_field(t, text ? text : "", DSTAR_TEXT_LEN);
        memcpy(out + 64, t, DSTAR_TEXT_LEN);
        return 100;
    }
    }
    return 0;
}

size_t dsn_build_dplus_auth(const char* mycall, uint8_t out[56]) {
    memset(out, ' ', 56);
    out[0] = 0x38; out[1] = 0xC0; out[2] = 0x01; out[3] = 0x00;
    char c[DSTAR_CALL_LEN + 1];
    dstar_field(c, mycall, DSTAR_CALL_LEN);
    memcpy(out + 4, c, 8);
    memcpy(out + 12, "DV019999", 8);
    memcpy(out + 28, "W7IB", 4); out[32] = '2';
    memcpy(out + 40, "DHS0257", 7);
    return 56;
}

int dsn_parse_dplus_auth(const uint8_t* d, size_t n, uint32_t* entries, uint32_t* active_ref) {
    uint32_t e = 0, a = 0;
    int packets = 0;
    size_t off = 0;
    while (off + 2 <= n) {
        size_t len = (size_t)(d[off + 1] & 0x0F) * 256u + d[off];
        if (len < 3 || off + len > n) break;                  /* incomplete tail: stop */
        if ((d[off + 1] & 0xC0) != 0xC0 || d[off + 2] != 0x01) return -1;
        for (size_t i = 8; i + 25 < len; i += 26) {
            const uint8_t* r = d + off + i;
            e++;
            if ((r[25] & 0x80) && memcmp(r + 16, "REF", 3) == 0 && r[0] != ' ' && r[0] != 0) a++;
        }
        packets++;
        off += len;
    }
    if (entries) *entries = e;
    if (active_ref) *active_ref = a;
    return packets;
}

/* ------------------------------------------------------------------ validation */
int dstar_valid_module(char m) { return m >= 'A' && m <= 'Z'; }

int dstar_valid_reflector(const char* n) {
    if (!n || strlen(n) != 6) return 0;
    if (!(strncmp(n, "XRF", 3) == 0 || strncmp(n, "REF", 3) == 0 || strncmp(n, "DCS", 3) == 0 || strncmp(n, "XLX", 3) == 0)) return 0;
    for (int i = 3; i < 6; i++) if (!(isupper((unsigned char)n[i]) || isdigit((unsigned char)n[i]))) return 0;
    return 1;
}

int dstar_valid_callsign(const char* c) {
    if (!c) return 0;
    size_t n = strlen(c);
    if (n < 3 || n > 7) return 0;
    int digits = 0, letters = 0;
    for (size_t i = 0; i < n; i++) {
        if (isdigit((unsigned char)c[i])) digits++;
        else if (isupper((unsigned char)c[i])) letters++;
        else return 0;
    }
    return digits > 0 && letters > 0;
}

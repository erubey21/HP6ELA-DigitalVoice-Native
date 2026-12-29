/* SPDX-License-Identifier: GPL-3.0-or-later
 * Capa DMR: códigos de bloque, Link Control completo y embebido, EMB, sincronismos, ráfagas de voz, DMRD.
 * Véase dmr.h. Sin estado global salvo tablas constantes y tablas de síndromes que se calculan una vez (idempotente). */
#include "dvdmr/dmr.h"
#include <string.h>

/* ---------------------------------------------------------------- bits */
static int getb(const uint8_t* b, int i) { return (b[i >> 3] >> (7 - (i & 7))) & 1; }
static void setb(uint8_t* b, int i, int v) {
    if (v) b[i >> 3] |= (uint8_t)(0x80u >> (i & 7)); else b[i >> 3] &= (uint8_t)~(0x80u >> (i & 7));
}
static int popc32(uint32_t x) { int n = 0; while (x) { x &= x - 1; n++; } return n; }

/* ---------------------------------------------------------------- Golay (20,8) y QR (16,7) */
/* Bases (palabra para cada bit de información), obtenidas de las tablas ENCODING_TABLE_2087/1676 de MMDVMHost. */
static const uint16_t GOLAY_BASIS[8] = {0xB08E, 0xE093, 0x70A9, 0x60DC, 0x7036, 0xD06C, 0x90D9, 0xA03D};
static const uint16_t QR_BASIS[7] = {0x0273, 0x04E5, 0x09C9, 0x11E2, 0x21B7, 0x411E, 0x804F};

uint32_t dmr_golay2087_encode(uint8_t v) {
    uint16_t ck = 0;
    for (int i = 0; i < 8; i++) if (v >> i & 1) ck ^= GOLAY_BASIS[i];
    /* bytes de MMDVMHost: [v][ck & 0xFF][ck >> 8], de los que se usan 20 bits */
    return ((uint32_t)v << 12) | ((uint32_t)(ck & 0xFF) << 4) | ((uint32_t)(ck >> 12) & 0x0F);
}
int dmr_golay2087_decode(uint32_t w, uint8_t* v) {
    int best = 99; uint8_t bv = 0;
    for (int c = 0; c < 256; c++) {
        int d = popc32((dmr_golay2087_encode((uint8_t)c) ^ w) & 0xFFFFF);
        if (d < best) { best = d; bv = (uint8_t)c; if (!d) break; }
    }
    if (best > 3) return -1;
    if (v) *v = bv;
    return best;
}
uint16_t dmr_qr1676_encode(uint8_t v7) {
    uint16_t w = 0;
    for (int i = 0; i < 7; i++) if (v7 >> i & 1) w ^= QR_BASIS[i];
    return w;
}
int dmr_qr1676_decode(uint16_t w, uint8_t* v7) {
    int best = 99; uint8_t bv = 0;
    for (int c = 0; c < 128; c++) {
        int d = popc32((uint32_t)(dmr_qr1676_encode((uint8_t)c) ^ w));
        if (d < best) { best = d; bv = (uint8_t)c; if (!d) break; }
    }
    if (best > 2) return -1;
    if (v7) *v7 = bv;
    return best;
}

/* ---------------------------------------------------------------- Hamming */
static void ham15113(uint8_t* d) {
    d[11] = d[0] ^ d[1] ^ d[2] ^ d[3] ^ d[5] ^ d[7] ^ d[8];
    d[12] = d[1] ^ d[2] ^ d[3] ^ d[4] ^ d[6] ^ d[8] ^ d[9];
    d[13] = d[2] ^ d[3] ^ d[4] ^ d[5] ^ d[7] ^ d[9] ^ d[10];
    d[14] = d[0] ^ d[1] ^ d[2] ^ d[4] ^ d[6] ^ d[7] ^ d[10];
}
static void ham1393(uint8_t* d) {
    d[9] = d[0] ^ d[1] ^ d[3] ^ d[5] ^ d[6];
    d[10] = d[0] ^ d[1] ^ d[2] ^ d[4] ^ d[6] ^ d[7];
    d[11] = d[0] ^ d[1] ^ d[2] ^ d[3] ^ d[5] ^ d[7] ^ d[8];
    d[12] = d[0] ^ d[2] ^ d[4] ^ d[5] ^ d[8];
}
static void ham16114(uint8_t* d) {
    ham15113(d);
    d[15] = d[0] ^ d[2] ^ d[5] ^ d[6] ^ d[8] ^ d[9] ^ d[10];
}
/* Corrige un error en una palabra de longitud n con k bits de datos: prueba cada posición (n ≤ 16). */
static int ham_fix(uint8_t* d, int n, void (*enc)(uint8_t*)) {
    uint8_t t[16]; memcpy(t, d, (size_t)n); enc(t);
    if (!memcmp(t, d, (size_t)n)) return 0;
    for (int i = 0; i < n; i++) {
        memcpy(t, d, (size_t)n); t[i] ^= 1;
        uint8_t u[16]; memcpy(u, t, (size_t)n); enc(u);
        if (!memcmp(u, t, (size_t)n)) { d[i] ^= 1; return 1; }
    }
    return -1;
}

/* ---------------------------------------------------------------- BPTC (196,96) */
static const int BPTC_DATA_START[9] = {4, 16, 31, 46, 61, 76, 91, 106, 121};
static const int BPTC_DATA_END[9]   = {11, 26, 41, 56, 71, 86, 101, 116, 131};

void dmr_bptc19696_encode(const uint8_t in12[12], uint8_t out196[196]) {
    uint8_t m[196]; memset(m, 0, sizeof m);
    int p = 0;
    for (int r = 0; r < 9; r++) for (int a = BPTC_DATA_START[r]; a <= BPTC_DATA_END[r]; a++, p++) m[a] = (uint8_t)getb(in12, p);
    for (int r = 0; r < 9; r++) ham15113(m + r * 15 + 1);
    for (int c = 0; c < 15; c++) {
        uint8_t col[13];
        for (int a = 0; a < 13; a++) col[a] = m[c + 1 + a * 15];
        ham1393(col);
        for (int a = 0; a < 13; a++) m[c + 1 + a * 15] = col[a];
    }
    for (int a = 0; a < 196; a++) out196[(a * 181) % 196] = m[a];
}

int dmr_bptc19696_decode(const uint8_t in196[196], uint8_t out12[12]) {
    uint8_t m[196];
    for (int a = 0; a < 196; a++) m[a] = in196[(a * 181) % 196] & 1;
    int fixed = 0, bad = 0;
    for (int pass = 0; pass < 5; pass++) {
        int changed = 0; bad = 0;
        for (int c = 0; c < 15; c++) {
            uint8_t col[13];
            for (int a = 0; a < 13; a++) col[a] = m[c + 1 + a * 15];
            int r = ham_fix(col, 13, ham1393);
            if (r > 0) { changed++; for (int a = 0; a < 13; a++) m[c + 1 + a * 15] = col[a]; } else if (r < 0) bad++;
        }
        for (int r = 0; r < 9; r++) {
            int x = ham_fix(m + r * 15 + 1, 15, ham15113);
            if (x > 0) changed++; else if (x < 0) bad++;
        }
        fixed += changed;
        if (!changed) break;
    }
    memset(out12, 0, 12);
    int p = 0;
    for (int r = 0; r < 9; r++) for (int a = BPTC_DATA_START[r]; a <= BPTC_DATA_END[r]; a++, p++) setb(out12, p, m[a]);
    return bad ? -1 : fixed;
}

/* ---------------------------------------------------------------- RS (12,9) sobre GF(256), polinomio 0x11D */
static uint8_t gmul(uint8_t a, uint8_t b) {
    uint8_t r = 0;
    while (b) { if (b & 1) r ^= a; uint8_t h = a & 0x80; a = (uint8_t)(a << 1); if (h) a ^= 0x1D; b >>= 1; }
    return r;
}
/* g(x) = (x+α)(x+α²)(x+α³) = x³ + 14x² + 56x + 64 */
static const uint8_t RS_POLY[3] = {64, 56, 14};
void dmr_rs129_parity(const uint8_t d[9], uint8_t out[3]) {
    uint8_t p[3] = {0, 0, 0};
    for (int i = 0; i < 9; i++) {
        uint8_t fb = d[i] ^ p[2];
        p[2] = p[1] ^ gmul(RS_POLY[2], fb);
        p[1] = p[0] ^ gmul(RS_POLY[1], fb);
        p[0] = gmul(RS_POLY[0], fb);
    }
    out[0] = p[2]; out[1] = p[1]; out[2] = p[0];   /* grado alto primero, como en la palabra transmitida */
}

uint8_t dmr_csum5(const uint8_t lc9[9]) {
    unsigned s = 0; for (int i = 0; i < 9; i++) s += lc9[i];
    return (uint8_t)(s % 31u);
}

/* ---------------------------------------------------------------- LC */
void dmr_lc_pack(const dmr_lc* lc, uint8_t o[9]) {
    o[0] = lc->flco; o[1] = lc->fid; o[2] = lc->options;
    o[3] = (uint8_t)(lc->dst >> 16); o[4] = (uint8_t)(lc->dst >> 8); o[5] = (uint8_t)lc->dst;
    o[6] = (uint8_t)(lc->src >> 16); o[7] = (uint8_t)(lc->src >> 8); o[8] = (uint8_t)lc->src;
}
void dmr_lc_unpack(const uint8_t i[9], dmr_lc* lc) {
    lc->flco = i[0] & 0x3F; lc->fid = i[1]; lc->options = i[2];
    lc->dst = (uint32_t)i[3] << 16 | (uint32_t)i[4] << 8 | i[5];
    lc->src = (uint32_t)i[6] << 16 | (uint32_t)i[7] << 8 | i[8];
}

static const uint8_t SYNC_BS_VOICE[6] = {0x75, 0x5F, 0xD7, 0xDF, 0x75, 0xF7};
static const uint8_t SYNC_BS_DATA[6]  = {0xDF, 0xF5, 0x7D, 0x75, 0xDF, 0x5D};

void dmr_sync_put(int type, uint8_t burst[33]) {
    const uint8_t* s = type == DMR_SYNC_BS_VOICE ? SYNC_BS_VOICE : SYNC_BS_DATA;
    for (int i = 0; i < 48; i++) setb(burst, 108 + i, getb(s, i));
}
int dmr_sync_type(const uint8_t burst[33]) {
    int dv = 0, dd = 0;
    for (int i = 0; i < 48; i++) { int b = getb(burst, 108 + i); dv += b != getb(SYNC_BS_VOICE, i); dd += b != getb(SYNC_BS_DATA, i); }
    if (dv <= 4) return DMR_SYNC_BS_VOICE;
    if (dd <= 4) return DMR_SYNC_BS_DATA;
    return DMR_SYNC_NONE;
}

static const uint8_t MASK_HEADER[3] = {0x96, 0x96, 0x96};
static const uint8_t MASK_TERMINATOR[3] = {0x99, 0x99, 0x99};

void dmr_lc_encode_full(const uint8_t lc9[9], int dtype, uint8_t cc, uint8_t burst[33]) {
    uint8_t d12[12]; memcpy(d12, lc9, 9);
    dmr_rs129_parity(lc9, d12 + 9);
    const uint8_t* mk = dtype == DMR_DT_TERMINATOR_WITH_LC ? MASK_TERMINATOR : MASK_HEADER;
    for (int i = 0; i < 3; i++) d12[9 + i] ^= mk[i];
    uint8_t info[196]; dmr_bptc19696_encode(d12, info);
    memset(burst, 0, 33);
    for (int i = 0; i < 98; i++) setb(burst, i, info[i]);
    for (int i = 0; i < 98; i++) setb(burst, 166 + i, info[98 + i]);
    uint32_t st = dmr_golay2087_encode((uint8_t)((cc & 0x0F) << 4 | (dtype & 0x0F)));
    for (int i = 0; i < 10; i++) setb(burst, 98 + i, (int)(st >> (19 - i) & 1));
    for (int i = 0; i < 10; i++) setb(burst, 156 + i, (int)(st >> (9 - i) & 1));
    dmr_sync_put(DMR_SYNC_BS_DATA, burst);
}

int dmr_lc_decode_full(const uint8_t burst[33], uint8_t lc9[9], int* dtype, uint8_t* cc, int* corrected) {
    uint32_t st = 0;
    for (int i = 0; i < 10; i++) st = st << 1 | (uint32_t)getb(burst, 98 + i);
    for (int i = 0; i < 10; i++) st = st << 1 | (uint32_t)getb(burst, 156 + i);
    uint8_t v = 0;
    int ge = dmr_golay2087_decode(st, &v);
    if (ge < 0) return -1;
    int dt = v & 0x0F;
    if (dtype) *dtype = dt;
    if (cc) *cc = v >> 4;
    uint8_t info[196];
    for (int i = 0; i < 98; i++) info[i] = (uint8_t)getb(burst, i);
    for (int i = 0; i < 98; i++) info[98 + i] = (uint8_t)getb(burst, 166 + i);
    uint8_t d12[12];
    int be = dmr_bptc19696_decode(info, d12);
    const uint8_t* mk = dt == DMR_DT_TERMINATOR_WITH_LC ? MASK_TERMINATOR : MASK_HEADER;
    for (int i = 0; i < 3; i++) d12[9 + i] ^= mk[i];
    uint8_t par[3]; dmr_rs129_parity(d12, par);
    if (corrected) *corrected = (be > 0 ? be : 0) + ge;
    memcpy(lc9, d12, 9);
    return memcmp(par, d12 + 9, 3) == 0 ? 0 : -1;
}

/* ---------------------------------------------------------------- LC embebido */
static void emb_raw(const uint8_t lc9[9], uint8_t raw[128]) {
    memset(raw, 0, 128);
    static const int start[7] = {0, 16, 32, 48, 64, 80, 96}, len[7] = {11, 11, 10, 10, 10, 10, 10};
    int b = 0;
    for (int r = 0; r < 7; r++) for (int a = 0; a < len[r]; a++, b++) raw[start[r] + a] = (uint8_t)getb(lc9, b);
    uint8_t cs = dmr_csum5(lc9);
    raw[42] = cs >> 4 & 1; raw[58] = cs >> 3 & 1; raw[74] = cs >> 2 & 1; raw[90] = cs >> 1 & 1; raw[106] = cs & 1;
    for (int a = 0; a < 112; a += 16) ham16114(raw + a);
    for (int a = 0; a < 16; a++) raw[112 + a] = raw[a] ^ raw[a + 16] ^ raw[a + 32] ^ raw[a + 48] ^ raw[a + 64] ^ raw[a + 80] ^ raw[a + 96];
}
void dmr_emb_lc_encode(const uint8_t lc9[9], uint8_t frags[4][4]) {
    uint8_t raw[128]; emb_raw(lc9, raw);
    uint8_t data[16]; memset(data, 0, sizeof data);
    int b = 0;
    for (int a = 0; a < 128; a++) { setb(data, a, raw[b]); b += 16; if (b > 127) b -= 127; }
    for (int f = 0; f < 4; f++) memcpy(frags[f], data + 4 * f, 4);
}
int dmr_emb_lc_decode(const uint8_t frags[4][4], uint8_t lc9[9]) {
    uint8_t data[16]; for (int f = 0; f < 4; f++) memcpy(data + 4 * f, frags[f], 4);
    uint8_t raw[128]; int b = 0;
    for (int a = 0; a < 128; a++) { raw[b] = (uint8_t)getb(data, a); b += 16; if (b > 127) b -= 127; }
    for (int a = 0; a < 112; a += 16) if (ham_fix(raw + a, 16, ham16114) < 0) return -1;
    /* Fila de paridad de columnas: un único bit discrepante es un error en esa fila (los datos ya están bien). */
    int bad_cols = 0;
    for (int a = 0; a < 16; a++)
        bad_cols += (raw[a] ^ raw[a + 16] ^ raw[a + 32] ^ raw[a + 48] ^ raw[a + 64] ^ raw[a + 80] ^ raw[a + 96]) != raw[112 + a];
    if (bad_cols > 1) return -1;
    static const int start[7] = {0, 16, 32, 48, 64, 80, 96}, len[7] = {11, 11, 10, 10, 10, 10, 10};
    memset(lc9, 0, 9);
    int p = 0;
    for (int r = 0; r < 7; r++) for (int a = 0; a < len[r]; a++, p++) setb(lc9, p, raw[start[r] + a]);
    uint8_t cs = (uint8_t)(raw[42] << 4 | raw[58] << 3 | raw[74] << 2 | raw[90] << 1 | raw[106]);
    return cs == dmr_csum5(lc9) ? 0 : -1;
}

/* ---------------------------------------------------------------- EMB */
void dmr_emb_put(uint8_t cc, int pi, int lcss, uint8_t burst[33]) {
    uint16_t w = dmr_qr1676_encode((uint8_t)((cc & 0x0F) << 3 | (pi ? 4 : 0) | (lcss & 3)));
    for (int i = 0; i < 8; i++) setb(burst, 108 + i, w >> (15 - i) & 1);
    for (int i = 0; i < 8; i++) setb(burst, 148 + i, w >> (7 - i) & 1);
}
int dmr_emb_get(const uint8_t burst[33], uint8_t* cc, int* pi, int* lcss) {
    uint16_t w = 0;
    for (int i = 0; i < 8; i++) w = (uint16_t)(w << 1 | getb(burst, 108 + i));
    for (int i = 0; i < 8; i++) w = (uint16_t)(w << 1 | getb(burst, 148 + i));
    uint8_t v;
    int e = dmr_qr1676_decode(w, &v);
    if (e < 0) return -1;
    if (cc) *cc = v >> 3;
    if (pi) *pi = v >> 2 & 1;
    if (lcss) *lcss = v & 3;
    return e;
}

/* ---------------------------------------------------------------- voz */
static const uint8_t TAB_A[24] = {0, 4, 8, 12, 16, 20, 24, 28, 32, 36, 40, 44, 48, 52, 56, 60, 64, 68, 1, 5, 9, 13, 17, 21};
static const uint8_t TAB_B[23] = {25, 29, 33, 37, 41, 45, 49, 53, 57, 61, 65, 69, 2, 6, 10, 14, 18, 22, 26, 30, 34, 38, 42};
static const uint8_t TAB_C[25] = {46, 50, 54, 58, 62, 66, 70, 3, 7, 11, 15, 19, 23, 27, 31, 35, 39, 43, 47, 51, 55, 59, 63, 67, 71};

static int ambe_pos(int frame, int k) {
    int p = k < 24 ? TAB_A[k] : k < 47 ? TAB_B[k - 24] : TAB_C[k - 47];
    if (frame == 1) { p += 72; if (p >= 108) p += 48; }
    else if (frame == 2) p += 192;
    return p;
}

void dmr_burst_build_voice(const uint8_t fec[3][9], int n, uint8_t cc, const uint8_t frag[4], uint8_t burst[33]) {
    memset(burst, 0, 33);
    for (int f = 0; f < 3; f++) for (int k = 0; k < 72; k++) setb(burst, ambe_pos(f, k), getb(fec[f], k));
    if (n == 0) { dmr_sync_put(DMR_SYNC_BS_VOICE, burst); return; }
    static const int lcss_for[6] = {0, 1, 3, 3, 2, 0};
    dmr_emb_put(cc, 0, n >= 1 && n <= 4 ? lcss_for[n] : 0, burst);
    if (frag && n >= 1 && n <= 4) for (int i = 0; i < 32; i++) setb(burst, 116 + i, getb(frag, i));
}
void dmr_burst_parse_voice(const uint8_t burst[33], uint8_t fec[3][9]) {
    memset(fec, 0, 27);
    for (int f = 0; f < 3; f++) for (int k = 0; k < 72; k++) setb(fec[f], k, getb(burst, ambe_pos(f, k)));
}
void dmr_burst_get_embedded(const uint8_t burst[33], uint8_t frag[4]) {
    memset(frag, 0, 4);
    for (int i = 0; i < 32; i++) setb(frag, i, getb(burst, 116 + i));
}

/* ---------------------------------------------------------------- DMRD */
static uint32_t rd24(const uint8_t* p) { return (uint32_t)p[0] << 16 | (uint32_t)p[1] << 8 | p[2]; }
static uint32_t rd32(const uint8_t* p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static void wr24(uint8_t* p, uint32_t v) { p[0] = (uint8_t)(v >> 16); p[1] = (uint8_t)(v >> 8); p[2] = (uint8_t)v; }
static void wr32(uint8_t* p, uint32_t v) { p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16); p[2] = (uint8_t)(v >> 8); p[3] = (uint8_t)v; }

int dmrd_parse(const uint8_t* p, size_t n, dmrd_packet* o) {
    if (!p || !o || n < DMRD_MIN_BYTES || n > 64 || memcmp(p, "DMRD", 4) != 0) return -1;
    memset(o, 0, sizeof *o);
    o->seq = p[4]; o->src = rd24(p + 5); o->dst = rd24(p + 8); o->repeater = rd32(p + 11);
    uint8_t f = p[15];
    o->slot = f & 0x80 ? 2 : 1;
    o->private_call = (f & 0x40) != 0;
    int ft = (f >> 4) & 3;
    if (ft == 3) return -1;
    o->frame_type = ft == 1 ? DMRD_FT_VOICE_SYNC : ft == 2 ? DMRD_FT_DATA_SYNC : DMRD_FT_VOICE;
    o->dtype_or_n = f & 0x0F;
    o->stream = rd32(p + 16);
    memcpy(o->burst, p + 20, 33);
    o->ber = n >= 54 ? p[53] : -1;
    o->rssi = n >= 55 ? p[54] : -1;
    return 0;
}
size_t dmrd_build(const dmrd_packet* in, uint8_t o[DMRD_BYTES]) {
    memcpy(o, "DMRD", 4);
    o[4] = in->seq; wr24(o + 5, in->src); wr24(o + 8, in->dst); wr32(o + 11, in->repeater);
    uint8_t f = (uint8_t)((in->slot == 2 ? 0x80 : 0) | (in->private_call ? 0x40 : 0));
    if (in->frame_type == DMRD_FT_VOICE_SYNC) f |= 0x10;
    else if (in->frame_type == DMRD_FT_DATA_SYNC) f |= (uint8_t)(0x20 | (in->dtype_or_n & 0x0F));
    else f |= (uint8_t)(in->dtype_or_n & 0x0F);
    o[15] = f;
    wr32(o + 16, in->stream);
    memcpy(o + 20, in->burst, 33);
    o[53] = (uint8_t)(in->ber < 0 ? 0 : in->ber);
    o[54] = (uint8_t)(in->rssi < 0 ? 0 : in->rssi);
    return DMRD_BYTES;
}

/* ---------------------------------------------------------------- flujo TX */
void dmr_tx_begin(dmr_tx_stream* s, const dmr_lc* lc, uint8_t cc, int slot, uint32_t repeater, uint32_t stream) {
    memset(s, 0, sizeof *s);
    s->lc = *lc; dmr_lc_pack(lc, s->lc9); dmr_emb_lc_encode(s->lc9, s->frags);
    s->cc = cc & 0x0F; s->slot = slot == 1 ? 1 : 2; s->repeater = repeater; s->stream = stream;
}
static size_t tx_pkt(dmr_tx_stream* s, int ft, int dn, const uint8_t burst[33], uint8_t out[DMRD_BYTES]) {
    dmrd_packet p; memset(&p, 0, sizeof p);
    p.seq = s->seq++; p.src = s->lc.src; p.dst = s->lc.dst; p.repeater = s->repeater; p.slot = s->slot;
    p.private_call = s->lc.flco == DMR_FLCO_PRIVATE; p.frame_type = ft; p.dtype_or_n = dn; p.stream = s->stream;
    memcpy(p.burst, burst, 33); p.ber = 0; p.rssi = 0;
    s->bursts++;
    return dmrd_build(&p, out);
}
size_t dmr_tx_header(dmr_tx_stream* s, uint8_t out[DMRD_BYTES]) {
    uint8_t b[33]; dmr_lc_encode_full(s->lc9, DMR_DT_VOICE_LC_HEADER, s->cc, b);
    s->n = 0;
    return tx_pkt(s, DMRD_FT_DATA_SYNC, DMR_DT_VOICE_LC_HEADER, b, out);
}
size_t dmr_tx_voice(dmr_tx_stream* s, const uint8_t fec[3][9], uint8_t out[DMRD_BYTES]) {
    uint8_t b[33];
    int n = s->n;
    dmr_burst_build_voice(fec, n, s->cc, n >= 1 && n <= 4 ? s->frags[n - 1] : NULL, b);
    s->n = (n + 1) % 6;
    return tx_pkt(s, n == 0 ? DMRD_FT_VOICE_SYNC : DMRD_FT_VOICE, n, b, out);
}
size_t dmr_tx_terminator(dmr_tx_stream* s, uint8_t out[DMRD_BYTES]) {
    uint8_t b[33]; dmr_lc_encode_full(s->lc9, DMR_DT_TERMINATOR_WITH_LC, s->cc, b);
    return tx_pkt(s, DMRD_FT_DATA_SYNC, DMR_DT_TERMINATOR_WITH_LC, b, out);
}

/* ---------------------------------------------------------------- RX */
int dmr_rx_track_packet(dmr_rx_track* t, uint32_t stream, uint8_t seq) {
    if (!t->active || t->stream != stream) {
        t->active = 1; t->stream = stream; t->last_seq = seq; t->received = 1; t->lost = 0; t->duplicates = 0; t->late = 0;
        return 0;
    }
    uint8_t d = (uint8_t)(seq - t->last_seq);
    if (d == 0) { t->duplicates++; return -1; }
    if (d > 128) { t->late++; return -1; }
    int missing = d - 1;
    t->lost += (uint32_t)missing; t->received++; t->last_seq = seq;
    return missing > 12 ? 12 : missing;
}

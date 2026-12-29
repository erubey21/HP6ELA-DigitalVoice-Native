/*
 * HP6ELA Digital Voice Native — núcleo YSF DN (fase E). Véase include/dvysf/ysf.h.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include "dvysf/ysf.h"
#include "dvcodec/dv_vocoder.h"

#include <ctype.h>
#include <stdio.h>
#include <string.h>

/* ---------------------------------------------------------------- bits (MSB primero) */
static inline int rb(const uint8_t* p, unsigned i) { return (p[i >> 3] >> (7 - (i & 7))) & 1; }
static inline void wb(uint8_t* p, unsigned i, int b) {
    uint8_t m = (uint8_t)(0x80u >> (i & 7));
    if (b) p[i >> 3] |= m; else p[i >> 3] &= (uint8_t)~m;
}

static const uint8_t SYNC[YSF_SYNC_BYTES] = {0xD4, 0x71, 0xC9, 0x63, 0x4D};
static const uint8_t WHITEN[20] = {0x93, 0xD7, 0x51, 0x21, 0x9C, 0x2F, 0x6C, 0xD0, 0xEF, 0x0F,
                                   0xF8, 0x3D, 0xF1, 0x73, 0x20, 0x94, 0xED, 0x1E, 0x7C, 0xD8};
/* Posiciones de los bits de c0 / c1 / c2+c3 dentro de una trama AMBE de 72 bits en disposición DMR (V/D modo 1). */
static const uint8_t AMBE_A[24] = {0, 4, 8, 12, 16, 20, 24, 28, 32, 36, 40, 44, 48, 52, 56, 60, 64, 68, 1, 5, 9, 13, 17, 21};
static const uint8_t AMBE_B[23] = {25, 29, 33, 37, 41, 45, 49, 53, 57, 61, 65, 69, 2, 6, 10, 14, 18, 22, 26, 30, 34, 38, 42};
static const uint8_t AMBE_C[25] = {46, 50, 54, 58, 62, 66, 70, 3, 7, 11, 15, 19, 23, 27, 31, 35, 39, 43, 47, 51, 55, 59, 63, 67, 71};

/* Entrelazados: dibits en «columnas» de 40 bits (FICH 5×20, CSD 9×20) y bits 26×4 (VCH). */
static inline unsigned il_dibit(unsigned i, unsigned cols) { return (i % cols) * 40u + (i / cols) * 2u; }
static inline unsigned il_26_4(unsigned i) { return (i % 26u) * 4u + i / 26u; }

/* ---------------------------------------------------------------- CRC-16 CCITT (x^16+x^12+x^5+1, inicial 0, invertida) */
static uint16_t crc16(const uint8_t* b, size_t n) {
    uint16_t c = 0;
    for (size_t i = 0; i < n; i++) {
        c ^= (uint16_t)((uint16_t)b[i] << 8);
        for (int k = 0; k < 8; k++) c = (c & 0x8000u) ? (uint16_t)((c << 1) ^ 0x1021u) : (uint16_t)(c << 1);
    }
    return (uint16_t)~c;
}
void ysf_crc16_add(uint8_t* buf, size_t len) {
    if (len < 3) return;
    uint16_t c = crc16(buf, len - 2);
    buf[len - 2] = (uint8_t)(c >> 8);
    buf[len - 1] = (uint8_t)c;
}
int ysf_crc16_check(const uint8_t* buf, size_t len) {
    if (len < 3) return 0;
    uint16_t c = crc16(buf, len - 2);
    return buf[len - 2] == (uint8_t)(c >> 8) && buf[len - 1] == (uint8_t)c;
}

/* ---------------------------------------------------------------- Golay (23,12) / (24,12), g(x) = 0xC75 */
uint32_t ysf_golay23127_encode(uint32_t data12) {
    data12 &= 0xFFFu;
    uint32_t r = data12 << 11;
    for (int i = 22; i >= 11; i--)
        if (r & (1u << i)) r ^= 0xC75u << (i - 11);
    return (data12 << 11) | (r & 0x7FFu);
}
uint32_t ysf_golay24128_encode(uint32_t data12) {
    uint32_t c = ysf_golay23127_encode(data12);
    uint32_t p = 0;
    for (uint32_t x = c; x; x &= x - 1) p ^= 1;
    return (c << 1) | p;
}
static int popc(uint32_t x) { int n = 0; for (; x; x &= x - 1) n++; return n; }
int ysf_golay24128_decode(uint32_t code24, uint32_t* data12) {
    code24 &= 0xFFFFFFu;
    int best = 99; uint32_t bestd = 0;
    for (uint32_t d = 0; d < 4096; d++) {
        int dist = popc(ysf_golay24128_encode(d) ^ code24);
        if (dist < best) { best = dist; bestd = d; if (dist == 0) break; }
    }
    if (best > 3) return -1;
    if (data12) *data12 = bestd;
    return best;
}

/* Aleatorización de c1 en AMBE+2 (la de mbelib/MMDVM): semilla 16·c0, congruencial 173·x + 13849 mod 2^16. */
uint32_t ysf_ambe_prng(uint32_t a12) {
    uint32_t p = 16u * (a12 & 0xFFFu), v = 0;
    for (int i = 0; i < 24; i++) {
        p = (173u * p + 13849u) % 65536u;
        v = (v << 1) | (p >> 15);
    }
    return (v >> 1) & 0x7FFFFFu;    /* los 23 bits que se aplican a c1 */
}

/* ---------------------------------------------------------------- convolucional K=5, r=1/2 */
void ysf_conv_encode(const uint8_t* in, uint8_t* out, unsigned nbits) {
    int d1 = 0, d2 = 0, d3 = 0, d4 = 0;
    unsigned k = 0;
    for (unsigned i = 0; i < nbits; i++) {
        int d = rb(in, i);
        int g1 = d ^ d3 ^ d4;
        int g2 = d ^ d1 ^ d2 ^ d4;
        d4 = d3; d3 = d2; d2 = d1; d1 = d;
        wb(out, k++, g1);
        wb(out, k++, g2);
    }
}

/* Estado = d1·8 + d2·4 + d3·2 + d4. Viterbi de decisión dura; la cola de 4 ceros lleva el codificador al estado 0. */
#define YSF_VIT_MAX 200
unsigned ysf_viterbi_decode(const uint8_t* in, unsigned npairs, uint8_t* out, unsigned nbits) {
    if (npairs > YSF_VIT_MAX) npairs = YSF_VIT_MAX;
    if (nbits > npairs) nbits = npairs;
    unsigned metric[16], next[16];
    static const unsigned INF = 1u << 20;
    uint8_t prev[YSF_VIT_MAX][16];
    for (int s = 0; s < 16; s++) metric[s] = s == 0 ? 0 : INF;
    for (unsigned t = 0; t < npairs; t++) {
        int r0 = rb(in, 2 * t), r1 = rb(in, 2 * t + 1);
        for (int s = 0; s < 16; s++) next[s] = INF;
        for (int s = 0; s < 16; s++) {
            if (metric[s] >= INF) continue;
            int d1 = (s >> 3) & 1, d2 = (s >> 2) & 1, d3 = (s >> 1) & 1, d4 = s & 1;
            for (int d = 0; d <= 1; d++) {
                int g1 = d ^ d3 ^ d4, g2 = d ^ d1 ^ d2 ^ d4;
                unsigned m = metric[s] + (unsigned)((g1 != r0) + (g2 != r1));
                int ns = (d << 3) | (d1 << 2) | (d2 << 1) | d3;
                if (m < next[ns]) { next[ns] = m; prev[t][ns] = (uint8_t)s; }
            }
        }
        memcpy(metric, next, sizeof metric);
    }
    /* Desde el estado 0 (cola de ceros); si no fuera alcanzable, desde el mejor. */
    int s = 0;
    if (metric[0] >= INF) { unsigned b = INF; for (int i = 0; i < 16; i++) if (metric[i] < b) { b = metric[i]; s = i; } }
    unsigned final = metric[s];
    uint8_t bits[YSF_VIT_MAX];
    for (int t = (int)npairs - 1; t >= 0; t--) {
        bits[t] = (uint8_t)((s >> 3) & 1);   /* el bit de entrada de este paso es el d1 del estado de llegada */
        s = prev[t][s];
    }
    memset(out, 0, (nbits + 7) / 8);
    for (unsigned i = 0; i < nbits; i++) wb(out, i, bits[i]);
    return final;
}

/* ---------------------------------------------------------------- sincronismo y FICH */
void ysf_sync_put(uint8_t frame[YSF_FRAME_BYTES]) { memcpy(frame, SYNC, YSF_SYNC_BYTES); }
int ysf_sync_check(const uint8_t frame[YSF_FRAME_BYTES]) {
    int e = 0;
    for (int i = 0; i < YSF_SYNC_BYTES; i++) e += popc((uint32_t)(frame[i] ^ SYNC[i]));
    return e;
}

void ysf_fich_default_dn(ysf_fich* f, uint8_t fi, uint8_t fn, uint8_t dgid) {
    memset(f, 0, sizeof *f);
    f->fi = fi; f->cs = 2; f->cm = 0; f->fn = fn; f->ft = 6; f->mr = 0; f->voip = 0; f->dt = YSF_DT_VD_MODE2; f->sq = dgid & 0x7F;
}

static void fich_pack(const ysf_fich* f, uint8_t b[6]) {
    b[0] = (uint8_t)(((f->fi & 3) << 6) | ((f->cs & 3) << 4) | ((f->cm & 3) << 2) | (f->bn & 3));
    b[1] = (uint8_t)(((f->bt & 3) << 6) | ((f->fn & 7) << 3) | (f->ft & 7));
    b[2] = (uint8_t)(((f->dev & 1) << 6) | ((f->mr & 7) << 3) | ((f->voip & 1) << 2) | (f->dt & 3));
    b[3] = (uint8_t)(((f->sql & 1) << 7) | (f->sq & 0x7F));
    ysf_crc16_add(b, 6);
}

void ysf_fich_encode(const ysf_fich* f, uint8_t frame[YSF_FRAME_BYTES]) {
    uint8_t b[6];
    fich_pack(f, b);
    uint32_t w[4] = {
        ((uint32_t)b[0] << 4) | (b[1] >> 4), ((uint32_t)(b[1] & 0x0F) << 8) | b[2],
        ((uint32_t)b[3] << 4) | (b[4] >> 4), ((uint32_t)(b[4] & 0x0F) << 8) | b[5]};
    uint8_t conv[13] = {0};
    for (int i = 0; i < 4; i++) {
        uint32_t c = ysf_golay24128_encode(w[i]);
        conv[3 * i] = (uint8_t)(c >> 16); conv[3 * i + 1] = (uint8_t)(c >> 8); conv[3 * i + 2] = (uint8_t)c;
    }
    uint8_t enc[25];
    ysf_conv_encode(conv, enc, 100);
    uint8_t* p = frame + YSF_SYNC_BYTES;
    for (unsigned i = 0, j = 0; i < 100; i++) {
        unsigned n = il_dibit(i, 5);
        wb(p, n, rb(enc, j++));
        wb(p, n + 1, rb(enc, j++));
    }
}

int ysf_fich_decode(const uint8_t frame[YSF_FRAME_BYTES], ysf_fich* f) {
    const uint8_t* p = frame + YSF_SYNC_BYTES;
    uint8_t lin[25] = {0};
    for (unsigned i = 0, j = 0; i < 100; i++) {
        unsigned n = il_dibit(i, 5);
        wb(lin, j++, rb(p, n));
        wb(lin, j++, rb(p, n + 1));
    }
    uint8_t dec[13];
    ysf_viterbi_decode(lin, 100, dec, 96);
    uint32_t d[4];
    for (int i = 0; i < 4; i++) {
        uint32_t c = ((uint32_t)dec[3 * i] << 16) | ((uint32_t)dec[3 * i + 1] << 8) | dec[3 * i + 2];
        if (ysf_golay24128_decode(c, &d[i]) < 0) return 0;
    }
    uint8_t b[6] = {(uint8_t)(d[0] >> 4), (uint8_t)(((d[0] & 0x0F) << 4) | (d[1] >> 8)), (uint8_t)d[1],
                    (uint8_t)(d[2] >> 4), (uint8_t)(((d[2] & 0x0F) << 4) | (d[3] >> 8)), (uint8_t)d[3]};
    if (!ysf_crc16_check(b, 6)) return 0;
    if (f) {
        f->fi = b[0] >> 6; f->cs = (b[0] >> 4) & 3; f->cm = (b[0] >> 2) & 3; f->bn = b[0] & 3;
        f->bt = b[1] >> 6; f->fn = (b[1] >> 3) & 7; f->ft = b[1] & 7;
        f->dev = (b[2] >> 6) & 1; f->mr = (b[2] >> 3) & 7; f->voip = (b[2] >> 2) & 1; f->dt = b[2] & 3;
        f->sql = b[3] >> 7; f->sq = b[3] & 0x7F;
    }
    return 1;
}

/* ---------------------------------------------------------------- bloques de datos convolucionales (CSD y DCH) */
/* Codifica n bytes de datos (con blanqueo de los primeros `whiten` bytes y CRC) y los reparte en la carga. */
static void dch_encode(uint8_t* payload, const uint8_t* data, unsigned nbytes, unsigned cols, unsigned chunk, unsigned off) {
    uint8_t buf[23] = {0};                  /* datos + CRC (2) + byte de cola */
    for (unsigned i = 0; i < nbytes; i++) buf[i] = data[i] ^ WHITEN[i];
    ysf_crc16_add(buf, nbytes + 2);
    unsigned nbits = (nbytes + 2) * 8 + 4;  /* + 4 bits de cola (ceros) */
    uint8_t conv[45] = {0}, il[45] = {0};
    ysf_conv_encode(buf, conv, nbits);
    for (unsigned i = 0, j = 0; i < nbits; i++) {
        unsigned n = il_dibit(i, cols);
        wb(il, n, rb(conv, j++));
        wb(il, n + 1, rb(conv, j++));
    }
    for (unsigned s = 0; s < 5; s++) memcpy(payload + s * 18 + off, il + s * chunk, chunk);
}
static int dch_decode(const uint8_t* payload, uint8_t* data, unsigned nbytes, unsigned cols, unsigned chunk, unsigned off) {
    uint8_t il[45] = {0}, lin[45] = {0};
    for (unsigned s = 0; s < 5; s++) memcpy(il + s * chunk, payload + s * 18 + off, chunk);
    unsigned npairs = (nbytes + 2) * 8 + 4;
    for (unsigned i = 0, j = 0; i < npairs; i++) {
        unsigned n = il_dibit(i, cols);
        wb(lin, j++, rb(il, n));
        wb(lin, j++, rb(il, n + 1));
    }
    uint8_t out[23] = {0};
    ysf_viterbi_decode(lin, npairs, out, (nbytes + 2) * 8);
    int ok = ysf_crc16_check(out, nbytes + 2);
    for (unsigned i = 0; i < nbytes; i++) data[i] = out[i] ^ WHITEN[i];
    return ok;
}

void ysf_csd_encode(uint8_t frame[YSF_FRAME_BYTES], const uint8_t csd1[20], const uint8_t csd2[20]) {
    uint8_t* pl = frame + YSF_SYNC_BYTES + YSF_FICH_BYTES;
    dch_encode(pl, csd1, 20, 9, 9, 0);
    dch_encode(pl, csd2, 20, 9, 9, 9);
}
int ysf_csd_decode(const uint8_t frame[YSF_FRAME_BYTES], uint8_t csd1[20], uint8_t csd2[20]) {
    const uint8_t* pl = frame + YSF_SYNC_BYTES + YSF_FICH_BYTES;
    uint8_t t1[20], t2[20];
    int v = 0;
    if (dch_decode(pl, t1, 20, 9, 9, 0)) v |= 1;
    if (dch_decode(pl, t2, 20, 9, 9, 9)) v |= 2;
    if (csd1) memcpy(csd1, t1, 20);
    if (csd2) memcpy(csd2, t2, 20);
    return v;
}

void ysf_vd2_dch_encode(uint8_t frame[YSF_FRAME_BYTES], const uint8_t dch[10]) {
    dch_encode(frame + YSF_SYNC_BYTES + YSF_FICH_BYTES, dch, 10, 5, 5, 0);
}
int ysf_vd2_dch_decode(const uint8_t frame[YSF_FRAME_BYTES], uint8_t dch[10]) {
    return dch_decode(frame + YSF_SYNC_BYTES + YSF_FICH_BYTES, dch, 10, 5, 5, 0);
}

/* ---------------------------------------------------------------- voz */
static uint32_t get_bits(const uint8_t* p, unsigned start, unsigned n) {
    uint32_t v = 0;
    for (unsigned i = 0; i < n; i++) v = (v << 1) | (uint32_t)rb(p, start + i);
    return v;
}
static void put_bits(uint8_t* p, unsigned start, unsigned n, uint32_t v) {
    for (unsigned i = 0; i < n; i++) wb(p, start + i, (int)((v >> (n - 1 - i)) & 1));
}

void ysf_vd2_vch_put(uint8_t frame[YSF_FRAME_BYTES], int idx, const uint8_t fec[YSF_AMBE_FEC_BYTES]) {
    if (idx < 0 || idx >= YSF_VCH_PER_FRAME) return;
    uint32_t a = get_bits(fec, 0, 24), b = get_bits(fec, 24, 23), c = get_bits(fec, 47, 25);
    uint32_t da = a >> 12;
    uint32_t db = (b ^ ysf_ambe_prng(da)) >> 11;
    uint8_t vch[13] = {0};
    for (unsigned i = 0; i < 12; i++) { int s = (int)((da >> (11 - i)) & 1); for (int k = 0; k < 3; k++) wb(vch, 3 * i + k, s); }
    for (unsigned i = 0; i < 12; i++) { int s = (int)((db >> (11 - i)) & 1); for (int k = 0; k < 3; k++) wb(vch, 3 * (i + 12) + k, s); }
    for (unsigned i = 0; i < 3; i++)  { int s = (int)((c >> (24 - i)) & 1);  for (int k = 0; k < 3; k++) wb(vch, 3 * (i + 24) + k, s); }
    for (unsigned i = 0; i < 22; i++) wb(vch, 81 + i, (int)((c >> (21 - i)) & 1));
    wb(vch, 103, 0);
    for (int i = 0; i < 13; i++) vch[i] ^= WHITEN[i];
    uint8_t* pl = frame + YSF_SYNC_BYTES + YSF_FICH_BYTES;
    unsigned off = 40u + (unsigned)idx * 144u;
    for (unsigned i = 0; i < 104; i++) wb(pl, off + il_26_4(i), rb(vch, i));
}

int ysf_vd2_vch_get(const uint8_t frame[YSF_FRAME_BYTES], int idx, uint8_t fec[YSF_AMBE_FEC_BYTES]) {
    if (idx < 0 || idx >= YSF_VCH_PER_FRAME) return -1;
    const uint8_t* pl = frame + YSF_SYNC_BYTES + YSF_FICH_BYTES;
    unsigned off = 40u + (unsigned)idx * 144u;
    uint8_t vch[13] = {0};
    for (unsigned i = 0; i < 104; i++) wb(vch, i, rb(pl, off + il_26_4(i)));
    for (int i = 0; i < 13; i++) vch[i] ^= WHITEN[i];
    int fixed = 0;
    uint32_t t = 0;   /* 27 bits por mayoría */
    for (unsigned i = 0; i < 27; i++) {
        int v = rb(vch, 3 * i) + rb(vch, 3 * i + 1) + rb(vch, 3 * i + 2);
        if (v == 1 || v == 2) fixed++;
        t = (t << 1) | (uint32_t)(v >= 2);
    }
    uint32_t da = (t >> 15) & 0xFFFu, db = (t >> 3) & 0xFFFu;
    uint32_t c = ((t & 7u) << 22) | get_bits(vch, 81, 22);
    uint32_t a = ysf_golay24128_encode(da);
    uint32_t b = ysf_golay23127_encode(db) ^ ysf_ambe_prng(da);
    memset(fec, 0, YSF_AMBE_FEC_BYTES);
    put_bits(fec, 0, 24, a);
    put_bits(fec, 24, 23, b);
    put_bits(fec, 47, 25, c);
    return fixed;
}

void ysf_vd1_vch_get(const uint8_t frame[YSF_FRAME_BYTES], int idx, uint8_t fec[YSF_AMBE_FEC_BYTES]) {
    memset(fec, 0, YSF_AMBE_FEC_BYTES);
    if (idx < 0 || idx >= YSF_VCH_PER_FRAME) return;
    const uint8_t* v = frame + YSF_SYNC_BYTES + YSF_FICH_BYTES + 9 + 18 * idx;
    for (unsigned i = 0; i < 24; i++) wb(fec, i, rb(v, AMBE_A[i]));
    for (unsigned i = 0; i < 23; i++) wb(fec, 24 + i, rb(v, AMBE_B[i]));
    for (unsigned i = 0; i < 25; i++) wb(fec, 47 + i, rb(v, AMBE_C[i]));
}

/* ---------------------------------------------------------------- red */
void ysf_callsign_field(uint8_t out[YSF_CALLSIGN_LEN], const char* s) {
    size_t n = s ? strlen(s) : 0;
    for (size_t i = 0; i < YSF_CALLSIGN_LEN; i++) {
        unsigned char ch = i < n ? (unsigned char)s[i] : ' ';
        out[i] = (uint8_t)((ch >= 0x20 && ch < 0x7F) ? toupper(ch) : ' ');
    }
}
static void copy_field(char* dst, const uint8_t* src) {
    memcpy(dst, src, YSF_CALLSIGN_LEN);
    dst[YSF_CALLSIGN_LEN] = 0;
    for (int i = 0; i < YSF_CALLSIGN_LEN; i++) if ((unsigned char)dst[i] < 0x20 || (unsigned char)dst[i] >= 0x7F) dst[i] = ' ';
    for (int i = YSF_CALLSIGN_LEN - 1; i >= 0 && dst[i] == ' '; i--) dst[i] = 0;
}

ysfn_type ysfn_parse(const uint8_t* d, size_t n, ysfn_packet* p) {
    ysfn_packet tmp;
    if (!p) p = &tmp;
    memset(p, 0, sizeof *p);
    if (!d || n < 4 || d[0] != 'Y' || d[1] != 'S' || d[2] != 'F') return YSFN_INVALID;
    switch (d[3]) {
    case 'P':
        if (n < YSFP_BYTES) return YSFN_INVALID;
        copy_field(p->gateway, d + 4);
        return p->type = YSFN_POLL;
    case 'U':
        if (n < YSFP_BYTES) return YSFN_INVALID;
        copy_field(p->gateway, d + 4);
        return p->type = YSFN_UNLINK;
    case 'D':
        if (n != YSFD_BYTES) return YSFN_INVALID;
        copy_field(p->gateway, d + 4);
        copy_field(p->src, d + 14);
        copy_field(p->dst, d + 24);
        p->end = d[34] & 1;
        p->counter = (uint8_t)(d[34] >> 1);
        p->frame = d + 35;
        return p->type = YSFN_DATA;
    case 'S': return p->type = YSFN_STATUS;
    case 'I': return p->type = YSFN_INFO;
    case 'O': return p->type = YSFN_OPTIONS;
    default: return YSFN_INVALID;
    }
}

static void build14(uint8_t out[YSFP_BYTES], char t, const char* callsign) {
    out[0] = 'Y'; out[1] = 'S'; out[2] = 'F'; out[3] = (uint8_t)t;
    ysf_callsign_field(out + 4, callsign);
}
void ysfn_build_poll(uint8_t out[YSFP_BYTES], const char* callsign) { build14(out, 'P', callsign); }
void ysfn_build_unlink(uint8_t out[YSFP_BYTES], const char* callsign) { build14(out, 'U', callsign); }

void ysfn_build_options(uint8_t out[YSFO_BYTES], const char* callsign, const char* options) {
    out[0] = 'Y'; out[1] = 'S'; out[2] = 'F'; out[3] = 'O';
    ysf_callsign_field(out + 4, callsign);
    size_t n = options ? strlen(options) : 0;
    for (size_t i = 0; i < YSF_OPTIONS_LEN; i++) {
        uint8_t c = i < n ? (uint8_t)options[i] : (uint8_t)' ';
        out[4 + YSF_CALLSIGN_LEN + i] = (c < 32 || c > 126) ? (uint8_t)' ' : c;
    }
}

void ysfn_build_data(uint8_t out[YSFD_BYTES], const char* gateway, const char* src, const char* dst,
                     uint8_t counter, int end, const uint8_t frame[YSF_FRAME_BYTES]) {
    out[0] = 'Y'; out[1] = 'S'; out[2] = 'F'; out[3] = 'D';
    ysf_callsign_field(out + 4, gateway);
    ysf_callsign_field(out + 14, src);
    ysf_callsign_field(out + 24, dst);
    out[34] = (uint8_t)(((counter & 0x7F) << 1) | (end ? 1 : 0));
    memcpy(out + 35, frame, YSF_FRAME_BYTES);
}

/* ---- FCS network (phase G) ---- */
int fcs_room_normalize(const char* in, char out[FCS_ROOM_LEN + 1]) {
    if (!in || !out) return 0;
    size_t n = strlen(in);
    if (n != FCS_ROOM_LEN) return 0;
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)in[i];
        if (i < 3 ? toupper(c) != (unsigned char)"FCS"[i] : !isdigit(c)) return 0;
        out[i] = (char)toupper(c);
    }
    out[FCS_ROOM_LEN] = 0;
    return 1;
}
void fcs_room_print(const char room[FCS_ROOM_LEN + 1], char out[FCS_ROOM_LEN + 2]) {
    memcpy(out, room, 6); out[6] = '-'; out[7] = room[6]; out[8] = room[7]; out[9] = 0;
}
void fcs_room_host(const char room[FCS_ROOM_LEN + 1], char* out, size_t cap) {
    if (!out || !cap) return;
    char s[7];
    for (int i = 0; i < 6; i++) s[i] = (char)tolower((unsigned char)room[i]);
    s[6] = 0;
    snprintf(out, cap, "%s.xreflector.net", s);
}
void fcsn_build_ping(uint8_t out[FCS_PING_BYTES], const char* callsign, const char room[FCS_ROOM_LEN + 1]) {
    memcpy(out, "PING", 4);
    memset(out + 4, ' ', FCS_CALL_LEN);
    size_t n = callsign ? strlen(callsign) : 0;
    for (size_t i = 0; i < n && i < FCS_CALL_LEN; i++) out[4 + i] = (uint8_t)toupper((unsigned char)callsign[i]);
    memcpy(out + 10, room, FCS_ROOM_LEN);
    memset(out + 18, 0x00, FCS_PING_BYTES - 18);
}
void fcsn_build_info(uint8_t out[FCS_INFO_BYTES], uint32_t rx_hz, uint32_t tx_hz, const char* locator, const char* software, uint32_t id) {
    char b[FCS_INFO_BYTES + 1];
    int k = snprintf(b, sizeof b, "%9u%9u%-6.6s%-12.12s%7u", (unsigned)rx_hz, (unsigned)tx_hz, locator ? locator : "",
                     software ? software : "", (unsigned)(id % 10000000u));
    if (k < 0) k = 0;
    if (k > FCS_INFO_BYTES) k = FCS_INFO_BYTES;
    memset(out, ' ', FCS_INFO_BYTES);
    memcpy(out, b, (size_t)k);
}
void fcsn_build_close(uint8_t out[FCS_CLOSE_BYTES]) { memcpy(out, "CLOSE      ", FCS_CLOSE_BYTES); }
void fcsn_data_from_ysfd(uint8_t out[FCS_DATA_BYTES], const uint8_t ysfd[YSFD_BYTES], const char room[FCS_ROOM_LEN + 1]) {
    memset(out, ' ', FCS_DATA_BYTES);
    memcpy(out, ysfd + 35, YSF_FRAME_BYTES);
    out[120] = ysfd[34];
    memcpy(out + 121, room, FCS_ROOM_LEN);
}
void fcsn_ysfd_from_data(uint8_t out[YSFD_BYTES], const uint8_t data[FCS_DATA_BYTES], const char room[FCS_ROOM_LEN + 1], uint8_t counter) {
    char print[FCS_ROOM_LEN + 2];
    fcs_room_print(room, print);
    memset(out, ' ', 35);
    memcpy(out, "YSFD", 4);
    memcpy(out + 4, print, 9);
    out[34] = counter;
    memcpy(out + 35, data, YSF_FRAME_BYTES);
}

/* ---- Voice FR («VW»): IMBE 7200x4400 VCHs ---- */
void ysf_vw_vch_put(uint8_t frame[YSF_FRAME_BYTES], int idx, const uint8_t fec[YSF_IMBE_FEC_BYTES]) {
    if (!frame || !fec || idx < 0 || idx >= YSF_VCH_PER_FRAME) return;
    dvv_imbe_fec_to_air(fec, frame + YSF_SYNC_BYTES + YSF_FICH_BYTES + 18 * idx);
}
void ysf_vw_vch_get(const uint8_t frame[YSF_FRAME_BYTES], int idx, uint8_t fec[YSF_IMBE_FEC_BYTES]) {
    if (!frame || !fec || idx < 0 || idx >= YSF_VCH_PER_FRAME) return;
    dvv_imbe_air_to_fec(frame + YSF_SYNC_BYTES + YSF_FICH_BYTES + 18 * idx, fec);
}
int ysf_vw_first_vch(const ysf_fich* f) { return (f && f->fn == 0 && f->ft == 1) ? 3 : 0; }

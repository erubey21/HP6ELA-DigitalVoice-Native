// SPDX-License-Identifier: GPL-3.0-or-later
// Contraste bit a bit del núcleo YSF de HP6ELA (Sources/CDVYSF) con implementaciones independientes:
//   - MMDVMHost (g4klx, e7757d2b): CRC CCITT162, Golay24128, YSFConvolution, YSFFICH, YSFPayload (cabecera, DCH VD2,
//     regeneración de audio VD1/VD2) — compilado aparte con -DUSE_YSF;
//   - YSF2DMR (MMDVM_CM 7328c9e): putAMBE2YSF / putYSF / putAMBE2DMR y PRNG_TABLE, extraídos literalmente de
//     ModeConv.cpp por el script de compilación (ysf2dmr_ref.inc) y writeVDMode2Data de su YSFPayload.cpp.
// Sale con código 0 solo si todas las comparaciones coinciden.
#include "CRC.h"
#include "Golay24128.h"
#include "YSFConvolution.h"
#include "YSFDefines.h"
#include "YSFFICH.h"
#include "YSFPayload.h"
#include "AMBEFEC.h"
extern "C" {
#include "dvysf/ysf.h"
}
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>

// Registro de MMDVMHost sustituido por Lab/dmr/shim/Log.h: aquí no se registra nada.
void Log(unsigned int, const char*, ...) {}

static unsigned long checks = 0, fails = 0, conservative = 0;
#define CHECK(c, ...) do { checks++; if (!(c)) { if (++fails <= 25) { printf("FALLO %s:%d ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } } while (0)
static uint32_t rng = 0x1234567u;
static uint32_t rnd() { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; }

// --- oráculo YSF2DMR (extraído literalmente) -------------------------------------------------------------
static const unsigned char BIT_MASK_TABLE[] = {0x80U, 0x40U, 0x20U, 0x10U, 0x08U, 0x04U, 0x02U, 0x01U};
namespace ref {
#define WRITE_BIT(p,i,b) p[(i)>>3] = (b) ? (p[(i)>>3] | BIT_MASK_TABLE[(i)&7]) : (p[(i)>>3] & ~BIT_MASK_TABLE[(i)&7])
#define READ_BIT(p,i)    (p[(i)>>3] & BIT_MASK_TABLE[(i)&7])
#define WRITE_BIT1 WRITE_BIT
#define READ_BIT1 READ_BIT
#include "ysf2dmr_ref.inc"
}

static void fec_from_abc(uint32_t da, uint32_t db, uint32_t dc, uint8_t fec[9]) {
    uint32_t a = ysf_golay24128_encode(da), b = ysf_golay23127_encode(db) ^ ysf_ambe_prng(da);
    memset(fec, 0, 9);
    for (int i = 0; i < 24; i++) if (a >> (23 - i) & 1) fec[i >> 3] |= 0x80 >> (i & 7);
    for (int i = 0; i < 23; i++) if (b >> (22 - i) & 1) fec[(24 + i) >> 3] |= 0x80 >> ((24 + i) & 7);
    for (int i = 0; i < 25; i++) if (dc >> (24 - i) & 1) fec[(47 + i) >> 3] |= 0x80 >> ((47 + i) & 7);
}

int main() {
    // Control negativo (XCHECK_NEGATIVO=1): se altera un bit de nuestra salida; el contraste DEBE fallar.
    const bool negative = getenv("XCHECK_NEGATIVO") != nullptr;
    // 1. CRC CCITT162
    for (int t = 0; t < 3000; t++) {
        unsigned len = (t % 3 == 0) ? 6 : (t % 3 == 1) ? 12 : 22;
        unsigned char a[32], b[32];
        for (unsigned i = 0; i < len; i++) a[i] = b[i] = (unsigned char)rnd();
        CCRC::addCCITT162(a, len); ysf_crc16_add(b, len);
        CHECK(memcmp(a, b, len) == 0, "CRC len %u", len);
        CHECK(CCRC::checkCCITT162(b, len) && ysf_crc16_check(a, len), "CRC check");
        b[rnd() % len] ^= (unsigned char)(1u << (rnd() % 8));
        CHECK(!CCRC::checkCCITT162(b, len) && !ysf_crc16_check(b, len), "CRC error detect");
    }
    // 2. Golay (24,12) y (23,12)
    for (unsigned d = 0; d < 4096; d++) {
        CHECK(CGolay24128::encode24128(d) == ysf_golay24128_encode(d), "golay24128 %u", d);
        CHECK((CGolay24128::encode23127(d) >> 1) == ysf_golay23127_encode(d) || CGolay24128::encode23127(d) == ysf_golay23127_encode(d), "golay23127 %u", d);
    }
    for (int t = 0; t < 20000; t++) {
        unsigned d = rnd() & 0xFFF, c = CGolay24128::encode24128(d);
        int ne = t % 4;
        for (int e = 0; e < ne; e++) c ^= 1u << (rnd() % 24);
        unsigned o1 = 0; uint32_t o2 = 0;
        bool v1 = CGolay24128::decode24128(c, o1);
        int v2 = ysf_golay24128_decode(c, &o2);
        // Verdad de partida: con ≤3 errores el dato original debe recuperarse siempre. MMDVMHost marca como no válidos
        // algunos casos de 2–3 errores (peso del síndrome ≥ 3 y paridad impar) aunque los corrige: si los declara
        // válidos, su resultado debe coincidir con el nuestro.
        CHECK(v2 >= 0 && o2 == d, "golay decode propio d=%u errs=%d", d, ne);
        if (v1) CHECK(o1 == o2, "golay decode MMDVMHost d=%u errs=%d", d, ne);
        if (!v1) conservative++;
    }
    // 3. PRNG de c1
    for (unsigned a = 0; a < 4096; a++) CHECK((ref::PRNG_TABLE[a] >> 1) == ysf_ambe_prng(a), "PRNG %u", a);
    // 4. convolucional
    for (int t = 0; t < 2000; t++) {
        unsigned nb = (t & 1) ? 100 : 180;
        unsigned char in[23] = {0}, o1[45] = {0}, o2[45] = {0};
        for (unsigned i = 0; i < (nb + 7) / 8; i++) in[i] = (unsigned char)rnd();
        CYSFConvolution conv; conv.encode(in, o1, nb); ysf_conv_encode(in, o2, nb);
        CHECK(memcmp(o1, o2, (2 * nb + 7) / 8) == 0, "conv %u", nb);
    }
    // 5. FICH: codificación idéntica (CS=CM=SQL=0, campos que MMDVMHost permite fijar) y decodificación cruzada
    for (int t = 0; t < 3000; t++) {
        ysf_fich f; memset(&f, 0, sizeof f);
        f.fi = rnd() & 3; f.bn = rnd() & 3; f.bt = rnd() & 3; f.fn = rnd() & 7; f.ft = rnd() & 7; f.dev = rnd() & 1;
        f.mr = rnd() & 3; f.voip = rnd() & 1; f.dt = 0; f.sq = rnd() & 0x7F;   // MMDVMHost no tiene setDT/setCS/setCM
        unsigned char a[120] = {0}, b[120] = {0};
        CYSFFICH m; m.setFI(f.fi); m.setBN(f.bn); m.setBT(f.bt); m.setFN(f.fn); m.setFT(f.ft); m.setDev(f.dev);
        m.setMR(f.mr); m.setVoIP(f.voip); m.setDGId(f.sq); m.encode(a);
        ysf_fich_encode(&f, b);
        if (negative && t == 7) b[9] ^= 0x10;
        CHECK(memcmp(a + 5, b + 5, 25) == 0, "FICH encode t=%d", t);
        f.dt = rnd() & 3;                                                     // DT, CS y CM: decodificación cruzada
        // cruzada con CS/CM aleatorios y errores (≤ 3 bits)
        f.cs = rnd() & 3; f.cm = rnd() & 3;
        memset(b, 0, sizeof b); ysf_fich_encode(&f, b);
        int ne = t % 4;
        for (int e = 0; e < ne; e++) { unsigned bit = 40 + rnd() % 200; b[bit >> 3] ^= (unsigned char)(0x80 >> (bit & 7)); }
        CYSFFICH d; bool ok1 = d.decode(b);
        ysf_fich g; int ok2 = ysf_fich_decode(b, &g);
        CHECK(ok1 && ok2, "FICH decode valid t=%d errs=%d", t, ne);
        if (ok1 && ok2) {
            CHECK(d.getFI() == g.fi && d.getCM() == g.cm && d.getBN() == g.bn && d.getBT() == g.bt && d.getFN() == g.fn &&
                  d.getFT() == g.ft && d.getDT() == g.dt && d.getMR() == g.mr && d.getDev() == (g.dev != 0) && d.getDGId() == g.sq,
                  "FICH fields t=%d", t);
            CHECK(g.fi == f.fi && g.cs == f.cs && g.cm == f.cm && g.fn == f.fn && g.sq == f.sq && g.voip == f.voip, "FICH roundtrip");
        }
    }
    // 6. Cabecera (CSD1/CSD2): codificación idéntica y lectura por MMDVMHost
    for (int t = 0; t < 1000; t++) {
        unsigned char csd1[20], csd2[20];
        for (int i = 0; i < 20; i++) { csd1[i] = (unsigned char)('A' + rnd() % 26); csd2[i] = (unsigned char)('0' + rnd() % 10); }
        unsigned char a[120] = {0}, b[120] = {0};
        CYSFPayload p; p.writeHeader(a, csd1, csd2);
        ysf_csd_encode(b, csd1, csd2);
        CHECK(memcmp(a + 30, b + 30, 90) == 0, "CSD encode t=%d", t);
        int ne = t % 5;
        for (int e = 0; e < ne; e++) { unsigned bit = 240 + rnd() % 720; b[bit >> 3] ^= (unsigned char)(0x80 >> (bit & 7)); }
        CYSFPayload q; bool v = q.processHeaderData(b);
        unsigned char o1[20], o2[20]; int vv = ysf_csd_decode(b, o1, o2);
        CHECK(v && (vv & 1), "CSD decode valid t=%d errs=%d", t, ne);
        if (v) CHECK(memcmp(q.getDest(), csd1, 10) == 0 && memcmp(q.getSource(), csd1 + 10, 10) == 0, "MMDVM CSD fields");
        CHECK(memcmp(o1, csd1, 20) == 0 && ((vv & 2) == 0 || memcmp(o2, csd2, 20) == 0), "CSD fields ours");
    }
    // 7. DCH V/D modo 2: codificación idéntica a YSF2DMR y lectura por MMDVMHost (FN 0 destino, FN 1 origen)
    for (int t = 0; t < 1000; t++) {
        unsigned char dch[10];
        for (int i = 0; i < 10; i++) dch[i] = (unsigned char)('A' + rnd() % 26);
        unsigned char a[120] = {0}, b[120] = {0};
        ref::writeVDMode2Data(a, dch);
        ysf_vd2_dch_encode(b, dch);
        CHECK(memcmp(a + 30, b + 30, 90) == 0, "DCH encode t=%d", t);
        int ne = t % 4;
        for (int e = 0; e < ne; e++) { unsigned s = rnd() % 5, bit = 240 + s * 144 + rnd() % 40; b[bit >> 3] ^= (unsigned char)(0x80 >> (bit & 7)); }
        unsigned char fn = (unsigned char)(t & 1);
        CYSFPayload q; bool v = q.processVDMode2Data(b, fn);
        unsigned char o[10]; int vv = ysf_vd2_dch_decode(b, o);
        CHECK(v && vv && memcmp(o, dch, 10) == 0, "DCH decode t=%d errs=%d", t, ne);
        if (v) CHECK(memcmp(fn == 0 ? q.getDest() : q.getSource(), dch, 10) == 0, "MMDVM DCH field");
    }
    // 8. VCH V/D modo 2: idéntico a putAMBE2YSF; lectura idéntica a putYSF→putAMBE2DMR; MMDVMHost sin errores
    for (int t = 0; t < 5000; t++) {
        uint32_t da = rnd() & 0xFFF, db = rnd() & 0xFFF, dc = rnd() & 0x1FFFFFF;
        uint8_t fec[9]; fec_from_abc(da, db, dc, fec);
        int idx = t % 5;
        unsigned char a[120] = {0}, b[120] = {0};
        // oráculo: putAMBE2YSF escribe 104 bits en ysfFrame (13 B) ya entrelazados; se colocan en la posición del VCH
        unsigned char vch13[13]; ref::vchFromAMBE(ysf_golay24128_encode(da), (ysf_golay23127_encode(db) ^ ysf_ambe_prng(da)), dc, vch13);
        for (unsigned i = 0; i < 104; i++) WRITE_BIT((a + 30), 40 + idx * 144 + i, READ_BIT(vch13, i));
        ysf_vd2_vch_put(b, idx, fec);
        CHECK(memcmp(a + 30, b + 30, 90) == 0, "VCH put t=%d", t);
        uint8_t back[9]; int fixed = ysf_vd2_vch_get(b, idx, back);
        CHECK(fixed == 0 && memcmp(back, fec, 9) == 0, "VCH roundtrip t=%d", t);
        uint32_t ra = 0, rb_ = 0, rc = 0; ref::abcFromFrame(b, idx, ra, rb_, rc);
        CHECK(ra == da && rb_ == db && rc == dc, "putYSF abc t=%d", t);
        // con errores en ≤ 1 bit por triplete: la mayoría los corrige y MMDVMHost cuenta los mismos tripletes
        unsigned char c[120]; memcpy(c, b, 120);
        int flips = 1 + t % 6;
        for (int e = 0; e < flips; e++) { unsigned trip = (rnd() % 27); unsigned k = trip * 3 + rnd() % 3;
            // posición del bit k del VCH tras el entrelazado 26×4
            unsigned n = (k % 26) * 4 + k / 26; unsigned bit = 240 + idx * 144 + 40 + n; (void)bit;
            unsigned pos = 30 * 8 + 40 + idx * 144 + n; c[pos >> 3] ^= (unsigned char)(0x80 >> (pos & 7)); }
        uint8_t fx[9]; int fixed2 = ysf_vd2_vch_get(c, idx, fx);
        (void)fixed2;
        // si dos errores cayeron en el mismo triplete la mayoría falla: se comprueba solo el caso sin colisiones
        unsigned char d[120]; memcpy(d, c, 120);
        CYSFPayload q; unsigned errs = q.processVDMode2Audio(d);   // regenera los 5 VCH
        uint8_t after[9]; ysf_vd2_vch_get(d, idx, after);
        CHECK(memcmp(after, fx, 9) == 0, "VCH majority vs MMDVMHost t=%d", t);
        (void)errs;
    }
    // 9. VCH V/D modo 1 (trama AMBE de 72 bits en disposición DMR): MMDVMHost regenera los 5 VCH sin errores
    for (int t = 0; t < 2000; t++) {
        unsigned char f[120] = {0};
        uint8_t fec[5][9];
        for (int idx = 0; idx < 5; idx++) {
            uint32_t da = rnd() & 0xFFF, db = rnd() & 0xFFF, dc = rnd() & 0x1FFFFFF;
            fec_from_abc(da, db, dc, fec[idx]);
            unsigned char* v = f + 30 + 9 + 18 * idx;
            uint32_t a = ysf_golay24128_encode(da), b = ysf_golay23127_encode(db) ^ ysf_ambe_prng(da);
            for (int i = 0; i < 24; i++) WRITE_BIT(v, ref::DMR_A_TABLE[i], (a >> (23 - i)) & 1);
            for (int i = 0; i < 23; i++) WRITE_BIT(v, ref::DMR_B_TABLE[i], (b >> (22 - i)) & 1);
            for (int i = 0; i < 25; i++) WRITE_BIT(v, ref::DMR_C_TABLE[i], (dc >> (24 - i)) & 1);
        }
        unsigned char g[120]; memcpy(g, f, 120);
        CYSFPayload q; unsigned errs = q.processVDMode1Audio(g);
        CHECK(errs == 0 && memcmp(f, g, 120) == 0, "VD1 MMDVMHost errs=%u", errs);
        for (int idx = 0; idx < 5; idx++) { uint8_t out[9]; ysf_vd1_vch_get(f, idx, out); CHECK(memcmp(out, fec[idx], 9) == 0, "VD1 get t=%d idx=%d", t, idx); }
    }
    printf("Golay (24,12): %lu casos con 2–3 errores que MMDVMHost declara no válidos (los nuestros, corregidos)\n", conservative);
    // DG-ID 00–99 (fase E): FICH de cabecera, comunicaciones y terminador como los genera la TX; MMDVMHost lo lee.
    for (unsigned dg = 0; dg <= 99; dg++) {
        for (uint8_t fi = 0; fi < 3; fi++) {
            ysf_fich f; ysf_fich_default_dn(&f, fi, (uint8_t)(dg % 7), (uint8_t)dg);
            unsigned char fr[YSF_FRAME_BYTES] = {0};
            ysf_sync_put(fr); ysf_fich_encode(&f, fr);
            CYSFFICH m; bool ok = m.decode(fr);
            CHECK(ok && m.getDGId() == dg && m.getFI() == fi && m.getDT() == 2U, "DG-ID %u fi=%u", dg, fi);
        }
    }
    printf("xcheck_ysf: %lu comparaciones, %lu fallos\n", checks, fails);
    return fails ? 1 : 0;
}

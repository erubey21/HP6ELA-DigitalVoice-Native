// Contraste bit a bit de la capa DMR propia (Sources/CDVDMR/dmr.c) con MMDVMHost (G4KLX), compilado aparte.
// Códigos Golay/QR/RS, LC completo (cabecera y terminador) con tipo de ranura y sincronismo, EMB, LC embebido,
// colocación de las tramas AMBE+2 en la ráfaga (AMBEFEC::regenerateDMR) y decodificación cruzada.
// SPDX-License-Identifier: GPL-3.0-or-later
#include "DMRFullLC.h"
#include "DMREmbeddedData.h"
#include "DMRSlotType.h"
#include "DMREMB.h"
#include "DMRLC.h"
#include "DMRDefines.h"
#include "Sync.h"
#include "AMBEFEC.h"
#include "RS129.h"
#include "Golay2087.h"
#include "QR1676.h"
extern "C" {
#include "dvdmr/dmr.h"
#include "dvcodec/dv_vocoder.h"
}
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
void Log(unsigned int, const char*, ...) {}
static int fails = 0, checks = 0;
#define CHECK(c) do { checks++; if (!(c)) { if (fails < 20) fprintf(stderr, "FALLO %d: %s\n", __LINE__, #c); fails++; } } while (0)
static unsigned rnd() { static unsigned s = 12345u; s ^= s << 13; s ^= s >> 17; s ^= s << 5; return s; }

int main() {
    // 1. Golay (20,8) y QR (16,7): todas las palabras
    int gk = 0, qk = 0;
    for (int v = 0; v < 256; v++) {
        unsigned char d[3] = {(unsigned char)v, 0, 0}; CGolay2087::encode(d);
        uint32_t w = ((uint32_t)d[0] << 12) | ((uint32_t)d[1] << 4) | (d[2] >> 4);
        gk += w == dmr_golay2087_encode((uint8_t)v);
    }
    for (int v = 0; v < 128; v++) {
        unsigned char d[2] = {(unsigned char)(v << 1), 0}; CQR1676::encode(d);
        qk += (uint16_t)(d[0] << 8 | d[1]) == dmr_qr1676_encode((uint8_t)v);
    }
    CHECK(gk == 256); CHECK(qk == 128);
    // 2. RS (12,9)
    int rk = 0;
    for (int t = 0; t < 2000; t++) {
        unsigned char m[9], p[4]; for (int i = 0; i < 9; i++) m[i] = (unsigned char)rnd();
        CRS129::encode(m, 9U, p);
        uint8_t q[3]; dmr_rs129_parity(m, q);
        rk += q[0] == p[2] && q[1] == p[1] && q[2] == p[0];
    }
    CHECK(rk == 2000);
    // 3. LC completo, tipo de ranura y sincronismo BS
    int fe = 0, fd = 0, xd = 0;
    for (int t = 0; t < 4000; t++) {
        bool priv = rnd() & 1; unsigned src = rnd() & 0xFFFFFF, dst = rnd() & 0xFFFFFF;
        unsigned char cc = rnd() & 0xF, dt = (rnd() & 1) ? DT_VOICE_LC_HEADER : DT_TERMINATOR_WITH_LC;
        CDMRLC lc(priv ? FLCO::USER_USER : FLCO::GROUP, src, dst);
        unsigned char ref[33]; memset(ref, 0, 33);
        CDMRFullLC full; full.encode(lc, ref, dt);
        CDMRSlotType st; st.setColorCode(cc); st.setDataType(dt); st.getData(ref);
        CSync::addDMRDataSync(ref, true);
        dmr_lc l = {(uint8_t)(priv ? DMR_FLCO_PRIVATE : DMR_FLCO_GROUP), 0, 0, dst, src}; uint8_t l9[9]; dmr_lc_pack(&l, l9);
        uint8_t mine[33]; dmr_lc_encode_full(l9, dt, cc, mine);
        fe += memcmp(ref, mine, 33) == 0;
        uint8_t back[9]; int dtype; uint8_t c2; int corr;
        fd += dmr_lc_decode_full(ref, back, &dtype, &c2, &corr) == 0 && memcmp(back, l9, 9) == 0 && dtype == dt && c2 == cc;
        CDMRLC* their = full.decode(mine, dt);
        xd += their && their->getSrcId() == src && their->getDstId() == dst;
        delete their;
    }
    CHECK(fe == 4000); CHECK(fd == 4000); CHECK(xd == 4000);
    printf("  LC completo: %d/4000 ráfagas idénticas a MMDVMHost; %d/4000 decodificadas de MMDVMHost; MMDVMHost decodifica %d/4000 nuestras\n", fe, fd, xd);
    // 4. EMB y LC embebido
    int ee = 0, ed = 0, ex = 0;
    for (int t = 0; t < 2000; t++) {
        unsigned src = rnd() & 0xFFFFFF, dst = rnd() & 0xFFFFFF; unsigned char cc = rnd() & 0xF;
        CDMRLC lc(FLCO::GROUP, src, dst);
        CDMREmbeddedData emb; emb.setLC(lc);
        dmr_lc l = {DMR_FLCO_GROUP, 0, 0, dst, src}; uint8_t l9[9]; dmr_lc_pack(&l, l9);
        uint8_t frags[4][4]; dmr_emb_lc_encode(l9, frags);
        uint8_t fec[3][9]; memset(fec, 0, sizeof fec);
        CDMREmbeddedData rx;
        for (int n = 1; n <= 4; n++) {
            unsigned char ref[33]; memset(ref, 0, 33);
            unsigned char lcss = emb.getData(ref, (unsigned char)n);
            CDMREMB e; e.setColorCode(cc); e.setPI(false); e.setLCSS(lcss); e.getData(ref);
            uint8_t mine[33]; dmr_burst_build_voice(fec, n, cc, frags[n - 1], mine);
            ee += memcmp(ref, mine, 33) == 0;
            uint8_t c2; int pi, lcss2; dmr_emb_get(mine, &c2, &pi, &lcss2);
            ed += c2 == cc && lcss2 == lcss;
            rx.addData(mine, (unsigned char)lcss2);
        }
        CDMRLC* got = rx.getLC();
        ex += got && got->getSrcId() == src && got->getDstId() == dst;
        delete got;
        uint8_t back[9]; CHECK(dmr_emb_lc_decode(frags, back) == 0 && memcmp(back, l9, 9) == 0);
    }
    CHECK(ee == 8000); CHECK(ed == 8000); CHECK(ex == 2000);
    printf("  LC embebido + EMB: %d/8000 ráfagas B–E idénticas; MMDVMHost reconstruye %d/2000 LC embebidos nuestros\n", ee, ex);
    // 5. Sincronismo de voz y colocación AMBE+2: tramas reales del motor de producción
    dvv_encoder* enc = dvv_encoder_create(DVV_AMBE2450);
    CAMBEFEC fec; int zero = 0, one = 0, syncok = 0, frames = 0; double ph = 0;
    for (int b = 0; b < 600; b++) {
        uint8_t f3[3][9];
        for (int k = 0; k < 3; k++) {
            int16_t pcm[160];
            for (int i = 0; i < 160; i++) { ph += 2 * M_PI * (120 + 40 * sin(frames * 0.05)) / 8000; pcm[i] = (int16_t)(5000 * sin(ph) + 2500 * sin(3 * ph)); }
            dvv_encode(enc, pcm, NULL, f3[k]); frames++;
        }
        uint8_t burst[33]; dmr_burst_build_voice(f3, 0, 1, NULL, burst);
        unsigned char ref[33]; memcpy(ref, burst, 33); CSync::addDMRAudioSync(ref, true);
        syncok += memcmp(ref, burst, 33) == 0;
        unsigned char work[33]; memcpy(work, burst, 33);
        zero += fec.regenerateDMR(work) == 0 && memcmp(work, burst, 33) == 0;
        // un bit erróneo en c0 de la trama (b % 3): MMDVMHost debe corregir exactamente 1 y restaurar la ráfaga
        uint8_t bad[3][9]; memcpy(bad, f3, sizeof bad); bad[b % 3][(b / 3) % 3] ^= 0x10;
        uint8_t bb[33]; dmr_burst_build_voice(bad, 0, 1, NULL, bb);
        unsigned int errs = fec.regenerateDMR(bb);
        one += errs == 1 && memcmp(bb, burst, 33) == 0;
        uint8_t back[3][9]; dmr_burst_parse_voice(burst, back);
        CHECK(memcmp(back, f3, sizeof back) == 0);
    }
    dvv_encoder_free(enc);
    CHECK(zero == 600); CHECK(one == 600); CHECK(syncok == 600);
    printf("  AMBE+2 en ráfaga: %d/600 sin errores según AMBEFEC de MMDVMHost; error de c0 inyectado corregido y restaurado %d/600; sincronismo BS de voz %d/600\n", zero, one, syncok);
    printf("xcheck_mmdvm: %d comprobaciones, %d fallos\n", checks, fails);
    return fails ? 1 : 0;
}

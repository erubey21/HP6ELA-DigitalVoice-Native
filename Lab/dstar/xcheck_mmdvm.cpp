// Phase I lab: the D-STAR header CRC and slow data of Sources/CDVDSTAR against MMDVMHost (G4KLX), compiled apart.
//   1. CRC: CCRC::addCCITT161 / checkCCITT161 on headers built by dstar_header_pack (random fields).
//   2. Our slow data (text + header blocks) decoded by MMDVMHost's CDStarSlowData (header with CRC and text).
//   3. MMDVMHost's slow data text decoded by our dstar_slow_rx.
// SPDX-License-Identifier: GPL-3.0-or-later
#include "CRC.h"
#include "DStarSlowData.h"
#include "DStarHeader.h"
extern "C" {
#include "dvdstar/dstar.h"
}
#include <cstdio>
#include <cstring>
void Log(unsigned int, const char*, ...) {}
static int fails = 0, checks = 0;
#define CHECK(c) do { checks++; if (!(c)) { if (fails < 20) fprintf(stderr, "FALLO %d: %s\n", __LINE__, #c); fails++; } } while (0)
static unsigned rnd() { static unsigned s = 4242u; s ^= s << 13; s ^= s >> 17; s ^= s << 5; return s; }
static void rcall(char* out, int n) { const char* a = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 "; for (int i = 0; i < n; i++) out[i] = a[rnd() % 37]; out[n] = 0; }

int main() {
    int crc_ok = 0, sd_hdr = 0, sd_txt = 0, rev_txt = 0;
    for (int it = 0; it < 2000; it++) {
        char my[9], ref[7], sfx[5], txt[21];
        rcall(my, 6); my[0] = 'A' + (char)(rnd() % 26); rcall(ref, 6); rcall(sfx, 4); rcall(txt, 20);
        dstar_header h; dstar_header_make(&h, my, sfx, 'A' + (char)(rnd() % 26), ref, 'A' + (char)(rnd() % 26));
        uint8_t b[41]; dstar_header_pack(&h, b);
        unsigned char m[41]; memcpy(m, b, 41); m[39] = m[40] = 0; CCRC::addCCITT161(m, 41);
        crc_ok += memcmp(m, b, 41) == 0 && CCRC::checkCCITT161(b, 41);
        // our slow data → MMDVMHost
        dstar_slow_tx tx; dstar_slow_tx_init(&tx, &h, txt);
        CDStarSlowData sd; bool got_hdr = false, got_txt = false;
        for (int f = 0; f < 21 * 6; f++) {
            unsigned char frame[12] = {0}; uint8_t s[3];
            int seq = f % 21;
            dstar_slow_tx_frame(&tx, seq, s);
            memcpy(frame + 9, s, 3);
            if (seq == 0) { sd.start(); continue; }       // DStarControl: sync frame restarts the slow data decoder
            sd.add(frame);
            if (sd.isComplete()) {
                CDStarHeader* hh = sd.getHeader();
                if (hh) { unsigned char g[41]; hh->get(g); got_hdr = got_hdr || memcmp(g + 3, b + 3, 36) == 0; delete hh; }
                const unsigned char* t = sd.getText();
                if (t) { char tt[21]; dstar_field(tt, txt, 20); got_txt = got_txt || memcmp(t, tt, 20) == 0; }
            }
        }
        sd_hdr += got_hdr; sd_txt += got_txt;
        // MMDVMHost text → ours
        CDStarSlowData enc; char up[21]; dstar_field(up, txt, 20); enc.setText(up);
        dstar_slow_rx rx; dstar_slow_rx_reset(&rx);
        for (int f = 1; f <= 20; f++) { unsigned char s[3]; enc.getSlowData(s); dstar_slow_rx_frame(&rx, f, s); }
        rev_txt += rx.text_complete && memcmp(rx.text, up, 20) == 0;
    }
    CHECK(crc_ok == 2000); CHECK(sd_hdr == 2000); CHECK(sd_txt == 2000); CHECK(rev_txt == 2000);
    printf("CRC de cabecera igual a CCRC::addCCITT161: %d/2000\n", crc_ok);
    printf("datos lentos propios leídos por CDStarSlowData: cabecera %d/2000, texto %d/2000\n", sd_hdr, sd_txt);
    printf("texto de CDStarSlowData leído por dstar_slow_rx: %d/2000\n", rev_txt);
    printf("xcheck_dstar_mmdvm: %d comprobaciones, %d fallos\n", checks, fails);
    return fails ? 1 : 0;
}

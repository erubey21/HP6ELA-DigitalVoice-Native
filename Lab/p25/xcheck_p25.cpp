// Bit-exact cross-check of the P25 core (Sources/CDVP25) and the IMBE air layer (dv_vocoder) against independent
// references compiled separately: MMDVMHost CP25Audio / CAMBEFEC (IMBE FEC, interleave, whitening), MMDVMHost
// CYSFPayload (YSF VW regeneration) and the network record templates of MMDVMHost and DroidStar.
// XCHECK_NEGATIVO=1 flips one bit of our output in every comparison: every comparison must then fail.
// SPDX-License-Identifier: GPL-3.0-or-later
#include "P25Audio.h"
#include "P25Utils.h"
#include "AMBEFEC.h"
#include "YSFPayload.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
extern "C" {
#include "dvcodec/dv_vocoder.h"
#include "dvp25/p25.h"
#include "dvysf/ysf.h"
#include "dvysf/ysf_voice.h"
}
#include "p25_templates.inc"
void Log(unsigned int, const char*, ...) {}   // the references log; not needed here

static int cmp = 0, fails = 0; static bool neg = false;
static void check(const unsigned char* ours, const unsigned char* ref, size_t n, const char* what, int i) {
    unsigned char o[256]; if (n > sizeof o) { fails++; cmp++; return; } memcpy(o, ours, n);
    if (neg) o[n / 2] ^= 0x10;
    cmp++;
    if (memcmp(o, ref, n) != 0) { if (++fails <= 10 && !neg) printf("FALLO %s [%d]\n", what, i); }
}

// MMDVMHost CP25Network::writeLDU1/2 composition (template + fields + IMBE) for a clear group call.
static size_t mmdvm_record(int idx, const unsigned char* imbe, unsigned dst, unsigned src, unsigned char* out) {
    static const unsigned char* T[18] = {MM_REC62, MM_REC63, MM_REC64, MM_REC65, MM_REC66, MM_REC67, MM_REC68, MM_REC69, MM_REC6A,
                                         MM_REC6B, MM_REC6C, MM_REC6D, MM_REC6E, MM_REC6F, MM_REC70, MM_REC71, MM_REC72, MM_REC73};
    static const size_t L[18] = {sizeof MM_REC62, sizeof MM_REC63, sizeof MM_REC64, sizeof MM_REC65, sizeof MM_REC66, sizeof MM_REC67,
                                 sizeof MM_REC68, sizeof MM_REC69, sizeof MM_REC6A, sizeof MM_REC6B, sizeof MM_REC6C, sizeof MM_REC6D,
                                 sizeof MM_REC6E, sizeof MM_REC6F, sizeof MM_REC70, sizeof MM_REC71, sizeof MM_REC72, sizeof MM_REC73};
    static const int O[18] = {10, 1, 5, 5, 5, 5, 5, 5, 4, 10, 1, 5, 5, 5, 5, 5, 5, 4};
    memcpy(out, T[idx], L[idx]);
    switch (0x62 + idx) {
    case 0x64: out[1] = 0x00; out[2] = 0x00; break;                         // LCF group, MFId 0
    case 0x65: out[1] = dst >> 16; out[2] = dst >> 8; out[3] = dst; break;
    case 0x66: out[1] = src >> 16; out[2] = src >> 8; out[3] = src; break;
    case 0x6A: case 0x73: out[1] = 0; out[2] = 0; break;                     // LSD
    case 0x6D: case 0x6E: case 0x6F: out[1] = out[2] = out[3] = 0; break;    // MI (clear)
    case 0x70: out[1] = 0x80; out[2] = 0; out[3] = 0; break;                 // ALGID clear, KID 0
    default: break;
    }
    memcpy(out + O[idx], imbe, 11);
    return L[idx];
}
// DroidStar P25::transmit composition (independent second source).
static size_t droidstar_record(int idx, const unsigned char* imbe, unsigned dst, unsigned src, unsigned char* out) {
    static const unsigned char* T[18] = {DS_REC62, DS_REC63, DS_REC64, DS_REC65, DS_REC66, DS_REC67, DS_REC68, DS_REC69, DS_REC6A,
                                         DS_REC6B, DS_REC6C, DS_REC6D, DS_REC6E, DS_REC6F, DS_REC70, DS_REC71, DS_REC72, DS_REC73};
    static const size_t L[18] = {22, 14, 17, 17, 17, 17, 17, 17, 16, 22, 14, 17, 17, 17, 17, 17, 17, 16};
    static const int O[18] = {10, 1, 5, 5, 5, 5, 5, 5, 4, 10, 1, 5, 5, 5, 5, 5, 5, 4};
    memcpy(out, T[idx], L[idx]);
    memcpy(out + O[idx], imbe, 11);
    if (idx == 2) out[1] = 0x00;
    if (idx == 3) { out[1] = dst >> 16; out[2] = dst >> 8; out[3] = dst; }
    if (idx == 4) { out[1] = src >> 16; out[2] = src >> 8; out[3] = src; }
    if (idx == 14) out[1] = 0x80;
    return L[idx];
}

int main() {
    neg = getenv("XCHECK_NEGATIVO") != nullptr;
    dvv_encoder* e = dvv_encoder_create(DVV_IMBE4400);
    CP25Audio audio;
    CAMBEFEC fec;
    const int N = 600;
    for (int f = 0; f < N; f++) {
        int16_t pcm[160];
        for (int i = 0; i < 160; i++) {
            double t = (f * 160 + i) / 8000.0;
            pcm[i] = (int16_t)(9000 * sin(2 * M_PI * (180 + (f % 40) * 9) * t) * (0.4 + 0.6 * fabs(sin(f * 0.07))) + 1800 * sin(2 * M_PI * 1310 * t));
        }
        unsigned char prm[11], ofec[18], air[18];
        dvv_encode(e, pcm, prm, ofec);
        dvv_imbe_fec_to_air(ofec, air);

        // 1. MMDVMHost builds the LDU from our 88 parameter bits: same air codeword, and its decoder returns our bits.
        unsigned char ldu[216]; memset(ldu, 0, sizeof ldu);
        audio.encode(ldu, prm, (unsigned)(f % 9));
        static const unsigned S[9] = {114, 262, 452, 640, 830, 1020, 1208, 1398, 1578};
        unsigned char mair[18]; CP25Utils::decode(ldu, mair, S[f % 9], S[f % 9] + 148);
        check(air, mair, 18, "IMBE aire = CP25Audio::encode", f);
        unsigned char back[11]; audio.decode(ldu, back, (unsigned)(f % 9));
        check(prm, back, 11, "parametros = CP25Audio::decode", f);
        // 2. Our air frame is a valid IMBE codeword for MMDVMHost (0 corrected errors, unchanged).
        unsigned char reg[18]; memcpy(reg, air, 18);
        unsigned errs = fec.regenerateIMBE(reg);
        unsigned char zero = (unsigned char)errs, z0 = 0;
        check(&zero, &z0, 1, "regenerateIMBE sin errores", f);
        check(reg, air, 18, "regenerateIMBE no cambia la trama", f);
        // 3. Inverse interleave.
        unsigned char rf[18]; dvv_imbe_air_to_fec(mair, rf);
        check(rf, ofec, 18, "air_to_fec(MMDVM) = nuestra FEC", f);
        // 4. Network records: ours vs MMDVMHost and DroidStar compositions.
        int idx = f % 18;
        unsigned char ours[32], mm[32], ds[32];
        size_t n = p25n_build_voice(idx, prm, 7144, 1230001, ours);
        size_t nm = mmdvm_record(idx, prm, 7144, 1230001, mm);
        size_t nd = droidstar_record(idx, prm, 7144, 1230001, ds);
        unsigned char ln[2] = {(unsigned char)n, (unsigned char)n}, lr[2] = {(unsigned char)nm, (unsigned char)nd};
        check(ln, lr, 2, "longitud de registro", idx);
        check(ours, mm, n, "registro = MMDVMHost CP25Network", idx);
        check(ours, ds, n, "registro = DroidStar P25::transmit", idx);
    }
    unsigned char end[17]; p25n_build_end(end); check(end, MM_REC80, 17, "fin 0x80 = MMDVMHost", 0); check(end, DS_REC80, 17, "fin 0x80 = DroidStar", 0);

    // 5. YSF VW: frames from our transmitter are regenerated by MMDVMHost CYSFPayload with 0 errors and unchanged.
    ysfv_tx* tx = ysfv_tx_create(); ysfv_tx_set_vw(tx, 1);
    unsigned char hdr[YSFD_BYTES], pk[YSFD_BYTES];
    ysfv_tx_start(tx, "HP6ELA", "HP6ELA", NULL, 0, hdr);
    CYSFPayload pay;
    int vwframes = 0;
    for (int f = 0; f < 500; f++) {
        int16_t pcm[160]; for (int i = 0; i < 160; i++) pcm[i] = (int16_t)(8000 * sin((f * 160 + i) * 0.037) + 1000 * sin((f * 160 + i) * 0.4));
        if (!ysfv_tx_pcm(tx, pcm, pk)) continue;
        unsigned char frame[YSF_FRAME_BYTES]; memcpy(frame, pk + 35, YSF_FRAME_BYTES);
        unsigned char before[YSF_FRAME_BYTES]; memcpy(before, frame, sizeof frame);
        unsigned errs = pay.processVoiceFRModeAudio5(frame);
        unsigned char z = (unsigned char)errs, z0 = 0;
        check(&z, &z0, 1, "VW: processVoiceFRModeAudio5 sin errores", vwframes);
        check(frame, before, YSF_FRAME_BYTES, "VW: trama sin cambios tras regenerar", vwframes);
        vwframes++;
    }
    ysfv_tx_free(tx);
    dvv_encoder_free(e);
    printf("xcheck_p25: %d comparaciones, %d fallos\n", cmp, fails);
    return neg ? (fails == cmp ? 0 : 1) : (fails ? 1 : 0);
}

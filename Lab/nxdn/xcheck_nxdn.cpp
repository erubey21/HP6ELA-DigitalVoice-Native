// Comparación bit a bit del núcleo NXDN (Sources/CDVNXDN) con las referencias:
//   MMDVMHost: CNXDNCRC, CNXDNLICH, CNXDNAudio (enlazados tal cual) y sus tablas A/B/C.
//   NXDNClients/NXDNGateway: Voice::createHeader/createTrailer/createVoice y CNXDNNetwork::writeData (extraídos).
// El vocoder es el motor de producción (dv_vocoder.c + mbelib-neo). Salida: «xcheck_nxdn: N comparaciones, F fallos».
// SPDX-License-Identifier: GPL-3.0-or-later
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#include "NXDNAudio.h"
#include "NXDNCRC.h"
#include "NXDNLICH.h"
#include "nxdngw_ref.h"

extern "C" {
#include "dvcodec/dv_vocoder.h"
#include "dvnxdn/nxdn.h"
#include "dvnxdn/nxdn_voice.h"
}

void Log(unsigned int, const char*, ...) {}   // las referencias registran; aquí no interesa

static unsigned long cmp = 0, fails = 0;
#define EXPECT(c, ...) do { cmp++; if (!(c)) { if (++fails <= 25) { std::printf("FALLO %d: ", __LINE__); std::printf(__VA_ARGS__); std::printf("\n"); } } } while (0)
static uint32_t rs = 0x1234567u;
static uint32_t rnd() { rs ^= rs << 13; rs ^= rs >> 17; rs ^= rs << 5; return rs; }
static int rb(const uint8_t* p, unsigned i) { return (p[i >> 3] >> (7 - (i & 7))) & 1; }
static void wb(uint8_t* p, unsigned i, int b) { if (b) p[i >> 3] |= (uint8_t)(0x80u >> (i & 7)); else p[i >> 3] &= (uint8_t)~(0x80u >> (i & 7)); }
static uint32_t bits(const uint8_t* p, unsigned s, unsigned n) { uint32_t v = 0; for (unsigned i = 0; i < n; i++) v = (v << 1) | (uint32_t)rb(p, s + i); return v; }

int main() {
    // Control negativo (XCHECK_NEGATIVO=1): se altera un bit de nuestra salida; el contraste DEBE fallar.
    const bool negative = std::getenv("XCHECK_NEGATIVO") != nullptr;
    // ---------------------------------------------------------------- CRC6 / CRC12
    for (int t = 0; t < 20000; t++) {
        uint8_t a[16], b[16];
        for (auto& x : a) x = (uint8_t)rnd();
        std::memcpy(b, a, sizeof a);
        unsigned n6 = 26, n12 = 80;
        if (t & 1) { nxdn_crc6_put(a, n6); CNXDNCRC::encodeCRC6(b, n6); EXPECT(!std::memcmp(a, b, 5), "CRC6 t=%d", t); }
        else { nxdn_crc12_put(a, n12); CNXDNCRC::encodeCRC12(b, n12); EXPECT(!std::memcmp(a, b, 12), "CRC12 t=%d", t); }
        uint8_t c[16]; for (auto& x : c) x = (uint8_t)rnd();
        if (t % 3 == 0) std::memcpy(c, a, sizeof c);       // una parte con CRC válido
        EXPECT((nxdn_crc6_check(c, 26) != 0) == CNXDNCRC::checkCRC6(c, 26), "check6 t=%d", t);
        EXPECT((nxdn_crc12_check(c, 80) != 0) == CNXDNCRC::checkCRC12(c, 80), "check12 t=%d", t);
    }
    // ---------------------------------------------------------------- LICH (los 256 valores)
    for (int raw = 0; raw < 256; raw++) {
        CNXDNLICH L; L.setRaw((unsigned char)raw);
        nxdn_lich l; int ok = nxdn_lich_parse((uint8_t)raw, &l);
        EXPECT(l.rfct == L.getRFCT() && l.usc == L.getFCT() && l.option == L.getOption() && l.direction == L.getDirection(), "LICH campos %02X", raw);
        unsigned char ref = L.getRaw();
        EXPECT(nxdn_lich_raw(&l) == ref, "LICH raw %02X", raw);
        EXPECT((ok != 0) == (ref == raw), "LICH paridad %02X", raw);
    }
    // ---------------------------------------------------------------- cabecera y terminador (NXDNGateway Voice)
    for (int t = 0; t < 5000; t++) {
        uint16_t src = (uint16_t)rnd(), dst = (uint16_t)rnd();
        uint8_t ours[33], ref[33];
        int trl = t & 1;
        nxdnf_build_header(ours, src, dst, 1, trl, 1);
        if (negative && t == 11) ours[9] ^= 0x01;
        if (trl) nxdngw::createTrailer(src, true, dst, ref); else nxdngw::createHeader(src, true, dst, ref);
        EXPECT(!std::memcmp(ours, ref, 33), "cabecera/terminador t=%d", t);
        nxdnf_info fi; nxdnf_parse(ref, &fi);
        EXPECT(fi.kind == (trl ? NXDNF_TRAILER : NXDNF_HEADER) && fi.facch_ok && fi.src == src && fi.dst == dst && fi.grp == 1, "parse cabecera t=%d", t);
        uint8_t a[43], b[43];
        nxdnn_build_data(a, src, dst, 1, ours);
        nxdngw::writeDataBuffer(ref, src, dst, true, b);
        EXPECT(!std::memcmp(a, b, 43), "NXDND cabecera t=%d", t);
    }
    // ---------------------------------------------------------------- voz en superbloque (NXDNGateway Voice)
    for (int t = 0; t < 3000; t++) {
        uint16_t src = (uint16_t)rnd(), tg = (uint16_t)rnd();
        const int NF = 8;                                   // 8 tramas NXDN = 32 tramas AMBE
        uint8_t params[NF * 4][7];
        for (auto& p : params) { for (int i = 0; i < 7; i++) p[i] = (uint8_t)rnd(); p[6] &= 0x80; }
        uint8_t ambe[NF * 26] = {0};                         // 13 B por pareja de tramas (98 bits)
        for (int k = 0; k < NF * 4; k++) for (unsigned i = 0; i < 49; i++) wb(ambe + (k / 2) * 13, (unsigned)(k % 2) * 49 + i, rb(params[k], i));
        uint8_t ref[NF * 33];
        nxdngw::voiceFrames(src, tg, ambe, sizeof ambe, ref);
        for (int f = 0; f < NF; f++) {
            uint8_t ours[33];
            nxdnf_build_voice(ours, (unsigned)f, src, tg, 1, 1, (const uint8_t (*)[7])params[f * 4]);
            EXPECT(!std::memcmp(ours, ref + f * 33, 33), "voz t=%d f=%d", t, f);
            nxdnf_info fi; nxdnf_parse(ref + f * 33, &fi);
            EXPECT(fi.kind == NXDNF_VOICE && fi.sacch_ok && fi.nvoice == 4 && fi.structure == (unsigned)(3 - f % 4), "parse voz t=%d", t);
            for (int k = 0; k < 4; k++) EXPECT(!std::memcmp(fi.voice[k], params[f * 4 + k], 7), "parámetros t=%d f=%d k=%d", t, f, k);
            uint8_t a[43], b[43];
            nxdnn_build_data(a, src, tg, 1, ours);
            nxdngw::writeDataBuffer(ref + f * 33, src, tg, true, b);
            EXPECT(!std::memcmp(a, b, 43), "NXDND voz t=%d", t);
        }
    }
    // ---------------------------------------------------------------- banderas de NXDND con tramas arbitrarias
    for (int t = 0; t < 20000; t++) {
        uint8_t fr[33]; for (auto& x : fr) x = (uint8_t)rnd();
        static const uint8_t firsts[] = {0x81, 0x83, 0x90, 0x92, 0x9C, 0x9E, 0x94, 0xAE};
        if (t & 1) fr[0] = firsts[rnd() % 8];
        if (t & 2) fr[5] = (rnd() & 1) ? 0x01 : 0x08;
        if (t & 4) fr[2] = (rnd() & 1) ? 0x09 : 0x08;
        bool grp = rnd() & 1;
        uint8_t a[43], b[43];
        nxdnn_build_data(a, 1234, 7144, grp, fr);
        nxdngw::writeDataBuffer(fr, 1234, 7144, grp, b);
        EXPECT(!std::memcmp(a, b, 43), "banderas t=%d", t);
    }
    // ---------------------------------------------------------------- vocoder: parámetros de red ↔ FEC (CNXDNAudio)
    dvv_encoder* enc = dvv_encoder_create(DVV_AMBE2450);
    dvv_decoder* d1 = dvv_decoder_create(DVV_AMBE2450);
    dvv_decoder* d2 = dvv_decoder_create(DVV_AMBE2450);
    CNXDNAudio audio;
    for (int t = 0; t < 4000; t++) {
        int16_t pcm[2][160];
        for (int k = 0; k < 2; k++) for (int i = 0; i < 160; i++) {
            double x = (t * 2 + k) * 160 + i;
            pcm[k][i] = (int16_t)(7000 * std::sin(x * (0.02 + 0.01 * ((t / 50) % 7))) + 1500 * std::sin(x * 0.31) + (int)(rnd() % 600) - 300);
        }
        uint8_t prm[2][7], fec[2][9];
        for (int k = 0; k < 2; k++) dvv_encode(enc, pcm[k], prm[k], fec[k]);
        uint8_t half[14] = {0};
        for (int k = 0; k < 2; k++) for (unsigned i = 0; i < 49; i++) wb(half, (unsigned)k * 49 + i, rb(prm[k], i));
        uint8_t rf[18] = {0};
        audio.encode(half, rf);
        for (int k = 0; k < 2; k++) {
            const uint8_t* r = rf + 9 * k;
            uint32_t a = 0, b = 0, c = 0;
            for (int i = 0; i < 24; i++) a = (a << 1) | (uint32_t)rb(r, nxdnaudio::A_TABLE[i]);
            for (int i = 0; i < 23; i++) b = (b << 1) | (uint32_t)rb(r, nxdnaudio::B_TABLE[i]);
            for (int i = 0; i < 25; i++) c = (c << 1) | (uint32_t)rb(r, nxdnaudio::C_TABLE[i]);
            EXPECT(a == bits(fec[k], 0, 24) && b == bits(fec[k], 24, 23) && c == bits(fec[k], 47, 25), "FEC desde parámetros t=%d k=%d", t, k);
            int16_t o1[160], o2[160];
            dvv_decode_params(d1, prm[k], o1, nullptr);
            dvv_decode_fec(d2, fec[k], o2, nullptr);
            EXPECT(!std::memcmp(o1, o2, sizeof o1), "PCM parámetros = PCM FEC t=%d", t);
        }
        uint8_t back[14] = {0};
        audio.decode(rf, back);
        EXPECT(!std::memcmp(back, half, 13) && (back[12] & 0x3F) == (half[12] & 0x3F), "CNXDNAudio::decode t=%d", t);
    }
    // ---------------------------------------------------------------- TX de producción leída por las referencias
    {
        nxdnv_tx* tx = nxdnv_tx_create();
        uint8_t pkt[43]; nxdnv_tx_start(tx, 12345, 7144, 1, pkt);
        uint8_t ref[33]; nxdngw::createHeader(12345, true, 7144, ref);
        EXPECT(!std::memcmp(pkt + 10, ref, 33) && pkt[9] == 0x05, "TX cabecera = NXDNGateway");
        int16_t pcm[160]; int packets = 0;
        for (int f = 0; f < 40; f++) {
            for (int i = 0; i < 160; i++) pcm[i] = (int16_t)(5000 * std::sin((f * 160 + i) * 0.05));
            if (nxdnv_tx_pcm(tx, pcm, pkt)) {
                nxdnf_info fi; nxdnf_parse(pkt + 10, &fi);
                EXPECT(fi.kind == NXDNF_VOICE && fi.sacch_ok && fi.structure == (unsigned)(3 - packets % 4) && pkt[9] == 0x01, "TX voz %d", packets);
                packets++;
            }
        }
        uint8_t fin[2][43]; int k = nxdnv_tx_finish(tx, &fin[0][0]);
        nxdngw::createTrailer(12345, true, 7144, ref);
        EXPECT(k == 1 && !std::memcmp(fin[0] + 10, ref, 33) && fin[0][9] == 0x09, "TX terminador = NXDNGateway");
        nxdnv_tx_free(tx);
    }
    dvv_encoder_free(enc); dvv_decoder_free(d1); dvv_decoder_free(d2);
    std::printf("xcheck_nxdn: %lu comparaciones, %lu fallos\n", cmp, fails);
    return fails ? 1 : 0;
}

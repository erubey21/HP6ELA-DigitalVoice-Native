/* Pruebas del núcleo NXDN (fase E). Se compilan con ASan/UBSan desde Scripts/test.sh.
 * SPDX-License-Identifier: GPL-3.0-or-later */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "dvcodec/dv_vocoder.h"
#include "dvnxdn/nxdn.h"
#include "dvnxdn/nxdn_voice.h"

static unsigned long checks = 0, fails = 0;
#define CHECK(c, ...) do { checks++; if (!(c)) { if (++fails <= 30) { printf("FALLO %s:%d ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } } while (0)
static uint32_t rng = 0xBADC0DEu;
static uint32_t rnd(void) { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; }

static void test_frames(void) {
    uint8_t f[33];
    nxdnf_build_header(f, 12345, 7144, 1, 0, 1);
    static const uint8_t hdr8[8] = {0x83, 0x01, 0x10, 0x00, 0x0F, 0x01, 0x00, 0x20};   /* NXDNGateway Voice.cpp HEADER */
    CHECK(!memcmp(f, hdr8, 8), "cabecera: primeros 8 bytes");
    CHECK(f[8] == (12345 >> 8) && f[9] == (12345 & 0xFF) && f[10] == (7144 >> 8) && f[11] == (7144 & 0xFF), "IDs");
    nxdnf_info i;
    CHECK(nxdnf_parse(f, &i) && i.kind == NXDNF_HEADER && i.src == 12345 && i.dst == 7144 && i.grp && i.facch_ok, "parse cabecera");
    /* CRC12 dañado en la primera copia: la segunda sigue valiendo */
    f[12] ^= 0x10;
    CHECK(nxdnf_parse(f, &i) && i.kind == NXDNF_HEADER && i.facch_ok, "segunda copia FACCH1");
    f[26] ^= 0x10;
    CHECK(nxdnf_parse(f, &i) && i.kind == NXDNF_OTHER && !i.facch_ok, "ambas copias dañadas");
    nxdnf_build_header(f, 1, 2, 1, 1, 1);
    CHECK(nxdnf_parse(f, &i) && i.kind == NXDNF_TRAILER, "terminador");
    f[0] ^= 0x01;
    CHECK(!nxdnf_parse(f, &i) && i.kind == NXDNF_INVALID, "paridad LICH");

    uint8_t v[4][7];
    for (int k = 0; k < 4; k++) { for (int b = 0; b < 7; b++) v[k][b] = (uint8_t)rnd(); v[k][6] &= 0x80; }
    for (unsigned sf = 0; sf < 4; sf++) {
        nxdnf_build_voice(f, sf, 12345, 7144, 1, 1, (const uint8_t (*)[7])v);
        CHECK(f[0] == 0xAE && f[1] == (uint8_t)(((3 - sf) << 6) | 1), "LICH/estructura sf=%u", sf);
        CHECK(nxdnf_parse(f, &i) && i.kind == NXDNF_VOICE && i.sacch_ok && i.nvoice == 4 && !memcmp(i.voice, v, sizeof v), "voz sf=%u", sf);
        f[3] ^= 0x04;
        CHECK(nxdnf_parse(f, &i) && !i.sacch_ok, "CRC6 SACCH sf=%u", sf);
    }
    /* robo de la primera mitad: solo 2 tramas de voz */
    nxdnf_build_voice(f, 0, 1, 2, 1, 1, (const uint8_t (*)[7])v);
    nxdn_lich l = {NXDN_RFCT_RDCH, NXDN_USC_SACCH_SS, NXDN_STEAL_FACCH1_1, 1};
    f[0] = nxdn_lich_raw(&l);
    CHECK(nxdnf_parse(f, &i) && i.nvoice == 2 && !memcmp(i.voice[2], v[2], 7), "FACCH1 en la primera mitad");
    /* red */
    uint8_t b[43];
    nxdnn_packet p;
    nxdnn_build_poll(b, "hp6ela", 7144);
    CHECK(!memcmp(b, "NXDNPHP6ELA    ", 15) && b[15] == 0x1B && b[16] == 0xE8, "sondeo");
    CHECK(nxdnn_parse(b, 17, &p) == NXDNN_POLL && p.tg == 7144 && !strcmp(p.callsign, "HP6ELA"), "parse sondeo");
    nxdnn_build_unlink(b, "HP6ELA", 7144);
    CHECK(nxdnn_parse(b, 17, &p) == NXDNN_UNLINK, "desenlace");
    CHECK(nxdnn_parse(b, 16, &p) == NXDNN_INVALID, "longitud");
    nxdnf_build_header(f, 12345, 7144, 1, 1, 1);
    nxdnn_build_data(b, 12345, 7144, 1, f);
    CHECK(nxdnn_parse(b, 43, &p) == NXDNN_DATA && p.src == 12345 && p.dst == 7144 && p.flags == 0x09 && p.frame == b + 10, "datos");
    CHECK(nxdnn_parse(b, 42, &p) == NXDNN_INVALID && nxdnn_parse(NULL, 0, &p) == NXDNN_INVALID, "datos corto / nulo");
}

static int16_t src_pcm[64][160];
static uint8_t pk[24][43];

static int build_call(uint16_t src, int nframes) {
    nxdnv_tx* t = nxdnv_tx_create();
    int n = 0;
    nxdnv_tx_start(t, src, 7144, 1, pk[n++]);
    for (int f = 0; f < nframes; f++) if (nxdnv_tx_pcm(t, src_pcm[f], pk[n])) n++;
    uint8_t fin[2][43]; int k = nxdnv_tx_finish(t, &fin[0][0]);
    for (int i = 0; i < k; i++) memcpy(pk[n++], fin[i], 43);
    nxdnv_tx_free(t);
    return n;
}

static void test_voice(void) {
    for (int f = 0; f < 64; f++) for (int i = 0; i < 160; i++) src_pcm[f][i] = (int16_t)(7000 * sin((f * 160 + i) * 0.027) + 2500 * sin((f * 160 + i) * 0.19));
    int n = build_call(12345, 40);                  /* 40 tramas = 10 paquetes de voz + cabecera + terminador */
    CHECK(n == 12, "paquetes %d", n);
    dvv_encoder* e = dvv_encoder_create(DVV_AMBE2450); dvv_decoder* d = dvv_decoder_create(DVV_AMBE2450);
    static int16_t ref[64 * 160], out[64 * 160 + NXDNV_MAX_SAMPLES];
    for (int f = 0; f < 40; f++) { uint8_t prm[7]; dvv_encode(e, src_pcm[f], prm, NULL); dvv_decode_params(d, prm, ref + f * 160, NULL); }
    dvv_encoder_free(e); dvv_decoder_free(d);
    nxdnv_rx* rx = nxdnv_rx_create();
    nxdnv_rx_info info; int total = 0, starts = 0, ends = 0;
    for (int i = 0; i < n; i++) {
        nxdnn_packet p; CHECK(nxdnn_parse(pk[i], 43, &p) == NXDNN_DATA, "parse");
        total += nxdnv_rx_packet(rx, &p, out + total, &info);
        if (info.event == NXDNV_EV_START) starts++;
        if (info.event == NXDNV_EV_END) ends++;
    }
    CHECK(starts == 1 && ends == 1 && info.terminated, "eventos");
    CHECK(total == 40 * 160 && !memcmp(out, ref, 40 * 160 * 2), "audio idéntico a la referencia del motor (%d)", total);
    CHECK(info.src == 12345 && info.dst == 7144 && info.grp && info.frames == 40 && info.lost == 0 && info.duplicates == 0, "campos");
    /* pérdida de un paquete y duplicado */
    n = build_call(12345, 40);
    int order[] = {0, 1, 2, 3, 3, 5, 6, 7, 8, 9, 10, 11};
    total = 0;
    for (unsigned k = 0; k < sizeof order / sizeof order[0]; k++) { nxdnn_packet p; nxdnn_parse(pk[order[k]], 43, &p); total += nxdnv_rx_packet(rx, &p, out + total, &info); }
    CHECK(info.lost == 1 && info.duplicates == 1 && info.concealed == 4 && info.frames == 36 && total == 40 * 160, "pérdida %u dup %u ocult %u tramas %u", info.lost, info.duplicates, info.concealed, info.frames);
    /* copia del terminador y terminador suelto */
    { nxdnn_packet p; nxdnn_parse(pk[11], 43, &p); CHECK(nxdnv_rx_packet(rx, &p, out, &info) == 0 && info.event == NXDNV_EV_NONE && !nxdnv_rx_active(rx), "terminador repetido"); }
    /* inactividad */
    n = build_call(12345, 20);
    for (int i = 0; i < n - 1; i++) { nxdnn_packet p; nxdnn_parse(pk[i], 43, &p); nxdnv_rx_packet(rx, &p, out, &info); }
    CHECK(nxdnv_rx_idle(rx, 400, 1000, &info) == 0 && nxdnv_rx_idle(rx, 1500, 1000, &info) == 1 && !info.terminated, "fin por inactividad");
    /* cambio de origen */
    n = build_call(12345, 8);
    { nxdnn_packet p; nxdnn_parse(pk[1], 43, &p); nxdnv_rx_packet(rx, &p, out, &info); }
    build_call(3141, 8);
    { nxdnn_packet p; nxdnn_parse(pk[1], 43, &p); nxdnv_rx_packet(rx, &p, out, &info); CHECK(info.event == NXDNV_EV_START && info.src == 3141, "otro origen"); }
    /* tramas aleatorias (ASan/UBSan) */
    for (int t = 0; t < 30000; t++) {
        uint8_t b[43]; for (int k = 0; k < 43; k++) b[k] = (uint8_t)rnd();
        memcpy(b, "NXDND", 5);
        nxdnn_packet p; nxdnn_parse(b, 43, &p);
        int ns = nxdnv_rx_packet(rx, &p, out, &info);
        CHECK(ns >= 0 && ns <= NXDNV_MAX_SAMPLES, "límite de muestras %d", ns);
        if (t % 50 == 0) nxdnv_rx_idle(rx, 2000, 1000, &info);
    }
    nxdnv_rx_free(rx);
}

typedef struct { int polls, unlinks, datas, datain; nxdnl_event last; } sim;
static int ssend(void* c, const uint8_t* d, size_t n) {
    sim* s = c;
    if (n == 17 && d[4] == 'P') s->polls++;
    if (n == 17 && d[4] == 'U') s->unlinks++;
    if (n == 43) s->datas++;
    return 0;
}
static void sev(void* c, const nxdnl_event* e) { sim* s = c; if (e->kind == 1) { s->last = *e; s->last.packet = NULL; } else s->datain++; }

static void test_link(void) {
    nxdnl_config c; nxdnl_config_init(&c, "HP6ELA", 7144);
    sim s; memset(&s, 0, sizeof s);
    nxdnl* l = nxdnl_create(&c, ssend, sev, &s);
    nxdnl_config z = c; z.tg = 0;
    CHECK(l && !nxdnl_create(&z, ssend, sev, &s), "create");
    uint64_t t = 5000;
    nxdnl_start(l, t);
    CHECK(nxdnl_get_state(l) == NXDNL_LINKING && s.polls == 1, "sondeo inicial");
    uint8_t poll[17]; nxdnn_build_poll(poll, "HP6ELA", 7144);
    nxdnl_handle(l, poll, 17, t + 30);
    CHECK(nxdnl_get_state(l) == NXDNL_LINKED, "enlazado");
    uint8_t f[33], d[43];
    nxdnf_build_header(f, 3141, 7144, 1, 0, 1); nxdnn_build_data(d, 3141, 7144, 1, f);
    nxdnl_handle(l, d, 43, t + 40);
    nxdnn_build_data(d, 3141, 9999, 1, f);
    nxdnl_handle(l, d, 43, t + 50);
    nxdnn_build_data(d, 3141, 7144, 0, f);
    nxdnl_handle(l, d, 43, t + 60);
    nxdnl_stats st; nxdnl_get_stats(l, &st);
    CHECK(s.datain == 1 && st.data_other_tg == 2, "solo grupo al TG enlazado (%d, %llu)", s.datain, (unsigned long long)st.data_other_tg);
    CHECK(nxdnl_send_data(l, d) == -2, "TX bloqueada por defecto");
    nxdnl_set_tx_allowed(l, 1);
    CHECK(nxdnl_send_data(l, d) == 0 && s.datas == 1, "TX permitida");
    for (int i = 0; i < 40 && nxdnl_get_state(l) == NXDNL_LINKED; i++) { t += 1000; nxdnl_tick(l, t); }
    CHECK(nxdnl_get_state(l) == NXDNL_BACKOFF && s.last.reason == NXDNL_R_LINK_LOST, "enlace perdido");
    CHECK(nxdnl_send_data(l, d) == -1, "sin enlace");
    t += 3000; nxdnl_tick(l, t);
    nxdnl_handle(l, poll, 17, t);
    CHECK(nxdnl_get_state(l) == NXDNL_LINKED && nxdnl_send_data(l, d) == -2, "reconexión sin TX");
    nxdnl_stop(l, t);
    CHECK(s.unlinks == 3 && nxdnl_get_state(l) == NXDNL_IDLE, "3 × NXDNU");
    int p0 = s.polls;
    for (int i = 0; i < 60; i++) { t += 1000; nxdnl_tick(l, t); }
    CHECK(s.polls == p0, "sin reintentos tras desconexión manual");
    nxdnl_start(l, t);
    for (int i = 0; i < 12; i++) { t += 1000; nxdnl_tick(l, t); }
    CHECK(nxdnl_get_state(l) == NXDNL_BACKOFF && s.last.reason == NXDNL_R_NO_REPLY, "sin respuesta");
    for (int i = 0; i < 20000; i++) {
        uint8_t b[64]; size_t n = rnd() % 64;
        for (size_t k = 0; k < n; k++) b[k] = (uint8_t)rnd();
        if (n >= 5 && (rnd() & 1)) { memcpy(b, "NXDN", 4); b[4] = "PUDX"[rnd() % 4]; n = (rnd() & 1) ? 17 : 43; }
        nxdnl_handle(l, b, n, t + (uint64_t)i);
    }
    CHECK(1, "datagramas aleatorios");
    nxdnl_free(l);
}

int main(void) {
    test_frames();
    test_voice();
    test_link();
    printf("test_nxdn: %lu comprobaciones, %lu fallos\n", checks, fails);
    return fails ? 1 : 0;
}

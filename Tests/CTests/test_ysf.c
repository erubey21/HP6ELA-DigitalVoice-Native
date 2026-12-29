/* Pruebas del núcleo YSF DN (fase E). Se compilan con ASan/UBSan desde Scripts/test.sh.
 * SPDX-License-Identifier: GPL-3.0-or-later */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "dvcodec/dv_vocoder.h"
#include "dvysf/ysf.h"
#include "dvysf/ysf_voice.h"

static unsigned long checks = 0, fails = 0;
#define CHECK(c, ...) do { checks++; if (!(c)) { if (++fails <= 30) { printf("FALLO %s:%d ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } } while (0)
static uint32_t rng = 0xC0FFEEu;
static uint32_t rnd(void) { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; }
static void flip(uint8_t* p, unsigned bit) { p[bit >> 3] ^= (uint8_t)(0x80u >> (bit & 7)); }

/* ------------------------------------------------------------------ códigos */
static void test_codes(void) {
    for (int t = 0; t < 2000; t++) {
        ysf_fich f = {0}, g;
        f.fi = rnd() & 3; f.cs = rnd() & 3; f.cm = rnd() & 3; f.bn = rnd() & 3; f.bt = rnd() & 3; f.fn = rnd() & 7; f.ft = rnd() & 7;
        f.dev = rnd() & 1; f.mr = rnd() & 7; f.voip = rnd() & 1; f.dt = rnd() & 3; f.sql = rnd() & 1; f.sq = rnd() & 0x7F;
        uint8_t fr[YSF_FRAME_BYTES] = {0};
        ysf_sync_put(fr);
        CHECK(ysf_sync_check(fr) == 0, "sync");
        ysf_fich_encode(&f, fr);
        for (int e = 0; e < t % 5; e++) flip(fr, 40 + rnd() % 200);
        CHECK(ysf_fich_decode(fr, &g) == 1, "FICH decode t=%d", t);
        CHECK(memcmp(&f, &g, sizeof f) == 0, "FICH campos t=%d", t);
    }
    /* FICH destruido: debe rechazarse (CRC o Golay) casi siempre */
    int rejected = 0;
    for (int t = 0; t < 500; t++) {
        uint8_t fr[YSF_FRAME_BYTES]; for (int i = 0; i < YSF_FRAME_BYTES; i++) fr[i] = (uint8_t)rnd();
        if (!ysf_fich_decode(fr, NULL)) rejected++;
    }
    CHECK(rejected >= 495, "FICH aleatorio rechazado %d/500", rejected);
    for (int t = 0; t < 500; t++) {
        uint8_t c1[20], c2[20], o1[20], o2[20], fr[YSF_FRAME_BYTES] = {0};
        for (int i = 0; i < 20; i++) { c1[i] = (uint8_t)('A' + rnd() % 26); c2[i] = (uint8_t)(' ' + rnd() % 64); }
        ysf_csd_encode(fr, c1, c2);
        for (int e = 0; e < t % 6; e++) flip(fr, 240 + rnd() % 720);
        int v = ysf_csd_decode(fr, o1, o2);
        CHECK(v == 3 && !memcmp(c1, o1, 20) && !memcmp(c2, o2, 20), "CSD t=%d v=%d", t, v);
    }
    for (int t = 0; t < 500; t++) {
        uint8_t d[10], o[10], fr[YSF_FRAME_BYTES] = {0};
        for (int i = 0; i < 10; i++) d[i] = (uint8_t)rnd();
        ysf_vd2_dch_encode(fr, d);
        for (int e = 0; e < t % 4; e++) { unsigned s = rnd() % 5; flip(fr, 240 + s * 144 + rnd() % 40); }
        CHECK(ysf_vd2_dch_decode(fr, o) == 1 && !memcmp(d, o, 10), "DCH t=%d", t);
    }
    /* VCH: ida y vuelta exacta con tramas AMBE+2 válidas del propio codificador; un error por triplete se corrige */
    dvv_encoder* enc = dvv_encoder_create(DVV_AMBE2450);
    for (int t = 0; t < 1000; t++) {
        int16_t pcm[160]; for (int i = 0; i < 160; i++) pcm[i] = (int16_t)(6000 * sin((t * 160 + i) * 0.05));
        uint8_t fec[9], back[9], fr[YSF_FRAME_BYTES] = {0};
        CHECK(dvv_encode(enc, pcm, NULL, fec) == 0, "encode");
        int idx = t % 5;
        ysf_vd2_vch_put(fr, idx, fec);
        CHECK(ysf_vd2_vch_get(fr, idx, back) == 0 && !memcmp(fec, back, 9), "VCH t=%d", t);
        unsigned trip = rnd() % 27, k = trip * 3 + rnd() % 3, n = (k % 26) * 4 + k / 26;
        flip(fr, 240 + 40 + idx * 144 + n);
        CHECK(ysf_vd2_vch_get(fr, idx, back) == 1 && !memcmp(fec, back, 9), "VCH 1 error t=%d", t);
    }
    dvv_encoder_free(enc);
}

/* ------------------------------------------------------------------ red */
static void test_network(void) {
    uint8_t b[YSFD_BYTES], fr[YSF_FRAME_BYTES];
    for (int i = 0; i < YSF_FRAME_BYTES; i++) fr[i] = (uint8_t)i;
    ysfn_packet p;
    ysfn_build_poll(b, "hp6ela");
    CHECK(ysfn_parse(b, YSFP_BYTES, &p) == YSFN_POLL && !strcmp(p.gateway, "HP6ELA"), "poll");
    CHECK(!memcmp(b, "YSFPHP6ELA    ", 14), "poll bytes");
    ysfn_build_unlink(b, "HP6ELA");
    CHECK(ysfn_parse(b, YSFP_BYTES, &p) == YSFN_UNLINK, "unlink");
    ysfn_build_data(b, "HP6ELA", "HP6ELA", "ALL", 77, 1, fr);
    CHECK(ysfn_parse(b, YSFD_BYTES, &p) == YSFN_DATA && p.counter == 77 && p.end == 1 && !strcmp(p.dst, "ALL") &&
          !memcmp(p.frame, fr, YSF_FRAME_BYTES) && b[34] == ((77 << 1) | 1), "data");
    CHECK(ysfn_parse(b, YSFD_BYTES - 1, &p) == YSFN_INVALID, "data corto");
    CHECK(ysfn_parse((const uint8_t*)"YSFS00001", 9, &p) == YSFN_STATUS, "status");
    CHECK(ysfn_parse((const uint8_t*)"XYZD", 4, &p) == YSFN_INVALID, "basura");
    CHECK(ysfn_parse(NULL, 0, &p) == YSFN_INVALID, "nulo");
}

/* ------------------------------------------------------------------ voz */
#define NFR 52
static int16_t src_pcm[NFR][160];
static uint8_t pk[64][YSFD_BYTES];

static int build_call(const char* src, int nframes) {
    ysfv_tx* tx = ysfv_tx_create();
    int n = 0;
    ysfv_tx_start(tx, "HP6ELA", src, NULL, 0, pk[n++]);
    for (int f = 0; f < nframes; f++) if (ysfv_tx_pcm(tx, src_pcm[f], pk[n])) n++;
    uint8_t fin[2][YSFD_BYTES];
    int k = ysfv_tx_finish(tx, &fin[0][0]);
    for (int i = 0; i < k; i++) memcpy(pk[n++], fin[i], YSFD_BYTES);
    CHECK(ysfv_tx_frames(tx) == (uint32_t)nframes, "frames tx");
    ysfv_tx_free(tx);
    return n;
}

static void test_voice(void) {
    for (int f = 0; f < NFR; f++) for (int i = 0; i < 160; i++) src_pcm[f][i] = (int16_t)(8000 * sin((f * 160 + i) * 0.031) + 2000 * sin((f * 160 + i) * 0.17));
    int n = build_call("hp6ela", 50);      /* 50 tramas = 10 paquetes de voz + cabecera + terminador */
    CHECK(n == 12, "paquetes %d", n);
    /* referencia: mismo PCM por el motor directamente */
    dvv_encoder* e = dvv_encoder_create(DVV_AMBE2450);
    dvv_decoder* d = dvv_decoder_create(DVV_AMBE2450);
    static int16_t ref[NFR * 160];
    for (int f = 0; f < 50; f++) { uint8_t fec[9]; dvv_encode(e, src_pcm[f], NULL, fec); dvv_decode_fec(d, fec, ref + f * 160, NULL); }
    dvv_encoder_free(e); dvv_decoder_free(d);

    ysfv_rx* rx = ysfv_rx_create();
    static int16_t out[NFR * 160 + YSFV_MAX_SAMPLES];
    int total = 0, starts = 0, ends = 0;
    ysfv_rx_info info;
    for (int i = 0; i < n; i++) {
        ysfn_packet p;
        CHECK(ysfn_parse(pk[i], YSFD_BYTES, &p) == YSFN_DATA, "parse");
        CHECK(p.counter == (uint8_t)i, "contador %d", i);
        int s = ysfv_rx_packet(rx, &p, out + total, &info);
        total += s;
        if (info.event == YSFV_EV_START) starts++;
        if (info.event == YSFV_EV_END) ends++;
    }
    CHECK(starts == 1 && ends == 1 && info.terminated, "eventos %d %d", starts, ends);
    CHECK(total == 50 * 160, "muestras %d", total);
    CHECK(!memcmp(out, ref, 50 * 160 * sizeof(int16_t)), "audio idéntico a la referencia del motor");
    CHECK(!strcmp(info.src, "HP6ELA") && !strcmp(info.dst, "ALL") && info.dt == YSF_DT_VD_MODE2 && info.dgid == 0, "campos");
    CHECK(info.frames == 50 && info.lost == 0 && info.concealed == 0 && info.fich_invalid == 0, "contadores");

    /* pérdida de un paquete, duplicado y tardío */
    n = build_call("HP6ELA", 50);
    total = 0;
    int order[] = {0, 1, 2, 4, 4, 5, 3, 6, 7, 8, 9, 10, 11};
    for (unsigned i = 0; i < sizeof order / sizeof order[0]; i++) {
        ysfn_packet p; ysfn_parse(pk[order[i]], YSFD_BYTES, &p);
        total += ysfv_rx_packet(rx, &p, out + total, &info);
    }
    CHECK(info.lost == 1 && info.concealed == 5 && info.duplicates == 2, "pérdidas %u ocultadas %u duplicados %u", info.lost, info.concealed, info.duplicates);
    CHECK(info.frames == 45 && total == 50 * 160, "con pérdida: tramas %u muestras %d", info.frames, total);

    /* copia del terminador y paquete atrasado tras el fin: no abren llamada fantasma */
    {
        ysfn_packet p; ysfn_parse(pk[11], YSFD_BYTES, &p);
        int ns = ysfv_rx_packet(rx, &p, out, &info);
        CHECK(ns == 0 && info.event == YSFV_EV_NONE && !ysfv_rx_active(rx), "terminador duplicado");
        ysfn_parse(pk[9], YSFD_BYTES, &p);
        ns = ysfv_rx_packet(rx, &p, out, &info);
        CHECK(ns == 0 && info.event == YSFV_EV_NONE && !ysfv_rx_active(rx), "paquete tardío tras el fin");
        ysfv_rx_idle(rx, 1500, 1000, &info);
        ysfn_parse(pk[11], YSFD_BYTES, &p);
        ns = ysfv_rx_packet(rx, &p, out, &info);
        CHECK(ns == 0 && info.event == YSFV_EV_NONE && !ysfv_rx_active(rx), "terminador suelto sin llamada");
    }

    /* fin por inactividad (sin terminador) */
    n = build_call("HP6ELA", 20);
    for (int i = 0; i < n - 1; i++) { ysfn_packet p; ysfn_parse(pk[i], YSFD_BYTES, &p); ysfv_rx_packet(rx, &p, out, &info); }
    CHECK(ysfv_rx_active(rx), "activa");
    CHECK(ysfv_rx_idle(rx, 500, 1000, &info) == 0, "aún no");
    CHECK(ysfv_rx_idle(rx, 1200, 1000, &info) == 1 && info.event == YSFV_EV_END && !info.terminated, "fin por inactividad");

    /* origen nuevo sin terminador del anterior → llamada nueva */
    n = build_call("HP6ELA", 10);
    { ysfn_packet p; ysfn_parse(pk[1], YSFD_BYTES, &p); ysfv_rx_packet(rx, &p, out, &info); }
    int n2 = build_call("HP3ICC", 10);
    { ysfn_packet p; ysfn_parse(pk[0], YSFD_BYTES, &p); ysfv_rx_packet(rx, &p, out, &info);
      CHECK(info.event == YSFV_EV_START && !strcmp(info.src, "HP3ICC"), "cambio de origen"); }
    (void)n2;

    /* DG-ID de TX (00–99) en cabecera, comunicaciones y terminador; el receptor lo muestra */
    for (int dg = 0; dg <= 99; dg += 11) {
        ysfv_tx* tx = ysfv_tx_create();
        uint8_t p0[YSFD_BYTES], p1[YSFD_BYTES], fin[2][YSFD_BYTES];
        ysfv_tx_start(tx, "HP6ELA", "HP6ELA", NULL, (uint8_t)dg, p0);
        int got = 0; for (int f = 0; f < 5; f++) got |= ysfv_tx_pcm(tx, src_pcm[f], p1);
        int k = ysfv_tx_finish(tx, &fin[0][0]);
        ysf_fich a, b, c;
        CHECK(got && k == 1 && ysf_fich_decode(p0 + 35, &a) && ysf_fich_decode(p1 + 35, &b) && ysf_fich_decode(fin[0] + 35, &c) &&
              a.sq == dg && b.sq == dg && c.sq == dg, "DG-ID TX %d", dg);
        ysfn_packet p; ysfn_parse(p1, YSFD_BYTES, &p);
        ysfv_rx* r2 = ysfv_rx_create(); ysfv_rx_packet(r2, &p, out, &info);
        CHECK(info.dgid == dg, "DG-ID RX %d", dg);
        ysfv_rx_free(r2); ysfv_tx_free(tx);
    }

    /* Phase F: Voice FR («VW», IMBE). TX → RX round trip must equal a direct IMBE decode of the same FEC frames. */
    {
        ysfv_tx* tx = ysfv_tx_create();
        ysfv_tx_set_vw(tx, 1);
        CHECK(ysfv_tx_is_vw(tx) == 1, "VW: modo TX");
        uint8_t h[YSFD_BYTES], c[2][YSFD_BYTES], fin[2][YSFD_BYTES];
        ysfv_tx_start(tx, "HP6ELA", "HP6ELA", NULL, 0, h);
        int nc = 0;
        for (int f = 0; f < 10; f++) { if (ysfv_tx_pcm(tx, src_pcm[f % 5], c[nc])) nc++; }
        int k = ysfv_tx_finish(tx, &fin[0][0]);
        ysf_fich fh, fc, ft;
        CHECK(nc == 2 && k == 1 && ysf_fich_decode(h + 35, &fh) && ysf_fich_decode(c[0] + 35, &fc) && ysf_fich_decode(fin[0] + 35, &ft) &&
              fh.dt == YSF_DT_VOICE_FR && fc.dt == YSF_DT_VOICE_FR && ft.dt == YSF_DT_VOICE_FR && fc.ft == 6 &&
              fh.fi == YSF_FI_HEADER && ft.fi == YSF_FI_TERMINATOR, "VW: cabecera, comunicaciones y terminador con DT 3");
        CHECK(ysf_vw_first_vch(&fc) == 0, "VW: FT 6 lleva 5 VCH");
        /* reference: decode the VCHs directly with an independent IMBE decoder */
        dvv_decoder* ref = dvv_decoder_create(DVV_IMBE4400);
        int16_t refpcm[10 * 160]; int rn = 0;
        for (int pk = 0; pk < 2; pk++) for (int i = 0; i < 5; i++) {
            uint8_t fec[YSF_IMBE_FEC_BYTES]; ysf_vw_vch_get(c[pk] + 35, i, fec);
            dvv_decode_fec(ref, fec, refpcm + 160 * rn++, NULL);
        }
        dvv_decoder_free(ref);
        ysfv_rx* r = ysfv_rx_create();
        int16_t got[2 * YSFV_MAX_SAMPLES]; int gn = 0;
        ysfn_packet p;
        ysfn_parse(h, YSFD_BYTES, &p); gn += ysfv_rx_packet(r, &p, got + gn, &info);
        ysfn_parse(c[0], YSFD_BYTES, &p); gn += ysfv_rx_packet(r, &p, got + gn, &info);
        ysfn_parse(c[1], YSFD_BYTES, &p); gn += ysfv_rx_packet(r, &p, got + gn, &info);
        CHECK(gn == 1600 && info.dt == YSF_DT_VOICE_FR && info.vw_frames == 10 && info.unsupported == 0, "VW: 10 tramas decodificadas (%d muestras)", gn);
        CHECK(gn == 1600 && memcmp(got, refpcm, sizeof refpcm) == 0, "VW: audio idéntico a la decodificación IMBE directa");
        double e = 0; for (int i = 0; i < gn; i++) e += (double)got[i] * got[i];
        CHECK(gn > 0 && sqrt(e / gn) > 300.0, "VW: audio no silencioso (RMS %.0f)", gn ? sqrt(e / gn) : 0.0);
        ysfn_parse(fin[0], YSFD_BYTES, &p); ysfv_rx_packet(r, &p, got, &info);
        CHECK(info.event == YSFV_EV_END && info.terminated, "VW: terminador cierra la llamada");
        ysfv_rx_free(r); ysfv_tx_free(tx);
    }
    /* VW frame FN 0 / FT 1 (first frame of a header-less call): voice only in VCH 3..4 */
    {
        uint8_t fr[YSF_FRAME_BYTES] = {0}, b[YSFD_BYTES];
        ysf_sync_put(fr);
        ysf_fich f; ysf_fich_default_dn(&f, YSF_FI_COMMUNICATIONS, 0, 0); f.dt = YSF_DT_VOICE_FR; f.ft = 1;
        ysf_fich_encode(&f, fr);
        ysfn_build_data(b, "X", "VWFN0", "ALL", 0, 0, fr);
        ysfn_packet p; ysfn_parse(b, YSFD_BYTES, &p);
        ysfv_rx* r = ysfv_rx_create();
        int ns = ysfv_rx_packet(r, &p, out, &info);
        CHECK(ns == 2 * 160 && info.vw_frames == 2, "VW FN0/FT1: solo VCH 3 y 4 (%d muestras)", ns);
        ysfv_rx_free(r);
    }
    /* data FR is still not voice */
    {
        uint8_t fr[YSF_FRAME_BYTES] = {0}, b[YSFD_BYTES];
        ysf_sync_put(fr);
        ysf_fich f; ysf_fich_default_dn(&f, YSF_FI_COMMUNICATIONS, 0, 0); f.dt = YSF_DT_DATA_FR;
        ysf_fich_encode(&f, fr);
        ysfn_build_data(b, "X", "DFTEST", "ALL", 0, 0, fr);
        ysfn_packet p; ysfn_parse(b, YSFD_BYTES, &p);
        ysfv_rx* r = ysfv_rx_create();
        int ns = ysfv_rx_packet(r, &p, out, &info);
        CHECK(ns == 0 && info.unsupported == 1 && info.dt == YSF_DT_DATA_FR, "datos FR: no son voz");
        ysfv_rx_free(r);
    }
    /* DN after VW on the same transmitter: back to AMBE+2 VD mode 2 */
    {
        ysfv_tx* tx = ysfv_tx_create();
        ysfv_tx_set_vw(tx, 1); ysfv_tx_set_vw(tx, 0);
        uint8_t h[YSFD_BYTES], c1[YSFD_BYTES];
        ysfv_tx_start(tx, "HP6ELA", "HP6ELA", NULL, 0, h);
        int got = 0; for (int f = 0; f < 5; f++) got |= ysfv_tx_pcm(tx, src_pcm[f], c1);
        ysf_fich fc;
        CHECK(got && ysf_fich_decode(c1 + 35, &fc) && fc.dt == YSF_DT_VD_MODE2, "DN tras VW: DT 2");
        ysfv_tx_free(tx);
    }
    ysfv_rx_free(rx);
}

/* ------------------------------------------------------------------ enlace */
typedef struct { uint8_t last[256]; size_t lastn; int sent; int unlinks; int polls; int datas; int options; int states[16]; int nstates; ysfl_event lastev; int datain; } sim;
static int sim_send(void* c, const uint8_t* d, size_t n) {
    sim* s = c; memcpy(s->last, d, n < 256 ? n : 256); s->lastn = n; s->sent++;
    if (n == 14 && d[3] == 'U') s->unlinks++;
    if (n == 14 && d[3] == 'P') s->polls++;
    if (n == YSFD_BYTES) s->datas++;
    if (n == YSFO_BYTES && d[3] == 'O') s->options++;
    return 0;
}
static void sim_ev(void* c, const ysfl_event* e) {
    sim* s = c;
    if (e->kind == 1) { if (s->nstates < 16) s->states[s->nstates++] = (int)e->state; s->lastev = *e; s->lastev.packet = NULL; }
    if (e->kind == 2) s->datain++;
}

static void test_link(void) {
    ysfl_config c; ysfl_config_init(&c, "hp6ela");
    sim s; memset(&s, 0, sizeof s);
    ysfl* l = ysfl_create(&c, sim_send, sim_ev, &s);
    CHECK(l != NULL, "create");
    ysfl_config bad = c; bad.lost_ms = 1000; bad.poll_ms = 5000;
    CHECK(ysfl_create(&bad, sim_send, sim_ev, &s) == NULL, "config no válida");
    uint64_t t = 1000;
    ysfl_start(l, t);
    CHECK(ysfl_get_state(l) == YSFL_LINKING && s.polls == 1 && !memcmp(s.last, "YSFPHP6ELA    ", 14), "primer sondeo");
    uint8_t data[YSFD_BYTES] = {0}, fr[YSF_FRAME_BYTES] = {0};
    ysfn_build_data(data, "REF", "X", "ALL", 0, 0, fr);
    ysfl_handle(l, data, YSFD_BYTES, t + 10);
    CHECK(s.datain == 0, "datos antes del enlace: ignorados");
    t += 1000; ysfl_tick(l, t);
    CHECK(s.polls == 2, "sondeo de enlace cada 1 s");
    uint8_t reply[YSFP_BYTES]; memcpy(reply, "YSFPPARROT    ", 14);
    ysfl_handle(l, reply, 14, t + 40);
    CHECK(ysfl_get_state(l) == YSFL_LINKED && !strcmp(s.lastev.reflector, "PARROT"), "enlazado");
    ysfl_stats st; ysfl_get_stats(l, &st); CHECK(st.rtt_ms == 40 && st.links == 1, "rtt %u", st.rtt_ms);
    CHECK(ysfl_send_data(l, data) == -2, "TX bloqueada por defecto");
    ysfl_set_tx_allowed(l, 1);
    CHECK(ysfl_send_data(l, data) == 0 && s.datas == 1, "TX permitida");
    ysfl_handle(l, data, YSFD_BYTES, t + 100);
    CHECK(s.datain == 1, "datos recibidos");
    int p0 = s.polls;
    t += 5100; ysfl_tick(l, t);
    CHECK(s.polls == p0 + 1, "sondeo cada 5 s");
    ysfl_handle(l, reply, 14, t + 20);
    /* 30 s sin respuesta → enlace perdido, espera con fluctuación ±20 % y TX deshabilitada */
    for (int i = 0; i < 40 && ysfl_get_state(l) == YSFL_LINKED; i++) { t += 1000; ysfl_tick(l, t); }
    CHECK(ysfl_get_state(l) == YSFL_BACKOFF && s.lastev.reason == YSFL_R_LINK_LOST, "perdido");
    CHECK(s.lastev.retry_ms >= 1600 && s.lastev.retry_ms <= 2400, "espera %u", s.lastev.retry_ms);
    CHECK(ysfl_send_data(l, data) == -1, "sin enlace: no se envía");
    t += 3000; ysfl_tick(l, t);
    CHECK(ysfl_get_state(l) == YSFL_LINKING, "reintento");
    ysfl_handle(l, reply, 14, t + 10);
    CHECK(ysfl_get_state(l) == YSFL_LINKED, "re-enlazado");
    CHECK(ysfl_send_data(l, data) == -2, "la reconexión no rehabilita la TX");
    /* sin respuesta al enlazar: 10 sondeos y espera */
    ysfl_stop(l, t);
    CHECK(s.unlinks == 3 && ysfl_get_state(l) == YSFL_IDLE, "desconexión manual: 3 YSFU");
    CHECK(s.options == 0, "sin opciones configuradas no se envía YSFO");
    int before = s.sent;
    for (int i = 0; i < 100; i++) { t += 1000; ysfl_tick(l, t); }
    CHECK(s.sent == before, "sin reintentos tras desconexión manual");
    ysfl_start(l, t);
    for (int i = 0; i < 12; i++) { t += 1000; ysfl_tick(l, t); }
    CHECK(ysfl_get_state(l) == YSFL_BACKOFF && s.lastev.reason == YSFL_R_NO_REPLY, "sin respuesta");
    ysfl_network_restored(l, t);
    CHECK(ysfl_get_state(l) == YSFL_LINKING, "red restablecida → enlazar ya");
    ysfl_handle(l, reply, 14, t);
    uint8_t ul[YSFP_BYTES]; memcpy(ul, "YSFUPARROT    ", 14);
    ysfl_handle(l, ul, 14, t + 5);
    CHECK(ysfl_get_state(l) == YSFL_BACKOFF && s.lastev.reason == YSFL_R_UNLINKED_BY_REFLECTOR, "YSFU del reflector");
    /* datagramas aleatorios (ASan/UBSan) */
    ysfl_start(l, t); ysfl_handle(l, reply, 14, t);
    for (int i = 0; i < 20000; i++) {
        uint8_t b[200]; size_t n = rnd() % 200;
        for (size_t k = 0; k < n; k++) b[k] = (uint8_t)rnd();
        if (n >= 4 && (rnd() & 1)) { b[0] = 'Y'; b[1] = 'S'; b[2] = 'F'; b[3] = "PUDSIOX"[rnd() % 7]; if (rnd() & 1) n = (rnd() & 1) ? YSFD_BYTES : 14; }
        ysfl_handle(l, b, n, t + (uint64_t)i);
        ysfn_packet p; ysfn_parse(b, n, &p);
    }
    CHECK(1, "datagramas aleatorios sin fallos de memoria");
    ysfl_free(l);
}


/* ------------------------------------------------------------------ pYSFReflector3 (HP3ICC fork dab2d6f5, upstream IU5JAE)
 * Server-side behaviour read from its source (YSFReflector RunServer): with prefix=1 it rewrites the header CSD1
 * source as "<DG-ID>/<call>" and, for VD mode 2 only, the FN=1 DCH; the 35-byte YSFD header (bytes 14..23) and the
 * FICH are forwarded unchanged; VW/VD1 communication frames are forwarded untouched. Its poll reply is
 * "YSFPREFLECTOR ". Options packets (YSFO, 50 bytes) set the station's start DG-ID from the text before ';'. */
static void rewrite_like_pysf(uint8_t* pkt, const char* prefixed) {
    uint8_t* fr = pkt + 35;
    ysf_fich f;
    if (!ysf_fich_decode(fr, &f)) return;
    uint8_t field[10]; memset(field, ' ', 10); memcpy(field, prefixed, strlen(prefixed) < 10 ? strlen(prefixed) : 10);
    if (f.fi == 0) {
        uint8_t c1[20], c2[20];
        if (ysf_csd_decode(fr, c1, c2) == 3) { memcpy(c1 + 10, field, 10); ysf_csd_encode(fr, c1, c2); }
    } else if (f.fi == 1 && f.fn == 1 && f.dt == YSF_DT_VD_MODE2) {
        ysf_vd2_dch_encode(fr, field);
    }
}

static int run_rx(uint8_t (*pkts)[YSFD_BYTES], int n, int16_t* out, ysfv_rx_info* last) {
    ysfv_rx* rx = ysfv_rx_create();
    int total = 0;
    for (int i = 0; i < n; i++) {
        ysfn_packet p;
        if (ysfn_parse(pkts[i], YSFD_BYTES, &p) != YSFN_DATA) continue;
        ysfv_rx_info info;
        total += ysfv_rx_packet(rx, &p, out + total, &info);
        if (info.event == YSFV_EV_END) *last = info;
    }
    ysfv_rx_free(rx);
    return total;
}

static void test_pysf_interop(void) {
    static uint8_t orig[64][YSFD_BYTES], mod[64][YSFD_BYTES];
    static int16_t a[NFR * 160 + YSFV_MAX_SAMPLES], b[NFR * 160 + YSFV_MAX_SAMPLES];
    for (int vw = 0; vw <= 1; vw++) {
        ysfv_tx* tx = ysfv_tx_create();
        ysfv_tx_set_vw(tx, vw);
        int n = 0;
        ysfv_tx_start(tx, "HP3ICC", "HP3ICC", NULL, 31, orig[n++]);
        for (int f = 0; f < 50; f++) if (ysfv_tx_pcm(tx, src_pcm[f], orig[n])) n++;
        uint8_t fin[2][YSFD_BYTES];
        int k = ysfv_tx_finish(tx, &fin[0][0]);
        for (int i = 0; i < k; i++) memcpy(orig[n++], fin[i], YSFD_BYTES);
        ysfv_tx_free(tx);
        memcpy(mod, orig, sizeof orig);
        for (int i = 0; i < n; i++) rewrite_like_pysf(mod[i], "31/HP3ICC");
        uint8_t c1[20], c2[20];
        CHECK(ysf_csd_decode(mod[0] + 35, c1, c2) == 3 && !memcmp(c1 + 10, "31/HP3ICC ", 10), "cabecera reescrita como pYSF (vw=%d)", vw);
        ysfv_rx_info ia, ib; memset(&ia, 0, sizeof ia); memset(&ib, 0, sizeof ib);
        int na = run_rx(orig, n, a, &ia), nb = run_rx(mod, n, b, &ib);
        CHECK(na == 50 * 160 && nb == na && !memcmp(a, b, (size_t)na * sizeof(int16_t)), "audio idéntico con prefijo de sala (vw=%d)", vw);
        CHECK(!strcmp(ib.src, "HP3ICC") && ib.dgid == 31 && ib.frames == 50 && ib.terminated && ib.unsupported == 0, "origen sin prefijo, DG-ID 31 (vw=%d, src=%s)", vw, ib.src);
        CHECK(ib.dt == (vw ? YSF_DT_VOICE_FR : YSF_DT_VD_MODE2), "modo detectado (vw=%d)", vw);
    }
    /* Options packet: byte layout of YSFGateway setOptions, parsed as pYSFReflector3 does (strip, split ';', int). */
    uint8_t o[YSFO_BYTES];
    ysfn_build_options(o, "hp6ela", "31");
    CHECK(!memcmp(o, "YSFOHP6ELA    31", 16), "YSFO cabecera");
    int spaces = 1; for (int i = 16; i < YSFO_BYTES; i++) if (o[i] != ' ') spaces = 0;
    CHECK(spaces, "YSFO relleno con espacios hasta 50 bytes");
    char opt[YSF_OPTIONS_LEN + 1]; memcpy(opt, o + 14, YSF_OPTIONS_LEN); opt[YSF_OPTIONS_LEN] = 0;
    CHECK(atoi(opt) == 31 && strchr(opt, ';') == NULL, "pYSF interpreta DG-ID 31");
    ysfn_build_options(o, "HP6ELA", "07;x\x01");
    CHECK(o[14] == '0' && o[15] == '7' && o[16] == ';' && o[18] == ' ', "YSFO: no imprimibles → espacio");
    ysfn_packet pp;
    CHECK(ysfn_parse(o, YSFO_BYTES, &pp) == YSFN_OPTIONS, "YSFO reconocido");
    /* link with options: sent after each poll and once when linked (like YSFGateway); reply "YSFPREFLECTOR " links */
    ysfl_config c; ysfl_config_init(&c, "HP6ELA");
    memcpy(c.options, "31", 3);
    sim s; memset(&s, 0, sizeof s);
    ysfl* l = ysfl_create(&c, sim_send, sim_ev, &s);
    uint64_t t = 1000;
    ysfl_start(l, t);
    CHECK(s.polls == 1 && s.options == 1, "YSFO tras el primer sondeo");
    ysfl_handle(l, (const uint8_t*)"YSFPREFLECTOR ", 14, t + 30);
    CHECK(ysfl_get_state(l) == YSFL_LINKED && !strcmp(s.lastev.reflector, "REFLECTOR") && s.options == 2, "enlazado con pYSF + YSFO");
    CHECK(s.lastn == YSFO_BYTES && !memcmp(s.last, "YSFOHP6ELA    31", 16), "último envío: YSFO");
    t += 5100; ysfl_tick(l, t);
    CHECK(s.polls == 2 && s.options == 3, "YSFO con cada sondeo");
    CHECK(ysfl_send_data(l, orig[0]) == -2 && s.datas == 0, "las opciones no habilitan la TX");
    ysfl_stats st; ysfl_get_stats(l, &st); CHECK(st.options_out == 3, "contador de YSFO");
    ysfl_free(l);
}


/* ------------------------------------------------------------------ FCS (phase G): packet layouts as YSFGateway
 * CFCSNetwork (YSFClients b709e418), link behaviour and voice reusing the YSF engines. The byte-exact cross-check
 * against the real CFCSNetwork code runs in Lab/fcs (xcheck_fcs). */
typedef struct { ysfv_rx* rx; int16_t* out; int n; ysfv_rx_info last; int ends; char gw[16]; } fcs_rxsim;
static void fcs_ev(void* c, const ysfl_event* e) {
    fcs_rxsim* r = c;
    if (e->kind != 2 || !e->packet) return;
    memcpy(r->gw, e->packet->gateway, sizeof e->packet->gateway < sizeof r->gw ? sizeof e->packet->gateway : sizeof r->gw);
    ysfv_rx_info info;
    r->n += ysfv_rx_packet(r->rx, e->packet, r->out + r->n, &info);
    if (info.event == YSFV_EV_END) { r->last = info; r->ends++; }
}
typedef struct { uint8_t pk[64][256]; size_t len[64]; int n; } fcs_cap;
static int fcs_send(void* c, const uint8_t* d, size_t n) {
    fcs_cap* k = c;
    if (k->n < 64) { memcpy(k->pk[k->n], d, n < 256 ? n : 256); k->len[k->n] = n; k->n++; }
    return 0;
}

static int fcs_nosend(void* c, const uint8_t* d, size_t n) { (void)c; (void)d; (void)n; return 0; }

static void test_fcs(void) {
    char room[FCS_ROOM_LEN + 1], print[FCS_ROOM_LEN + 2], host[40];
    CHECK(fcs_room_normalize("fcs00290", room) && !strcmp(room, "FCS00290"), "sala normalizada");
    CHECK(!fcs_room_normalize("FCS0029", room) && !fcs_room_normalize("YSF00290", room) && !fcs_room_normalize("FCS0029X", room) && !fcs_room_normalize("FCS002900", room), "salas no válidas");
    fcs_room_normalize("FCS00290", room);
    fcs_room_print(room, print); fcs_room_host(room, host, sizeof host);
    CHECK(!strcmp(print, "FCS002-90") && !strcmp(host, "fcs002.xreflector.net"), "nombre y servidor de la sala");

    uint8_t ping[FCS_PING_BYTES], exp_ping[FCS_PING_BYTES];
    fcsn_build_ping(ping, "hp6ela", room);
    memcpy(exp_ping, "PINGHP6ELAFCS00290", 18); memset(exp_ping + 18, 0, 7);
    CHECK(!memcmp(ping, exp_ping, sizeof ping), "PING de 25 bytes como CFCSNetwork");
    fcsn_build_ping(ping, "HP3A", room);
    CHECK(!memcmp(ping + 4, "HP3A  ", 6), "indicativo corto relleno con espacios");

    uint8_t info[FCS_INFO_BYTES]; char expi[FCS_INFO_BYTES + 1];
    fcsn_build_info(info, 0, 0, "FJ08", "HP6ELA-DVN", 1230001);
    snprintf(expi, sizeof expi, "%9u%9u%-6.6s%-12.12s%7u", 0u, 0u, "FJ08", "HP6ELA-DVN", 1230001u);
    int sp = 1; for (int i = 43; i < FCS_INFO_BYTES; i++) sp &= info[i] == ' ';
    CHECK(!memcmp(info, expi, 43) && sp, "INFO de 100 bytes con el formato de YSFGateway");
    uint8_t cl[FCS_CLOSE_BYTES]; fcsn_build_close(cl);
    CHECK(!memcmp(cl, "CLOSE      ", 11), "CLOSE");

    /* voice: DN and VW streams sent over FCS and received back decode exactly like the YSF path */
    static uint8_t ysfd[64][YSFD_BYTES];
    static int16_t ref[60 * 160 + YSFV_MAX_SAMPLES], got[60 * 160 + YSFV_MAX_SAMPLES];
    for (int vw = 0; vw <= 1; vw++) {
        ysfv_tx* tx = ysfv_tx_create(); ysfv_tx_set_vw(tx, vw);
        int n = 0;
        ysfv_tx_start(tx, "HP6ELA", "HP6ELA", NULL, 0, ysfd[n++]);
        for (int f = 0; f < 50; f++) if (ysfv_tx_pcm(tx, src_pcm[f], ysfd[n])) n++;
        uint8_t fin[2][YSFD_BYTES]; int k = ysfv_tx_finish(tx, &fin[0][0]);
        for (int i = 0; i < k; i++) memcpy(ysfd[n++], fin[i], YSFD_BYTES);
        ysfv_tx_free(tx);
        ysfv_rx_info ri; memset(&ri, 0, sizeof ri);
        int nref = run_rx(ysfd, n, ref, &ri);
        /* TX side: link in FCS mode, linked by a 10-byte reply, data converted to 130 bytes */
        ysfl_config c; CHECK(ysfl_config_init_fcs(&c, "HP6ELA", "fcs00290") == 1, "config FCS");
        static fcs_cap cap; memset(&cap, 0, sizeof cap);
        ysfl* tl = ysfl_create(&c, fcs_send, NULL, &cap);
        uint64_t t = 5000;
        ysfl_start(tl, t);
        CHECK(cap.n == 1 && cap.len[0] == FCS_PING_BYTES && !memcmp(cap.pk[0], exp_ping, 18), "primer envío: PING");
        CHECK(ysfl_send_data(tl, ysfd[0]) == -1, "sin enlace no hay datos");
        ysfl_handle(tl, (const uint8_t*)"PONGFCS002", 10, t + 40);
        CHECK(ysfl_get_state(tl) == YSFL_LINKED && cap.n == 2 && cap.len[1] == FCS_INFO_BYTES, "respuesta de 10 B: enlazado + INFO");
        CHECK(ysfl_send_data(tl, ysfd[0]) == -2, "las opciones/enlace no habilitan la TX");
        ysfl_set_tx_allowed(tl, 1);
        int base = cap.n;
        for (int i = 0; i < n; i++) CHECK(ysfl_send_data(tl, ysfd[i]) == 0, "dato %d", i);
        int lay = 1;
        for (int i = 0; i < n && base + i < 64; i++) {
            const uint8_t* p = cap.pk[base + i];
            lay &= cap.len[base + i] == FCS_DATA_BYTES && !memcmp(p, ysfd[i] + 35, 120) && p[120] == ysfd[i][34] && !memcmp(p + 121, "FCS00290", 8) && p[129] == ' ';
        }
        CHECK(lay, "DATA de 130 bytes como CFCSNetwork::write (vw=%d)", vw);
        /* RX side: another link receives those 130-byte packets */
        static fcs_rxsim rs; memset(&rs, 0, sizeof rs); rs.rx = ysfv_rx_create(); rs.out = got;
        ysfl* rl = ysfl_create(&c, fcs_nosend, fcs_ev, &rs);
        ysfl_start(rl, t);
        ysfl_handle(rl, cap.pk[base], FCS_DATA_BYTES, t + 10);
        CHECK(rs.n == 0, "sin enlace no se aceptan datos");
        ysfl_handle(rl, (const uint8_t*)"1234567", 7, t + 20);
        CHECK(ysfl_get_state(rl) == YSFL_LINKED, "respuesta de 7 B: enlazado");
        for (int i = 0; i < n; i++) ysfl_handle(rl, cap.pk[base + i], FCS_DATA_BYTES, t + 30 + 100 * (uint64_t)i);
        CHECK(rs.ends == 1 && rs.n == nref && !memcmp(ref, got, (size_t)nref * sizeof(int16_t)), "audio por FCS idéntico al de YSF (vw=%d, %d muestras)", vw, rs.n);
        CHECK(!strcmp(rs.last.src, "HP6ELA") && rs.last.dt == (vw ? YSF_DT_VOICE_FR : YSF_DT_VD_MODE2) && rs.last.terminated, "origen desde el CSD y modo detectado (src=%s)", rs.last.src);
        CHECK(!memcmp(rs.gw, "FCS002-90", 9), "la sala figura como pasarela");
        ysfl_stats st; ysfl_get_stats(rl, &st); CHECK(st.data_in == (uint64_t)n, "contador de datos recibidos");
        /* unlink: CLOSE three times; lost link after 30 s without replies */
        cap.n = 0; ysfl_stop(tl, t + 9000);
        CHECK(cap.n == 3 && cap.len[0] == FCS_CLOSE_BYTES && !memcmp(cap.pk[2], "CLOSE      ", 11), "desconexión: 3 CLOSE");
        uint64_t tt = t + 40;
        for (int i = 0; i < 50; i++) { tt += 800; ysfl_tick(rl, tt); }
        ysfl_get_stats(rl, &st);
        CHECK(st.losses == 1 && ysfl_get_state(rl) != YSFL_LINKED, "enlace perdido sin respuestas (pérdidas %llu)", (unsigned long long)st.losses);
        ysfl_free(tl); ysfl_free(rl); ysfv_rx_free(rs.rx);
    }
    ysfl_config bad; ysfl_config_init_fcs(&bad, "HP6ELA", "FCS00290"); memcpy(bad.room, "XXX00290", 9);
    CHECK(ysfl_create(&bad, fcs_send, NULL, NULL) == NULL, "sala no válida rechazada");
}

int main(void) {
    test_codes();
    test_network();
    test_voice();
    test_link();
    test_pysf_interop();
    test_fcs();
    printf("test_ysf: %lu comprobaciones, %lu fallos\n", checks, fails);
    return fails ? 1 : 0;
}

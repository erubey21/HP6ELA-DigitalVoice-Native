/* SPDX-License-Identifier: GPL-3.0-or-later
 * Pruebas del núcleo DMR (capa de ráfagas, LC, EMB, DMRD, seguimiento RX) y de la sesión Homebrew contra un master
 * simulado. Deterministas, sin red. El contraste con implementaciones independientes está en Lab/dmr. */
#include "dvdmr/dmr.h"
#include "dvdmr/dmr_hb.h"
#include "dvdmr/dmr_voice.h"
#include "dvcodec/dv_vocoder.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int fails = 0, checks = 0;
#define CHECK(c) do { checks++; if (!(c)) { fails++; fprintf(stderr, "FALLO %s:%d: %s\n", __FILE__, __LINE__, #c); } } while (0)
static uint32_t rs = 2463534242u;
static uint32_t rnd(void) { rs ^= rs << 13; rs ^= rs >> 17; rs ^= rs << 5; return rs; }
static int popc(uint32_t x) { int n = 0; while (x) { x &= x - 1; n++; } return n; }

/* Hexadecimal sin funciones de formato (el SDK de macOS 27 declara obsoleto sprintf). «cap» es la capacidad de «o»:
   hacen falta 65 bytes (64 dígitos + terminador); con menos, se escribe una cadena vacía y la comparación falla. */
static void hex32(const uint8_t* d, char* o, size_t cap) {
    static const char digits[] = "0123456789abcdef";
    if (cap < 65) { if (cap > 0) o[0] = '\0'; return; }
    for (size_t i = 0; i < 32; i++) { o[2 * i] = digits[d[i] >> 4]; o[2 * i + 1] = digits[d[i] & 0x0F]; }
    o[64] = '\0';
}

static void test_sha(void) {
    uint8_t h[32]; char s[65];
    dmrhb_sha256((const uint8_t*)"abc", 3, h); hex32(h, s, sizeof s);
    CHECK(!strcmp(s, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"));
    dmrhb_sha256((const uint8_t*)"", 0, h); hex32(h, s, sizeof s);
    CHECK(!strcmp(s, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"));
    const char* m = "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq";
    dmrhb_sha256((const uint8_t*)m, strlen(m), h); hex32(h, s, sizeof s);
    CHECK(!strcmp(s, "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"));
}

static void test_codes(void) {
    int gok = 0, qok = 0;
    for (int t = 0; t < 3000; t++) {
        uint8_t v = (uint8_t)rnd(), out = 0;
        uint32_t w = dmr_golay2087_encode(v);
        int ne = (int)(rnd() % 4); uint32_t e = 0;
        while (popc(e) < ne) e |= 1u << (rnd() % 20);
        gok += dmr_golay2087_decode(w ^ e, &out) == ne && out == v;
        uint8_t q = v & 0x7F, qo = 0; int nq = (int)(rnd() % 3); uint32_t eq = 0;
        while (popc(eq) < nq) eq |= 1u << (rnd() % 16);
        qok += dmr_qr1676_decode((uint16_t)(dmr_qr1676_encode(q) ^ eq), &qo) == nq && qo == q;
    }
    CHECK(gok == 3000); CHECK(qok == 3000);
    /* BPTC: ida y vuelta y un error por fila */
    int bok = 0;
    for (int t = 0; t < 500; t++) {
        uint8_t in[12], out[12], c[196]; for (int i = 0; i < 12; i++) in[i] = (uint8_t)rnd();
        dmr_bptc19696_encode(in, c);
        for (int r = 0; r < 3; r++) c[(rnd() % 196)] ^= 1;
        bok += dmr_bptc19696_decode(c, out) >= 0 && !memcmp(in, out, 12);
    }
    CHECK(bok == 500);
}

static void test_lc(void) {
    int ok = 0, err_ok = 0, bad_detected = 0;
    for (int t = 0; t < 2000; t++) {
        dmr_lc lc = {(uint8_t)(t & 1 ? DMR_FLCO_PRIVATE : DMR_FLCO_GROUP), 0, 0, rnd() & 0xFFFFFF, rnd() & 0xFFFFFF};
        uint8_t l9[9], b[33], back[9]; dmr_lc_pack(&lc, l9);
        int dt = t & 2 ? DMR_DT_TERMINATOR_WITH_LC : DMR_DT_VOICE_LC_HEADER; uint8_t cc = (uint8_t)(t % 16);
        dmr_lc_encode_full(l9, dt, cc, b);
        CHECK(dmr_sync_type(b) == DMR_SYNC_BS_DATA);
        int dto; uint8_t cco; int corr;
        ok += dmr_lc_decode_full(b, back, &dto, &cco, &corr) == 0 && !memcmp(back, l9, 9) && dto == dt && cco == cc;
        uint8_t e[33]; memcpy(e, b, 33);
        for (int k = 0; k < 3; k++) { int bit = (int)(rnd() % 98); e[bit >> 3] ^= (uint8_t)(0x80 >> (bit & 7)); }
        err_ok += dmr_lc_decode_full(e, back, &dto, &cco, &corr) == 0 && !memcmp(back, l9, 9);
        memcpy(e, b, 33); for (int k = 0; k < 33; k++) if (k < 12 || k > 20) e[k] ^= (uint8_t)rnd();
        bad_detected += dmr_lc_decode_full(e, back, &dto, &cco, &corr) != 0 || !memcmp(back, l9, 9);
        dmr_lc u; dmr_lc_unpack(l9, &u); CHECK(u.src == lc.src && u.dst == lc.dst && u.flco == lc.flco);
    }
    CHECK(ok == 2000); CHECK(err_ok == 2000); CHECK(bad_detected == 2000);
    int eok = 0, ecorrupt = 0;
    for (int t = 0; t < 1000; t++) {
        dmr_lc lc = {DMR_FLCO_GROUP, 0, 0, rnd() & 0xFFFFFF, rnd() & 0xFFFFFF};
        uint8_t l9[9], f[4][4], back[9]; dmr_lc_pack(&lc, l9);
        dmr_emb_lc_encode(l9, f);
        eok += dmr_emb_lc_decode(f, back) == 0 && !memcmp(back, l9, 9);
        f[t % 4][(t / 4) % 4] ^= (uint8_t)(1u << (t % 8));          /* un error: Hamming lo corrige */
        eok += dmr_emb_lc_decode(f, back) == 0 && !memcmp(back, l9, 9);
        f[(t + 1) % 4][0] ^= 0xFF; f[(t + 2) % 4][1] ^= 0xFF;        /* ráfaga muy dañada: debe rechazarse */
        ecorrupt += dmr_emb_lc_decode(f, back) != 0;
    }
    CHECK(eok == 2000); CHECK(ecorrupt == 1000);
}

static void test_voice_and_dmrd(void) {
    dmr_lc lc = {DMR_FLCO_GROUP, 0, 0, 714, 1234567};
    dmr_tx_stream tx; dmr_tx_begin(&tx, &lc, 1, 2, 123456705u, 0xA1B2C3D4u);
    uint8_t pkt[DMRD_BYTES]; dmrd_packet p;
    CHECK(dmr_tx_header(&tx, pkt) == DMRD_BYTES);
    CHECK(dmrd_parse(pkt, DMRD_BYTES, &p) == 0 && p.frame_type == DMRD_FT_DATA_SYNC && p.dtype_or_n == DMR_DT_VOICE_LC_HEADER);
    CHECK(pkt[15] == 0xA1 && p.slot == 2 && !p.private_call && p.src == 1234567 && p.dst == 714 && p.repeater == 123456705u && p.stream == 0xA1B2C3D4u && p.seq == 0);
    uint8_t frags[4][4]; uint8_t lc9[9];
    for (int b = 0; b < 12; b++) {
        uint8_t fec[3][9], back[3][9];
        for (int i = 0; i < 27; i++) ((uint8_t*)fec)[i] = (uint8_t)rnd();
        CHECK(dmr_tx_voice(&tx, fec, pkt) == DMRD_BYTES);
        CHECK(dmrd_parse(pkt, DMRD_BYTES, &p) == 0);
        int n = b % 6;
        CHECK(p.seq == (uint8_t)(b + 1));
        CHECK(n == 0 ? (p.frame_type == DMRD_FT_VOICE_SYNC && dmr_sync_type(p.burst) == DMR_SYNC_BS_VOICE)
                     : (p.frame_type == DMRD_FT_VOICE && p.dtype_or_n == n));
        dmr_burst_parse_voice(p.burst, back);
        CHECK(!memcmp(back, fec, sizeof fec));
        if (n >= 1 && n <= 4) {
            uint8_t cc; int pi, lcss; CHECK(dmr_emb_get(p.burst, &cc, &pi, &lcss) == 0 && cc == 1 && pi == 0);
            static const int want[5] = {0, 1, 3, 3, 2}; CHECK(lcss == want[n]);
            dmr_burst_get_embedded(p.burst, frags[n - 1]);
        }
        if (n == 5) { uint8_t cc; int pi, lcss; CHECK(dmr_emb_get(p.burst, &cc, &pi, &lcss) == 0 && lcss == 0); }
    }
    CHECK(dmr_emb_lc_decode(frags, lc9) == 0);
    dmr_lc got; dmr_lc_unpack(lc9, &got); CHECK(got.src == 1234567 && got.dst == 714);
    CHECK(dmr_tx_terminator(&tx, pkt) == DMRD_BYTES && dmrd_parse(pkt, DMRD_BYTES, &p) == 0 && p.dtype_or_n == DMR_DT_TERMINATOR_WITH_LC);
    /* llamada privada y TS1 */
    dmr_lc pl = {DMR_FLCO_PRIVATE, 0, 0, 3100001, 1234567};
    dmr_tx_begin(&tx, &pl, 7, 1, 123456705u, 1); dmr_tx_header(&tx, pkt);
    CHECK(dmrd_parse(pkt, DMRD_BYTES, &p) == 0 && p.private_call && p.slot == 1 && (pkt[15] & 0x80) == 0 && (pkt[15] & 0x40));
    /* DMRD inválidos */
    CHECK(dmrd_parse(pkt, 52, &p) != 0);
    uint8_t bad[55]; memcpy(bad, pkt, 55); bad[15] = 0x30; CHECK(dmrd_parse(bad, 55, &p) != 0);
    memcpy(bad, "DMRA", 4); CHECK(dmrd_parse(bad, 55, &p) != 0);
    /* seguimiento de secuencia */
    dmr_rx_track t; memset(&t, 0, sizeof t);
    CHECK(dmr_rx_track_packet(&t, 5, 10) == 0);
    CHECK(dmr_rx_track_packet(&t, 5, 11) == 0);
    CHECK(dmr_rx_track_packet(&t, 5, 11) == -1 && t.duplicates == 1);
    CHECK(dmr_rx_track_packet(&t, 5, 14) == 2 && t.lost == 2);
    CHECK(dmr_rx_track_packet(&t, 5, 12) == -1 && t.late == 1);
    CHECK(dmr_rx_track_packet(&t, 5, 15) == 0);
    CHECK(dmr_rx_track_packet(&t, 6, 200) == 0 && t.lost == 0 && t.stream == 6);
    CHECK(dmr_rx_track_packet(&t, 6, 201 + 40) == 12);     /* hueco grande: ocultación acotada */
}

/* ---------------------------------------------------------------- master simulado */
#define MAXQ 64
typedef struct { uint8_t d[512]; size_t n; } dgram;
typedef struct { dgram q[MAXQ]; int nq; dmrhb_event last; int states[64]; int nstates; int dmrd_events; int pongs; char pw[64]; int leak; int opt_len; dmrhb_opt_mode opt_mode; } harness;
static int h_send(void* c, const uint8_t* d, size_t n) {
    harness* h = c;
    if (h->nq < MAXQ) { memcpy(h->q[h->nq].d, d, n); h->q[h->nq].n = n; h->nq++; }
    /* la contraseña solo puede viajar dentro de RPTO en SelfService */
    size_t pl = strlen(h->pw);
    if (pl) for (size_t i = 0; i + pl <= n; i++) if (!memcmp(d + i, h->pw, pl) && memcmp(d, "RPTO", 4) != 0) h->leak++;
    return 0;
}
static void h_event(void* c, const dmrhb_event* e) {
    harness* h = c; h->last = *e;
    if (e->kind == DMRHB_EV_STATE && h->nstates < 64) h->states[h->nstates++] = e->state;
    if (e->kind == DMRHB_EV_DMRD) h->dmrd_events++;
    if (e->kind == DMRHB_EV_PONG) h->pongs++;
    if (e->kind == DMRHB_EV_OPTIONS_SENT) { h->opt_len = e->options_len; h->opt_mode = e->opt_mode; }
}
static void put32(uint8_t* p, uint32_t v) { p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16); p[2] = (uint8_t)(v >> 8); p[3] = (uint8_t)v; }
static void reply(dmrhb* s, const char* cmd, uint32_t v, uint64_t now) {
    uint8_t b[16]; size_t k = strlen(cmd); memcpy(b, cmd, k); put32(b + k, v); dmrhb_handle_datagram(s, b, k + 4, now);
}
static const dgram* lastq(harness* h) { return h->nq ? &h->q[h->nq - 1] : NULL; }

static dmrhb* mk(harness* h, dmrhb_opt_mode mode, const char* local) {
    memset(h, 0, sizeof *h);
    snprintf(h->pw, sizeof h->pw, "%s", "prueba-lab-x7");
    dmrhb_config c; dmrhb_config_defaults(&c);
    snprintf(c.callsign, sizeof c.callsign, "%s", "HP6ELA"); c.repeater_id = 123456705u; c.color_code = 1;
    c.opt_mode = mode; if (local) snprintf(c.local_options, sizeof c.local_options, "%s", local);
    dmrhb* s = dmrhb_create(&c, h_send, h_event, h);
    if (s) dmrhb_set_password(s, h->pw, strlen(h->pw));
    return s;
}
/* Recorre el inicio de sesión completo con respuestas correctas. */
static void login(dmrhb* s, harness* h, uint64_t* now) {
    dmrhb_start(s, *now);
    CHECK(lastq(h)->n == 8 && !memcmp(lastq(h)->d, "RPTL", 4));
    uint8_t salt[4] = {0x12, 0x34, 0x56, 0x78};
    uint8_t ack[10]; memcpy(ack, "RPTACK", 6); memcpy(ack + 6, salt, 4); dmrhb_handle_datagram(s, ack, 10, *now += 30);
    const dgram* k = lastq(h);
    CHECK(k->n == 40 && !memcmp(k->d, "RPTK", 4));
    uint8_t in[64], want[32]; memcpy(in, salt, 4); memcpy(in + 4, h->pw, strlen(h->pw)); dmrhb_sha256(in, 4 + strlen(h->pw), want);
    CHECK(!memcmp(k->d + 8, want, 32));
    reply(s, "RPTACK", 123456705u, *now += 30);
    const dgram* c = lastq(h);
    CHECK(c->n == 302 && !memcmp(c->d, "RPTC", 4) && !memcmp(c->d + 8, "HP6ELA  ", 8) && c->d[8 + 89] == '4' && !memcmp(c->d + 8 + 28, "01", 2));
    reply(s, "RPTACK", 123456705u, *now += 30);
}

static void test_session(void) {
    harness h; uint64_t now = 1000;
    /* SelfService: PASS sola */
    dmrhb* s = mk(&h, DMRHB_OPT_SELFSERVICE, NULL); CHECK(s != NULL);
    login(s, &h, &now);
    const dgram* o = lastq(&h);
    CHECK(o->n == 8 + 5 + strlen(h.pw) && !memcmp(o->d, "RPTO", 4) && !memcmp(o->d + 8, "PASS=", 5) && !memcmp(o->d + 13, h.pw, strlen(h.pw)));
    CHECK(h.opt_mode == DMRHB_OPT_SELFSERVICE && h.opt_len == 0);
    reply(s, "RPTACK", 123456705u, now += 30);
    CHECK(dmrhb_get_state(s) == DMRHB_RUNNING);
    /* ping/pong y RTT */
    dmrhb_tick(s, now += 5000);
    CHECK(lastq(&h)->n == 11 && !memcmp(lastq(&h)->d, "RPTPING", 7));
    reply(s, "MSTPONG", 123456705u, now += 42);
    CHECK(h.pongs == 1 && h.last.rtt_ms == 42);
    /* DMRD entrante */
    dmr_lc lc = {DMR_FLCO_GROUP, 0, 0, 714, 3100001}; dmr_tx_stream tx; uint8_t pkt[55];
    dmr_tx_begin(&tx, &lc, 1, 2, 123456705u, 99); dmr_tx_header(&tx, pkt);
    dmrhb_handle_datagram(s, pkt, 55, now += 10); CHECK(h.dmrd_events == 1);
    /* TX bloqueada por defecto */
    CHECK(dmrhb_send_dmrd(s, pkt, 55) == -2);
    dmrhb_set_tx_allowed(s, 1); int before = h.nq; CHECK(dmrhb_send_dmrd(s, pkt, 55) == 0 && h.nq == before + 1);
    /* pérdida de keepalive → espera → nuevo inicio de sesión */
    dmrhb_tick(s, now += 31000);
    CHECK(dmrhb_get_state(s) == DMRHB_BACKOFF && h.last.reason == DMRHB_R_KEEPALIVE_TIMEOUT);
    CHECK(h.last.retry_ms >= 1600 && h.last.retry_ms <= 2400);
    CHECK(dmrhb_send_dmrd(s, pkt, 55) == -1);
    dmrhb_tick(s, now += 2500);
    CHECK(dmrhb_get_state(s) == DMRHB_LOGIN && !memcmp(lastq(&h)->d, "RPTL", 4));
    /* reinicio del servidor durante RUNNING: MSTNAK → espera → reconexión; sin reintentos agresivos */
    login(s, &h, &now); reply(s, "RPTACK", 123456705u, now += 30);
    CHECK(dmrhb_get_state(s) == DMRHB_RUNNING);
    reply(s, "MSTNAK", 123456705u, now += 10);
    CHECK(dmrhb_get_state(s) == DMRHB_BACKOFF && h.last.reason == DMRHB_R_SERVER_NAK);
    /* parada manual: RPTCL no, ya en espera; y ninguna reconexión después */
    dmrhb_stop(s, now); int q = h.nq; dmrhb_tick(s, now += 120000); CHECK(h.nq == q && dmrhb_get_state(s) == DMRHB_IDLE);
    CHECK(h.leak == 0);
    dmrhb_destroy(s);

    /* contraseña rechazada → REFUSED, sin más tráfico */
    s = mk(&h, DMRHB_OPT_SELFSERVICE, NULL); now = 0;
    dmrhb_start(s, now);
    uint8_t ack[10]; memcpy(ack, "RPTACK", 6); memset(ack + 6, 1, 4); dmrhb_handle_datagram(s, ack, 10, now += 10);
    reply(s, "MSTNAK", 123456705u, now += 10);
    CHECK(dmrhb_get_state(s) == DMRHB_REFUSED && h.last.reason == DMRHB_R_AUTH_REJECTED);
    q = h.nq; for (int i = 0; i < 100; i++) dmrhb_tick(s, now += 1000);
    CHECK(h.nq == q);
    dmrhb_destroy(s);

    /* master mudo: reintentos de paso y espera exponencial con fluctuación acotada */
    s = mk(&h, DMRHB_OPT_SELFSERVICE, NULL); now = 0; dmrhb_start(s, now);
    uint32_t waits[8]; int nw = 0; dmrhb_state prev = DMRHB_LOGIN;
    for (int i = 0; i < 4000 && nw < 8; i++) {
        dmrhb_tick(s, now += 100);
        dmrhb_state st = dmrhb_get_state(s);
        if (st == DMRHB_BACKOFF && prev != DMRHB_BACKOFF) waits[nw++] = h.last.retry_ms;
        prev = st;
    }
    CHECK(nw >= 5);
    CHECK(waits[0] >= 1600 && waits[0] <= 2400 && waits[1] >= 3200 && waits[1] <= 4800);
    for (int i = 0; i < nw; i++) CHECK(waits[i] <= 72000);
    dmrhb_network_restored(s, now); /* acorta la espera */
    dmrhb_destroy(s);

    /* gestión local: cadena tal cual; PASS prohibido */
    s = mk(&h, DMRHB_OPT_LOCAL, "TS2=714,7144;VOICE=1;LANG=es_ES;SINGLE=1;TIMER=10;"); now = 0;
    CHECK(s != NULL);
    login(s, &h, &now);
    o = lastq(&h);
    CHECK(!memcmp(o->d, "RPTO", 4) && o->n == 8 + strlen("TS2=714,7144;VOICE=1;LANG=es_ES;SINGLE=1;TIMER=10;") && memcmp(o->d + 8, "PASS", 4) != 0);
    CHECK(h.opt_len == (int)strlen("TS2=714,7144;VOICE=1;LANG=es_ES;SINGLE=1;TIMER=10;"));
    CHECK(h.leak == 0);
    dmrhb_destroy(s);
    CHECK(mk(&h, DMRHB_OPT_LOCAL, "TS2=714;PASS=abcdef;") == NULL);
    CHECK(mk(&h, DMRHB_OPT_LOCAL, "TS2=714;pass=abcdef") == NULL);
    /* SelfService con contraseña corta → rechazado antes de conectar */
    s = mk(&h, DMRHB_OPT_SELFSERVICE, NULL); dmrhb_set_password(s, "abc", 3);
    CHECK(dmrhb_start(s, 0) != 0 && dmrhb_get_state(s) == DMRHB_REFUSED && h.last.reason == DMRHB_R_BAD_CONFIG);
    dmrhb_destroy(s);
    /* sin opciones: RUNNING tras RPTC */
    s = mk(&h, DMRHB_OPT_NONE, NULL); now = 0; login(s, &h, &now);
    CHECK(dmrhb_get_state(s) == DMRHB_RUNNING);
    dmrhb_stop(s, now); CHECK(!memcmp(lastq(&h)->d, "RPTCL", 5) && lastq(&h)->n == 9);
    dmrhb_destroy(s);

    /* datagramas aleatorios bajo sanitizadores: sin fallos, sin salir de los estados válidos */
    s = mk(&h, DMRHB_OPT_SELFSERVICE, NULL); now = 0; login(s, &h, &now); reply(s, "RPTACK", 123456705u, now += 1);
    static const char* heads[] = {"DMRD", "RPTACK", "MSTNAK", "MSTPONG", "MSTCL", "RPTSBKN", "XXXX"};
    for (int i = 0; i < 20000; i++) {
        uint8_t d[80]; size_t n = rnd() % 80; for (size_t k = 0; k < n; k++) d[k] = (uint8_t)rnd();
        if (n >= 8 && (rnd() & 1)) { const char* hd = heads[rnd() % 7]; memcpy(d, hd, strlen(hd) < n ? strlen(hd) : n); }
        dmrhb_handle_datagram(s, d, n, now += rnd() % 50);
        if (rnd() % 10 == 0) dmrhb_tick(s, now);
        CHECK(dmrhb_get_state(s) <= DMRHB_REFUSED);
    }
    dmrhb_stats st; dmrhb_get_stats(s, &st); CHECK(st.datagrams_in >= 20000);
    CHECK(h.leak == 0);
    dmrhb_destroy(s);
}

/* Puente de voz: TX → paquetes → RX da exactamente el audio del motor de producción; pérdidas, duplicados, fin. */
static void test_voice_bridge(void) {
    enum { NF = 60 };
    static int16_t in[NF][160], ref[NF][160], out[NF * 2 + 60][160];
    double ph = 0;
    for (int f = 0; f < NF; f++) for (int i = 0; i < 160; i++) { ph += 2 * 3.14159265 * (120 + 30 * sin(f * 0.1)) / 8000; in[f][i] = (int16_t)(6000 * sin(ph) + 2000 * sin(3 * ph)); }
    dvv_encoder* e = dvv_encoder_create(DVV_AMBE2450); dvv_decoder* d = dvv_decoder_create(DVV_AMBE2450);
    for (int f = 0; f < NF; f++) { uint8_t fec[9]; dvv_encode(e, in[f], NULL, fec); dvv_decode_fec(d, fec, ref[f], NULL); }
    dvv_encoder_free(e); dvv_decoder_free(d);
    dmrv_tx* tx = dmrv_tx_create(); dmrv_rx* rx = dmrv_rx_create();
    uint8_t pkts[40][DMRD_BYTES]; int np = 0;
    CHECK(dmrv_tx_start(tx, 1234567, 714, 0, 2, 1, 123456705u, 0xABCDEF01u, pkts[np++]) == DMRD_BYTES);
    for (int f = 0; f < NF; f++) if (dmrv_tx_pcm(tx, in[f], pkts[np]) == DMRD_BYTES) np++;
    np += dmrv_tx_finish(tx, pkts[np]);
    CHECK(np == 1 + NF / 3 + 1 && dmrv_tx_bursts(tx) == (uint32_t)np);
    int nout = 0, starts = 0, ends = 0; dmrv_rx_info info, last; memset(&last, 0, sizeof last);
    for (int k = 0; k < np; k++) {
        dmrd_packet p; CHECK(dmrd_parse(pkts[k], DMRD_BYTES, &p) == 0);
        nout += dmrv_rx_packet(rx, &p, &out[nout][0], &info);
        if (info.event == DMRV_EV_START) { starts++; CHECK(info.src == 1234567 && info.dst == 714 && info.lc_source == DMRV_LC_HEADER && info.slot == 2); }
        if (info.event == DMRV_EV_END) { ends++; last = info; }
    }
    CHECK(starts == 1 && ends == 1 && last.terminated && last.frames == NF && last.concealed == 0 && nout == NF);
    CHECK(memcmp(out, ref, sizeof ref) == 0);
    /* sin cabecera (entrada a mitad de llamada), con un paquete perdido, uno duplicado y uno tardío */
    int order[40], no = 0;
    for (int k = 4; k < np - 1; k++) { if (k == 8) continue; order[no++] = k; if (k == 10) order[no++] = 10; if (k == 12) order[no++] = 8; }
    nout = 0; int upd = 0, st2 = 0; uint32_t conceal = 0, dups = 0, late = 0;
    for (int i = 0; i < no; i++) {
        dmrd_packet p; dmrd_parse(pkts[order[i]], DMRD_BYTES, &p);
        nout += dmrv_rx_packet(rx, &p, &out[nout][0], &info);
        if (info.event == DMRV_EV_START) st2++;
        if (info.event == DMRV_EV_UPDATE) { upd++; CHECK(info.lc_source == DMRV_LC_EMBEDDED && info.dst == 714); }
        conceal = info.concealed; dups = info.duplicates; late = info.late;
    }
    CHECK(st2 == 1 && upd >= 1 && conceal == 3 && dups == 1 && late == 1);
    CHECK(dmrv_rx_active(rx));
    CHECK(dmrv_rx_idle(rx, 200, &info) == 0 && dmrv_rx_idle(rx, 200, &info) == 1 && info.event == DMRV_EV_END && !info.terminated);
    /* terminador huérfano: no abre llamada */
    dmrd_packet p; dmrd_parse(pkts[np - 1], DMRD_BYTES, &p);
    CHECK(dmrv_rx_packet(rx, &p, &out[0][0], &info) == 0 && !dmrv_rx_active(rx));
    /* llamada privada TS1 */
    CHECK(dmrv_tx_start(tx, 1234567, 3100001, 1, 1, 1, 123456705u, 7, pkts[0]) == DMRD_BYTES);
    dmrd_parse(pkts[0], DMRD_BYTES, &p);
    dmrv_rx_packet(rx, &p, &out[0][0], &info);
    CHECK(info.event == DMRV_EV_START && info.private_call && info.slot == 1 && info.dst == 3100001);
    dmrv_tx_free(tx); dmrv_rx_free(rx);
    /* configuración desde Swift */
    dmrhb_config c; CHECK(dmrhb_config_init(&c, "HP6ELA", 123456705u, 1, '4', DMRHB_OPT_LOCAL, "TS2=714;", "pkg") == 0);
    CHECK(!strcmp(c.callsign, "HP6ELA") && !strcmp(c.local_options, "TS2=714;") && !strcmp(c.package, "pkg") && c.ping_ms == 5000);
}

int main(void) {
    test_voice_bridge();
    test_sha(); test_codes(); test_lc(); test_voice_and_dmrd(); test_session();
    printf("test_dmr: %d comprobaciones, %d fallos\n", checks, fails);
    return fails ? 1 : 0;
}

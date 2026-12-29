/*
 * HP6ELA Digital Voice Native — P25 phase 1 core tests (phase F): records, voice bridge and reflector link.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "dvcodec/dv_vocoder.h"
#include "dvp25/p25.h"
#include "dvp25/p25_voice.h"

static int checks, fails;
#define CHECK(c, ...) do { checks++; if (!(c)) { if (++fails <= 30) { printf("FALLO %s:%d ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } } while (0)

static void test_records(void) {
    static const size_t len[18] = {22, 14, 17, 17, 17, 17, 17, 17, 16, 22, 14, 17, 17, 17, 17, 17, 17, 16};
    static const int off[18] = {10, 1, 5, 5, 5, 5, 5, 5, 4, 10, 1, 5, 5, 5, 5, 5, 5, 4};
    uint8_t imbe[11]; for (int i = 0; i < 11; i++) imbe[i] = (uint8_t)(0xA0 + i);
    for (int i = 0; i < 18; i++) {
        uint8_t r[P25_MAX_RECORD];
        size_t n = p25n_build_voice(i, imbe, 7144, 1230001, r);
        CHECK(n == len[i] && r[0] == 0x62 + i && p25n_record_length(r[0]) == len[i], "registro %d: tipo y longitud", i);
        CHECK(memcmp(r + off[i], imbe, 11) == 0, "registro %d: IMBE en su posición", i);
        p25n_packet p;
        CHECK(p25n_parse(r, n, &p) == P25N_VOICE && p.index == i && memcmp(p.imbe, imbe, 11) == 0, "registro %d: análisis", i);
        if (r[0] == 0x65) CHECK(p.has_dst && p.dst == 7144, "TG en 0x65");
        if (r[0] == 0x66) CHECK(p.has_src && p.src == 1230001, "origen en 0x66");
        if (r[0] == 0x64) CHECK(p.has_lc && p.lcf == P25_LCF_GROUP && p.mfid == 0, "LCF/MFId de grupo");
        if (r[0] == 0x70) CHECK(p.has_alg && p.algid == P25_ALGID_CLEAR && p.kid == 0, "ALGID en claro");
        if (n == 17 || n == 14) CHECK(r[n - 1] == 0x02, "registro %d: byte final 0x02", i);
        if (r[0] == 0x6A || r[0] == 0x73) CHECK(r[3] == 0x02 && r[1] == 0 && r[2] == 0, "LSD de 0x%02X", r[0]);
        CHECK(p25n_record_for_index(i) == r[0], "índice → tipo %d", i);
        p25n_packet ps;
        CHECK(p25n_parse(r, n - 1, &ps) == P25N_INVALID, "registro %d: longitud corta rechazada", i);
    }
    uint8_t e[P25_END_BYTES]; p25n_build_end(e);
    p25n_packet p;
    CHECK(e[0] == 0x80 && p25n_parse(e, sizeof e, &p) == P25N_END, "fin 0x80");
    uint8_t poll[P25_POLL_BYTES]; p25n_build_poll(poll, "hp6ela");
    CHECK(poll[0] == 0xF0 && memcmp(poll + 1, "HP6ELA    ", 10) == 0, "sondeo en mayúsculas con relleno");
    CHECK(p25n_parse(poll, sizeof poll, &p) == P25N_POLL && strcmp(p.callsign, "HP6ELA") == 0, "análisis del sondeo");
    p25n_build_unlink(poll, "HP6ELA");
    CHECK(p25n_parse(poll, sizeof poll, &p) == P25N_UNLINK, "desconexión 0xF1");
    CHECK(p25n_parse(poll, 5, &p) == P25N_INVALID && p25n_parse(NULL, 0, &p) == P25N_INVALID, "datos cortos rechazados");
    uint8_t junk[P25_MAX_RECORD] = {0x55}; CHECK(p25n_parse(junk, 17, &p) == P25N_INVALID, "tipo desconocido");
    CHECK(p25n_build_voice(18, imbe, 1, 1, junk) == 0 && p25n_build_voice(-1, imbe, 1, 1, junk) == 0, "índice fuera de rango");
}

static void tone(int16_t* pcm, int f) { for (int i = 0; i < 160; i++) pcm[i] = (int16_t)(7000 * sin((f * 160 + i) * 0.045) + 1500 * sin((f * 160 + i) * 0.21)); }

static void test_voice(void) {
    enum { N = 40 };
    p25v_tx* tx = p25v_tx_create();
    p25v_tx_start(tx, 1230001, 7144);
    uint8_t rec[N][P25_MAX_RECORD]; size_t rl[N];
    uint8_t imbe_ref[N][11];
    dvv_encoder* e = dvv_encoder_create(DVV_IMBE4400);   /* independent encoder: same input → same parameters */
    for (int f = 0; f < N; f++) { int16_t pcm[160]; tone(pcm, f); rl[f] = p25v_tx_pcm(tx, pcm, rec[f]); dvv_encode(e, pcm, imbe_ref[f], NULL); }
    dvv_encoder_free(e);
    CHECK(p25v_tx_records(tx) == N, "TX: %d registros", N);
    int ok = 1; for (int f = 0; f < N; f++) { p25n_packet p; ok &= p25n_parse(rec[f], rl[f], &p) == P25N_VOICE && p.index == f % 18 && memcmp(p.imbe, imbe_ref[f], 11) == 0; }
    CHECK(ok, "TX: posición 0..17 cíclica e IMBE idéntico al codificador de referencia");
    uint8_t end[P25_END_BYTES];
    CHECK(p25v_tx_finish(tx, end) == P25_END_BYTES && end[0] == 0x80, "TX: fin");
    CHECK(p25v_tx_pcm(tx, (int16_t[160]){0}, rec[0]) == 0, "TX: nada tras el fin");

    /* RX: identical to a direct decode of the same parameters */
    dvv_decoder* d = dvv_decoder_create(DVV_IMBE4400);
    static int16_t ref[N * 160], got[N * 160 + P25V_MAX_SAMPLES];
    for (int f = 0; f < N; f++) dvv_decode_params(d, imbe_ref[f], ref + 160 * f, NULL);
    dvv_decoder_free(d);
    p25v_rx* r = p25v_rx_create(); p25v_rx_info info; int gn = 0;
    for (int f = 0; f < N; f++) { p25n_packet p; p25n_parse(rec[f], rl[f], &p); gn += p25v_rx_packet(r, &p, got + gn, &info); if (f == 0) CHECK(info.event == P25V_EV_START, "RX: inicio"); }
    CHECK(gn == N * 160 && memcmp(got, ref, sizeof ref) == 0, "RX: audio idéntico a la decodificación directa (%d muestras)", gn);
    CHECK(info.src == 1230001 && info.dst == 7144 && info.frames == N && info.lost == 0 && !info.encrypted, "RX: TG, origen y contadores");
    double en = 0; for (int i = 0; i < gn; i++) en += (double)got[i] * got[i];
    CHECK(sqrt(en / gn) > 300.0, "RX: audio no silencioso");
    p25n_packet pe; p25n_parse(end, sizeof end, &pe);
    p25v_rx_packet(r, &pe, got, &info);
    CHECK(info.event == P25V_EV_END && info.terminated && !p25v_rx_active(r), "RX: el registro 0x80 cierra la llamada");
    p25v_rx_packet(r, &pe, got, &info);
    CHECK(info.event == P25V_EV_NONE && !p25v_rx_active(r), "RX: un fin suelto no abre llamada");

    /* loss, duplicates, idle end */
    p25v_rx* r2 = p25v_rx_create(); int n2 = 0;
    for (int f = 0; f < 18; f++) {
        if (f >= 5 && f <= 7) continue;                     /* 3 lost */
        p25n_packet p; p25n_parse(rec[f], rl[f], &p);
        n2 += p25v_rx_packet(r2, &p, got, &info);
        if (f == 10) { int k = p25v_rx_packet(r2, &p, got, &info); CHECK(k == 0, "RX: duplicado sin audio"); }
    }
    CHECK(info.lost == 3 && info.concealed == 3 && info.duplicates == 1 && info.frames == 15, "RX: 3 pérdidas ocultadas y 1 duplicado (perdidos %u, ocultados %u, dup %u)", info.lost, info.concealed, info.duplicates);
    /* n2 = audio delivered in this scenario: 15 received frames plus 3 concealed ones keep the 20 ms timing; the
     * duplicate adds nothing. */
    CHECK(n2 == (15 + 3) * 160, "RX: muestras con pérdidas = 15 recibidas + 3 ocultadas (%d)", n2);
    CHECK(p25v_rx_idle(r2, 100, 1500, &info) == 0 && p25v_rx_active(r2), "RX: sigue activa antes del tiempo");
    CHECK(p25v_rx_idle(r2, 1600, 1500, &info) == 1 && info.event == P25V_EV_END && !info.terminated, "RX: fin por inactividad");
    p25v_rx_free(r2);

    /* encrypted stream: never played */
    p25v_rx* r3 = p25v_rx_create();
    uint8_t enc[P25_MAX_RECORD]; size_t el = p25n_build_voice(14, imbe_ref[0], 7144, 1, enc);
    enc[1] = 0xAA;                                          /* ALGID ≠ clear */
    p25n_packet p; p25n_parse(enc, el, &p);
    int k = p25v_rx_packet(r3, &p, got, &info);
    int silent = 1; for (int i = 0; i < k; i++) silent &= got[i] == 0;
    CHECK(k == 160 && silent && info.encrypted, "RX: tráfico cifrado silenciado");
    p25v_rx_free(r3);

    /* 0.7.0: encryption sync left empty (ALGID 00, KID 0, MI 0), as P25Gateway's announcer (Voice.cpp REC70) sends:
     * clear, decoded exactly like ALGID 80. A real algorithm, a key ID or a non-zero MI stays muted. */
    {
        CHECK(!p25v_is_encrypted(0x80, 0, 0) && !p25v_is_encrypted(0x00, 0, 0), "ALGID 80 y ESS sin rellenar: claro");
        CHECK(p25v_is_encrypted(0x00, 0x1234, 0) && p25v_is_encrypted(0x00, 0, 1) && p25v_is_encrypted(0x84, 0, 0) && p25v_is_encrypted(0xAA, 0, 0) && p25v_is_encrypted(0x81, 0, 0),
              "KID, MI o algoritmo real: cifrado");
        static int16_t a[18 * 160], b[18 * 160];
        int16_t tmp[P25V_MAX_SAMPLES];
        for (int variant = 0; variant < 4; variant++) {       /* 0: ALGID 80 reference, 1: ESS unset, 2: KID set, 3: MI set */
            p25v_rx* rr = p25v_rx_create();
            int16_t* dst = variant == 0 ? a : b; int na = 0;
            for (int f = 0; f < 18; f++) {
                uint8_t rec[P25_MAX_RECORD]; size_t rl = p25n_build_voice(f, imbe_ref[f % N], 7144, 1, rec);
                if (rec[0] == 0x70 && variant >= 1) { rec[1] = 0x00; if (variant == 2) { rec[2] = 0x12; rec[3] = 0x34; } }
                if (rec[0] == 0x6E && variant == 3) rec[2] = 0x5A;
                p25n_packet pp; p25n_parse(rec, rl, &pp);
                int got_n = p25v_rx_packet(rr, &pp, tmp, &info);
                if (variant <= 1) { memcpy(dst + na, tmp, (size_t)got_n * sizeof(int16_t)); na += got_n; }
            }
            if (variant == 1) {
                CHECK(na == 18 * 160 && !memcmp(a, b, sizeof a) && !info.encrypted && info.ess_unset && info.has_alg && info.algid == 0x00,
                      "ESS sin rellenar: audio idéntico a ALGID 80 (%d muestras)", na);
            } else if (variant >= 2) {
                CHECK(info.encrypted && !info.ess_unset, "ALGID 00 con %s: silenciado", variant == 2 ? "KID" : "MI");
            } else {
                CHECK(!info.encrypted && !info.ess_unset && info.algid == 0x80, "referencia ALGID 80");
            }
            p25v_rx_free(rr);
        }
    }
    p25v_rx_free(r); p25v_tx_free(tx);
}

typedef struct { int sent, polls, unlinks, datas; uint8_t last[32]; size_t lastn; int states[32]; int nstates; int voice; } sim;
static int sim_send(void* c, const uint8_t* d, size_t n) {
    sim* s = c; s->sent++; memcpy(s->last, d, n < 32 ? n : 32); s->lastn = n;
    if (d[0] == 0xF0) s->polls++; else if (d[0] == 0xF1) s->unlinks++; else s->datas++;
    return 0;
}
static void sim_ev(void* c, const p25l_event* e) {
    sim* s = c;
    if (e->kind == 1 && s->nstates < 32) s->states[s->nstates++] = e->state;
    if (e->kind == 2) s->voice++;
}

static void test_link(void) {
    sim s; memset(&s, 0, sizeof s);
    p25l_config c; p25l_config_init(&c, "HP6ELA");
    p25l* l = p25l_create(&c, sim_send, sim_ev, &s);
    CHECK(l != NULL, "enlace: creación");
    p25l_start(l, 1000);
    CHECK(s.polls == 3 && p25l_get_state(l) == P25L_LINKING, "enlace: tres sondeos al enlazar");
    uint8_t other[P25_POLL_BYTES]; p25n_build_poll(other, "OTHER");
    p25l_handle(l, other, sizeof other, 1100);
    CHECK(p25l_get_state(l) == P25L_LINKING, "enlace: el sondeo de otro indicativo no enlaza");
    uint8_t echo[P25_POLL_BYTES]; p25n_build_poll(echo, "HP6ELA");
    p25l_handle(l, echo, sizeof echo, 1200);
    CHECK(p25l_get_state(l) == P25L_LINKED, "enlace: eco del propio sondeo");
    uint8_t rec[P25_MAX_RECORD]; size_t n = p25n_build_voice(0, (uint8_t[11]){0}, 7144, 1, rec);
    CHECK(p25l_send_data(l, rec, n) == -2, "enlace: TX deshabilitada por defecto");
    p25l_set_tx_allowed(l, 1);
    CHECK(p25l_send_data(l, rec, n) == 0 && s.datas == 1, "enlace: TX habilitada");
    p25l_handle(l, rec, n, 1300);
    CHECK(s.voice == 1, "enlace: voz entregada");
    int before = s.polls;
    p25l_tick(l, 1200 + 4999); CHECK(s.polls == before, "enlace: sin sondeo antes de 5 s");
    p25l_tick(l, 1200 + 5000); CHECK(s.polls == before + 1, "enlace: sondeo cada 5 s");
    p25l_tick(l, 1300 + 30000);
    CHECK(p25l_get_state(l) == P25L_BACKOFF, "enlace: perdido tras 30 s sin respuesta");
    CHECK(p25l_send_data(l, rec, n) == -1, "enlace: sin enlace no se envía");
    p25l_network_restored(l, 40000);
    CHECK(p25l_get_state(l) == P25L_LINKING, "enlace: red restablecida → reenlace");
    p25l_handle(l, echo, sizeof echo, 40100);
    CHECK(p25l_get_state(l) == P25L_LINKED && p25l_send_data(l, rec, n) == -2, "enlace: la reconexión deshabilita la TX");
    p25l_stop(l, 41000);
    CHECK(s.unlinks == 3 && p25l_get_state(l) == P25L_IDLE, "enlace: tres desconexiones");
    p25l_handle(l, echo, sizeof echo, 41100);
    CHECK(p25l_get_state(l) == P25L_IDLE, "enlace: inactivo ignora paquetes");
    p25l_free(l);
    /* no reply at all: back-off after the configured attempts */
    sim s2; memset(&s2, 0, sizeof s2);
    p25l* l2 = p25l_create(&c, sim_send, sim_ev, &s2);
    p25l_start(l2, 0);
    for (uint64_t t = 0; t <= 12000; t += 100) p25l_tick(l2, t);
    CHECK(p25l_get_state(l2) == P25L_BACKOFF, "enlace: sin respuesta → espera");
    p25l_free(l2);
    p25l_config bad = c; bad.callsign[0] = 0;
    CHECK(p25l_create(&bad, sim_send, sim_ev, &s) == NULL, "enlace: indicativo obligatorio");
}

int main(void) {
    test_records();
    test_voice();
    test_link();
    printf("test_p25: %d comprobaciones, %d fallos\n", checks, fails);
    return fails ? 1 : 0;
}

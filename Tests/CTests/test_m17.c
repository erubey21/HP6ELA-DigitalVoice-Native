/* SPDX-License-Identifier: GPL-3.0-or-later
 * Pruebas unitarias del núcleo M17 (sin red). Ejecutables en Linux y macOS. */
#include "dvproto/m17.h"
#include "dvproto/m17_session.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int fails = 0, checks = 0;
#define CHECK(c) do { checks++; if (!(c)) { fails++; fprintf(stderr, "FALLO %s:%d: %s\n", __FILE__, __LINE__, #c); } } while (0)

/* ---------- utilidades de sesión ---------- */
typedef struct { uint8_t buf[64][64]; size_t len[64]; int n; m17s_event ev[256]; int nev; uint8_t lastpay[16]; } cap_t;
static void cap_send(void* c, const uint8_t* b, size_t n) { cap_t* k = c; if (k->n < 64) { memcpy(k->buf[k->n], b, n); k->len[k->n++] = n; } }
static void cap_event(void* c, const m17s_event* e) { cap_t* k = c; if (k->nev < 256) { k->ev[k->nev] = *e; if (e->payload) memcpy(k->lastpay, e->payload, 16); k->nev++; } }
static int count_ev(cap_t* k, m17s_event_kind kind) { int n = 0; for (int i = 0; i < k->nev; i++) n += k->ev[i].kind == kind; return n; }
static const m17s_event* last_ev(cap_t* k, m17s_event_kind kind) { for (int i = k->nev - 1; i >= 0; i--) if (k->ev[i].kind == kind) return &k->ev[i]; return NULL; }

static void linked(m17s* s, cap_t* k, int listen) {
    memset(k, 0, sizeof *k);
    m17s_callbacks cb = { k, cap_send, cap_event };
    CHECK(m17s_init(s, NULL, &cb, "HP6ELA", 'C', listen) == M17S_OK);
    CHECK(m17s_connect(s, 1000) == M17S_OK);
    m17s_input(s, 1010, (const uint8_t*)"ACKN", 4);
    CHECK(s->state == M17S_LINKED);
}
static size_t mk_stream(uint8_t* b, uint16_t sid, uint16_t fn, const char* src, uint16_t type) {
    m17_stream_frame f; memset(&f, 0, sizeof f);
    f.sid = sid; f.fn = fn; f.lsd.type = type;
    m17_addr_encode(src, f.lsd.src); m17_addr_encode("M17-XXX C", f.lsd.dst);
    for (int i = 0; i < 16; i++) f.payload[i] = (uint8_t)(fn + i);
    return m17_build_stream(b, 54, &f);
}

static void test_crc(void) {
    CHECK(m17_crc16((const uint8_t*)"", 0) == 0xFFFF);
    CHECK(m17_crc16((const uint8_t*)"A", 1) == 0x206E);
    CHECK(m17_crc16((const uint8_t*)"123456789", 9) == 0x772B);
    uint8_t all[256]; for (int i = 0; i < 256; i++) all[i] = (uint8_t)i;
    CHECK(m17_crc16(all, 256) == 0x1C31);
}

static void test_addr(void) {
    uint8_t a[6]; char s[11];
    CHECK(m17_addr_encode("HP6ELA", a) == M17_ADDR_STANDARD);
    CHECK(m17_addr_decode(a, s) == M17_ADDR_STANDARD && !strcmp(s, "HP6ELA"));
    CHECK(m17_addr_encode("hp6ela", a) == M17_ADDR_STANDARD && m17_addr_decode(a, s) == M17_ADDR_STANDARD && !strcmp(s, "HP6ELA"));
    CHECK(m17_addr_encode("M17-XXX C", a) == M17_ADDR_STANDARD && m17_addr_decode(a, s) >= 0 && !strcmp(s, "M17-XXX C"));
    CHECK(m17_addr_encode("#PARROT", a) == M17_ADDR_HASH && m17_addr_decode(a, s) == M17_ADDR_HASH && !strcmp(s, "#PARROT"));
    CHECK(m17_addr_encode("@ALL", a) == M17_ADDR_BROADCAST && a[0] == 0xFF && a[5] == 0xFF);
    CHECK(m17_addr_encode("ABCDEFGHIJ", a) == M17_ADDR_INVALID);     /* 10 caracteres */
    CHECK(m17_addr_encode("#ABCDEFGHI", a) == M17_ADDR_INVALID);     /* '#' + 9 */
    CHECK(m17_addr_encode("HP6*ELA", a) == M17_ADDR_INVALID);
    CHECK(m17_addr_encode("", a) == M17_ADDR_INVALID);
    CHECK(m17_addr_encode("   ", a) == M17_ADDR_INVALID);
    uint8_t z[6] = {0}; CHECK(m17_addr_decode(z, s) == M17_ADDR_INVALID);
    uint8_t ext[6] = {0xF4, 0x61, 0x09, 0, 0, 0}; CHECK(m17_addr_decode(ext, s) == M17_ADDR_INVALID);
    /* "A" = 1, ".........": máximo estándar 40^9-1 */
    CHECK(m17_addr_encode("A", a) == M17_ADDR_STANDARD && a[5] == 1 && a[0] == 0);
    CHECK(m17_addr_encode(".........", a) == M17_ADDR_STANDARD && a[0] == 0xEE && a[1] == 0x6B && a[2] == 0x27 && a[5] == 0xFF);
}

static void test_type(void) {
    m17_type_info t = m17_type_decode(0x0005);
    CHECK(t.layout == M17_TYPE_SPEC && t.is_stream && t.payload == M17_PAYLOAD_C2_3200 && !t.encrypted);
    t = m17_type_decode(0x0007); CHECK(t.payload == M17_PAYLOAD_C2_1600);
    t = m17_type_decode(0x000D); CHECK(t.encrypted);
    t = m17_type_decode(0x2000); CHECK(t.layout == M17_TYPE_MREFD_V3 && t.payload == M17_PAYLOAD_C2_3200 && t.is_stream);
    t = m17_type_decode(0x2200); CHECK(t.encrypted);
    CHECK(m17_type_voice(M17_PAYLOAD_C2_3200, 0) == 0x0005);
    CHECK(m17_type_voice(M17_PAYLOAD_C2_1600, 0) == 0x0007);
}

static void test_parse(void) {
    m17_packet p; uint8_t b[96], a[6];
    m17_addr_encode("HP6ELA", a);
    CHECK(m17_build_link(b, 64, a, 'C', 0) == 11 && m17_parse(b, 11, &p) == M17_PARSE_OK && p.kind == M17_PKT_CONN && p.module == 'C');
    CHECK(m17_build_link(b, 64, a, 'C', 1) == 11 && m17_parse(b, 11, &p) == M17_PARSE_OK && p.kind == M17_PKT_LSTN);
    CHECK(m17_build_link(b, 64, a, 'c', 0) == 0);
    CHECK(m17_build_link(b, 10, a, 'C', 0) == 0);
    CHECK(m17_parse((const uint8_t*)"ACKN", 4, &p) == M17_PARSE_OK && p.kind == M17_PKT_ACKN);
    CHECK(m17_parse((const uint8_t*)"ACKNx", 5, &p) == M17_PARSE_BAD_LENGTH);
    CHECK(m17_parse((const uint8_t*)"NACK", 4, &p) == M17_PARSE_OK && p.kind == M17_PKT_NACK);
    CHECK(m17_parse((const uint8_t*)"DISC", 4, &p) == M17_PARSE_OK && p.kind == M17_PKT_DISC_ACK);
    CHECK(m17_build_disc(b, 64, a) == 10 && m17_parse(b, 10, &p) == M17_PARSE_OK && p.kind == M17_PKT_DISC);
    CHECK(m17_build_pong(b, 64, a) == 10 && m17_parse(b, 10, &p) == M17_PARSE_OK && p.kind == M17_PKT_PONG && !memcmp(p.addr, a, 6));
    CHECK(m17_parse((const uint8_t*)"PIN", 3, &p) == M17_PARSE_TOO_SHORT);
    CHECK(m17_parse((const uint8_t*)"XYZW", 4, &p) == M17_PARSE_BAD_MAGIC);
    size_t n = mk_stream(b, 0x1234, 7, "HP6ELA", 0x0005);
    CHECK(n == 54 && m17_parse(b, n, &p) == M17_PARSE_OK && p.kind == M17_PKT_STREAM && p.stream.sid == 0x1234 && p.stream.fn == 7);
    CHECK(m17_parse(b, 53, &p) == M17_PARSE_BAD_LENGTH);
    CHECK(m17_parse(b, 55, &p) == M17_PARSE_BAD_LENGTH);
    b[40] ^= 1; CHECK(m17_parse(b, 54, &p) == M17_PARSE_BAD_CRC); b[40] ^= 1;
    for (int i = 0; i < 52 * 8; i++) { b[i / 8] ^= (uint8_t)(1 << (i % 8)); int r = m17_parse(b, 54, &p); if (i >= 32) CHECK(r == M17_PARSE_BAD_CRC); b[i / 8] ^= (uint8_t)(1 << (i % 8)); }
    uint8_t big[2000] = {0}; memcpy(big, "M17 ", 4); CHECK(m17_parse(big, 2000, &p) == M17_PARSE_TOO_LONG);
    /* SID 0 no es válido */
    m17_stream_frame f; memset(&f, 0, sizeof f); CHECK(m17_build_stream(b, 64, &f) == 0);
    /* aleatorio: el parser no debe fallar ni aceptar basura como stream sin CRC válido */
    srand(17);
    int accepted_streams = 0;
    for (int it = 0; it < 200000; it++) {
        size_t len = (size_t)(rand() % 80);
        for (size_t i = 0; i < len; i++) b[i] = (uint8_t)rand();
        if (len >= 4 && (it & 3) == 0) memcpy(b, "M17 ", 4);
        if (m17_parse(b, len, &p) == M17_PARSE_OK && p.kind == M17_PKT_STREAM) accepted_streams++;
    }
    CHECK(accepted_streams < 5);   /* probabilidad de CRC aleatorio válido: ~1/65536 sobre ~12500 intentos */
}

static void test_session_link(void) {
    m17s s; cap_t k;
    linked(&s, &k, 0);
    CHECK(k.n == 1 && k.len[0] == 11 && !memcmp(k.buf[0], "CONN", 4) && k.buf[0][10] == 'C');
    /* PING -> PONG */
    uint8_t ping[10]; memcpy(ping, "PING", 4); m17_addr_encode("M17-XXX", ping + 4);
    m17s_input(&s, 4000, ping, 10);
    CHECK(k.n == 2 && !memcmp(k.buf[1], "PONG", 4) && !memcmp(k.buf[1] + 4, s.addr, 6));
    /* sin keepalive 30 s -> reintento con espera exponencial */
    m17s_tick(&s, 4000 + 30001);
    CHECK(s.state == M17S_BACKOFF && last_ev(&k, M17E_STATE)->reason == M17R_KEEPALIVE_TIMEOUT);
    uint64_t t = 4000 + 30001;
    m17s_tick(&s, t + 1999); CHECK(s.state == M17S_BACKOFF);
    m17s_tick(&s, t + 2000); CHECK(s.state == M17S_CONNECTING && !memcmp(k.buf[k.n - 1], "CONN", 4));
    /* sin respuesta: 5 intentos y luego espera de 4 s */
    uint64_t t2 = t + 2000;
    for (int i = 1; i <= 5; i++) m17s_tick(&s, t2 + 1000u * (uint64_t)i);
    CHECK(s.state == M17S_BACKOFF && s.backoff_ms == 4000);
    /* NACK -> rechazado, sin reintento */
    linked(&s, &k, 0);
    m17s_disconnect(&s, 2000);
    CHECK(s.state == M17S_DISCONNECTING && !memcmp(k.buf[k.n - 1], "DISC", 4) && k.len[k.n - 1] == 10);
    m17s_input(&s, 2050, (const uint8_t*)"DISC", 4); CHECK(s.state == M17S_IDLE);
    memset(&k, 0, sizeof k);
    m17s_callbacks cb = { &k, cap_send, cap_event };
    m17s_init(&s, NULL, &cb, "HP6ELA", 'Z', 0); m17s_connect(&s, 0);
    m17s_input(&s, 10, (const uint8_t*)"NACK", 4);
    CHECK(s.state == M17S_REFUSED);
    m17s_tick(&s, 100000); CHECK(s.state == M17S_REFUSED && k.n == 1);
    /* indicativo inválido */
    CHECK(m17s_init(&s, NULL, &cb, "HP6*ELA", 'C', 0) == M17S_ERR_ARG);
    CHECK(m17s_init(&s, NULL, &cb, "HP6ELA", '1', 0) == M17S_ERR_ARG);
}

static void test_session_tx(void) {
    m17s s; cap_t k; uint8_t pay[16] = {1, 2, 3}; m17_packet p;
    memset(&k, 0, sizeof k);
    m17s_callbacks cb = { &k, cap_send, cap_event };
    m17s_init(&s, NULL, &cb, "HP6ELA", 'C', 0);
    CHECK(m17s_tx_begin(&s, 0, "M17-XXX C", M17_PAYLOAD_C2_3200, 0x55AA, 0) == M17S_ERR_STATE);
    linked(&s, &k, 1);
    CHECK(m17s_tx_begin(&s, 2000, "M17-XXX C", M17_PAYLOAD_C2_3200, 0x55AA, 0) == M17S_ERR_LISTEN_ONLY);
    linked(&s, &k, 0);
    CHECK(m17s_tx_begin(&s, 2000, "M17-XXX C", M17_PAYLOAD_C2_3200, 0, 0) == M17S_ERR_ARG);
    CHECK(m17s_tx_begin(&s, 2000, "BAD*", M17_PAYLOAD_C2_3200, 1, 0) == M17S_ERR_ARG);
    CHECK(m17s_tx_frame(&s, 2000, pay) == M17S_ERR_NO_TX);
    CHECK(m17s_tx_begin(&s, 2000, "M17-XXX C", M17_PAYLOAD_C2_3200, 0x55AA, 0) == M17S_OK);
    CHECK(m17s_tx_begin(&s, 2000, "M17-XXX C", M17_PAYLOAD_C2_3200, 0x55AB, 0) == M17S_ERR_TX_BUSY);
    int base = k.n;
    for (int i = 0; i < 3; i++) CHECK(m17s_tx_frame(&s, 2040 + 40u * (uint64_t)i, pay) == M17S_OK);
    CHECK(m17s_tx_end(&s, 2200, NULL) == M17S_OK);
    CHECK(k.n == base + 4);
    for (int i = 0; i < 4; i++) {
        CHECK(m17_parse(k.buf[base + i], k.len[base + i], &p) == M17_PARSE_OK && p.kind == M17_PKT_STREAM);
        CHECK((int)(p.stream.fn & M17_FN_MASK) == i && p.stream.sid == 0x55AA && p.stream.lsd.type == 0x0005);
        CHECK(((p.stream.fn & M17_FN_LAST) != 0) == (i == 3));
        CHECK(!memcmp(p.stream.lsd.src, s.addr, 6));
    }
    CHECK(last_ev(&k, M17E_TX_END)->tx_end == M17TX_END_USER && last_ev(&k, M17E_TX_END)->frames == 4);
    /* TOT */
    s.cfg.tot_ms = 1000;
    CHECK(m17s_tx_begin(&s, 5000, "#PARROT", M17_PAYLOAD_C2_3200, 0x1111, 0) == M17S_OK);
    CHECK(m17s_tx_frame(&s, 5500, pay) == M17S_OK);
    base = k.n;
    CHECK(m17s_tx_frame(&s, 6000, pay) == M17S_ERR_TOT);
    CHECK(k.n == base + 1 && m17_parse(k.buf[base], 54, &p) == M17_PARSE_OK && (p.stream.fn & M17_FN_LAST));
    CHECK(last_ev(&k, M17E_TX_END)->tx_end == M17TX_END_TOT && !s.tx_active);
    /* TOT vigilado por tick aunque la interfaz deje de enviar */
    CHECK(m17s_tx_begin(&s, 7000, "#PARROT", M17_PAYLOAD_C2_3200, 0x2222, 0) == M17S_OK);
    m17s_tick(&s, 8000); CHECK(!s.tx_active && last_ev(&k, M17E_TX_END)->tx_end == M17TX_END_TOT);
    /* pérdida de enlace durante TX */
    s.cfg.tot_ms = 180000;
    m17s_input(&s, 8000, (const uint8_t*)"PING\0\0\0\0\0\1", 10);
    CHECK(m17s_tx_begin(&s, 8000, "M17-XXX C", M17_PAYLOAD_C2_3200, 0x3333, 0) == M17S_OK);
    m17s_tick(&s, 8000 + 30001);
    CHECK(!s.tx_active && last_ev(&k, M17E_TX_END)->tx_end == M17TX_END_LINK && s.state == M17S_BACKOFF);
    /* DISC del reflector durante TX */
    linked(&s, &k, 0);
    CHECK(m17s_tx_begin(&s, 2000, "M17-XXX C", M17_PAYLOAD_C2_3200, 0x4444, 0) == M17S_OK);
    uint8_t disc[10]; m17_build_disc(disc, 10, s.addr);
    m17s_input(&s, 2100, disc, 10);
    CHECK(!s.tx_active && s.state == M17S_REFUSED && last_ev(&k, M17E_STATE)->reason == M17R_DISC_BY_REFLECTOR);
}

static void test_session_rx(void) {
    m17s s; cap_t k; uint8_t b[64];
    linked(&s, &k, 1);
    /* fuera de enlace se ignora */
    uint16_t fns[] = {0, 1, 1, 3, 2, 4, 5 | M17_FN_LAST};
    for (unsigned i = 0; i < sizeof fns / sizeof fns[0]; i++) { mk_stream(b, 0xBEEF, fns[i], "HP6XYZ", 0x0005); m17s_input(&s, 2000 + 40 * i, b, 54); }
    CHECK(count_ev(&k, M17E_RX_START) == 1 && count_ev(&k, M17E_RX_VOICE) == 6);
    const m17s_event* st = last_ev(&k, M17E_RX_START);
    CHECK(!strcmp(st->src, "HP6XYZ") && !strcmp(st->dst, "M17-XXX C") && st->type.payload == M17_PAYLOAD_C2_3200);
    const m17s_event* e = last_ev(&k, M17E_RX_END);
    CHECK(e && e->rx_end == M17RX_END_FLAG && e->frames == 6 && e->lost == 0 && e->duplicates == 1 && e->late == 1);
    { int lateflag = 0; for (int i = 0; i < k.nev; i++) if (k.ev[i].kind == M17E_RX_VOICE && k.ev[i].late) lateflag += k.ev[i].fn == 2; CHECK(lateflag == 1); }
    /* la misma trama reordenada repetida cuenta como duplicada, no como recuperada dos veces */
    { uint16_t f2[] = {100, 102, 101, 101, 103 | M17_FN_LAST};
      for (unsigned i = 0; i < 5; i++) { mk_stream(b, 0xD00D, f2[i], "HP6XYZ", 0x0005); m17s_input(&s, 3000 + 40 * i, b, 54); }
      e = last_ev(&k, M17E_RX_END); CHECK(e->frames == 4 && e->lost == 0 && e->duplicates == 1 && e->late == 1); }
    /* fin por tiempo */
    mk_stream(b, 0xCAFE, 10, "HP6XYZ", 0x0005); m17s_input(&s, 5000, b, 54);
    m17s_tick(&s, 5500); CHECK(s.rx_active);
    m17s_tick(&s, 6001); CHECK(!s.rx_active && last_ev(&k, M17E_RX_END)->rx_end == M17RX_END_TIMEOUT);
    /* sustitución por un flujo nuevo */
    mk_stream(b, 0x0001, 0, "HP6AAA", 0x0005); m17s_input(&s, 7000, b, 54);
    mk_stream(b, 0x0002, 0, "HP6BBB", 0x0005); m17s_input(&s, 7040, b, 54);
    CHECK(last_ev(&k, M17E_RX_END)->rx_end == M17RX_END_SUPERSEDED && s.rx_sid == 2);
    /* TX bloqueado mientras otro flujo ocupa el módulo (cliente normal) */
    linked(&s, &k, 0);
    mk_stream(b, 0x0009, 0, "HP6AAA", 0x0005); m17s_input(&s, 2000, b, 54);
    CHECK(m17s_tx_begin(&s, 2010, "M17-XXX C", M17_PAYLOAD_C2_3200, 7, 0) == M17S_ERR_RX_BUSY);
    /* basura: se cuenta, no cambia el estado */
    uint32_t bad = s.bad_datagrams;
    m17s_input(&s, 2020, (const uint8_t*)"M17 short", 9);
    CHECK(s.bad_datagrams == bad + 1 && s.state == M17S_LINKED);
    /* flujos antes del enlace: ignorados */
    memset(&k, 0, sizeof k); m17s_callbacks cb = { &k, cap_send, cap_event };
    m17s_init(&s, NULL, &cb, "HP6ELA", 'C', 0);
    m17s_input(&s, 0, b, 54); CHECK(count_ev(&k, M17E_RX_START) == 0);
}

/* Entradas aleatorias y mutadas sobre una sesión enlazada: sin fallos de memoria y estado siempre válido. */
static void test_session_fuzz(void) {
    m17s s; cap_t k; uint8_t b[96]; srand(4242); int bad_state = 0;
    linked(&s, &k, 0);
    uint64_t t = 2000;
    for (int it = 0; it < 300000; it++) {
        size_t n;
        if (it % 3 == 0) { n = mk_stream(b, (uint16_t)(1 + rand() % 3), (uint16_t)rand(), "HP6XYZ", (uint16_t)rand()); b[rand() % 54] ^= (uint8_t)(1 << (rand() % 8)); if (rand() % 2) n = mk_stream(b, (uint16_t)(1 + rand() % 3), (uint16_t)rand(), "HP6XYZ", (uint16_t)rand()); }
        else if (it % 3 == 1) { static const char* m[] = {"ACKN", "NACK", "PING", "PONG", "DISC", "CONN", "LSTN", "M17P", "M17 "}; n = (size_t)(4 + rand() % 60); for (size_t i = 0; i < n; i++) b[i] = (uint8_t)rand(); memcpy(b, m[rand() % 9], 4); }
        else { n = (size_t)(rand() % 96); for (size_t i = 0; i < n; i++) b[i] = (uint8_t)rand(); }
        t += (uint64_t)(rand() % 50);
        m17s_input(&s, t, b, n);
        m17s_tick(&s, t);
        if (s.state == M17S_REFUSED || s.state == M17S_IDLE) { m17s_connect(&s, t); m17s_input(&s, t, (const uint8_t*)"ACKN", 4); }
        if ((unsigned)s.state > M17S_DISCONNECTING) bad_state++;
        k.n = 0; k.nev = 0;   /* el registro de captura no debe desbordarse */
    }
    CHECK(bad_state == 0);
}

int main(void) {
    test_session_fuzz();
    test_crc(); test_addr(); test_type(); test_parse(); test_session_link(); test_session_tx(); test_session_rx();
    printf("test_m17: %d comprobaciones, %d fallos\n", checks, fails);
    return fails ? 1 : 0;
}

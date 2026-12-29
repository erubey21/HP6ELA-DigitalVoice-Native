/*
 * HP6ELA Digital Voice Native — IAX2 client core tests (phase G, native-0.7.0).
 * SPDX-License-Identifier: GPL-3.0-or-later
 * The simulated peer follows the chan_iax2 rules (sequence check, implicit acknowledgement, CALLTOKEN apathetic reply,
 * MD5 challenge); the independent check is a stock Asterisk in Lab/iax, not this simulator.
 */
#include "dviax/iax2.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int g_n, g_fail;
#define CHECK(c, ...)                                                   \
    do {                                                                \
        g_n++;                                                          \
        if (!(c)) {                                                     \
            g_fail++;                                                   \
            printf("FALLO %s:%d: ", __FILE__, __LINE__);                \
            printf(__VA_ARGS__);                                        \
            printf("\n");                                               \
        }                                                               \
    } while (0)

#define SECRET "s3cr3t-allstar"

/* ------------------------------------------------------------------ capture
 * 0.7.3: the 400 captured datagrams (≈ 643 KB) live on the heap (cap_init/cap_done). In 0.7.2 they were inside `cap`,
 * which every test declares on the stack; Apple Clang at -O1 inlines all test functions into main() and, with
 * AddressSanitizer (no stack-slot reuse, redzones), gave main() a 9 177 208-byte frame — more than the 8 MB main-thread
 * stack, so test_iax2 died with "AddressSanitizer: stack-overflow ... in main" on the M5. GCC does not inline them
 * (largest frame 3.9 MB), which is why it passed on Linux. Production code was not involved (its largest frame is
 * under 300 bytes with ASan; the call state is calloc'ed). */
#define CAP_OUT 400
typedef struct { uint8_t d[1600]; size_t n; } dgram;
typedef struct {
    dgram* out;                  /* CAP_OUT entries, heap */
    int nout, rd;
    int leaks;
    iaxc_event ev[64];
    int nev;
    int16_t pcm[960];
    size_t npcm;
    int audio_events, key_on, key_off;
    char text[300];
} cap;

static void cap_init(cap* k) {
    memset(k, 0, sizeof *k);
    k->out = calloc(CAP_OUT, sizeof *k->out);
    if (!k->out) { printf("FALLO: sin memoria para la captura\n"); exit(2); }
}
static void cap_done(cap* k) {
    free(k->out);
    memset(k, 0, sizeof *k);
}
static void cap_reset(cap* k) { cap_done(k); cap_init(k); }

static int find_bytes(const uint8_t* h, size_t hn, const char* s) {
    size_t sn = strlen(s);
    for (size_t i = 0; i + sn <= hn; i++)
        if (memcmp(h + i, s, sn) == 0) return 1;
    return 0;
}
static int cap_send(void* ctx, const uint8_t* d, size_t n) {
    cap* k = ctx;
    if (find_bytes(d, n, SECRET)) k->leaks++;
    if (k->nout < CAP_OUT && n <= sizeof k->out[0].d) { memcpy(k->out[k->nout].d, d, n); k->out[k->nout].n = n; k->nout++; }
    return 0;
}
static void cap_ev(void* ctx, const iaxc_event* e) {
    cap* k = ctx;
    if (k->nev < 64) k->ev[k->nev++] = *e;
    if (e->kind == IAXC_EV_AUDIO) { k->audio_events++; k->npcm = e->samples; memcpy(k->pcm, e->pcm, e->samples * 2); }
    if (e->kind == IAXC_EV_KEY) { if (e->keyed) k->key_on++; else k->key_off++; }
    if (e->kind == IAXC_EV_TEXT) {
        size_t n = e->text_len < sizeof k->text - 1 ? e->text_len : sizeof k->text - 1;
        memcpy(k->text, e->text, n);
        k->text[n] = 0;
    }
}
static int pending(const cap* k) { return k->nout - k->rd; }
static int take(cap* k, iax2_frame* f) {
    if (k->rd >= k->nout) return -1;
    dgram* g = &k->out[k->rd++];
    return iax2_parse(g->d, g->n, f);
}
static int last_state(const cap* k) {
    for (int i = k->nev - 1; i >= 0; i--)
        if (k->ev[i].kind == IAXC_EV_STATE) return (int)k->ev[i].state;
    return -1;
}
static iaxc_reason last_reason(const cap* k, char* detail) {
    for (int i = k->nev - 1; i >= 0; i--)
        if (k->ev[i].kind == IAXC_EV_STATE) {
            if (detail) strcpy(detail, k->ev[i].detail);
            return k->ev[i].reason;
        }
    return IAXC_R_NONE;
}

/* ------------------------------------------------------------------ simulated chan_iax2 peer */
typedef struct { uint16_t call, lcall; uint8_t oseq, iseq; } peer;
static int unsequenced(uint8_t type, uint32_t sub) {
    return type == IAX2_FT_IAX && (sub == IAX2_ACK || sub == IAX2_INVAL || sub == IAX2_TXCNT || sub == IAX2_TXACC || sub == IAX2_VNAK);
}
static void inject(iaxc* c, peer* p, uint64_t now, uint32_t ts, uint8_t type, uint32_t sub, const uint8_t* pl, size_t n) {
    uint8_t b[1600];
    size_t k = iax2_build_full(b, sizeof b, p->call, p->lcall, 0, ts, p->oseq, p->iseq, type, sub, pl, n);
    if (!unsequenced(type, sub)) p->oseq++;
    iaxc_handle(c, b, k, now);
}
/* Accepts a client frame the way chan_iax2 does; returns 0 in order, 1 old duplicate, −1 gap/invalid. */
static int peer_accept(peer* p, const iax2_frame* f) {
    if (!f->full) return 0;
    if (unsequenced(f->type, f->subclass)) return f->oseq == p->iseq ? 0 : -1;
    if (f->oseq != p->iseq) return (uint8_t)(p->iseq - f->oseq) < 128 ? 1 : -1;
    p->iseq++;
    return 0;
}

static void cfg_app_auth(iaxc_config* cfg) {
    iaxc_config_init(cfg);
    strcpy(cfg->username, "allstar-public");
    strcpy(cfg->secret, SECRET);
    strcpy(cfg->calling_number, "2002");
    strcpy(cfg->calling_name, "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef/HP6ELA");
    cfg->local_call = 4242;
}

/* Brings a call to UP through NEW [→ CALLTOKEN → NEW] → AUTHREQ → AUTHREP → ACCEPT → ANSWER. */
static iaxc* call_up(cap* k, peer* p, const iaxc_config* cfg, int with_token, uint64_t t0) {
    iax2_frame f;
    iax2_ies ies;
    iaxc* c = iaxc_create(cfg, cap_send, cap_ev, k);
    p->call = 777;
    p->lcall = cfg->local_call;
    p->oseq = p->iseq = 0;
    iaxc_start(c, t0);
    CHECK(take(k, &f) == 0 && f.full && f.type == IAX2_FT_IAX && f.subclass == IAX2_NEW && f.dcall == 0 && f.oseq == 0,
          "NEW inicial");
    CHECK(iax2_parse_ies(f.data, f.len, &ies) == 0, "IE de NEW");
    CHECK(ies.has_calltoken && ies.calltoken_len == 0, "NEW anuncia CALLTOKEN vacío");
    CHECK(strcmp(ies.username, cfg->username) == 0 && strcmp(ies.calling_name, cfg->calling_name) == 0 &&
              strcmp(ies.calling_number, cfg->calling_number) == 0 && strcmp(ies.called_number, cfg->called_number) == 0,
          "IE de usuario e identificación");
    CHECK(ies.has_format && ies.format == IAX2_FORMAT_ULAW && ies.has_capability && ies.capability == IAX2_FORMAT_ULAW &&
              ies.has_version && ies.version == 2,
          "formato µ-law y versión 2");
    if (with_token) {
        uint8_t ie[64], b[200];
        iax2_ie_writer w;
        iax2_ie_init(&w, ie, sizeof ie);
        iax2_ie_str(&w, IAX2_IE_CALLTOKEN, "1734567890?d1c2e3");
        size_t n = iax2_build_full(b, sizeof b, 1, cfg->local_call, 0, f.ts, 0, 1, IAX2_FT_IAX, IAX2_CALLTOKEN, ie, w.len);
        iaxc_handle(c, b, n, t0 + 5);
        CHECK(take(k, &f) == 0 && f.subclass == IAX2_NEW && f.oseq == 0 && f.iseq == 0 && f.dcall == 0, "NEW repetido con token");
        iaxc_stats tst;
        iaxc_get_stats(c, &tst);
        CHECK(tst.calltokens == 1, "CALLTOKEN contado");
        CHECK(iax2_parse_ies(f.data, f.len, &ies) == 0 && ies.calltoken_len == 17 && memcmp(ies.calltoken, "1734567890?d1c2e3", 17) == 0,
              "token devuelto intacto");
    }
    CHECK(peer_accept(p, &f) == 0, "peer acepta NEW");
    {
        uint8_t ie[64];
        iax2_ie_writer w;
        iax2_ie_init(&w, ie, sizeof ie);
        iax2_ie_u16(&w, IAX2_IE_AUTHMETHODS, IAX2_AUTH_MD5);
        iax2_ie_str(&w, IAX2_IE_CHALLENGE, "123456789");
        iax2_ie_str(&w, IAX2_IE_USERNAME, cfg->username);
        inject(c, p, t0 + 20, 3, IAX2_FT_IAX, IAX2_AUTHREQ, ie, w.len);
    }
    CHECK(pending(k) == 1, "AUTHREP sin ACK aparte (%d)", pending(k));
    CHECK(take(k, &f) == 0 && f.subclass == IAX2_AUTHREP && f.dcall == 777 && peer_accept(p, &f) == 0, "AUTHREP en orden");
    CHECK(iax2_parse_ies(f.data, f.len, &ies) == 0, "IE de AUTHREP");
    if (strcmp(cfg->secret, "allstar") == 0) CHECK(strcmp(ies.md5_result, "0238401b5601974e7977d51de86ccddf") == 0, "MD5 de referencia");
    {
        char exp[33];
        iax2_md5_response("123456789", cfg->secret, exp);
        CHECK(strcmp(ies.md5_result, exp) == 0, "respuesta MD5");
    }
    CHECK(last_state(k) == IAXC_AUTHENTICATING, "estado autenticando");
    {
        uint8_t ie[16];
        iax2_ie_writer w;
        iax2_ie_init(&w, ie, sizeof ie);
        iax2_ie_u32(&w, IAX2_IE_FORMAT, IAX2_FORMAT_ULAW);
        inject(c, p, t0 + 40, 9, IAX2_FT_IAX, IAX2_ACCEPT, ie, w.len);
    }
    CHECK(take(k, &f) == 0 && f.subclass == IAX2_ACK && f.ts == 9 && peer_accept(p, &f) == 0, "ACK de ACCEPT con su marca");
    CHECK(last_state(k) == IAXC_RINGING, "aceptada");
    inject(c, p, t0 + 60, 11, IAX2_FT_CONTROL, IAX2_CTL_ANSWER, NULL, 0);
    CHECK(take(k, &f) == 0 && f.subclass == IAX2_ACK && f.ts == 11 && peer_accept(p, &f) == 0, "ACK de ANSWER");
    CHECK(iaxc_get_state(c) == IAXC_UP && last_state(k) == IAXC_UP, "llamada establecida");
    iaxc_tick(c, t0 + 60 + 2000);
    CHECK(pending(k) == 0, "acuse implícito: nada que retransmitir (%d)", pending(k));
    return c;
}

/* ------------------------------------------------------------------ tests */
static void test_frames(void) {
    uint8_t b[64], pl[3] = {1, 2, 3};
    iax2_frame f;
    size_t n = iax2_build_full(b, sizeof b, 0x1234, 0x0567, 1, 0xA1B2C3D4, 7, 9, IAX2_FT_IAX, IAX2_PONG, pl, 3);
    CHECK(n == 15 && b[0] == 0x92 && b[1] == 0x34 && b[2] == 0x85 && b[3] == 0x67 && b[8] == 7 && b[9] == 9 && b[10] == 6 && b[11] == 3,
          "cabecera completa (RFC 5456 §8.1.1)");
    CHECK(iax2_parse(b, n, &f) == 0 && f.full && f.scall == 0x1234 && f.dcall == 0x567 && f.retransmitted && f.ts == 0xA1B2C3D4 &&
              f.oseq == 7 && f.iseq == 9 && f.subclass == IAX2_PONG && f.len == 3 && f.data[2] == 3,
          "análisis de trama completa");
    n = iax2_build_full(b, sizeof b, 1, 2, 0, 0, 0, 0, IAX2_FT_VOICE, 1u << 20, NULL, 0);
    CHECK(n == 12 && b[11] == (0x80 | 20) && iax2_parse(b, n, &f) == 0 && f.subclass == (1u << 20), "subclase con bit C");
    CHECK(iax2_build_full(b, sizeof b, 1, 2, 0, 0, 0, 0, IAX2_FT_VOICE, 0x300, NULL, 0) == 0, "subclase no potencia de 2");
    CHECK(iax2_build_full(b, sizeof b, 0, 2, 0, 0, 0, 0, IAX2_FT_IAX, 1, NULL, 0) == 0, "llamada origen 0");
    CHECK(iax2_build_full(b, 13, 1, 2, 0, 0, 0, 0, IAX2_FT_IAX, 1, pl, 3) == 0, "capacidad insuficiente");
    n = iax2_build_mini(b, sizeof b, 0x0123, 0x12345678, pl, 3);
    CHECK(n == 7 && b[0] == 0x01 && b[1] == 0x23 && b[2] == 0x56 && b[3] == 0x78, "minitrama (16 bits de marca)");
    CHECK(iax2_parse(b, n, &f) == 0 && !f.full && f.scall == 0x123 && f.ts == 0x5678 && f.len == 3, "análisis de minitrama");
    uint8_t meta[8] = {0, 0, 0x80, 0, 0, 0, 0, 0};
    CHECK(iax2_parse(meta, 8, &f) != 0, "metatrama rechazada");
    uint8_t bad[12] = {0x80, 1, 0, 0, 0, 0, 0, 0, 0, 0, 4, 0xFF};
    CHECK(iax2_parse(bad, 12, &f) == 0 && f.subclass == IAX2_SUBCLASS_NONE, "subclase 0xFF = −1 de Asterisk (CONTROL tras ANSWER)");
    n = iax2_build_full(b, sizeof b, 1, 2, 0, 0, 0, 0, IAX2_FT_CONTROL, IAX2_SUBCLASS_NONE, NULL, 0);
    CHECK(n == 12 && b[11] == 0xFF, "subclase −1 codificada como 0xFF");
    bad[11] = 0x80 | 40;
    CHECK(iax2_parse(bad, 12, &f) != 0, "desplazamiento > 31 rechazado");
    CHECK(iax2_parse(bad, 11, &f) != 0 && iax2_parse(bad, 3, &f) != 0 && iax2_parse(NULL, 12, &f) != 0, "tramas cortas");
}

static void test_ies(void) {
    uint8_t buf[300];
    iax2_ie_writer w;
    iax2_ies ies;
    iax2_ie_init(&w, buf, sizeof buf);
    iax2_ie_str(&w, IAX2_IE_CALLED_NUMBER, "2002");
    iax2_ie_u16(&w, IAX2_IE_AUTHMETHODS, 3);
    iax2_ie_u32(&w, IAX2_IE_CAPABILITY, 0x12345678);
    iax2_ie_u8(&w, IAX2_IE_CAUSECODE, 16);
    iax2_ie_str(&w, IAX2_IE_CAUSE, "No authority found");
    iax2_ie_raw(&w, 200, "xyz", 3);                      /* unknown: skipped */
    uint8_t f2[9] = {0, 0, 0, 0, 0, 0, 0, 0, 4};
    iax2_ie_raw(&w, IAX2_IE_FORMAT2, f2, 9);
    CHECK(!w.overflow && buf[0] == 1 && buf[1] == 4 && memcmp(buf + 2, "2002", 4) == 0, "escritura de IE");
    CHECK(iax2_parse_ies(buf, w.len, &ies) == 0, "lectura de IE");
    CHECK(strcmp(ies.called_number, "2002") == 0 && ies.has_authmethods && ies.authmethods == 3 && ies.capability == 0x12345678 &&
              ies.has_causecode && ies.causecode == 16 && strcmp(ies.cause, "No authority found") == 0,
          "valores de IE");
    CHECK(ies.has_format && ies.format == IAX2_FORMAT_ULAW, "FORMAT2 de 64 bits como respaldo");
    CHECK(iax2_parse_ies(buf, w.len - 1, &ies) != 0, "IE truncado");
    char longs[300];
    memset(longs, 'A', 299);
    longs[299] = 0;
    iax2_ie_init(&w, buf, sizeof buf);
    iax2_ie_str(&w, IAX2_IE_USERNAME, longs);
    CHECK(w.overflow, "IE de más de 255 bytes");
    iax2_ie_init(&w, buf, 10);
    iax2_ie_str(&w, IAX2_IE_USERNAME, "123456789");
    CHECK(w.overflow, "desbordamiento del búfer");
    uint8_t lng[2 + 200];
    lng[0] = IAX2_IE_USERNAME;
    lng[1] = 200;
    memset(lng + 2, 'b', 200);
    CHECK(iax2_parse_ies(lng, sizeof lng, &ies) == 0 && strlen(ies.username) == IAX2_MAX_STR - 1, "cadena larga truncada con NUL");
}

static void test_md5_ulaw(void) {
    uint8_t d[16];
    char hx[33];
    static const char* vec[][2] = {{"", "d41d8cd98f00b204e9800998ecf8427e"},
                                   {"abc", "900150983cd24fb0d6963f7d28e17f72"},
                                   {"message digest", "f96b697d7cb7938d525a2f31aaf161d0"},
                                   {"12345678901234567890123456789012345678901234567890123456789012345678901234567890",
                                    "57edf4a22be3c955ac49da2e2107b67a"}};
    for (int i = 0; i < 4; i++) {
        iax2_md5((const uint8_t*)vec[i][0], strlen(vec[i][0]), d);
        for (int j = 0; j < 16; j++) snprintf(hx + j * 2, 3, "%02x", d[j]);
        CHECK(strcmp(hx, vec[i][1]) == 0, "MD5 RFC 1321 vector %d", i);
    }
    iax2_md5_response("123456789", "allstar", hx);
    CHECK(strcmp(hx, "0238401b5601974e7977d51de86ccddf") == 0, "MD5(reto‖secreto) en minúsculas");
    CHECK(iax2_ulaw_encode(0) == 0xFF && iax2_ulaw_encode(32767) == 0x80 && iax2_ulaw_encode(-32768) == 0x00 &&
              iax2_ulaw_encode(1000) == 0xCE,
          "µ-law codificación de referencia (G.711)");
    CHECK(iax2_ulaw_decode(0xFF) == 0 && iax2_ulaw_decode(0x80) == 32124 && iax2_ulaw_decode(0x00) == -32124 &&
              iax2_ulaw_decode(0xCE) == 988 && iax2_ulaw_decode(0x7F) == 0,
          "µ-law decodificación de referencia");
    int ok = 1;
    for (int u = 0; u < 256; u++)
        if (iax2_ulaw_encode(iax2_ulaw_decode((uint8_t)u)) != u && u != 0x7F) ok = 0;    /* 0x7F (−0) encodes as 0xFF */
    CHECK(ok, "µ-law ida y vuelta de los 256 códigos");
    int worst = 0;
    for (int v = -32768; v <= 32767; v += 7) {
        int e = abs(iax2_ulaw_decode(iax2_ulaw_encode((int16_t)v)) - v);
        int lim = abs(v) / 16 + 8;
        if (abs(v) > 32635) lim = abs(v) - 32124 + 8;
        if (e > lim) worst++;
    }
    CHECK(worst == 0, "error de cuantificación dentro de G.711 (%d)", worst);
}

static void test_call_flow(void) {
    cap k;
    peer p;
    iaxc_config cfg;
    iax2_frame f;
    cap_init(&k);
    cfg_app_auth(&cfg);
    uint64_t t0 = 100000;
    iaxc* c = call_up(&k, &p, &cfg, 1, t0);
    uint64_t now = t0 + 3000;

    /* RX: full voice, then mini voice */
    uint8_t ul[160];
    for (int i = 0; i < 160; i++) ul[i] = iax2_ulaw_encode((int16_t)(i * 100 - 8000));
    inject(c, &p, now, 2000, IAX2_FT_VOICE, IAX2_FORMAT_ULAW, ul, 160);
    CHECK(k.audio_events == 1 && k.npcm == 160 && k.pcm[0] == iax2_ulaw_decode(ul[0]) && k.pcm[159] == iax2_ulaw_decode(ul[159]),
          "audio de trama completa");
    CHECK(take(&k, &f) == 0 && f.subclass == IAX2_ACK && f.ts == 2000 && peer_accept(&p, &f) == 0, "ACK de voz completa");
    uint8_t mb[200];
    size_t mn = iax2_build_mini(mb, sizeof mb, p.call, 2020, ul, 160);
    iaxc_handle(c, mb, mn, now + 20);
    CHECK(k.audio_events == 2 && pending(&k) == 0, "minitrama: audio sin ACK");
    mn = iax2_build_mini(mb, sizeof mb, 999, 2040, ul, 160);
    iaxc_handle(c, mb, mn, now + 40);
    CHECK(k.audio_events == 2, "minitrama de otra llamada ignorada");

    /* remote KEY / UNKEY and the app_rpt text */
    inject(c, &p, now + 50, 2050, IAX2_FT_CONTROL, IAX2_CTL_RADIO_KEY, NULL, 0);
    CHECK(k.key_on == 1 && take(&k, &f) == 0 && f.subclass == IAX2_ACK && peer_accept(&p, &f) == 0, "RADIO_KEY remoto");
    inject(c, &p, now + 60, 2060, IAX2_FT_TEXT, 0, (const uint8_t*)"!NEWKEY!", 9);
    CHECK(strcmp(k.text, "!NEWKEY!") == 0 && take(&k, &f) == 0 && peer_accept(&p, &f) == 0, "texto !NEWKEY! (sin NUL)");
    inject(c, &p, now + 70, 2070, IAX2_FT_CONTROL, IAX2_CTL_RADIO_UNKEY, NULL, 0);
    CHECK(k.key_off == 1 && take(&k, &f) == 0 && peer_accept(&p, &f) == 0, "RADIO_UNKEY remoto");

    /* duplicate (retransmitted) frame: acknowledged again, delivered once */
    uint8_t b[300];
    size_t n = iax2_build_full(b, sizeof b, p.call, cfg.local_call, 1, 2070, (uint8_t)(p.oseq - 1), p.iseq, IAX2_FT_CONTROL,
                               IAX2_CTL_RADIO_UNKEY, NULL, 0);
    iaxc_handle(c, b, n, now + 80);
    CHECK(k.key_off == 1 && take(&k, &f) == 0 && f.subclass == IAX2_ACK && f.ts == 2070, "duplicado: ACK sin entregar");
    /* gap: VNAK, frame dropped */
    n = iax2_build_full(b, sizeof b, p.call, cfg.local_call, 0, 2090, (uint8_t)(p.oseq + 3), p.iseq, IAX2_FT_CONTROL,
                        IAX2_CTL_RADIO_KEY, NULL, 0);
    iaxc_handle(c, b, n, now + 90);
    CHECK(k.key_on == 1 && take(&k, &f) == 0 && f.subclass == IAX2_VNAK, "hueco: VNAK y trama descartada");
    iaxc_handle(c, b, n, now + 95);
    CHECK(pending(&k) == 0, "VNAK limitado a uno cada 200 ms (sin tormenta)");
    /* the CONTROL −1 chan_iax2 sends after ANSWER is in sequence and only acknowledged */
    inject(c, &p, now + 96, 2096, IAX2_FT_CONTROL, IAX2_SUBCLASS_NONE, NULL, 0);
    CHECK(take(&k, &f) == 0 && f.subclass == IAX2_ACK && f.ts == 2096 && peer_accept(&p, &f) == 0, "CONTROL −1 acusado");

    /* peer PING and LAGRQ: replies carry the same timestamp */
    inject(c, &p, now + 100, 2100, IAX2_FT_IAX, IAX2_PING, NULL, 0);
    CHECK(take(&k, &f) == 0 && f.subclass == IAX2_PONG && f.ts == 2100 && peer_accept(&p, &f) == 0 && pending(&k) == 0, "PONG");
    inject(c, &p, now + 110, 2110, IAX2_FT_IAX, IAX2_LAGRQ, NULL, 0);
    CHECK(take(&k, &f) == 0 && f.subclass == IAX2_LAGRP && f.ts == 2110 && peer_accept(&p, &f) == 0, "LAGRP");
    inject(c, &p, now + 115, 2115, IAX2_FT_IAX, IAX2_ACK, NULL, 0);
    CHECK(pending(&k) == 0, "ACK del par no se acusa");

    /* our PING after ping_ms, PONG gives RTT */
    uint64_t tp = now + cfg.ping_ms + 500;
    iaxc_tick(c, tp);
    CHECK(take(&k, &f) == 0 && f.subclass == IAX2_PING && peer_accept(&p, &f) == 0, "PING propio");
    inject(c, &p, tp + 37, f.ts, IAX2_FT_IAX, IAX2_PONG, NULL, 0);
    iaxc_stats st;
    iaxc_get_stats(c, &st);
    CHECK(st.rtt_ms == 37 && st.pongs_in == 1, "RTT %u ms", st.rtt_ms);
    CHECK(take(&k, &f) == 0 && f.subclass == IAX2_ACK && peer_accept(&p, &f) == 0, "ACK de PONG");

    /* remote hangup */
    uint8_t ie[64];
    iax2_ie_writer w;
    iax2_ie_init(&w, ie, sizeof ie);
    iax2_ie_str(&w, IAX2_IE_CAUSE, "Normal Clearing");
    inject(c, &p, tp + 100, 30000, IAX2_FT_IAX, IAX2_HANGUP, ie, w.len);
    char det[IAX2_MAX_STR];
    CHECK(iaxc_get_state(c) == IAXC_ENDED && last_reason(&k, det) == IAXC_R_HANGUP && strcmp(det, "Normal Clearing") == 0,
          "colgado remoto con causa");
    CHECK(take(&k, &f) == 0 && f.subclass == IAX2_ACK, "ACK de HANGUP");
    CHECK(k.leaks == 0, "el secreto nunca sale en claro");
    iaxc_free(c);
    cap_done(&k);
}

static void test_tx(void) {
    cap k;
    peer p;
    iaxc_config cfg;
    iax2_frame f;
    int16_t pcm[160];
    cap_init(&k);
    cfg_app_auth(&cfg);
    iaxc* c = call_up(&k, &p, &cfg, 0, 5000);
    for (int i = 0; i < 160; i++) pcm[i] = (int16_t)((i % 20) * 1000 - 10000);
    uint64_t now = 9000;
    CHECK(iaxc_key(c, 1, now) == -2 && pending(&k) == 0, "PTT rechazado sin permiso de TX");
    CHECK(iaxc_send_pcm(c, pcm, now) == -2, "voz rechazada sin permiso");
    iaxc_set_tx_allowed(c, 1);
    CHECK(iaxc_send_pcm(c, pcm, now) == -3 && pending(&k) == 0, "voz rechazada sin RADIO_KEY");
    CHECK(iaxc_key(c, 1, now) == 0 && take(&k, &f) == 0 && f.type == IAX2_FT_CONTROL && f.subclass == IAX2_CTL_RADIO_KEY &&
              peer_accept(&p, &f) == 0,
          "RADIO_KEY enviado");
    CHECK(iaxc_key(c, 1, now) == 0 && pending(&k) == 0, "RADIO_KEY no se repite");
    uint32_t ts0 = 0;
    for (int i = 0; i < 5; i++) {
        CHECK(iaxc_send_pcm(c, pcm, now + 20 * (uint64_t)i) == 0, "voz %d", i);
        CHECK(take(&k, &f) == 0, "trama de voz %d", i);
        if (i == 0) {
            CHECK(f.full && f.type == IAX2_FT_VOICE && f.subclass == IAX2_FORMAT_ULAW && f.len == 160 && peer_accept(&p, &f) == 0,
                  "primera voz en trama completa");
            ts0 = f.ts;
            CHECK(ts0 % 20 == 0, "marca de voz en rejilla de 20 ms");
            CHECK(f.data[0] == iax2_ulaw_encode(pcm[0]) && f.data[159] == iax2_ulaw_encode(pcm[159]), "carga µ-law");
        } else {
            CHECK(!f.full && f.scall == cfg.local_call && f.ts == ((ts0 + 20 * (uint32_t)i) & 0xFFFF) && f.len == 160,
                  "minitrama %d marca %u", i, f.ts);
        }
    }
    /* acknowledge the full voice frame, then cross the 16-bit timestamp boundary: full frame again */
    inject(c, &p, now + 100, 1, IAX2_FT_IAX, IAX2_ACK, NULL, 0);
    uint64_t later = 5000 + 65536 + 40;
    inject(c, &p, later - 10, 2, IAX2_FT_IAX, IAX2_PING, NULL, 0);           /* keep the call alive */
    CHECK(take(&k, &f) == 0 && f.subclass == IAX2_PONG && peer_accept(&p, &f) == 0, "PONG intermedio");
    CHECK(iaxc_send_pcm(c, pcm, later) == 0 && take(&k, &f) == 0 && f.full && f.type == IAX2_FT_VOICE && peer_accept(&p, &f) == 0,
          "trama completa al cambiar los 16 bits altos (ts %u)", f.ts);
    CHECK(iaxc_key(c, 0, later + 20) == 0 && take(&k, &f) == 0 && f.subclass == IAX2_CTL_RADIO_UNKEY && peer_accept(&p, &f) == 0,
          "RADIO_UNKEY");
    CHECK(iaxc_send_pcm(c, pcm, later + 40) == -3, "voz tras soltar el PTT rechazada");
    inject(c, &p, later + 50, 3, IAX2_FT_IAX, IAX2_ACK, NULL, 0);            /* acknowledges the voice and UNKEY frames */
    iaxc_tick(c, later + 60);                                                 /* idle for a minute: our keepalive PING */
    CHECK(take(&k, &f) == 0 && f.subclass == IAX2_PING && peer_accept(&p, &f) == 0, "PING de mantenimiento");
    inject(c, &p, later + 70, f.ts, IAX2_FT_IAX, IAX2_PONG, NULL, 0);
    CHECK(take(&k, &f) == 0 && f.subclass == IAX2_ACK && peer_accept(&p, &f) == 0 && pending(&k) == 0, "ACK del PONG");

    /* retransmission: KEY not acknowledged → resent with R bit and the same OSeqno */
    CHECK(iaxc_key(c, 1, later + 100) == 0 && take(&k, &f) == 0, "RADIO_KEY 2");
    uint8_t oseq = f.oseq;
    peer_accept(&p, &f);
    iaxc_tick(c, later + 100 + cfg.retrans_ms + 1);
    CHECK(take(&k, &f) == 0 && f.full && f.retransmitted && f.oseq == oseq && f.subclass == IAX2_CTL_RADIO_KEY, "retransmisión");
    CHECK(peer_accept(&p, &f) == 1, "el par la ve como duplicado");
    inject(c, &p, later + 700, 3, IAX2_FT_IAX, IAX2_ACK, NULL, 0);
    iaxc_tick(c, later + 5000);
    CHECK(pending(&k) == 0, "acusada: sin más retransmisiones");
    /* VNAK from the peer: pending frames resent */
    CHECK(iaxc_send_text(c, "hola", later + 5100) == 0 && take(&k, &f) == 0 && f.type == IAX2_FT_TEXT && f.len == 5 && f.data[4] == 0,
          "texto con NUL");
    uint8_t toseq = f.oseq;
    inject(c, &p, later + 5110, 4, IAX2_FT_IAX, IAX2_VNAK, NULL, 0);          /* peer iseq still before the text */
    CHECK(take(&k, &f) == 0 && f.retransmitted && f.oseq == toseq && f.type == IAX2_FT_TEXT, "VNAK: retransmite pendientes");
    peer_accept(&p, &f);
    /* user hangup while keyed: UNKEY then HANGUP; HANGUP retransmitted until acknowledged */
    iaxc_hangup(c, later + 6000);
    CHECK(take(&k, &f) == 0 && f.subclass == IAX2_CTL_RADIO_UNKEY && peer_accept(&p, &f) == 0, "colgar suelta el PTT");
    CHECK(take(&k, &f) == 0 && f.type == IAX2_FT_IAX && f.subclass == IAX2_HANGUP && peer_accept(&p, &f) == 0, "HANGUP");
    CHECK(iaxc_get_state(c) == IAXC_ENDED && last_reason(&k, NULL) == IAXC_R_USER, "fin por el usuario");
    CHECK(iaxc_key(c, 1, later + 6001) == -1 && iaxc_send_pcm(c, pcm, later + 6001) == -1, "sin TX tras colgar");
    iaxc_tick(c, later + 6000 + cfg.retrans_ms + 1);
    CHECK(pending(&k) >= 1, "HANGUP retransmitido sin acuse");
    k.rd = k.nout;
    inject(c, &p, later + 7000, 5, IAX2_FT_IAX, IAX2_ACK, NULL, 0);
    iaxc_tick(c, later + 20000);
    CHECK(pending(&k) == 0, "HANGUP acusado");
    CHECK(k.leaks == 0, "secreto");
    iaxc_free(c);
    cap_done(&k);
}

static void test_failures(void) {
    iax2_frame f;
    iaxc_config cfg;
    cfg_app_auth(&cfg);
    char det[IAX2_MAX_STR];
    {   /* REJECT */
        cap k;
        cap_init(&k);
        iaxc* c = iaxc_create(&cfg, cap_send, cap_ev, &k);
        peer p = {777, cfg.local_call, 0, 0};
        iaxc_start(c, 0);
        take(&k, &f);
        peer_accept(&p, &f);
        uint8_t ie[64];
        iax2_ie_writer w;
        iax2_ie_init(&w, ie, sizeof ie);
        iax2_ie_str(&w, IAX2_IE_CAUSE, "No authority found");
        iax2_ie_u8(&w, IAX2_IE_CAUSECODE, 50);
        inject(c, &p, 30, 3, IAX2_FT_IAX, IAX2_REJECT, ie, w.len);
        CHECK(iaxc_get_state(c) == IAXC_ENDED && last_reason(&k, det) == IAXC_R_REJECTED && strcmp(det, "No authority found") == 0,
              "REJECT con causa");
        CHECK(take(&k, &f) == 0 && f.subclass == IAX2_ACK, "ACK de REJECT");
        iaxc_free(c);
        cap_done(&k);
    }
    {   /* only plaintext offered: refused, secret never sent */
        cap k;
        cap_init(&k);
        iaxc* c = iaxc_create(&cfg, cap_send, cap_ev, &k);
        peer p = {777, cfg.local_call, 0, 0};
        iaxc_start(c, 0);
        take(&k, &f);
        peer_accept(&p, &f);
        uint8_t ie[64];
        iax2_ie_writer w;
        iax2_ie_init(&w, ie, sizeof ie);
        iax2_ie_u16(&w, IAX2_IE_AUTHMETHODS, IAX2_AUTH_PLAINTEXT);
        inject(c, &p, 30, 3, IAX2_FT_IAX, IAX2_AUTHREQ, ie, w.len);
        CHECK(iaxc_get_state(c) == IAXC_ENDED && last_reason(&k, NULL) == IAXC_R_NO_AUTH, "texto plano rechazado");
        CHECK(take(&k, &f) == 0 && f.subclass == IAX2_HANGUP, "HANGUP en lugar de AUTHREP");
        CHECK(k.leaks == 0, "secreto no enviado");
        iaxc_free(c);
        cap_done(&k);
    }
    {   /* ACCEPT without µ-law */
        cap k;
        cap_init(&k);
        iaxc* c = iaxc_create(&cfg, cap_send, cap_ev, &k);
        peer p = {777, cfg.local_call, 0, 0};
        iaxc_start(c, 0);
        take(&k, &f);
        peer_accept(&p, &f);
        uint8_t ie[16];
        iax2_ie_writer w;
        iax2_ie_init(&w, ie, sizeof ie);
        iax2_ie_u32(&w, IAX2_IE_FORMAT, 0x2);                                  /* GSM */
        inject(c, &p, 30, 3, IAX2_FT_IAX, IAX2_ACCEPT, ie, w.len);
        CHECK(iaxc_get_state(c) == IAXC_ENDED && last_reason(&k, NULL) == IAXC_R_FORMAT, "códec no µ-law");
        iaxc_free(c);
        cap_done(&k);
    }
    {   /* no answer: retransmitted NEW, then setup timeout */
        cap k;
        cap_init(&k);
        iaxc* c = iaxc_create(&cfg, cap_send, cap_ev, &k);
        iaxc_start(c, 0);
        take(&k, &f);
        iaxc_tick(c, cfg.retrans_ms);
        CHECK(take(&k, &f) == 0 && f.subclass == IAX2_NEW && f.retransmitted && f.oseq == 0, "NEW retransmitido");
        for (uint64_t t = 600; t <= cfg.setup_timeout_ms; t += 100) iaxc_tick(c, t);
        CHECK(iaxc_get_state(c) == IAXC_ENDED && last_reason(&k, NULL) == IAXC_R_TIMEOUT, "tiempo de establecimiento agotado");
        iaxc_free(c);
        cap_done(&k);
    }
    {   /* link lost while up, wrong dcall/scall ignored, INVAL ends */
        cap k;
        peer p;
        cap_init(&k);
        iaxc* c = call_up(&k, &p, &cfg, 0, 1000);
        int before = k.audio_events;
        uint8_t b[200], ul[160];
        memset(ul, 0xFF, sizeof ul);
        size_t n = iax2_build_full(b, sizeof b, p.call, (uint16_t)(cfg.local_call + 1), 0, 5000, p.oseq, p.iseq, IAX2_FT_VOICE,
                                   IAX2_FORMAT_ULAW, ul, 160);
        iaxc_handle(c, b, n, 4000);
        n = iax2_build_full(b, sizeof b, 555, cfg.local_call, 0, 5000, p.oseq, p.iseq, IAX2_FT_VOICE, IAX2_FORMAT_ULAW, ul, 160);
        iaxc_handle(c, b, n, 4000);
        CHECK(k.audio_events == before && pending(&k) == 0, "llamada ajena ignorada");
        for (uint64_t t = 4000; t < 1060 + cfg.lost_ms + 100; t += 250) {
            iaxc_tick(c, t);
            while (pending(&k)) { take(&k, &f); peer_accept(&p, &f); }      /* the peer is mute: PINGs never answered */
        }
        CHECK(iaxc_get_state(c) == IAXC_ENDED, "enlace perdido (%s)", iaxc_reason_name(last_reason(&k, NULL)));
        iaxc_free(c);
        cap_reset(&k);
        c = call_up(&k, &p, &cfg, 0, 1000);
        inject(c, &p, 4000, 3000, IAX2_FT_IAX, IAX2_INVAL, NULL, 0);
        CHECK(iaxc_get_state(c) == IAXC_ENDED && last_reason(&k, NULL) == IAXC_R_LOST, "INVAL termina la llamada");
        iaxc_free(c);
        cap_done(&k);
    }
    {   /* configuration */
        iaxc_config bad = cfg;
        bad.local_call = 0x8000;
        CHECK(iaxc_create(&bad, cap_send, cap_ev, NULL) == NULL, "número de llamada fuera de rango");
        bad = cfg;
        memset(bad.username, 'x', sizeof bad.username);
        CHECK(iaxc_create(&bad, cap_send, cap_ev, NULL) == NULL, "cadena sin terminar");
        CHECK(iaxc_create(&cfg, NULL, cap_ev, NULL) == NULL, "sin función de envío");
    }
}

/* ------------------------------------------------------------------ AllStarLink Parrot (node 2002) regression
 * Packet capture of 17 December 2026 (Lab/results/asl-parrot-2002-20261217): the real node answers NEW with a 32-character
 * CALLTOKEN without '?', then rejects the NEW that carries it with an apathetic REJECT (source call 0, destination call 0,
 * timestamp 0, sequence 0/0) whose cause is text in IE 49, because native 0.7.1 sent no CALLED NUMBER in App
 * Authentication. 0.7.1 dropped that frame (destination call ≠ ours), retransmitted NEW and reported a setup timeout. */
#define PARROT_TOKEN "a1b2c3d4e5f60718293a4b5c6d7e8f90"   /* same shape as the real one (32 hex, no '?'); not the captured value */

/* NEW → CALLTOKEN (as sent by the Parrot) → NEW with the token. Returns the client, the NEW with token taken. */
/* iax2_build_full refuses source call 0 (never valid for our own frames); the Parrot sends it, so tests patch it in. */
static size_t build_from_call0(uint8_t* b, size_t cap, uint32_t sub, const uint8_t* ie, size_t n) {
    size_t k = iax2_build_full(b, cap, 1, 0, 0, 0, 0, 0, IAX2_FT_IAX, sub, ie, n);
    if (k) { b[0] = 0x80; b[1] = 0x00; }
    return k;
}

static iaxc* parrot_to_token(cap* k, const iaxc_config* cfg) {
    iax2_frame f;
    iax2_ies ies;
    iaxc* c = iaxc_create(cfg, cap_send, cap_ev, k);
    iaxc_start(c, 0);
    CHECK(take(k, &f) == 0 && f.subclass == IAX2_NEW && f.dcall == 0, "Parrot: NEW inicial");
    uint8_t ie[64], b[200];
    iax2_ie_writer w;
    iax2_ie_init(&w, ie, sizeof ie);
    iax2_ie_str(&w, IAX2_IE_CALLTOKEN, PARROT_TOKEN);
    /* captured header: scall=1 dcall=<ours> ts=1 oseq=0 iseq=1, 46 bytes */
    size_t n = iax2_build_full(b, sizeof b, 1, cfg->local_call, 0, 1, 0, 1, IAX2_FT_IAX, IAX2_CALLTOKEN, ie, w.len);
    CHECK(n == 46, "Parrot: CALLTOKEN de 46 bytes como en la captura (%zu)", n);
    iaxc_handle(c, b, n, 85);
    CHECK(take(k, &f) == 0 && f.subclass == IAX2_NEW && f.dcall == 0 && f.oseq == 0 && f.iseq == 0, "Parrot: NEW con token");
    CHECK(iax2_parse_ies(f.data, f.len, &ies) == 0 && ies.calltoken_len == 32 && memcmp(ies.calltoken, PARROT_TOKEN, 32) == 0,
          "Parrot: token de 32 caracteres sin '?' devuelto intacto");
    return c;
}

static void test_parrot_2002(void) {
    iax2_frame f;
    iax2_ies ies;
    char det[IAX2_MAX_STR];
    /* the exact 35-byte REJECT from the capture: F|scall 0, dcall 0, ts 0, oseq 0, iseq 0, IAX REJECT, IE 49 text */
    static const uint8_t reject_called_missing[] = {0x80, 0x00, 0x00, 0x00, 0, 0, 0, 0, 0x00, 0x00, 0x06, 0x06, 0x31, 21,
                                                    'C', 'a', 'l', 'l', 'e', 'd', ' ', 'n', 'u', 'm', 'b', 'e', 'r', ' ',
                                                    'm', 'i', 's', 's', 'i', 'n', 'g'};
    CHECK(sizeof reject_called_missing == 35, "REJECT capturado de 35 bytes");
    CHECK(iax2_parse(reject_called_missing, sizeof reject_called_missing, &f) == 0 && f.full && f.scall == 0 && f.dcall == 0 &&
              f.type == IAX2_FT_IAX && f.subclass == IAX2_REJECT,
          "REJECT capturado se analiza");
    CHECK(iax2_parse_ies(f.data, f.len, &ies) == 0 && strcmp(ies.cause, "Called number missing") == 0, "causa leída del IE 49");

    {   /* 0.7.1 App Authentication NEW (no CALLED NUMBER) → must end REJECTED with the node's cause, not as a timeout */
        cap k;
        cap_init(&k);
        iaxc_config cfg;
        cfg_app_auth(&cfg);
        cfg.called_number[0] = 0;
        iaxc* c = parrot_to_token(&k, &cfg);
        iaxc_handle(c, reject_called_missing, sizeof reject_called_missing, 170);
        CHECK(iaxc_get_state(c) == IAXC_ENDED && last_reason(&k, det) == IAXC_R_REJECTED && strcmp(det, "Called number missing") == 0,
              "Parrot: REJECT apático termina como rechazo con causa (no como tiempo agotado)");
        CHECK(pending(&k) == 0, "Parrot: sin ACK a una llamada que el nodo no tiene");
        for (uint64_t t = 200; t <= cfg.setup_timeout_ms + 2000; t += 100) iaxc_tick(c, t);
        CHECK(pending(&k) == 0, "Parrot: no se retransmite NEW tras el rechazo (%d)", pending(&k));
        CHECK(last_reason(&k, NULL) == IAXC_R_REJECTED, "Parrot: el motivo no cambia a tiempo agotado");
        iaxc_stats st;
        iaxc_get_stats(c, &st);
        uint32_t want = IAXC_M_NEW_SENT | IAXC_M_CALLTOKEN | IAXC_M_NEW_TOKEN | IAXC_M_REJECT | IAXC_M_APATHETIC;
        CHECK(st.milestones == want, "Parrot: hitos NEW→CALLTOKEN→NEW→REJECT apático (0x%x)", st.milestones);
        CHECK(st.frames_in == 2 && st.retransmits == 0 && st.calltokens == 1, "Parrot: 2 tramas recibidas, 0 retransmisiones");
        iaxc_free(c);
        cap_done(&k);
    }
    {   /* an invalid token is rejected the same way, cause "Unknown" */
        cap k;
        cap_init(&k);
        iaxc_config cfg;
        cfg_app_auth(&cfg);
        strcpy(cfg.called_number, "s");
        iaxc* c = parrot_to_token(&k, &cfg);
        uint8_t ie[32], b[64];
        iax2_ie_writer w;
        iax2_ie_init(&w, ie, sizeof ie);
        iax2_ie_str(&w, IAX2_IE_RR_DROPPED, "Unknown");
        size_t n = build_from_call0(b, sizeof b, IAX2_REJECT, ie, w.len);
        CHECK(n == 21, "REJECT «Unknown» de 21 bytes como en la captura");
        iaxc_handle(c, b, n, 170);
        CHECK(last_reason(&k, det) == IAXC_R_REJECTED && strcmp(det, "Unknown") == 0, "Parrot: token no válido → rechazo «Unknown»");
        iaxc_free(c);
        cap_done(&k);
    }
    {   /* 0.7.2: CALLED NUMBER "s" present; the Parrot acknowledges the NEW and stays silent (seen with a dummy ASL002 token):
           the attempt ends as a timeout whose milestones say the node acknowledged but never authenticated or accepted */
        cap k;
        cap_init(&k);
        iaxc_config cfg;
        cfg_app_auth(&cfg);
        strcpy(cfg.called_number, "s");
        iaxc* c = parrot_to_token(&k, &cfg);
        uint8_t b[32];
        size_t n = iax2_build_full(b, sizeof b, 1776, cfg.local_call, 0, 0, 0, 1, IAX2_FT_IAX, IAX2_ACK, NULL, 0);
        CHECK(n == 12, "ACK de 12 bytes como en la captura");
        iaxc_handle(c, b, n, 165);
        CHECK(pending(&k) == 0 && iaxc_get_state(c) == IAXC_CALLING, "Parrot: ACK sin respuesta propia");
        for (uint64_t t = 200; t < cfg.setup_timeout_ms; t += 100) iaxc_tick(c, t);
        CHECK(pending(&k) == 0, "Parrot: NEW reconocido no se retransmite (%d)", pending(&k));
        iaxc_tick(c, cfg.setup_timeout_ms);
        CHECK(last_reason(&k, NULL) == IAXC_R_TIMEOUT, "Parrot: silencio tras ACK → tiempo agotado");
        CHECK(take(&k, &f) == 0 && f.subclass == IAX2_HANGUP && f.dcall == 1776, "Parrot: HANGUP a la llamada del nodo");
        iaxc_stats st;
        iaxc_get_stats(c, &st);
        CHECK((st.milestones & IAXC_M_PEER_ACK) && !(st.milestones & (IAXC_M_AUTHREQ | IAXC_M_ACCEPT | IAXC_M_REJECT)),
              "Parrot: hito «nodo reconoció NEW» sin AUTHREQ/ACCEPT (0x%x)", st.milestones);
        CHECK(st.remote_call == 1776, "Parrot: número de llamada del nodo aprendido");
        iaxc_free(c);
        cap_done(&k);
    }
    {   /* stock chan_iax2 apathetic REJECT for a bad token (scall 1, dcall ours, oseq 0, iseq 1): also a rejection */
        cap k;
        cap_init(&k);
        iaxc_config cfg;
        cfg_app_auth(&cfg);
        iaxc* c = parrot_to_token(&k, &cfg);
        uint8_t ie[32], b[64];
        iax2_ie_writer w;
        iax2_ie_init(&w, ie, sizeof ie);
        iax2_ie_str(&w, IAX2_IE_CAUSE, "Invalid call token");
        size_t n = iax2_build_full(b, sizeof b, 1, cfg.local_call, 0, 2, 0, 1, IAX2_FT_IAX, IAX2_REJECT, ie, w.len);
        iaxc_handle(c, b, n, 170);
        CHECK(last_reason(&k, det) == IAXC_R_REJECTED && strcmp(det, "Invalid call token") == 0, "REJECT apático de chan_iax2");
        iaxc_free(c);
        cap_done(&k);
    }
    {   /* safety: a destination-call-0 REJECT/HANGUP cannot end an established call, nor a setup with another source call */
        cap k;
        peer p;
        cap_init(&k);
        iaxc_config cfg;
        cfg_app_auth(&cfg);
        iaxc* c = call_up(&k, &p, &cfg, 1, 0);
        size_t n0 = (size_t)k.nev;
        iaxc_handle(c, reject_called_missing, sizeof reject_called_missing, 5000);
        uint8_t b[32];
        size_t n = build_from_call0(b, sizeof b, IAX2_HANGUP, NULL, 0);
        iaxc_handle(c, b, n, 5000);
        iaxc_stats st;
        iaxc_get_stats(c, &st);
        CHECK(iaxc_get_state(c) == IAXC_UP && (size_t)k.nev == n0 && st.foreign_in == 2, "llamada establecida inmune al REJECT apático");
        iaxc_free(c);

        cap_reset(&k);
        c = iaxc_create(&cfg, cap_send, cap_ev, &k);
        iaxc_start(c, 0);
        take(&k, &f);
        n = iax2_build_full(b, sizeof b, 900, cfg.local_call, 0, 0, 0, 1, IAX2_FT_IAX, IAX2_ACK, NULL, 0);
        iaxc_handle(c, b, n, 50);                        /* rcall learned: 900 */
        n = iax2_build_full(b, sizeof b, 901, 0, 0, 0, 0, 0, IAX2_FT_IAX, IAX2_REJECT, NULL, 0);
        iaxc_handle(c, b, n, 60);
        CHECK(iaxc_get_state(c) == IAXC_CALLING, "REJECT apático de otra llamada ignorado");
        n = build_from_call0(b, sizeof b, IAX2_LAGRQ, NULL, 0);
        iaxc_handle(c, b, n, 70);
        CHECK(iaxc_get_state(c) == IAXC_CALLING && pending(&k) == 0, "solo REJECT/HANGUP/INVAL apáticos se atienden");
        iaxc_free(c);
        cap_done(&k);
    }
    {   /* IE 49 as a cause: only text, and CAUSE (22) wins */
        uint8_t ie[64];
        iax2_ie_writer w;
        iax2_ie_init(&w, ie, sizeof ie);
        iax2_ie_u32(&w, IAX2_IE_RR_DROPPED, 0x41424344);                     /* a real RR_DROPPED counter ("ABCD") */
        CHECK(iax2_parse_ies(ie, w.len, &ies) == 0 && ies.cause[0] == 0, "IE 49 de 4 bytes no es causa");
        iax2_ie_init(&w, ie, sizeof ie);
        iax2_ie_str(&w, IAX2_IE_RR_DROPPED, "texto 49");
        iax2_ie_str(&w, IAX2_IE_CAUSE, "causa 22");
        CHECK(iax2_parse_ies(ie, w.len, &ies) == 0 && strcmp(ies.cause, "causa 22") == 0, "CAUSE prevalece (después)");
        iax2_ie_init(&w, ie, sizeof ie);
        iax2_ie_str(&w, IAX2_IE_CAUSE, "causa 22");
        iax2_ie_str(&w, IAX2_IE_RR_DROPPED, "texto 49");
        CHECK(iax2_parse_ies(ie, w.len, &ies) == 0 && strcmp(ies.cause, "causa 22") == 0, "CAUSE prevalece (antes)");
        static const uint8_t bin[] = {49, 3, 'a', 0x01, 'b'};
        CHECK(iax2_parse_ies(bin, sizeof bin, &ies) == 0 && ies.cause[0] == 0, "IE 49 no imprimible ignorado");
    }
    {   /* milestones of a normal stock-Asterisk call */
        cap k;
        peer p;
        cap_init(&k);
        iaxc_config cfg;
        cfg_app_auth(&cfg);
        iaxc* c = call_up(&k, &p, &cfg, 1, 0);
        iaxc_stats st;
        iaxc_get_stats(c, &st);
        uint32_t want = IAXC_M_NEW_SENT | IAXC_M_CALLTOKEN | IAXC_M_NEW_TOKEN | IAXC_M_AUTHREQ | IAXC_M_AUTHREP | IAXC_M_ACCEPT | IAXC_M_ANSWER;
        CHECK(st.milestones == want, "hitos de una llamada completa (0x%x)", st.milestones);
        iaxc_free(c);
        cap_done(&k);
    }
}

static void test_fuzz(void) {
    cap k;
    peer p;
    iaxc_config cfg;
    cap_init(&k);
    cfg_app_auth(&cfg);
    iaxc* c = call_up(&k, &p, &cfg, 1, 0);
    srand(20261216);
    uint8_t b[400];
    for (int i = 0; i < 20000; i++) {
        size_t n = (size_t)(rand() % 300);
        for (size_t j = 0; j < n; j++) b[j] = (uint8_t)rand();
        if (n >= 4 && (i & 3) == 0) { b[0] = (uint8_t)(0x80 | (p.call >> 8)); b[1] = (uint8_t)p.call; b[2] = (uint8_t)(cfg.local_call >> 8); b[3] = (uint8_t)cfg.local_call; }
        iaxc_handle(c, b, n, 3000 + (uint64_t)i);
        if ((i & 63) == 0) iaxc_tick(c, 3000 + (uint64_t)i);
        k.rd = k.nout = 0;
        k.nev = 0;
    }
    CHECK(k.leaks == 0, "datagramas aleatorios sin fuga ni fallo");
    iaxc_free(c);
    cap_done(&k);
}

int main(void) {
    test_frames();
    test_ies();
    test_md5_ulaw();
    test_call_flow();
    test_tx();
    test_failures();
    test_parrot_2002();
    test_fuzz();
    printf("test_iax2: %d comprobaciones, %d fallos\n", g_n, g_fail);
    return g_fail ? 1 : 0;
}

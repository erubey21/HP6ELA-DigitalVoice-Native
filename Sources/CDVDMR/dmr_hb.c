/* SPDX-License-Identifier: GPL-3.0-or-later
 * Sesión Homebrew/MMDVM (cliente). Véase dmr_hb.h. */
#include "dvdmr/dmr_hb.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---------------------------------------------------------------- SHA-256 (FIPS 180-4) */
static const uint32_t K256[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01,
    0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
    0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08,
    0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};
#define ROR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))
static void sha_block(uint32_t h[8], const uint8_t* p) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++) w[i] = (uint32_t)p[4 * i] << 24 | (uint32_t)p[4 * i + 1] << 16 | (uint32_t)p[4 * i + 2] << 8 | p[4 * i + 3];
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = ROR(w[i - 15], 7) ^ ROR(w[i - 15], 18) ^ (w[i - 15] >> 3);
        uint32_t s1 = ROR(w[i - 2], 17) ^ ROR(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
    for (int i = 0; i < 64; i++) {
        uint32_t t1 = hh + (ROR(e, 6) ^ ROR(e, 11) ^ ROR(e, 25)) + ((e & f) ^ (~e & g)) + K256[i] + w[i];
        uint32_t t2 = (ROR(a, 2) ^ ROR(a, 13) ^ ROR(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
        hh = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
    }
    h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
}
void dmrhb_sha256(const uint8_t* data, size_t len, uint8_t out[32]) {
    uint32_t h[8] = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
    size_t i = 0;
    for (; i + 64 <= len; i += 64) sha_block(h, data + i);
    uint8_t tail[128]; size_t r = len - i;
    memset(tail, 0, sizeof tail); memcpy(tail, data + i, r); tail[r] = 0x80;
    size_t tl = r + 1 + 8 <= 64 ? 64 : 128;
    uint64_t bits = (uint64_t)len * 8;
    for (int k = 0; k < 8; k++) tail[tl - 1 - k] = (uint8_t)(bits >> (8 * k));
    sha_block(h, tail); if (tl == 128) sha_block(h, tail + 64);
    for (int k = 0; k < 8; k++) { out[4 * k] = (uint8_t)(h[k] >> 24); out[4 * k + 1] = (uint8_t)(h[k] >> 16); out[4 * k + 2] = (uint8_t)(h[k] >> 8); out[4 * k + 3] = (uint8_t)h[k]; }
}

/* ---------------------------------------------------------------- utilidades */
static void wipe(void* p, size_t n) { volatile uint8_t* v = (volatile uint8_t*)p; while (n--) *v++ = 0; }
static void wr32(uint8_t* p, uint32_t v) { p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16); p[2] = (uint8_t)(v >> 8); p[3] = (uint8_t)v; }
static uint32_t rd32(const uint8_t* p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static int has_prefix(const uint8_t* d, size_t n, const char* p) { size_t k = strlen(p); return n >= k && memcmp(d, p, k) == 0; }
static int contains_pass(const char* s) {
    for (; *s; s++) {
        if ((s[0] == 'P' || s[0] == 'p') && (s[1] == 'A' || s[1] == 'a') && (s[2] == 'S' || s[2] == 's') && (s[3] == 'S' || s[3] == 's')) return 1;
    }
    return 0;
}

struct dmrhb {
    dmrhb_config cfg;
    dmrhb_send_fn send; dmrhb_event_fn event; void* ctx;
    char pw[128]; size_t pwlen;
    dmrhb_state state; dmrhb_reason last_reason;
    uint64_t step_at, last_rx, ping_at, ping_sent_at, retry_at;
    uint32_t step_tries, attempt, backoff_ms, rng;
    int ping_outstanding, tx_allowed, manual_stop;
    uint8_t salt[4];
    dmrhb_stats st;
};

void dmrhb_config_defaults(dmrhb_config* c) {
    memset(c, 0, sizeof *c);
    c->power = 0; c->color_code = 1; c->height = 0; c->slots = '4';
    snprintf(c->location, sizeof c->location, "%s", "Panama");
    snprintf(c->description, sizeof c->description, "%s", "HP6ELA DV Native");
    snprintf(c->url, sizeof c->url, "%s", "");
    snprintf(c->software, sizeof c->software, "%s", "HP6ELA-DV-Native");
    snprintf(c->package, sizeof c->package, "%s", "HP6ELA-DV-Native");
    c->opt_mode = DMRHB_OPT_SELFSERVICE;
    c->step_retry_ms = 2000; c->step_retries = 5; c->ping_ms = 5000; c->keepalive_timeout_ms = 30000;
    c->backoff_min_ms = 2000; c->backoff_max_ms = 60000;
}

int dmrhb_config_init(dmrhb_config* c, const char* callsign, uint32_t repeater_id, uint8_t color_code, char slots,
                      int opt_mode, const char* local_options, const char* package) {
    if (!c || !callsign) return -1;
    dmrhb_config_defaults(c);
    snprintf(c->callsign, sizeof c->callsign, "%s", callsign);
    c->repeater_id = repeater_id; c->color_code = color_code; c->slots = slots;
    c->opt_mode = (dmrhb_opt_mode)opt_mode;
    if (local_options) snprintf(c->local_options, sizeof c->local_options, "%s", local_options);
    if (package && package[0]) snprintf(c->package, sizeof c->package, "%s", package);
    return 0;
}

const char* dmrhb_validate_config(const dmrhb_config* c, size_t pwlen) {
    if (!c) return "sin configuración";
    if (c->repeater_id < 1000000u || c->repeater_id > 999999999u) return "ID de repetidor fuera de rango";
    if (!c->callsign[0]) return "falta el indicativo";
    if (c->color_code > 15) return "color code fuera de 0..15";
    if (!(c->slots == '1' || c->slots == '2' || c->slots == '3' || c->slots == '4')) return "ranuras no válidas";
    if (pwlen == 0) return "falta la contraseña del master";
    if (c->opt_mode == DMRHB_OPT_SELFSERVICE && pwlen < 6) return "SelfService exige una contraseña de al menos 6 caracteres (ADN)";
    if (c->opt_mode == DMRHB_OPT_LOCAL) {
        if (!c->local_options[0]) return "gestión local sin opciones";
        if (contains_pass(c->local_options)) return "las opciones locales no pueden contener PASS";
        if (strlen(c->local_options) > 255) return "opciones demasiado largas";
    }
    if (!c->step_retry_ms || !c->ping_ms || c->keepalive_timeout_ms <= c->ping_ms || !c->backoff_min_ms || c->backoff_max_ms < c->backoff_min_ms)
        return "temporizadores no válidos";
    return NULL;
}

static void emit(dmrhb* s, dmrhb_event* e) { if (s->event) s->event(s->ctx, e); }
static void emit_state(dmrhb* s, dmrhb_reason r, uint32_t retry) {
    dmrhb_event e; memset(&e, 0, sizeof e);
    e.kind = DMRHB_EV_STATE; e.state = s->state; e.reason = r; e.retry_ms = retry; e.attempt = s->attempt;
    emit(s, &e);
}
static void xmit(dmrhb* s, const uint8_t* d, size_t n) { s->st.datagrams_out++; if (s->send) s->send(s->ctx, d, n); }

dmrhb* dmrhb_create(const dmrhb_config* cfg, dmrhb_send_fn send, dmrhb_event_fn event, void* ctx) {
    if (!cfg) return NULL;
    dmrhb_config probe = *cfg;
    if (dmrhb_validate_config(&probe, 6) != NULL) return NULL;   /* la contraseña llega después */
    dmrhb* s = calloc(1, sizeof *s);
    if (!s) return NULL;
    s->cfg = *cfg; s->send = send; s->event = event; s->ctx = ctx;
    s->rng = cfg->repeater_id ^ 0x9E3779B9u;
    return s;
}
void dmrhb_destroy(dmrhb* s) { if (!s) return; wipe(s->pw, sizeof s->pw); wipe(s, sizeof *s); free(s); }
int dmrhb_set_password(dmrhb* s, const char* pw, size_t n) {
    if (!s || !pw || n == 0 || n >= sizeof s->pw) return -1;
    wipe(s->pw, sizeof s->pw); memcpy(s->pw, pw, n); s->pwlen = n;
    return 0;
}

/* ---------------------------------------------------------------- mensajes */
static void send_rptl(dmrhb* s) { uint8_t b[8]; memcpy(b, "RPTL", 4); wr32(b + 4, s->cfg.repeater_id); xmit(s, b, 8); }
static void send_rptk(dmrhb* s) {
    uint8_t in[4 + 128], b[40];
    memcpy(in, s->salt, 4); memcpy(in + 4, s->pw, s->pwlen);
    memcpy(b, "RPTK", 4); wr32(b + 4, s->cfg.repeater_id);
    dmrhb_sha256(in, 4 + s->pwlen, b + 8);
    wipe(in, sizeof in);
    xmit(s, b, 40);
}
static void send_rptc(dmrhb* s) {
    char lat[32], lon[32], body[400];
    snprintf(lat, sizeof lat, "%08f", s->cfg.latitude);
    snprintf(lon, sizeof lon, "%09f", s->cfg.longitude);
    int h = s->cfg.height < 0 ? 0 : s->cfg.height > 999 ? 999 : s->cfg.height;
    int n = snprintf(body, sizeof body, "%-8.8s%09u%09u%02u%02u%8.8s%9.9s%03d%-20.20s%-19.19s%c%-124.124s%-40.40s%-40.40s",
                     s->cfg.callsign, (unsigned)s->cfg.rx_freq, (unsigned)s->cfg.tx_freq, (unsigned)(s->cfg.power % 100),
                     (unsigned)s->cfg.color_code, lat, lon, h, s->cfg.location, s->cfg.description, s->cfg.slots,
                     s->cfg.url, s->cfg.software, s->cfg.package);
    uint8_t b[302]; memset(b, ' ', sizeof b);
    memcpy(b, "RPTC", 4); wr32(b + 4, s->cfg.repeater_id);
    memcpy(b + 8, body, (size_t)(n > 294 ? 294 : n));
    xmit(s, b, 302);
}
/* Devuelve la longitud enviada; la cadena con PASS se compone y se borra aquí mismo. */
static int send_rpto(dmrhb* s) {
    uint8_t b[8 + 256 + 8]; size_t n = 0;
    memcpy(b, "RPTO", 4); wr32(b + 4, s->cfg.repeater_id);
    if (s->cfg.opt_mode == DMRHB_OPT_SELFSERVICE) {
        memcpy(b + 8, "PASS=", 5); memcpy(b + 13, s->pw, s->pwlen); n = 5 + s->pwlen;
    } else {
        n = strlen(s->cfg.local_options); memcpy(b + 8, s->cfg.local_options, n);
    }
    xmit(s, b, 8 + n);
    wipe(b, sizeof b);
    return (int)n;
}
static void send_ping(dmrhb* s, uint64_t now) {
    uint8_t b[11]; memcpy(b, "RPTPING", 7); wr32(b + 7, s->cfg.repeater_id); xmit(s, b, 11);
    s->st.pings++; s->ping_sent_at = now; s->ping_outstanding = 1;
}
static void send_rptcl(dmrhb* s) { uint8_t b[9]; memcpy(b, "RPTCL", 5); wr32(b + 5, s->cfg.repeater_id); xmit(s, b, 9); }

/* ---------------------------------------------------------------- estados */
static uint32_t jitter(dmrhb* s, uint32_t ms) {
    s->rng ^= s->rng << 13; s->rng ^= s->rng >> 17; s->rng ^= s->rng << 5;
    int32_t span = (int32_t)(ms / 5);                     /* ±20 % */
    int32_t off = span ? (int32_t)(s->rng % (uint32_t)(2 * span + 1)) - span : 0;
    return (uint32_t)((int32_t)ms + off);
}
static void enter(dmrhb* s, dmrhb_state st, uint64_t now) { s->state = st; s->step_at = now; s->step_tries = 0; }
static void go_backoff(dmrhb* s, dmrhb_reason r, uint64_t now) {
    if (s->backoff_ms == 0) s->backoff_ms = s->cfg.backoff_min_ms;
    else { s->backoff_ms *= 2; if (s->backoff_ms > s->cfg.backoff_max_ms) s->backoff_ms = s->cfg.backoff_max_ms; }
    uint32_t w = jitter(s, s->backoff_ms);
    s->state = DMRHB_BACKOFF; s->retry_at = now + w; s->last_reason = r; s->ping_outstanding = 0;
    emit_state(s, r, w);
}
static void go_refused(dmrhb* s, dmrhb_reason r) {
    s->state = DMRHB_REFUSED; s->last_reason = r; s->ping_outstanding = 0;
    emit_state(s, r, 0);
}
static void begin_login(dmrhb* s, uint64_t now) {
    s->attempt++; s->st.logins++;
    enter(s, DMRHB_LOGIN, now);
    send_rptl(s); s->step_tries = 1;
    emit_state(s, DMRHB_R_NONE, 0);
}

int dmrhb_start(dmrhb* s, uint64_t now) {
    if (!s) return -1;
    if (dmrhb_validate_config(&s->cfg, s->pwlen) != NULL) { go_refused(s, DMRHB_R_BAD_CONFIG); return -1; }
    s->manual_stop = 0; s->backoff_ms = 0; s->attempt = 0; s->last_rx = now;
    begin_login(s, now);
    return 0;
}
void dmrhb_stop(dmrhb* s, uint64_t now) {
    (void)now;
    if (!s) return;
    if (s->state == DMRHB_RUNNING || s->state == DMRHB_OPTIONS || s->state == DMRHB_CONFIG) send_rptcl(s);
    s->manual_stop = 1; s->state = DMRHB_IDLE; s->ping_outstanding = 0; s->tx_allowed = 0;
    emit_state(s, DMRHB_R_MANUAL, 0);
}
void dmrhb_network_restored(dmrhb* s, uint64_t now) {
    if (s && s->state == DMRHB_BACKOFF && !s->manual_stop && s->retry_at > now + 500) s->retry_at = now + 500;
}

static void resend_step(dmrhb* s) {
    switch (s->state) {
        case DMRHB_LOGIN: send_rptl(s); break;
        case DMRHB_AUTH: send_rptk(s); break;
        case DMRHB_CONFIG: send_rptc(s); break;
        case DMRHB_OPTIONS: { int n = send_rpto(s); (void)n; break; }
        default: break;
    }
}

void dmrhb_tick(dmrhb* s, uint64_t now) {
    if (!s) return;
    switch (s->state) {
        case DMRHB_LOGIN: case DMRHB_AUTH: case DMRHB_CONFIG: case DMRHB_OPTIONS:
            if (now - s->step_at >= s->cfg.step_retry_ms) {
                if (s->step_tries >= s->cfg.step_retries) { go_backoff(s, DMRHB_R_STEP_TIMEOUT, now); break; }
                /* un paso sin respuesta reinicia el inicio de sesión desde RPTL: el servidor puede haber perdido el estado */
                if (s->state != DMRHB_LOGIN) { s->state = DMRHB_LOGIN; }
                resend_step(s); s->step_tries++; s->step_at = now;
            }
            break;
        case DMRHB_RUNNING:
            if (now - s->last_rx >= s->cfg.keepalive_timeout_ms) { go_backoff(s, DMRHB_R_KEEPALIVE_TIMEOUT, now); break; }
            if (now >= s->ping_at) { send_ping(s, now); s->ping_at = now + s->cfg.ping_ms; }
            break;
        case DMRHB_BACKOFF:
            if (!s->manual_stop && now >= s->retry_at) begin_login(s, now);
            break;
        default: break;
    }
}

void dmrhb_handle_datagram(dmrhb* s, const uint8_t* d, size_t n, uint64_t now) {
    if (!s || !d) return;
    s->st.datagrams_in++;
    if (s->state == DMRHB_IDLE || s->state == DMRHB_REFUSED) return;
    uint32_t id = s->cfg.repeater_id;

    if (has_prefix(d, n, "DMRD")) {
        dmrd_packet p;
        if (s->state != DMRHB_RUNNING || dmrd_parse(d, n, &p) != 0) { s->st.bad_datagrams++; return; }
        s->last_rx = now; s->st.dmrd_in++;
        dmrhb_event e; memset(&e, 0, sizeof e); e.kind = DMRHB_EV_DMRD; e.state = s->state; e.dmrd = &p;
        emit(s, &e);
        return;
    }
    if (has_prefix(d, n, "MSTPONG")) {
        if (n < 11 || rd32(d + 7) != id || s->state != DMRHB_RUNNING) { s->st.bad_datagrams++; return; }
        s->last_rx = now; s->st.pongs++;
        uint32_t rtt = s->ping_outstanding ? (uint32_t)(now - s->ping_sent_at) : 0;
        s->ping_outstanding = 0; s->st.last_rtt_ms = rtt;
        dmrhb_event e; memset(&e, 0, sizeof e); e.kind = DMRHB_EV_PONG; e.state = s->state; e.rtt_ms = rtt;
        emit(s, &e);
        return;
    }
    if (has_prefix(d, n, "RPTACK")) {
        if (n < 10) { s->st.bad_datagrams++; return; }
        s->last_rx = now;
        switch (s->state) {
            case DMRHB_LOGIN:
                memcpy(s->salt, d + 6, 4);
                enter(s, DMRHB_AUTH, now); send_rptk(s); s->step_tries = 1;
                emit_state(s, DMRHB_R_NONE, 0);
                break;
            case DMRHB_AUTH:
                if (rd32(d + 6) != id) { s->st.bad_datagrams++; return; }
                enter(s, DMRHB_CONFIG, now); send_rptc(s); s->step_tries = 1;
                emit_state(s, DMRHB_R_NONE, 0);
                break;
            case DMRHB_CONFIG:
                if (rd32(d + 6) != id) { s->st.bad_datagrams++; return; }
                if (s->cfg.opt_mode == DMRHB_OPT_NONE) goto running;
                enter(s, DMRHB_OPTIONS, now);
                {
                    int len = send_rpto(s); s->step_tries = 1;
                    dmrhb_event e; memset(&e, 0, sizeof e); e.kind = DMRHB_EV_OPTIONS_SENT; e.state = s->state;
                    e.opt_mode = s->cfg.opt_mode; e.options_len = s->cfg.opt_mode == DMRHB_OPT_SELFSERVICE ? 0 : len;
                    emit(s, &e);
                }
                emit_state(s, DMRHB_R_NONE, 0);
                break;
            case DMRHB_OPTIONS:
                if (rd32(d + 6) != id) { s->st.bad_datagrams++; return; }
            running:
                s->state = DMRHB_RUNNING; s->backoff_ms = 0; s->ping_at = now + s->cfg.ping_ms; s->ping_outstanding = 0;
                emit_state(s, DMRHB_R_NONE, 0);
                s->attempt = 0;
                break;
            default: break;   /* RPTACK tardío: se ignora */
        }
        return;
    }
    if (has_prefix(d, n, "MSTNAK")) {
        if (n >= 10 && rd32(d + 6) != id) { s->st.bad_datagrams++; return; }
        s->st.naks++;
        switch (s->state) {
            case DMRHB_LOGIN: go_refused(s, DMRHB_R_LOGIN_REJECTED); break;      /* ID no registrado, ACL o servidor lleno */
            case DMRHB_AUTH: go_refused(s, DMRHB_R_AUTH_REJECTED); break;        /* contraseña */
            case DMRHB_CONFIG: go_refused(s, DMRHB_R_CONFIG_REJECTED); break;    /* indicativo ≠ registro del DMR ID */
            case DMRHB_OPTIONS: go_backoff(s, DMRHB_R_OPTIONS_REJECTED, now); break;
            case DMRHB_RUNNING: go_backoff(s, DMRHB_R_SERVER_NAK, now); break;   /* el servidor nos perdió (reinicio) */
            default: break;
        }
        return;
    }
    if (has_prefix(d, n, "MSTCL")) {
        if (s->state != DMRHB_BACKOFF) go_backoff(s, DMRHB_R_SERVER_CLOSED, now);
        return;
    }
    if (has_prefix(d, n, "RPTSBKN")) {
        dmrhb_event e; memset(&e, 0, sizeof e); e.kind = DMRHB_EV_BEACON_REQUEST; e.state = s->state; emit(s, &e);
        return;
    }
    s->st.bad_datagrams++;
}

void dmrhb_set_tx_allowed(dmrhb* s, int allowed) { if (s) s->tx_allowed = allowed ? 1 : 0; }
int dmrhb_send_dmrd(dmrhb* s, const uint8_t* pkt, size_t n) {
    if (!s || !pkt || n < DMRD_MIN_BYTES || memcmp(pkt, "DMRD", 4) != 0) return -1;
    if (s->state != DMRHB_RUNNING) return -1;
    if (!s->tx_allowed) return -2;
    s->st.dmrd_out++;
    xmit(s, pkt, n);
    return 0;
}

dmrhb_state dmrhb_get_state(const dmrhb* s) { return s ? s->state : DMRHB_IDLE; }
uint32_t dmrhb_repeater_id(const dmrhb* s) { return s ? s->cfg.repeater_id : 0; }
void dmrhb_get_stats(const dmrhb* s, dmrhb_stats* o) { if (s && o) *o = s->st; }

const char* dmrhb_state_name(dmrhb_state st) {
    switch (st) {
        case DMRHB_IDLE: return "inactivo"; case DMRHB_LOGIN: return "inicio de sesión"; case DMRHB_AUTH: return "autenticación";
        case DMRHB_CONFIG: return "configuración"; case DMRHB_OPTIONS: return "opciones"; case DMRHB_RUNNING: return "conectado";
        case DMRHB_BACKOFF: return "espera de reintento"; case DMRHB_REFUSED: return "rechazado";
    }
    return "?";
}
const char* dmrhb_reason_name(dmrhb_reason r) {
    switch (r) {
        case DMRHB_R_NONE: return ""; case DMRHB_R_MANUAL: return "desconexión manual";
        case DMRHB_R_STEP_TIMEOUT: return "el master no responde";
        case DMRHB_R_LOGIN_REJECTED: return "ID rechazado por el master (registro, ACL o servidor lleno)";
        case DMRHB_R_AUTH_REJECTED: return "contraseña rechazada";
        case DMRHB_R_CONFIG_REJECTED: return "configuración rechazada (indicativo distinto del registrado para el DMR ID)";
        case DMRHB_R_OPTIONS_REJECTED: return "opciones rechazadas";
        case DMRHB_R_KEEPALIVE_TIMEOUT: return "sin respuesta del master (keepalive)";
        case DMRHB_R_SERVER_CLOSED: return "el master cerró la sesión";
        case DMRHB_R_SERVER_NAK: return "el master ya no reconoce la sesión (reinicio del servidor)";
        case DMRHB_R_BAD_CONFIG: return "configuración local no válida";
        case DMRHB_R_NETWORK: return "red no disponible";
    }
    return "?";
}

/*
 * HP6ELA Digital Voice Native — IAX2 client core for AllStarLink (phase G, native-0.7.0).
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Written from RFC 5456; reliability rules (implicit acknowledgement through ISeqno, VNAK, ACK timestamps, the
 * sequence-number exemptions and the full/mini voice rule) follow the behaviour of Asterisk chan_iax2, which is the
 * peer of every AllStarLink node and the reference of the laboratory (Lab/iax).
 */
#include "dviax/iax2.h"

#include <stdlib.h>
#include <string.h>

/* ------------------------------------------------------------------ byte helpers */
static void put16(uint8_t* p, uint16_t v) { p[0] = (uint8_t)(v >> 8); p[1] = (uint8_t)v; }
static void put32(uint8_t* p, uint32_t v) { p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16); p[2] = (uint8_t)(v >> 8); p[3] = (uint8_t)v; }
static uint16_t get16(const uint8_t* p) { return (uint16_t)((p[0] << 8) | p[1]); }
static uint32_t get32(const uint8_t* p) { return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3]; }

/* ------------------------------------------------------------------ frames */
int iax2_parse(const uint8_t* d, size_t n, iax2_frame* f) {
    if (!d || !f) return -1;
    memset(f, 0, sizeof *f);
    if (n < IAX2_MINI_HDR) return -1;
    uint16_t w0 = get16(d);
    if (w0 & 0x8000) {
        if (n < IAX2_FULL_HDR) return -1;
        uint16_t w1 = get16(d + 2);
        f->full = 1;
        f->scall = w0 & 0x7FFF;
        f->retransmitted = (w1 >> 15) & 1;
        f->dcall = w1 & 0x7FFF;
        f->ts = get32(d + 4);
        f->oseq = d[8];
        f->iseq = d[9];
        f->type = d[10];
        uint8_t c = d[11];
        if (c == 0xFF) {
            f->subclass = IAX2_SUBCLASS_NONE;
        } else if (c & 0x80) {
            unsigned sh = c & 0x7F;
            if (sh > 31) return -1;
            f->subclass = 1u << sh;
        } else {
            f->subclass = c;
        }
        f->data = d + IAX2_FULL_HDR;
        f->len = n - IAX2_FULL_HDR;
        return 0;
    }
    if (w0 == 0) return -1;                      /* meta frame (video, trunk): not used by AllStarLink clients */
    f->full = 0;
    f->scall = w0;
    f->ts = get16(d + 2);
    f->type = IAX2_FT_VOICE;
    f->data = d + IAX2_MINI_HDR;
    f->len = n - IAX2_MINI_HDR;
    return 0;
}

static int compress_subclass(uint32_t sub, uint8_t* out) {
    if (sub < 0x80) { *out = (uint8_t)sub; return 0; }
    if (sub == IAX2_SUBCLASS_NONE) { *out = 0xFF; return 0; }
    if (sub & (sub - 1)) return -1;              /* only powers of two can use the C bit */
    uint8_t sh = 0;
    while ((1u << sh) != sub) sh++;
    *out = (uint8_t)(0x80 | sh);
    return 0;
}

size_t iax2_build_full(uint8_t* out, size_t cap, uint16_t scall, uint16_t dcall, int retrans, uint32_t ts, uint8_t oseq,
                       uint8_t iseq, uint8_t type, uint32_t subclass, const uint8_t* payload, size_t plen) {
    uint8_t c;
    if (!out || scall == 0 || scall > 0x7FFF || dcall > 0x7FFF || (plen && !payload)) return 0;
    if (compress_subclass(subclass, &c) != 0) return 0;
    if (plen > IAX2_MAX_FRAME - IAX2_FULL_HDR || cap < IAX2_FULL_HDR + plen) return 0;
    put16(out, (uint16_t)(0x8000 | scall));
    put16(out + 2, (uint16_t)((retrans ? 0x8000 : 0) | dcall));
    put32(out + 4, ts);
    out[8] = oseq;
    out[9] = iseq;
    out[10] = type;
    out[11] = c;
    if (plen) memcpy(out + IAX2_FULL_HDR, payload, plen);
    return IAX2_FULL_HDR + plen;
}

size_t iax2_build_mini(uint8_t* out, size_t cap, uint16_t scall, uint32_t ts, const uint8_t* payload, size_t plen) {
    if (!out || scall == 0 || scall > 0x7FFF || (plen && !payload)) return 0;
    if (plen > IAX2_MAX_FRAME - IAX2_MINI_HDR || cap < IAX2_MINI_HDR + plen) return 0;
    put16(out, scall);
    put16(out + 2, (uint16_t)(ts & 0xFFFF));
    if (plen) memcpy(out + IAX2_MINI_HDR, payload, plen);
    return IAX2_MINI_HDR + plen;
}

/* ------------------------------------------------------------------ information elements */
void iax2_ie_init(iax2_ie_writer* w, uint8_t* buf, size_t cap) { w->buf = buf; w->len = 0; w->cap = cap; w->overflow = 0; }

void iax2_ie_raw(iax2_ie_writer* w, uint8_t id, const void* data, size_t n) {
    if (w->overflow || n > 255 || w->len + 2 + n > w->cap || (n && !data)) { w->overflow = 1; return; }
    w->buf[w->len++] = id;
    w->buf[w->len++] = (uint8_t)n;
    if (n) memcpy(w->buf + w->len, data, n);
    w->len += n;
}
void iax2_ie_str(iax2_ie_writer* w, uint8_t id, const char* s) { iax2_ie_raw(w, id, s, s ? strlen(s) : 0); }
void iax2_ie_u8(iax2_ie_writer* w, uint8_t id, uint8_t v) { iax2_ie_raw(w, id, &v, 1); }
void iax2_ie_u16(iax2_ie_writer* w, uint8_t id, uint16_t v) { uint8_t b[2]; put16(b, v); iax2_ie_raw(w, id, b, 2); }
void iax2_ie_u32(iax2_ie_writer* w, uint8_t id, uint32_t v) { uint8_t b[4]; put32(b, v); iax2_ie_raw(w, id, b, 4); }

static void ie_copy(char* dst, const uint8_t* src, size_t n) {
    if (n > IAX2_MAX_STR - 1) n = IAX2_MAX_STR - 1;
    memcpy(dst, src, n);
    dst[n] = 0;
}
static int ie_printable(const uint8_t* v, size_t len) {
    if (len == 0) return 0;
    for (size_t i = 0; i < len; i++)
        if (v[i] < 0x20 || v[i] > 0x7E) return 0;
    return 1;
}

int iax2_parse_ies(const uint8_t* d, size_t n, iax2_ies* ies) {
    if (!ies) return -1;
    memset(ies, 0, sizeof *ies);
    if (!d && n) return -1;
    size_t p = 0;
    int has_fmt2 = 0, has_cap2 = 0;
    uint32_t fmt2 = 0, cap2 = 0;
    while (p + 2 <= n) {
        uint8_t id = d[p], len = d[p + 1];
        const uint8_t* v = d + p + 2;
        if (p + 2 + len > n) return -1;
        switch (id) {
        case IAX2_IE_CALLED_NUMBER: ie_copy(ies->called_number, v, len); break;
        case IAX2_IE_CALLING_NUMBER: ie_copy(ies->calling_number, v, len); break;
        case IAX2_IE_CALLING_NAME: ie_copy(ies->calling_name, v, len); break;
        case IAX2_IE_USERNAME: ie_copy(ies->username, v, len); break;
        case IAX2_IE_CHALLENGE: ie_copy(ies->challenge, v, len); break;
        case IAX2_IE_MD5_RESULT: ie_copy(ies->md5_result, v, len); break;
        case IAX2_IE_CAUSE: ie_copy(ies->cause, v, len); break;
        case IAX2_IE_AUTHMETHODS: if (len == 2) { ies->has_authmethods = 1; ies->authmethods = get16(v); } break;
        case IAX2_IE_VERSION: if (len == 2) { ies->has_version = 1; ies->version = get16(v); } break;
        case IAX2_IE_FORMAT: if (len == 4) { ies->has_format = 1; ies->format = get32(v); } break;
        case IAX2_IE_CAPABILITY: if (len == 4) { ies->has_capability = 1; ies->capability = get32(v); } break;
        case IAX2_IE_FORMAT2: if (len == 9) { has_fmt2 = 1; fmt2 = get32(v + 5); } break;       /* version byte + 64 bits */
        case IAX2_IE_CAPABILITY2: if (len == 9) { has_cap2 = 1; cap2 = get32(v + 5); } break;
        case IAX2_IE_CAUSECODE: if (len == 1) { ies->has_causecode = 1; ies->causecode = v[0]; } break;
        case IAX2_IE_RR_DROPPED:
            if (len != 4 && !ies->cause[0] && ie_printable(v, len)) ie_copy(ies->cause, v, len);   /* see iax2.h */
            break;
        case IAX2_IE_CALLTOKEN:
            if (len <= sizeof ies->calltoken) { ies->has_calltoken = 1; memcpy(ies->calltoken, v, len); ies->calltoken_len = len; }
            break;
        default: break;
        }
        p += 2 + (size_t)len;
    }
    if (p != n) return -1;
    if (!ies->has_format && has_fmt2) { ies->has_format = 1; ies->format = fmt2; }
    if (!ies->has_capability && has_cap2) { ies->has_capability = 1; ies->capability = cap2; }
    return 0;
}

/* ------------------------------------------------------------------ MD5 (RFC 1321) */
typedef struct { uint32_t s[4]; uint64_t bytes; uint8_t buf[64]; size_t n; } md5_ctx;
static uint32_t rol(uint32_t x, int c) { return (x << c) | (x >> (32 - c)); }
static void md5_block(md5_ctx* m, const uint8_t* b) {
    static const uint32_t K[64] = {
        0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501, 0x698098d8, 0x8b44f7af,
        0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821, 0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa,
        0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8, 0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8,
        0x676f02d9, 0x8d2a4c8a, 0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
        0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665, 0xf4292244, 0x432aff97,
        0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1, 0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1,
        0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391};
    static const int R[64] = {7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
                              4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21};
    uint32_t w[16];
    for (int i = 0; i < 16; i++) w[i] = (uint32_t)b[i * 4] | ((uint32_t)b[i * 4 + 1] << 8) | ((uint32_t)b[i * 4 + 2] << 16) | ((uint32_t)b[i * 4 + 3] << 24);
    uint32_t a = m->s[0], bb = m->s[1], c = m->s[2], d = m->s[3];
    for (int i = 0; i < 64; i++) {
        uint32_t f;
        int g;
        if (i < 16) { f = (bb & c) | (~bb & d); g = i; }
        else if (i < 32) { f = (d & bb) | (~d & c); g = (5 * i + 1) & 15; }
        else if (i < 48) { f = bb ^ c ^ d; g = (3 * i + 5) & 15; }
        else { f = c ^ (bb | ~d); g = (7 * i) & 15; }
        uint32_t t = d;
        d = c;
        c = bb;
        bb = bb + rol(a + f + K[i] + w[g], R[i]);
        a = t;
    }
    m->s[0] += a; m->s[1] += bb; m->s[2] += c; m->s[3] += d;
}
static void md5_update(md5_ctx* m, const uint8_t* d, size_t n) {
    m->bytes += n;
    while (n) {
        size_t k = 64 - m->n;
        if (k > n) k = n;
        memcpy(m->buf + m->n, d, k);
        m->n += k; d += k; n -= k;
        if (m->n == 64) { md5_block(m, m->buf); m->n = 0; }
    }
}
void iax2_md5(const uint8_t* data, size_t n, uint8_t out[16]) {
    md5_ctx m = {{0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476}, 0, {0}, 0};
    if (n) md5_update(&m, data, n);
    uint64_t bits = m.bytes * 8;
    uint8_t pad = 0x80, z = 0, len[8];
    md5_update(&m, &pad, 1);
    while (m.n != 56) md5_update(&m, &z, 1);
    for (int i = 0; i < 8; i++) len[i] = (uint8_t)(bits >> (8 * i));
    md5_update(&m, len, 8);
    for (int i = 0; i < 4; i++)
        for (int j = 0; j < 4; j++) out[i * 4 + j] = (uint8_t)(m.s[i] >> (8 * j));
}
void iax2_md5_response(const char* challenge, const char* secret, char out[33]) {
    static const char hx[] = "0123456789abcdef";
    size_t a = challenge ? strlen(challenge) : 0, b = secret ? strlen(secret) : 0;
    uint8_t buf[2 * IAX2_MAX_STR], dig[16];
    if (a > IAX2_MAX_STR) a = IAX2_MAX_STR;
    if (b > IAX2_MAX_STR) b = IAX2_MAX_STR;
    if (a) memcpy(buf, challenge, a);
    if (b) memcpy(buf + a, secret, b);
    iax2_md5(buf, a + b, dig);
    memset(buf, 0, sizeof buf);                  /* the secret does not stay on the stack */
    for (int i = 0; i < 16; i++) { out[i * 2] = hx[dig[i] >> 4]; out[i * 2 + 1] = hx[dig[i] & 15]; }
    out[32] = 0;
}

/* ------------------------------------------------------------------ G.711 µ-law */
uint8_t iax2_ulaw_encode(int16_t pcm) {
    int s = pcm, sign = (s >> 8) & 0x80, e = 7;
    if (sign) s = -s;
    if (s > 32635) s = 32635;
    s += 0x84;
    for (int mask = 0x4000; (s & mask) == 0 && e > 0; mask >>= 1) e--;
    int mant = (s >> (e + 3)) & 0x0F;
    return (uint8_t)~(sign | (e << 4) | mant);
}
int16_t iax2_ulaw_decode(uint8_t u) {
    u = (uint8_t)~u;
    int sign = u & 0x80, e = (u >> 4) & 7, mant = u & 0x0F;
    int s = (((mant << 3) + 0x84) << e) - 0x84;
    return (int16_t)(sign ? -s : s);
}

/* ------------------------------------------------------------------ client call */
#define IAXC_QUEUE 32
#define IAXC_PEND_BYTES 512
#define IAXC_EVENTS 8
#define IAXC_MAX_RX_SAMPLES 960

typedef struct {
    int used;
    uint8_t oseq;
    size_t len;
    uint8_t buf[IAXC_PEND_BYTES];
    uint64_t next_ms;
    uint32_t interval, tries;
} iaxc_pend;

struct iaxc {
    iaxc_config cfg;
    iaxc_send_fn send;
    iaxc_event_fn ev;
    void* ctx;
    iaxc_state state;
    iaxc_reason reason;
    uint16_t lcall, rcall;
    uint8_t oseq, iseq, rseq, aseq;
    uint64_t start_ms, last_rx_ms, last_ping_ms, last_vnak_ms;
    int vnak_sent;
    uint32_t lastsent, last_voice_ts, last_voice_full_ts, rx_voice_format;
    int voice_started, tx_allowed, keyed, tokens;
    iaxc_pend q[IAXC_QUEUE];
    iaxc_stats st;
    iaxc_event evq[IAXC_EVENTS];
    int nev;
    int16_t pcm[IAXC_MAX_RX_SAMPLES];
};

void iaxc_config_init(iaxc_config* c) {
    if (!c) return;
    memset(c, 0, sizeof *c);
    c->setup_timeout_ms = 15000;
    c->lost_ms = 35000;
    c->ping_ms = 10000;
    c->retrans_ms = 500;
    c->retrans_max = 6;
}

const char* iaxc_state_name(iaxc_state s) {
    switch (s) {
    case IAXC_IDLE: return "idle";
    case IAXC_CALLING: return "calling";
    case IAXC_AUTHENTICATING: return "authenticating";
    case IAXC_RINGING: return "accepted";
    case IAXC_UP: return "up";
    case IAXC_ENDED: return "ended";
    }
    return "?";
}
const char* iaxc_reason_name(iaxc_reason r) {
    switch (r) {
    case IAXC_R_NONE: return "none";
    case IAXC_R_USER: return "user";
    case IAXC_R_REJECTED: return "rejected";
    case IAXC_R_HANGUP: return "hangup";
    case IAXC_R_TIMEOUT: return "timeout";
    case IAXC_R_LOST: return "lost";
    case IAXC_R_NO_AUTH: return "no-auth";
    case IAXC_R_FORMAT: return "format";
    }
    return "?";
}

static int str_ok(const char* s) { return memchr(s, 0, IAX2_MAX_STR) != NULL; }

iaxc* iaxc_create(const iaxc_config* cfg, iaxc_send_fn send, iaxc_event_fn ev, void* ctx) {
    if (!cfg || !send || !ev) return NULL;
    if (!str_ok(cfg->username) || !str_ok(cfg->secret) || !str_ok(cfg->called_number) || !str_ok(cfg->called_context) ||
        !str_ok(cfg->calling_number) || !str_ok(cfg->calling_name))
        return NULL;
    if (cfg->local_call > 0x7FFF || cfg->retrans_max == 0 || cfg->retrans_ms == 0) return NULL;
    iaxc* c = calloc(1, sizeof *c);
    if (!c) return NULL;
    c->cfg = *cfg;
    c->send = send;
    c->ev = ev;
    c->ctx = ctx;
    c->lcall = cfg->local_call ? cfg->local_call : 1;
    return c;
}

void iaxc_free(iaxc* c) {
    if (!c) return;
    memset(c->cfg.secret, 0, sizeof c->cfg.secret);
    free(c);
}

iaxc_state iaxc_get_state(const iaxc* c) { return c ? c->state : IAXC_IDLE; }
void iaxc_get_stats(const iaxc* c, iaxc_stats* s) {
    if (!c || !s) return;
    *s = c->st;
    s->format = c->rx_voice_format;
    s->remote_call = c->rcall;
}

static void push_event(iaxc* c, const iaxc_event* e) {
    if (c->nev < IAXC_EVENTS) c->evq[c->nev++] = *e;
}
static void flush_events(iaxc* c) {
    int n = c->nev;
    iaxc_event local[IAXC_EVENTS];
    memcpy(local, c->evq, sizeof(iaxc_event) * (size_t)n);
    c->nev = 0;
    for (int i = 0; i < n; i++) c->ev(c->ctx, &local[i]);
}
static void set_state(iaxc* c, iaxc_state s, iaxc_reason r, const char* detail) {
    if (c->state == s) return;
    c->state = s;
    if (s == IAXC_ENDED) { c->reason = r; c->keyed = 0; }
    iaxc_event e;
    memset(&e, 0, sizeof e);
    e.kind = IAXC_EV_STATE;
    e.state = s;
    e.reason = r;
    if (detail) { strncpy(e.detail, detail, sizeof e.detail - 1); }
    push_event(c, &e);
}
static void end_call(iaxc* c, iaxc_reason r, const char* detail) {
    if (c->state == IAXC_ENDED || c->state == IAXC_IDLE) return;
    set_state(c, IAXC_ENDED, r, detail);
}

static uint32_t rel(const iaxc* c, uint64_t now) { return (uint32_t)(now - c->start_ms); }
static uint32_t next_ts(iaxc* c, uint64_t now) {
    uint32_t t = rel(c, now);
    if (t <= c->lastsent) t = c->lastsent + 1;
    c->lastsent = t;
    return t;
}

/* Frames that neither take an OSeqno nor are acknowledged (RFC 5456 §7; chan_iax2). */
static int is_unsequenced(uint8_t type, uint32_t sub) {
    return type == IAX2_FT_IAX && (sub == IAX2_ACK || sub == IAX2_INVAL || sub == IAX2_TXCNT || sub == IAX2_TXACC || sub == IAX2_VNAK);
}

static int raw_send(iaxc* c, const uint8_t* d, size_t n) {
    c->st.frames_out++;
    return c->send(c->ctx, d, n);
}

/* Sends a full frame. ts_override < 0 takes the next call timestamp. Sequenced frames wait for acknowledgement. */
static int send_full(iaxc* c, uint64_t now, uint8_t type, uint32_t sub, const uint8_t* p, size_t plen, int64_t ts_override) {
    int seq = !is_unsequenced(type, sub);
    uint32_t ts = ts_override >= 0 ? (uint32_t)ts_override : next_ts(c, now);
    uint8_t buf[IAXC_PEND_BYTES];
    size_t n = iax2_build_full(buf, sizeof buf, c->lcall, c->rcall, 0, ts, c->oseq, c->iseq, type, sub, p, plen);
    if (!n) return -1;
    iaxc_pend* slot = NULL;
    if (seq) {
        for (int i = 0; i < IAXC_QUEUE; i++)
            if (!c->q[i].used) { slot = &c->q[i]; break; }
        if (!slot) return -1;                    /* the peer stopped acknowledging; the retransmission timer ends the call */
        slot->used = 1;
        slot->oseq = c->oseq;
        slot->len = n;
        memcpy(slot->buf, buf, n);
        slot->interval = c->cfg.retrans_ms;
        slot->tries = 0;
        slot->next_ms = now + c->cfg.retrans_ms;
        c->oseq++;
    }
    c->aseq = c->iseq;
    raw_send(c, buf, n);
    return 0;
}

static void retransmit(iaxc* c, iaxc_pend* p) {
    p->buf[2] |= 0x80;                           /* R bit */
    put16(p->buf + 2, (uint16_t)(0x8000 | c->rcall));
    p->buf[9] = c->iseq;
    c->aseq = c->iseq;
    c->st.retransmits++;
    raw_send(c, p->buf, p->len);
}

static void implicit_ack(iaxc* c, uint8_t x) {
    uint8_t win = (uint8_t)(c->oseq - c->rseq), d = (uint8_t)(x - c->rseq);
    if (d > win) return;                         /* outside our window: stale or bogus */
    for (int i = 0; i < IAXC_QUEUE; i++)
        if (c->q[i].used && (uint8_t)(c->q[i].oseq - c->rseq) < d) c->q[i].used = 0;
    c->rseq = x;
}

static void send_new(iaxc* c, uint64_t now, const uint8_t* token, size_t token_len) {
    uint8_t ie[512];
    iax2_ie_writer w;
    iax2_ie_init(&w, ie, sizeof ie);
    iax2_ie_u16(&w, IAX2_IE_VERSION, IAX2_PROTO_VERSION);
    if (c->cfg.called_number[0]) iax2_ie_str(&w, IAX2_IE_CALLED_NUMBER, c->cfg.called_number);
    if (c->cfg.calling_number[0]) iax2_ie_str(&w, IAX2_IE_CALLING_NUMBER, c->cfg.calling_number);
    if (c->cfg.calling_name[0]) iax2_ie_str(&w, IAX2_IE_CALLING_NAME, c->cfg.calling_name);
    if (c->cfg.username[0]) iax2_ie_str(&w, IAX2_IE_USERNAME, c->cfg.username);
    if (c->cfg.called_context[0]) iax2_ie_str(&w, IAX2_IE_CALLED_CONTEXT, c->cfg.called_context);
    iax2_ie_u32(&w, IAX2_IE_FORMAT, IAX2_FORMAT_ULAW);
    iax2_ie_u32(&w, IAX2_IE_CAPABILITY, IAX2_FORMAT_ULAW);
    iax2_ie_raw(&w, IAX2_IE_CALLTOKEN, token, token_len);   /* empty = "call tokens supported" (chan_iax2) */
    if (w.overflow) { end_call(c, IAXC_R_USER, "IE overflow"); return; }
    c->st.milestones |= token_len ? IAXC_M_NEW_TOKEN : IAXC_M_NEW_SENT;
    send_full(c, now, IAX2_FT_IAX, IAX2_NEW, ie, w.len, -1);
}

void iaxc_start(iaxc* c, uint64_t now) {
    if (!c || c->state != IAXC_IDLE) return;
    c->start_ms = now;
    c->last_rx_ms = now;
    c->last_ping_ms = now;
    set_state(c, IAXC_CALLING, IAXC_R_NONE, NULL);
    send_new(c, now, NULL, 0);
    flush_events(c);
}

static void send_hangup(iaxc* c, uint64_t now) {
    uint8_t ie[64];
    iax2_ie_writer w;
    iax2_ie_init(&w, ie, sizeof ie);
    iax2_ie_str(&w, IAX2_IE_CAUSE, "Normal Clearing");
    iax2_ie_u8(&w, IAX2_IE_CAUSECODE, 16);
    send_full(c, now, IAX2_FT_IAX, IAX2_HANGUP, ie, w.len, -1);
}

void iaxc_hangup(iaxc* c, uint64_t now) {
    if (!c || c->state == IAXC_IDLE || c->state == IAXC_ENDED) return;
    if (c->keyed) send_full(c, now, IAX2_FT_CONTROL, IAX2_CTL_RADIO_UNKEY, NULL, 0, -1);
    send_hangup(c, now);
    end_call(c, IAXC_R_USER, NULL);
    flush_events(c);
}

void iaxc_set_tx_allowed(iaxc* c, int allowed) {
    if (!c) return;
    c->tx_allowed = allowed ? 1 : 0;
}

int iaxc_key(iaxc* c, int on, uint64_t now) {
    if (!c || c->state != IAXC_UP) return -1;
    if (on && !c->tx_allowed) return -2;
    on = on ? 1 : 0;
    if (on == c->keyed) return 0;
    if (send_full(c, now, IAX2_FT_CONTROL, on ? IAX2_CTL_RADIO_KEY : IAX2_CTL_RADIO_UNKEY, NULL, 0, -1) != 0) return -1;
    c->keyed = on;
    return 0;
}

int iaxc_send_pcm(iaxc* c, const int16_t pcm[IAX2_VOICE_SAMPLES], uint64_t now) {
    if (!c || !pcm || c->state != IAXC_UP) return -1;
    if (!c->tx_allowed) return -2;
    if (!c->keyed) return -3;                    /* voice only between RADIO_KEY and RADIO_UNKEY */
    uint8_t u[IAX2_VOICE_SAMPLES], buf[IAX2_MINI_HDR + IAX2_VOICE_SAMPLES];
    for (int i = 0; i < IAX2_VOICE_SAMPLES; i++) u[i] = iax2_ulaw_encode(pcm[i]);
    uint32_t r = rel(c, now), pred = c->last_voice_ts + 20, t;
    if (c->voice_started && r + 100 > pred && r < pred + 100) t = pred;       /* keep the 20 ms grid while it tracks */
    else t = (r / 20) * 20;
    if (c->voice_started && t <= c->last_voice_ts) t = c->last_voice_ts + 20;
    int full = !c->voice_started || (t & 0xFFFF0000u) != (c->last_voice_full_ts & 0xFFFF0000u);
    c->voice_started = 1;
    c->last_voice_ts = t;
    c->st.voice_out++;
    if (full) {
        c->last_voice_full_ts = t;
        if (t > c->lastsent) c->lastsent = t;
        return send_full(c, now, IAX2_FT_VOICE, IAX2_FORMAT_ULAW, u, sizeof u, (int64_t)t);
    }
    size_t n = iax2_build_mini(buf, sizeof buf, c->lcall, t, u, sizeof u);
    if (!n) return -1;
    raw_send(c, buf, n);
    return 0;
}

int iaxc_send_text(iaxc* c, const char* text, uint64_t now) {
    if (!c || !text || c->state != IAXC_UP) return -1;
    size_t n = strlen(text);
    if (n > 254) return -1;
    return send_full(c, now, IAX2_FT_TEXT, 0, (const uint8_t*)text, n + 1, -1);   /* NUL included, as app_rpt does */
}

static void handle_iax(iaxc* c, const iax2_frame* f, uint64_t now) {
    iax2_ies ies;
    switch (f->subclass) {
    case IAX2_ACCEPT:
        if (c->state != IAXC_CALLING && c->state != IAXC_AUTHENTICATING) break;
        if (iax2_parse_ies(f->data, f->len, &ies) != 0 || !ies.has_format || !(ies.format & IAX2_FORMAT_ULAW)) {
            send_hangup(c, now);
            end_call(c, IAXC_R_FORMAT, "codec");
            break;
        }
        c->st.milestones |= IAXC_M_ACCEPT;
        set_state(c, IAXC_RINGING, IAXC_R_NONE, NULL);
        break;
    case IAX2_AUTHREQ: {
        if (c->state != IAXC_CALLING) break;
        c->st.milestones |= IAXC_M_AUTHREQ;
        if (iax2_parse_ies(f->data, f->len, &ies) != 0 || !ies.has_authmethods || !(ies.authmethods & IAX2_AUTH_MD5)) {
            send_hangup(c, now);                 /* plaintext/RSA are not offered: the secret never leaves in clear */
            end_call(c, IAXC_R_NO_AUTH, "auth");
            break;
        }
        char md5[33];
        uint8_t ie[64];
        iax2_ie_writer w;
        iax2_md5_response(ies.challenge, c->cfg.secret, md5);
        iax2_ie_init(&w, ie, sizeof ie);
        iax2_ie_str(&w, IAX2_IE_MD5_RESULT, md5);
        send_full(c, now, IAX2_FT_IAX, IAX2_AUTHREP, ie, w.len, -1);
        c->st.milestones |= IAXC_M_AUTHREP;
        set_state(c, IAXC_AUTHENTICATING, IAXC_R_NONE, NULL);
        break;
    }
    case IAX2_REJECT:
        c->st.milestones |= IAXC_M_REJECT;
        iax2_parse_ies(f->data, f->len, &ies);
        end_call(c, IAXC_R_REJECTED, ies.cause);
        break;
    case IAX2_HANGUP:
        c->st.milestones |= IAXC_M_HANGUP;
        iax2_parse_ies(f->data, f->len, &ies);
        end_call(c, IAXC_R_HANGUP, ies.cause);
        break;
    case IAX2_PING:
        c->st.pings_in++;
        send_full(c, now, IAX2_FT_IAX, IAX2_PONG, NULL, 0, (int64_t)f->ts);
        break;
    case IAX2_PONG: {
        c->st.pongs_in++;
        uint32_t r = rel(c, now);
        if (r >= f->ts && r - f->ts < 60000) c->st.rtt_ms = r - f->ts;
        break;
    }
    case IAX2_LAGRQ:
        send_full(c, now, IAX2_FT_IAX, IAX2_LAGRP, NULL, 0, (int64_t)f->ts);
        break;
    case IAX2_ACK:
        c->st.acks_in++;
        if (c->state == IAXC_CALLING || c->state == IAXC_AUTHENTICATING) c->st.milestones |= IAXC_M_PEER_ACK;
        break;
    case IAX2_INVAL: c->st.milestones |= IAXC_M_INVAL; end_call(c, IAXC_R_LOST, "INVAL"); break;
    case IAX2_VNAK:
        c->st.vnaks_in++;
        for (int i = 0; i < IAXC_QUEUE; i++)
            if (c->q[i].used && (uint8_t)(c->q[i].oseq - f->iseq) < 128) retransmit(c, &c->q[i]);
        break;
    default: break;
    }
}

static void deliver_audio(iaxc* c, const uint8_t* d, size_t n) {
    if (c->state != IAXC_UP && c->state != IAXC_RINGING) return;
    c->st.voice_in++;
    uint32_t fmt = c->rx_voice_format ? c->rx_voice_format : IAX2_FORMAT_ULAW;
    if (fmt != IAX2_FORMAT_ULAW || n == 0 || n > IAXC_MAX_RX_SAMPLES) return;
    for (size_t i = 0; i < n; i++) c->pcm[i] = iax2_ulaw_decode(d[i]);
    iaxc_event e;
    memset(&e, 0, sizeof e);
    e.kind = IAXC_EV_AUDIO;
    e.state = c->state;
    e.pcm = c->pcm;
    e.samples = n;
    push_event(c, &e);
}

void iaxc_handle(iaxc* c, const uint8_t* d, size_t n, uint64_t now) {
    iax2_frame f;
    if (!c || c->state == IAXC_IDLE || iax2_parse(d, n, &f) != 0) return;
    if (!f.full) {
        if (c->rcall == 0 || f.scall != c->rcall || c->state == IAXC_ENDED) return;
        c->last_rx_ms = now;
        c->st.frames_in++;
        deliver_audio(c, f.data, f.len);
        flush_events(c);
        return;
    }
    if (f.dcall != c->lcall) {
        /* Apathetic reply: a REJECT, HANGUP or INVAL that names no call of ours (destination call 0). The AllStarLink
           Parrot (node 2002, December 2026) rejects a NEW that way (source call 0, destination call 0, timestamp 0, cause
           in IE 49); before 0.7.2 the frame was dropped here and the call ended as a setup timeout. Accepted only while
           the call is being set up, only from the peer of this connected socket (the transport filters by address), and
           it can only end the attempt. Not acknowledged: there is no call on the peer's side to acknowledge. */
        if (f.dcall == 0 && f.type == IAX2_FT_IAX &&
            (f.subclass == IAX2_REJECT || f.subclass == IAX2_HANGUP || f.subclass == IAX2_INVAL) &&
            (c->state == IAXC_CALLING || c->state == IAXC_AUTHENTICATING) &&
            (c->rcall == 0 || f.scall == 0 || f.scall == c->rcall)) {
            iax2_ies ies;
            memset(&ies, 0, sizeof ies);
            if (f.len) iax2_parse_ies(f.data, f.len, &ies);
            c->st.frames_in++;
            c->last_rx_ms = now;
            c->st.milestones |= IAXC_M_APATHETIC;
            if (f.subclass == IAX2_REJECT) { c->st.milestones |= IAXC_M_REJECT; end_call(c, IAXC_R_REJECTED, ies.cause); }
            else if (f.subclass == IAX2_HANGUP) { c->st.milestones |= IAXC_M_HANGUP; end_call(c, IAXC_R_HANGUP, ies.cause); }
            else { c->st.milestones |= IAXC_M_INVAL; end_call(c, IAXC_R_LOST, "INVAL"); }
            memset(c->q, 0, sizeof c->q);        /* nothing left to retransmit to a peer without the call */
            flush_events(c);
            return;
        }
        c->st.foreign_in++;
        return;
    }
    if (f.type == IAX2_FT_IAX && f.subclass == IAX2_CALLTOKEN) {
        /* Stateless challenge from the server (chan_iax2 send_apathetic_reply): restart NEW carrying the token. */
        iax2_ies ies;
        if (c->state != IAXC_CALLING || c->tokens >= 2 || iax2_parse_ies(f.data, f.len, &ies) != 0 || !ies.has_calltoken ||
            ies.calltoken_len == 0)
            return;
        c->tokens++;
        c->st.calltokens++;
        c->st.frames_in++;
        c->st.milestones |= IAXC_M_CALLTOKEN;
        memset(c->q, 0, sizeof c->q);
        c->oseq = c->iseq = c->rseq = c->aseq = 0;
        c->rcall = 0;
        c->last_rx_ms = now;
        send_new(c, now, ies.calltoken, ies.calltoken_len);
        flush_events(c);
        return;
    }
    if (c->rcall == 0) c->rcall = f.scall;
    else if (f.scall != c->rcall) return;
    c->last_rx_ms = now;
    c->st.frames_in++;
    if (!(f.type == IAX2_FT_IAX && f.subclass == IAX2_INVAL)) implicit_ack(c, f.iseq);
    if (!is_unsequenced(f.type, f.subclass)) {
        if (f.oseq != c->iseq) {
            if ((uint8_t)(c->iseq - f.oseq) < 128) {
                send_full(c, now, IAX2_FT_IAX, IAX2_ACK, NULL, 0, (int64_t)f.ts);   /* duplicate: acknowledge again */
            } else {
                /* gap: ask for retransmission, at most every 200 ms so that a peer answering each VNAK at once cannot
                   start a VNAK/retransmission storm (seen in the lab before 0xFF subclasses were accepted) */
                if (!c->vnak_sent || now - c->last_vnak_ms >= 200) {
                    c->vnak_sent = 1;
                    c->last_vnak_ms = now;
                    send_full(c, now, IAX2_FT_IAX, IAX2_VNAK, NULL, 0, -1);
                }
            }
            flush_events(c);
            return;
        }
        c->iseq++;
    }
    if (c->state != IAXC_ENDED) {
        switch (f.type) {
        case IAX2_FT_IAX: handle_iax(c, &f, now); break;
        case IAX2_FT_CONTROL:
            switch (f.subclass) {
            case IAX2_CTL_ANSWER:
                if (c->state == IAXC_RINGING) {
                    c->st.milestones |= IAXC_M_ANSWER;
                    set_state(c, IAXC_UP, IAXC_R_NONE, NULL);
                    c->last_ping_ms = now;
                }
                break;
            case IAX2_CTL_RADIO_KEY:
            case IAX2_CTL_RADIO_UNKEY: {
                iaxc_event e;
                memset(&e, 0, sizeof e);
                c->st.keys_in++;
                e.kind = IAXC_EV_KEY;
                e.state = c->state;
                e.keyed = f.subclass == IAX2_CTL_RADIO_KEY;
                push_event(c, &e);
                break;
            }
            case IAX2_CTL_HANGUP: end_call(c, IAXC_R_HANGUP, NULL); break;
            case IAX2_CTL_BUSY: end_call(c, IAXC_R_HANGUP, "busy"); break;
            case IAX2_CTL_CONGESTION: end_call(c, IAXC_R_HANGUP, "congestion"); break;
            default: break;
            }
            break;
        case IAX2_FT_VOICE:
            c->rx_voice_format = f.subclass;
            deliver_audio(c, f.data, f.len);
            break;
        case IAX2_FT_TEXT: {
            iaxc_event e;
            size_t len = f.len;
            while (len && f.data[len - 1] == 0) len--;
            memset(&e, 0, sizeof e);
            c->st.texts_in++;
            e.kind = IAXC_EV_TEXT;
            e.state = c->state;
            e.text = (const char*)f.data;
            e.text_len = len;
            push_event(c, &e);
            break;
        }
        default: break;
        }
    }
    if (!is_unsequenced(f.type, f.subclass) && c->aseq != c->iseq)
        send_full(c, now, IAX2_FT_IAX, IAX2_ACK, NULL, 0, (int64_t)f.ts);
    flush_events(c);
}

void iaxc_tick(iaxc* c, uint64_t now) {
    if (!c || c->state == IAXC_IDLE) return;
    for (int i = 0; i < IAXC_QUEUE; i++) {
        iaxc_pend* p = &c->q[i];
        if (!p->used || now < p->next_ms) continue;
        if (p->tries >= c->cfg.retrans_max) {
            p->used = 0;
            end_call(c, c->state == IAXC_UP ? IAXC_R_LOST : IAXC_R_TIMEOUT, "sin acuse");
            continue;
        }
        retransmit(c, p);
        p->tries++;
        p->interval = p->interval * 2 > 4000 ? 4000 : p->interval * 2;
        p->next_ms = now + p->interval;
    }
    if (c->state != IAXC_ENDED) {
        if (c->state != IAXC_UP && now - c->start_ms >= c->cfg.setup_timeout_ms) {
            send_hangup(c, now);
            end_call(c, IAXC_R_TIMEOUT, NULL);
        } else if (c->state == IAXC_UP && now - c->last_rx_ms >= c->cfg.lost_ms) {
            end_call(c, IAXC_R_LOST, NULL);
        } else if (c->state == IAXC_UP && now - c->last_ping_ms >= c->cfg.ping_ms) {
            c->last_ping_ms = now;
            send_full(c, now, IAX2_FT_IAX, IAX2_PING, NULL, 0, -1);
        }
    }
    flush_events(c);
}

/*
 * HP6ELA Digital Voice Native — P25 phase 1 voice bridge and reflector link (phase F). See p25_voice.h.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include "dvp25/p25_voice.h"

#include <stdlib.h>
#include <string.h>

#include "dvcodec/dv_vocoder.h"

/* ================================================================ RX */
struct p25v_rx {
    dvv_decoder* dec;
    int active, post_end;
    int have_pos;
    int last_pos;
    int mi_nonzero;             /* any MI byte of the current call was non-zero */
    p25v_rx_info cur;
};

int p25v_is_encrypted(uint8_t algid, uint16_t kid, int mi_nonzero) {
    if (algid == P25_ALGID_CLEAR) return 0;
    if (algid == 0x00 && kid == 0 && !mi_nonzero) return 0;
    return 1;
}

p25v_rx* p25v_rx_create(void) {
    p25v_rx* r = calloc(1, sizeof *r);
    if (!r) return NULL;
    r->dec = dvv_decoder_create(DVV_IMBE4400);
    if (!r->dec) { free(r); return NULL; }
    return r;
}
void p25v_rx_free(p25v_rx* r) { if (r) { dvv_decoder_free(r->dec); free(r); } }
int p25v_rx_active(const p25v_rx* r) { return r && r->active; }

static void begin(p25v_rx* r) {
    memset(&r->cur, 0, sizeof r->cur);
    r->active = 1; r->post_end = 0; r->have_pos = 0; r->last_pos = -1; r->mi_nonzero = 0;
    dvv_decoder_reset(r->dec);
    r->cur.active = 1;
    r->cur.event = P25V_EV_START;
}
static void finish(p25v_rx* r, int terminated) {
    r->active = 0; r->post_end = 1;
    r->cur.active = 0; r->cur.terminated = terminated;
    r->cur.event = P25V_EV_END;
}
static int conceal(p25v_rx* r, int16_t* pcm, int n, int count) {
    for (int i = 0; i < count; i++) { dvv_conceal(r->dec, pcm + (n + i) * P25V_FRAME_SAMPLES, NULL); r->cur.concealed++; }
    return n + count;
}

int p25v_rx_packet(p25v_rx* r, const p25n_packet* p, int16_t* pcm, p25v_rx_info* info) {
    if (!r || !p || !pcm || (p->type != P25N_VOICE && p->type != P25N_END)) {
        if (info && r) { *info = r->cur; info->event = P25V_EV_NONE; }
        return 0;
    }
    int n = 0;
    if (p->type == P25N_END) {
        if (r->active) finish(r, 1);
        else r->cur.event = P25V_EV_NONE;               /* stray end record: no empty call */
        if (info) *info = r->cur;
        return 0;
    }
    if (!r->active) begin(r);
    else r->cur.event = P25V_EV_NONE;

    if (r->have_pos) {
        int d = (p->index - r->last_pos + P25_RECORDS) % P25_RECORDS;
        if (d == 0) {                                   /* same position again: duplicate */
            r->cur.duplicates++;
            if (info) *info = r->cur;
            return 0;
        }
        int miss = d - 1;
        if (miss > 0) {
            r->cur.lost += (uint32_t)miss;
            if (miss > P25V_MAX_LOST) miss = P25V_MAX_LOST;
            n = conceal(r, pcm, n, miss);
        }
    }
    r->have_pos = 1;
    r->last_pos = p->index;

    if (p->has_dst) r->cur.dst = p->dst;
    if (p->has_src) r->cur.src = p->src;
    if (p->has_mi && (p->mi[0] | p->mi[1] | p->mi[2])) r->mi_nonzero = 1;
    if (p->has_alg) {
        r->cur.has_alg = 1; r->cur.algid = p->algid; r->cur.kid = p->kid;
        r->cur.encrypted = p25v_is_encrypted(p->algid, p->kid, r->mi_nonzero);
        r->cur.ess_unset = p->algid == 0x00 && !r->cur.encrypted;
    }

    if (r->cur.encrypted) {
        memset(pcm + n * P25V_FRAME_SAMPLES, 0, sizeof(int16_t) * P25V_FRAME_SAMPLES);   /* never play ciphertext */
    } else {
        dvv_decode_params(r->dec, p->imbe, pcm + n * P25V_FRAME_SAMPLES, NULL);
    }
    n++; r->cur.frames++;
    if (info) *info = r->cur;
    return n * P25V_FRAME_SAMPLES;
}

int p25v_rx_idle(p25v_rx* r, uint32_t ms, uint32_t timeout_ms, p25v_rx_info* info) {
    if (!r) return 0;
    if (!r->active) { if (ms >= P25V_POST_END_MS) r->post_end = 0; return 0; }
    if (ms < timeout_ms) return 0;
    finish(r, 0);
    if (info) *info = r->cur;
    return 1;
}

/* ================================================================ TX */
struct p25v_tx {
    dvv_encoder* enc;
    uint32_t src, tg;
    int pos, on;
    uint32_t records;
};

p25v_tx* p25v_tx_create(void) {
    p25v_tx* t = calloc(1, sizeof *t);
    if (!t) return NULL;
    t->enc = dvv_encoder_create(DVV_IMBE4400);
    if (!t->enc) { free(t); return NULL; }
    return t;
}
void p25v_tx_free(p25v_tx* t) { if (t) { dvv_encoder_free(t->enc); free(t); } }
uint32_t p25v_tx_records(const p25v_tx* t) { return t ? t->records : 0; }

void p25v_tx_start(p25v_tx* t, uint32_t src, uint32_t tg) {
    if (!t) return;
    dvv_encoder_reset(t->enc);
    t->src = src & 0xFFFFFFu; t->tg = tg & 0xFFFFFFu; t->pos = 0; t->records = 0; t->on = 1;
}

size_t p25v_tx_pcm(p25v_tx* t, const int16_t pcm[P25V_FRAME_SAMPLES], uint8_t out[P25_MAX_RECORD]) {
    if (!t || !t->on || !pcm || !out) return 0;
    uint8_t imbe[P25_IMBE_BYTES];
    if (dvv_encode(t->enc, pcm, imbe, NULL) != 0) return 0;
    size_t len = p25n_build_voice(t->pos, imbe, t->tg, t->src, out);
    t->pos = (t->pos + 1) % P25_RECORDS;
    t->records++;
    return len;
}

size_t p25v_tx_finish(p25v_tx* t, uint8_t out[P25_END_BYTES]) {
    if (!t || !t->on || !out) return 0;
    p25n_build_end(out);
    t->on = 0;
    return P25_END_BYTES;
}

/* ================================================================ link */
struct p25l {
    p25l_config cfg;
    p25l_send_fn send;
    p25l_event_fn ev;
    void* ctx;
    p25l_state state;
    uint64_t next_poll, last_reply, poll_sent_at, retry_at;
    uint32_t attempts, backoff_ms, rng;
    int tx_allowed, manual_stop;
    p25l_stats st;
};

void p25l_config_init(p25l_config* c, const char* callsign) {
    memset(c, 0, sizeof *c);
    size_t n = callsign ? strlen(callsign) : 0;
    if (n > P25_CALLSIGN_LEN) n = P25_CALLSIGN_LEN;
    if (n) memcpy(c->callsign, callsign, n);
    c->link_poll_ms = 1000; c->link_attempts = 10; c->poll_ms = 5000; c->lost_ms = 30000;
    c->backoff_min_ms = 2000; c->backoff_max_ms = 60000;
}
const char* p25l_state_name(p25l_state s) {
    switch (s) { case P25L_IDLE: return "IDLE"; case P25L_LINKING: return "LINKING"; case P25L_LINKED: return "LINKED"; case P25L_BACKOFF: return "BACKOFF"; }
    return "?";
}
const char* p25l_reason_name(p25l_reason r) {
    switch (r) {
    case P25L_R_NONE: return "";
    case P25L_R_USER: return "desconexión manual";
    case P25L_R_NO_REPLY: return "el reflector no responde";
    case P25L_R_LINK_LOST: return "enlace perdido (sin respuesta al sondeo)";
    case P25L_R_NETWORK: return "red restablecida";
    }
    return "?";
}

p25l* p25l_create(const p25l_config* c, p25l_send_fn send, p25l_event_fn ev, void* ctx) {
    if (!c || !send || !c->callsign[0] || !c->poll_ms || !c->link_poll_ms || c->lost_ms <= c->poll_ms ||
        !c->backoff_min_ms || c->backoff_max_ms < c->backoff_min_ms) return NULL;
    p25l* l = calloc(1, sizeof *l);
    if (!l) return NULL;
    l->cfg = *c; l->send = send; l->ev = ev; l->ctx = ctx; l->rng = 0x2545F491u;
    return l;
}
void p25l_free(p25l* l) { free(l); }
p25l_state p25l_get_state(const p25l* l) { return l ? l->state : P25L_IDLE; }
void p25l_set_tx_allowed(p25l* l, int a) { if (l) l->tx_allowed = a ? 1 : 0; }
void p25l_get_stats(const p25l* l, p25l_stats* s) { if (l && s) *s = l->st; }

static void emit(p25l* l, p25l_reason r, uint32_t retry) {
    if (!l->ev) return;
    p25l_event e; memset(&e, 0, sizeof e);
    e.kind = 1; e.state = l->state; e.reason = r; e.retry_ms = retry;
    l->ev(l->ctx, &e);
}
static void poll_now(p25l* l, uint64_t now) {
    uint8_t b[P25_POLL_BYTES];
    p25n_build_poll(b, l->cfg.callsign);
    l->send(l->ctx, b, sizeof b);
    l->st.polls++;
    l->poll_sent_at = now;
}
static uint32_t jitter(p25l* l, uint32_t ms) {
    l->rng ^= l->rng << 13; l->rng ^= l->rng >> 17; l->rng ^= l->rng << 5;
    int32_t span = (int32_t)(ms / 5u);
    int32_t off = span ? (int32_t)(l->rng % (uint32_t)(2 * span + 1)) - span : 0;
    return (uint32_t)((int32_t)ms + off);
}
static void backoff(p25l* l, p25l_reason r, uint64_t now) {
    l->backoff_ms = l->backoff_ms ? l->backoff_ms * 2 : l->cfg.backoff_min_ms;
    if (l->backoff_ms > l->cfg.backoff_max_ms) l->backoff_ms = l->cfg.backoff_max_ms;
    uint32_t w = jitter(l, l->backoff_ms);
    l->state = P25L_BACKOFF; l->retry_at = now + w; l->tx_allowed = 0;
    emit(l, r, w);
}
static void linking(p25l* l, uint64_t now) {
    l->state = P25L_LINKING; l->attempts = 0;
    for (int i = 0; i < 3; i++) poll_now(l, now);          /* P25Gateway sends three polls when linking */
    l->next_poll = now + l->cfg.link_poll_ms;
    emit(l, P25L_R_NONE, 0);
}
void p25l_start(p25l* l, uint64_t now) { if (!l) return; l->manual_stop = 0; l->backoff_ms = 0; linking(l, now); }
void p25l_stop(p25l* l, uint64_t now) {
    (void)now;
    if (!l) return;
    l->manual_stop = 1; l->tx_allowed = 0;
    if (l->state == P25L_LINKED || l->state == P25L_LINKING) {
        uint8_t b[P25_POLL_BYTES];
        p25n_build_unlink(b, l->cfg.callsign);
        for (int i = 0; i < 3; i++) l->send(l->ctx, b, sizeof b);
    }
    l->state = P25L_IDLE;
    emit(l, P25L_R_USER, 0);
}
void p25l_network_restored(p25l* l, uint64_t now) {
    if (!l || l->manual_stop) return;
    if (l->state == P25L_BACKOFF) { l->backoff_ms = 0; linking(l, now); }
}
void p25l_tick(p25l* l, uint64_t now) {
    if (!l) return;
    switch (l->state) {
    case P25L_IDLE: break;
    case P25L_LINKING:
        if (now >= l->next_poll) {
            if (++l->attempts >= l->cfg.link_attempts) { backoff(l, P25L_R_NO_REPLY, now); break; }
            poll_now(l, now); l->next_poll = now + l->cfg.link_poll_ms;
        }
        break;
    case P25L_LINKED:
        if (now - l->last_reply >= l->cfg.lost_ms) { l->st.losses++; backoff(l, P25L_R_LINK_LOST, now); break; }
        if (now >= l->next_poll) { poll_now(l, now); l->next_poll = now + l->cfg.poll_ms; }
        break;
    case P25L_BACKOFF:
        if (!l->manual_stop && now >= l->retry_at) linking(l, now);
        break;
    }
}
static void linked(p25l* l, uint64_t now) {
    l->last_reply = now;
    if (l->state != P25L_LINKED) {
        l->state = P25L_LINKED; l->backoff_ms = 0; l->st.links++;
        l->next_poll = now + l->cfg.poll_ms;
        emit(l, P25L_R_NONE, 0);
    }
}
void p25l_handle(p25l* l, const uint8_t* d, size_t n, uint64_t now) {
    if (!l || l->state == P25L_IDLE) return;
    p25n_packet p;
    switch (p25n_parse(d, n, &p)) {
    case P25N_POLL: {
        uint8_t mine[P25_CALLSIGN_LEN];
        p25_callsign_field(mine, l->cfg.callsign);
        if (memcmp(d + 1, mine, P25_CALLSIGN_LEN) != 0) break;   /* P25Gateway: only our own echoed poll counts */
        l->st.replies++;
        if (l->poll_sent_at && now >= l->poll_sent_at) l->st.rtt_ms = (uint32_t)(now - l->poll_sent_at);
        linked(l, now);
        break;
    }
    case P25N_VOICE:
    case P25N_END:
        linked(l, now);
        l->st.data_in++;
        if (l->ev) { p25l_event e; memset(&e, 0, sizeof e); e.kind = 2; e.state = l->state; e.packet = &p; l->ev(l->ctx, &e); }
        break;
    default: break;
    }
}
int p25l_send_data(p25l* l, const uint8_t* pkt, size_t n) {
    if (!l || l->state != P25L_LINKED) return -1;
    if (!l->tx_allowed) return -2;
    if (!pkt || n == 0 || n > P25_MAX_RECORD) return -1;
    l->send(l->ctx, pkt, n);
    l->st.data_out++;
    return 0;
}

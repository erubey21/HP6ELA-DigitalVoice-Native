/*
 * HP6ELA Digital Voice Native — NXDN: puente de voz y enlace con el reflector (fase E). Véase nxdn_voice.h.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include "dvnxdn/nxdn_voice.h"

#include <stdlib.h>
#include <string.h>

#include "dvcodec/dv_vocoder.h"

/* ================================================================ RX */
struct nxdnv_rx {
    dvv_decoder* dec;
    int active, post_end;
    int have_pos;
    unsigned last_pos;            /* posición en el superbloque: 0..3 (= 3 − estructura) */
    uint8_t last_frame[NXDN_NET_FRAME_BYTES];
    int have_last;
    nxdnv_rx_info cur;
};

nxdnv_rx* nxdnv_rx_create(void) {
    nxdnv_rx* r = calloc(1, sizeof *r);
    if (!r) return NULL;
    r->dec = dvv_decoder_create(DVV_AMBE2450);
    if (!r->dec) { free(r); return NULL; }
    return r;
}
void nxdnv_rx_free(nxdnv_rx* r) { if (r) { dvv_decoder_free(r->dec); free(r); } }
int nxdnv_rx_active(const nxdnv_rx* r) { return r && r->active; }

static void begin(nxdnv_rx* r, const nxdnn_packet* p) {
    memset(&r->cur, 0, sizeof r->cur);
    r->active = 1; r->post_end = 0; r->have_pos = 0; r->have_last = 0;
    dvv_decoder_reset(r->dec);
    r->cur.src = p->src; r->cur.dst = p->dst; r->cur.grp = (p->flags & NXDN_FLAG_GROUP) != 0;
    r->cur.active = 1;
    r->cur.event = NXDNV_EV_START;
}
static void finish(nxdnv_rx* r, int terminated) {
    r->active = 0; r->post_end = 1;
    r->cur.active = 0; r->cur.terminated = terminated;
    r->cur.event = NXDNV_EV_END;
}
static int conceal(nxdnv_rx* r, int16_t* pcm, int n, int count) {
    for (int i = 0; i < count; i++) { dvv_conceal(r->dec, pcm + (n + i) * NXDNV_FRAME_SAMPLES, NULL); r->cur.concealed++; }
    return n + count;
}

int nxdnv_rx_packet(nxdnv_rx* r, const nxdnn_packet* p, int16_t* pcm, nxdnv_rx_info* info) {
    if (!r || !p || p->type != NXDNN_DATA || !p->frame || !pcm) { if (info && r) { *info = r->cur; info->event = NXDNV_EV_NONE; } return 0; }
    nxdnf_info f;
    nxdnf_parse(p->frame, &f);
    int n = 0;

    if (!r->active) {
        /* Copias o restos de la llamada recién cerrada, o un terminador suelto: no abren llamada. */
        if (f.kind == NXDNF_TRAILER || (r->post_end && p->src == r->cur.src && f.kind != NXDNF_HEADER &&
                                         r->have_last && memcmp(p->frame, r->last_frame, NXDN_NET_FRAME_BYTES) == 0)) {
            if (info) { *info = r->cur; info->event = NXDNV_EV_NONE; }
            return 0;
        }
        if (f.kind == NXDNF_DATA || f.kind == NXDNF_INVALID) {
            if (info) { *info = r->cur; info->event = NXDNV_EV_NONE; }
            return 0;
        }
        begin(r, p);
    } else if (p->src != r->cur.src || (f.kind == NXDNF_HEADER && r->cur.frames > 0)) {
        begin(r, p);                                    /* otro origen o cabecera nueva sin terminador */
    } else {
        r->cur.event = NXDNV_EV_NONE;
    }

    if (r->have_last && memcmp(p->frame, r->last_frame, NXDN_NET_FRAME_BYTES) == 0) {
        r->cur.duplicates++;
        if (info) *info = r->cur;
        return 0;
    }
    memcpy(r->last_frame, p->frame, NXDN_NET_FRAME_BYTES);
    r->have_last = 1;

    if (!f.lich_ok) {
        r->cur.bad_lich++;
        if (r->cur.frames > 0) n = conceal(r, pcm, n, NXDN_VOICE_PER_FRAME);   /* trama irreconocible dentro de una llamada */
    } else if (f.kind == NXDNF_DATA) {
        r->cur.data_frames++;
    } else if (f.kind == NXDNF_HEADER || f.kind == NXDNF_TRAILER || f.kind == NXDNF_OTHER) {
        if (!f.facch_ok) r->cur.bad_facch++;
        else if (f.kind != NXDNF_OTHER) { r->cur.src = f.src ? f.src : r->cur.src; r->cur.dst = f.dst; r->cur.grp = f.grp; }
    } else if (f.kind == NXDNF_VOICE) {
        if (!f.sacch_ok) r->cur.bad_sacch++;
        unsigned pos = 3u - f.structure;
        if (f.sacch_ok && r->have_pos) {
            unsigned d = (pos - r->last_pos + 4u) % 4u;
            if (d == 0) {                                /* misma posición con contenido distinto: tratar como pérdida de 3 */
                d = 4;
            }
            unsigned miss = d - 1u;
            if (miss > 0) {
                r->cur.lost += miss;
                if (miss > NXDNV_MAX_LOST) miss = NXDNV_MAX_LOST;
                n = conceal(r, pcm, n, (int)miss * NXDN_VOICE_PER_FRAME);
            }
        }
        if (f.sacch_ok) { r->have_pos = 1; r->last_pos = pos; }
        for (int h = 0; h < 2; h++) {
            int is_voice = (h == 0) ? (f.lich.option == NXDN_STEAL_NONE || f.lich.option == NXDN_STEAL_FACCH1_2)
                                    : (f.lich.option == NXDN_STEAL_NONE || f.lich.option == NXDN_STEAL_FACCH1_1);
            for (int k = 0; k < 2; k++) {
                if (is_voice) {
                    dvv_decode_params(r->dec, f.voice[2 * h + k], pcm + n * NXDNV_FRAME_SAMPLES, NULL);
                    n++; r->cur.frames++;
                } else {
                    n = conceal(r, pcm, n, 1);           /* mitad robada por FACCH1: mantener la cadencia */
                }
            }
        }
        if (f.facch_ok && f.msg == NXDN_MSG_TX_REL) { finish(r, 1); if (info) *info = r->cur; return n * NXDNV_FRAME_SAMPLES; }
    }
    if (f.lich_ok && f.kind == NXDNF_TRAILER) finish(r, 1);
    if (info) *info = r->cur;
    return n * NXDNV_FRAME_SAMPLES;
}

int nxdnv_rx_idle(nxdnv_rx* r, uint32_t ms, uint32_t timeout_ms, nxdnv_rx_info* info) {
    if (!r) return 0;
    if (!r->active) { if (ms >= NXDNV_POST_END_MS) { r->post_end = 0; r->have_last = 0; } return 0; }
    if (ms < timeout_ms) return 0;
    finish(r, 0);
    if (info) *info = r->cur;
    return 1;
}

/* ================================================================ TX */
struct nxdnv_tx {
    dvv_encoder* enc;
    uint16_t src, tg;
    uint8_t ran;
    uint8_t v[NXDN_VOICE_PER_FRAME][NXDN_PARAM_BYTES];
    int nf, on;
    unsigned sf;
    uint32_t packets, frames;
};

nxdnv_tx* nxdnv_tx_create(void) {
    nxdnv_tx* t = calloc(1, sizeof *t);
    if (!t) return NULL;
    t->enc = dvv_encoder_create(DVV_AMBE2450);
    if (!t->enc) { free(t); return NULL; }
    return t;
}
void nxdnv_tx_free(nxdnv_tx* t) { if (t) { dvv_encoder_free(t->enc); free(t); } }
uint32_t nxdnv_tx_packets(const nxdnv_tx* t) { return t ? t->packets : 0; }
uint32_t nxdnv_tx_frames(const nxdnv_tx* t) { return t ? t->frames : 0; }

void nxdnv_tx_start(nxdnv_tx* t, uint16_t src, uint16_t tg, uint8_t ran, uint8_t out[NXDND_BYTES]) {
    if (!t) return;
    dvv_encoder_reset(t->enc);
    t->src = src; t->tg = tg; t->ran = ran & 0x3F; t->nf = 0; t->sf = 0; t->packets = 0; t->frames = 0; t->on = 1;
    uint8_t f[NXDN_NET_FRAME_BYTES];
    nxdnf_build_header(f, src, tg, 1, 0, t->ran);
    nxdnn_build_data(out, src, tg, 1, f);
    t->packets++;
}

static void voice_packet(nxdnv_tx* t, uint8_t out[NXDND_BYTES]) {
    uint8_t f[NXDN_NET_FRAME_BYTES];
    nxdnf_build_voice(f, t->sf, t->src, t->tg, 1, t->ran, (const uint8_t (*)[NXDN_PARAM_BYTES])t->v);
    nxdnn_build_data(out, t->src, t->tg, 1, f);
    t->sf = (t->sf + 1) & 3;
    t->nf = 0;
    t->packets++;
}

int nxdnv_tx_pcm(nxdnv_tx* t, const int16_t pcm[NXDNV_FRAME_SAMPLES], uint8_t out[NXDND_BYTES]) {
    if (!t || !t->on || !pcm) return 0;
    if (dvv_encode(t->enc, pcm, t->v[t->nf], NULL) != 0) return 0;
    t->frames++;
    if (++t->nf < NXDN_VOICE_PER_FRAME) return 0;
    voice_packet(t, out);
    return 1;
}

int nxdnv_tx_finish(nxdnv_tx* t, uint8_t* out) {
    if (!t || !t->on) return 0;
    int k = 0;
    if (t->nf > 0) {
        static const int16_t silence[NXDNV_FRAME_SAMPLES] = {0};
        while (t->nf < NXDN_VOICE_PER_FRAME) { if (dvv_encode(t->enc, silence, t->v[t->nf], NULL) != 0) memset(t->v[t->nf], 0, NXDN_PARAM_BYTES); t->nf++; }
        voice_packet(t, out + NXDND_BYTES * k++);
    }
    uint8_t f[NXDN_NET_FRAME_BYTES];
    nxdnf_build_header(f, t->src, t->tg, 1, 1, t->ran);
    nxdnn_build_data(out + NXDND_BYTES * k++, t->src, t->tg, 1, f);
    t->packets++;
    t->on = 0;
    return k;
}

/* ================================================================ enlace */
struct nxdnl {
    nxdnl_config cfg;
    nxdnl_send_fn send;
    nxdnl_event_fn ev;
    void* ctx;
    nxdnl_state state;
    uint64_t next_poll, last_reply, poll_sent_at, retry_at;
    uint32_t attempts, backoff_ms, rng;
    int tx_allowed, manual_stop;
    nxdnl_stats st;
};

void nxdnl_config_init(nxdnl_config* c, const char* callsign, uint16_t tg) {
    memset(c, 0, sizeof *c);
    size_t n = callsign ? strlen(callsign) : 0;
    if (n > NXDN_CALLSIGN_LEN) n = NXDN_CALLSIGN_LEN;
    if (n) memcpy(c->callsign, callsign, n);
    c->tg = tg;
    c->link_poll_ms = 1000; c->link_attempts = 10; c->poll_ms = 5000; c->lost_ms = 30000;
    c->backoff_min_ms = 2000; c->backoff_max_ms = 60000;
}
const char* nxdnl_state_name(nxdnl_state s) {
    switch (s) { case NXDNL_IDLE: return "IDLE"; case NXDNL_LINKING: return "LINKING"; case NXDNL_LINKED: return "LINKED"; case NXDNL_BACKOFF: return "BACKOFF"; }
    return "?";
}
const char* nxdnl_reason_name(nxdnl_reason r) {
    switch (r) {
    case NXDNL_R_NONE: return "";
    case NXDNL_R_USER: return "desconexión manual";
    case NXDNL_R_NO_REPLY: return "el reflector no responde";
    case NXDNL_R_LINK_LOST: return "enlace perdido (sin respuesta al sondeo)";
    case NXDNL_R_NETWORK: return "red restablecida";
    }
    return "?";
}

nxdnl* nxdnl_create(const nxdnl_config* c, nxdnl_send_fn send, nxdnl_event_fn ev, void* ctx) {
    if (!c || !send || !c->callsign[0] || !c->tg || !c->poll_ms || !c->link_poll_ms || c->lost_ms <= c->poll_ms ||
        !c->backoff_min_ms || c->backoff_max_ms < c->backoff_min_ms) return NULL;
    nxdnl* l = calloc(1, sizeof *l);
    if (!l) return NULL;
    l->cfg = *c; l->send = send; l->ev = ev; l->ctx = ctx; l->rng = 0x7F4A7C15u;
    return l;
}
void nxdnl_free(nxdnl* l) { free(l); }
nxdnl_state nxdnl_get_state(const nxdnl* l) { return l ? l->state : NXDNL_IDLE; }
void nxdnl_set_tx_allowed(nxdnl* l, int a) { if (l) l->tx_allowed = a ? 1 : 0; }
void nxdnl_get_stats(const nxdnl* l, nxdnl_stats* s) { if (l && s) *s = l->st; }

static void emit(nxdnl* l, nxdnl_reason r, uint32_t retry) {
    if (!l->ev) return;
    nxdnl_event e; memset(&e, 0, sizeof e);
    e.kind = 1; e.state = l->state; e.reason = r; e.retry_ms = retry;
    l->ev(l->ctx, &e);
}
static void poll_now(nxdnl* l, uint64_t now) {
    uint8_t b[NXDNP_BYTES];
    nxdnn_build_poll(b, l->cfg.callsign, l->cfg.tg);
    l->send(l->ctx, b, sizeof b);
    l->st.polls++;
    l->poll_sent_at = now;
}
static uint32_t jitter(nxdnl* l, uint32_t ms) {
    l->rng ^= l->rng << 13; l->rng ^= l->rng >> 17; l->rng ^= l->rng << 5;
    int32_t span = (int32_t)(ms / 5u);
    int32_t off = span ? (int32_t)(l->rng % (uint32_t)(2 * span + 1)) - span : 0;
    return (uint32_t)((int32_t)ms + off);
}
static void backoff(nxdnl* l, nxdnl_reason r, uint64_t now) {
    l->backoff_ms = l->backoff_ms ? l->backoff_ms * 2 : l->cfg.backoff_min_ms;
    if (l->backoff_ms > l->cfg.backoff_max_ms) l->backoff_ms = l->cfg.backoff_max_ms;
    uint32_t w = jitter(l, l->backoff_ms);
    l->state = NXDNL_BACKOFF; l->retry_at = now + w; l->tx_allowed = 0;
    emit(l, r, w);
}
static void linking(nxdnl* l, uint64_t now) {
    l->state = NXDNL_LINKING; l->attempts = 0;
    poll_now(l, now);
    l->next_poll = now + l->cfg.link_poll_ms;
    emit(l, NXDNL_R_NONE, 0);
}
void nxdnl_start(nxdnl* l, uint64_t now) { if (!l) return; l->manual_stop = 0; l->backoff_ms = 0; linking(l, now); }
void nxdnl_stop(nxdnl* l, uint64_t now) {
    (void)now;
    if (!l) return;
    l->manual_stop = 1; l->tx_allowed = 0;
    if (l->state == NXDNL_LINKED || l->state == NXDNL_LINKING) {
        uint8_t b[NXDNP_BYTES];
        nxdnn_build_unlink(b, l->cfg.callsign, l->cfg.tg);
        for (int i = 0; i < 3; i++) l->send(l->ctx, b, sizeof b);
    }
    l->state = NXDNL_IDLE;
    emit(l, NXDNL_R_USER, 0);
}
void nxdnl_network_restored(nxdnl* l, uint64_t now) {
    if (!l || l->manual_stop) return;
    if (l->state == NXDNL_BACKOFF) { l->backoff_ms = 0; linking(l, now); }
}
void nxdnl_tick(nxdnl* l, uint64_t now) {
    if (!l) return;
    switch (l->state) {
    case NXDNL_IDLE: break;
    case NXDNL_LINKING:
        if (now >= l->next_poll) {
            if (++l->attempts >= l->cfg.link_attempts) { backoff(l, NXDNL_R_NO_REPLY, now); break; }
            poll_now(l, now); l->next_poll = now + l->cfg.link_poll_ms;
        }
        break;
    case NXDNL_LINKED:
        if (now - l->last_reply >= l->cfg.lost_ms) { l->st.losses++; backoff(l, NXDNL_R_LINK_LOST, now); break; }
        if (now >= l->next_poll) { poll_now(l, now); l->next_poll = now + l->cfg.poll_ms; }
        break;
    case NXDNL_BACKOFF:
        if (!l->manual_stop && now >= l->retry_at) linking(l, now);
        break;
    }
}
static void linked(nxdnl* l, uint64_t now) {
    l->last_reply = now;
    if (l->state != NXDNL_LINKED) {
        l->state = NXDNL_LINKED; l->backoff_ms = 0; l->st.links++;
        l->next_poll = now + l->cfg.poll_ms;
        emit(l, NXDNL_R_NONE, 0);
    }
}
void nxdnl_handle(nxdnl* l, const uint8_t* d, size_t n, uint64_t now) {
    if (!l || l->state == NXDNL_IDLE) return;
    nxdnn_packet p;
    switch (nxdnn_parse(d, n, &p)) {
    case NXDNN_POLL:
        l->st.replies++;
        if (l->poll_sent_at && now >= l->poll_sent_at) l->st.rtt_ms = (uint32_t)(now - l->poll_sent_at);
        linked(l, now);
        break;
    case NXDNN_DATA:
        linked(l, now);                                   /* NXDNGateway: NXDNP o NXDND indican enlace */
        if (!((p.flags & NXDN_FLAG_GROUP) && p.dst == l->cfg.tg)) { l->st.data_other_tg++; break; }
        l->st.data_in++;
        if (l->ev) { nxdnl_event e; memset(&e, 0, sizeof e); e.kind = 2; e.state = l->state; e.packet = &p; l->ev(l->ctx, &e); }
        break;
    default: break;
    }
}
int nxdnl_send_data(nxdnl* l, const uint8_t pkt[NXDND_BYTES]) {
    if (!l || l->state != NXDNL_LINKED) return -1;
    if (!l->tx_allowed) return -2;
    l->send(l->ctx, pkt, NXDND_BYTES);
    l->st.data_out++;
    return 0;
}

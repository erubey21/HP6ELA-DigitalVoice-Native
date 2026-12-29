/*
 * HP6ELA Digital Voice Native — D-STAR voice streams and reflector link (phase I). See dstar_voice.h.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include "dvdstar/dstar_voice.h"

#include <stdlib.h>
#include <string.h>

#include "dvcodec/dv_vocoder.h"

/* ================================================================ RX */
struct dsv_rx {
    dvv_decoder* dec;
    int active, post_end;
    uint8_t post_stream[2];
    int last_seq;               /* −1: next frame starts the sequence */
    dstar_slow_rx slow;
    dsv_rx_info cur;
};

dsv_rx* dsv_rx_create(void) {
    dsv_rx* r = calloc(1, sizeof *r);
    if (!r) return NULL;
    r->dec = dvv_decoder_create(DVV_DSTAR_2400);
    if (!r->dec) { free(r); return NULL; }
    return r;
}
void dsv_rx_free(dsv_rx* r) { if (r) { dvv_decoder_free(r->dec); free(r); } }
int dsv_rx_active(const dsv_rx* r) { return r && r->active; }

static void begin(dsv_rx* r, const uint8_t stream[2], const dstar_header* h, int late) {
    memset(&r->cur, 0, sizeof r->cur);
    r->active = 1; r->post_end = 0; r->last_seq = -1;
    dvv_decoder_reset(r->dec);
    dstar_slow_rx_reset(&r->slow);
    r->cur.active = 1;
    r->cur.event = DSV_EV_START;
    r->cur.stream[0] = stream[0]; r->cur.stream[1] = stream[1];
    r->cur.late_entry = late;
    if (h) { r->cur.header = *h; r->cur.has_header = 1; }
}

static void finish(dsv_rx* r, int terminated) {
    r->active = 0; r->post_end = 1;
    r->post_stream[0] = r->cur.stream[0]; r->post_stream[1] = r->cur.stream[1];
    r->cur.active = 0; r->cur.terminated = terminated;
    r->cur.event = DSV_EV_END;
}

static int conceal(dsv_rx* r, int16_t* pcm, int n, int count) {
    for (int i = 0; i < count; i++) { dvv_conceal(r->dec, pcm + (n + i) * DSV_FRAME_SAMPLES, NULL); r->cur.concealed++; }
    return n + count;
}

static int same_stream(const uint8_t a[2], const uint8_t b[2]) { return a[0] == b[0] && a[1] == b[1]; }

static void take_slow(dsv_rx* r, int seq, const uint8_t* slow) {
    if (!slow) return;
    if (dstar_slow_rx_frame(&r->slow, seq, slow)) {
        if (r->slow.text_complete) memcpy(r->cur.text, r->slow.text, DSTAR_TEXT_LEN + 1);
        if (r->slow.gps_len) memcpy(r->cur.gps, r->slow.gps, DSTAR_GPS_LEN + 1);
        if (!r->cur.has_header && r->slow.hdr_ok) {
            r->cur.header = r->slow.header; r->cur.has_header = 1; r->cur.header_from_slow_data = 1;
            if (r->cur.event == DSV_EV_NONE) r->cur.event = DSV_EV_UPDATE;
        }
    }
}

int dsv_rx_packet(dsv_rx* r, const dsn_packet* p, int16_t* pcm, dsv_rx_info* info, dsv_rx_info* ended) {
    if (ended) { memset(ended, 0, sizeof *ended); }
    if (!r || !p || !pcm || (p->type != DSN_HEADER && p->type != DSN_VOICE)) {
        if (info && r) { *info = r->cur; info->event = DSV_EV_NONE; }
        return 0;
    }
    int n = 0;
    r->cur.event = DSV_EV_NONE;

    /* stragglers of a call that has just ended */
    if (!r->active && r->post_end && same_stream(p->stream, r->post_stream)) {
        if (info) { *info = r->cur; info->event = DSV_EV_NONE; }
        return 0;
    }

    if (p->type == DSN_HEADER) {
        if (!p->header.crc_ok) {
            r->cur.header_crc_errors++;
            if (info) { *info = r->cur; info->event = DSV_EV_NONE; }
            return 0;
        }
        if (r->active && same_stream(p->stream, r->cur.stream)) {
            /* repeated header of the current stream; a late-entry call learns its station here */
            if (!r->cur.has_header) { r->cur.header = p->header; r->cur.has_header = 1; r->cur.event = DSV_EV_UPDATE; }
        } else {
            if (r->active) { finish(r, 0); if (ended) *ended = r->cur; }
            begin(r, p->stream, &p->header, 0);
        }
        if (info) *info = r->cur;
        return 0;
    }

    /* voice */
    if (!r->active || !same_stream(p->stream, r->cur.stream)) {
        if (r->active) { finish(r, 0); if (ended) *ended = r->cur; }
        if (p->last) { if (info) { *info = r->cur; info->event = DSV_EV_NONE; } return 0; }
        begin(r, p->stream, p->has_header && p->header.crc_ok ? &p->header : NULL, !p->has_header);
    } else if (p->has_header && !r->cur.has_header) {
        r->cur.header = p->header; r->cur.has_header = 1; r->cur.event = DSV_EV_UPDATE;
    }
    if (p->dcs_text[0]) {
        strncpy(r->cur.text, p->dcs_text, DSTAR_TEXT_LEN);
        r->cur.text[DSTAR_TEXT_LEN] = 0;
    }

    int seq = p->seq;
    if (p->last) {
        finish(r, 1);
        if (info) *info = r->cur;
        return 0;
    }
    if (r->last_seq >= 0) {
        int expected = (r->last_seq + 1) % DSTAR_FRAMES;
        int delta = (seq - expected + DSTAR_FRAMES) % DSTAR_FRAMES;
        if (seq == r->last_seq) {
            r->cur.duplicates++;
            if (info) *info = r->cur;
            return 0;
        }
        if (delta > DSV_MAX_LOST) {
            /* behind the last frame played: a late packet */
            r->cur.out_of_order++;
            if (info) *info = r->cur;
            return 0;
        }
        if (delta > 0) {
            r->cur.lost += (uint32_t)delta;
            n = conceal(r, pcm, n, delta);
            /* the slow data block that straddled the gap is incomplete */
            r->slow.have_half = 0;
        }
    }
    r->last_seq = seq;

    uint8_t fec[9];
    dvv_frame_info fi;
    if (p->ambe && dvv_dstar_dv_to_fec(p->ambe, fec) == 0) {
        dvv_decode_fec(r->dec, fec, pcm + n * DSV_FRAME_SAMPLES, &fi);
        r->cur.fec_errors += (uint32_t)(fi.errors > 0 ? fi.errors : 0);
        if (fi.repeated || fi.muted) r->cur.bad_frames++;
    } else {
        dvv_conceal(r->dec, pcm + n * DSV_FRAME_SAMPLES, NULL);
        r->cur.concealed++;
    }
    n++;
    r->cur.frames++;
    take_slow(r, seq, p->slow);
    if (info) *info = r->cur;
    return n * DSV_FRAME_SAMPLES;
}

int dsv_rx_idle(dsv_rx* r, uint32_t ms, uint32_t timeout_ms, dsv_rx_info* info) {
    if (!r) return 0;
    if (r->active && ms >= timeout_ms) {
        finish(r, 0);
        if (info) *info = r->cur;
        return 1;
    }
    if (!r->active && r->post_end && ms >= DSV_POST_END_MS) r->post_end = 0;
    return 0;
}

/* ================================================================ TX */
struct dsv_tx {
    dvv_encoder* enc;
    dstar_proto proto;
    uint8_t stream[2];
    dstar_header header;
    char text[DSTAR_TEXT_LEN + 1];
    dstar_slow_tx slow;
    uint32_t frames, counter;
};

dsv_tx* dsv_tx_create(void) {
    dsv_tx* t = calloc(1, sizeof *t);
    if (!t) return NULL;
    t->enc = dvv_encoder_create(DVV_DSTAR_2400);
    if (!t->enc) { free(t); return NULL; }
    return t;
}
void dsv_tx_free(dsv_tx* t) { if (t) { dvv_encoder_free(t->enc); free(t); } }
uint32_t dsv_tx_frames(const dsv_tx* t) { return t ? t->frames : 0; }

void dsv_tx_start(dsv_tx* t, dstar_proto p, const uint8_t stream[2], const dstar_header* h, const char* text) {
    if (!t || !h) return;
    dvv_encoder_reset(t->enc);
    t->proto = p;
    t->stream[0] = stream[0]; t->stream[1] = stream[1];
    t->header = *h;
    dstar_field(t->text, text ? text : "", DSTAR_TEXT_LEN);
    dstar_slow_tx_init(&t->slow, h, (text && text[0]) ? t->text : NULL);
    t->frames = 0; t->counter = 0;
}

size_t dsv_tx_header(dsv_tx* t, uint8_t* out, size_t cap) {
    if (!t) return 0;
    return dsn_build_header(t->proto, t->stream, &t->header, out, cap);
}

size_t dsv_tx_pcm(dsv_tx* t, const int16_t pcm[DSV_FRAME_SAMPLES], uint8_t* out, size_t cap) {
    if (!t || !pcm || !out) return 0;
    uint8_t fec[9], dv[9], slow[3];
    if (dvv_encode(t->enc, pcm, NULL, fec) < 0) return 0;
    if (dvv_dstar_fec_to_dv(fec, dv) < 0) return 0;
    int seq = (int)(t->frames % DSTAR_FRAMES);
    dstar_slow_tx_frame(&t->slow, seq, slow);
    size_t n = dsn_build_voice(t->proto, t->stream, seq, 0, dv, slow, &t->header, t->counter, t->text, out, cap);
    if (n) { t->frames++; t->counter++; }
    return n;
}

size_t dsv_tx_finish(dsv_tx* t, uint8_t* out, size_t cap) {
    if (!t || !out) return 0;
    int seq = (int)(t->frames % DSTAR_FRAMES);
    size_t n = dsn_build_voice(t->proto, t->stream, seq, 1, NULL, NULL, &t->header, t->counter, t->text, out, cap);
    if (n) t->counter++;
    return n;
}

/* ================================================================ link */
struct dsl {
    dsl_config cfg;
    dsl_send_fn send;
    dsl_event_fn ev;
    void* ctx;
    dsl_state state;
    int dplus_phase;            /* 0 connect sent, 1 login sent */
    uint64_t next_try, next_keepalive, last_rx, link_sent_at, retry_at;
    uint32_t attempts, backoff_ms, rng;
    int tx_allowed, manual_stop;
    uint8_t dplus_stream[2];
    int dplus_stream_ok;
    dsl_stats st;
};

const char* dstar_proto_name(dstar_proto p) {
    switch (p) { case DSTAR_DEXTRA: return "DExtra"; case DSTAR_DPLUS: return "DPlus"; case DSTAR_DCS: return "DCS"; }
    return "?";
}

int dsl_config_init(dsl_config* c, dstar_proto p, const char* mycall, char local_module, const char* reflector, char reflector_module) {
    if (!c) return 0;
    memset(c, 0, sizeof *c);
    c->proto = p;
    char call[DSTAR_CALL_LEN + 1]; dstar_field(call, mycall, DSTAR_CALL_LEN);
    size_t l = strlen(call); while (l > 0 && call[l - 1] == ' ') call[--l] = 0;
    memcpy(c->mycall, call, l + 1);
    c->local_module = local_module;
    char ref[8]; dstar_field(ref, reflector, 6); memcpy(c->reflector, ref, 7);
    c->reflector_module = reflector_module;
    c->link_retry_ms = 2000; c->link_attempts = 3;
    c->keepalive_ms = p == DSTAR_DPLUS ? 1000 : p == DSTAR_DCS ? 5000 : 10000;
    c->lost_ms = p == DSTAR_DPLUS ? 30000 : 60000;     /* ircDDBGateway poll inactivity: DExtra/DCS 60 s, DPlus 30 s */
    c->backoff_min_ms = 5000; c->backoff_max_ms = 60000;
    return (p == DSTAR_DEXTRA || p == DSTAR_DPLUS || p == DSTAR_DCS) && dstar_valid_callsign(c->mycall)
        && dstar_valid_module(local_module) && dstar_valid_reflector(c->reflector) && dstar_valid_module(reflector_module);
}

dsl* dsl_create(const dsl_config* c, dsl_send_fn send, dsl_event_fn ev, void* ctx) {
    if (!c || !send) return NULL;
    if (!(c->proto == DSTAR_DEXTRA || c->proto == DSTAR_DPLUS || c->proto == DSTAR_DCS)) return NULL;
    if (!dstar_valid_callsign(c->mycall) || !dstar_valid_reflector(c->reflector)) return NULL;
    if (!dstar_valid_module(c->local_module) || !dstar_valid_module(c->reflector_module)) return NULL;
    if (c->keepalive_ms == 0 || c->lost_ms == 0 || c->link_retry_ms == 0 || c->link_attempts == 0) return NULL;
    dsl* l = calloc(1, sizeof *l);
    if (!l) return NULL;
    l->cfg = *c; l->send = send; l->ev = ev; l->ctx = ctx;
    l->rng = 0x9E3779B9u ^ (uint32_t)(uintptr_t)l;
    return l;
}
void dsl_free(dsl* l) { free(l); }
dsl_state dsl_get_state(const dsl* l) { return l ? l->state : DSL_IDLE; }
void dsl_set_tx_allowed(dsl* l, int a) { if (l) l->tx_allowed = a ? 1 : 0; }
void dsl_get_stats(const dsl* l, dsl_stats* s) { if (l && s) *s = l->st; }

const char* dsl_state_name(dsl_state s) {
    switch (s) { case DSL_IDLE: return "inactivo"; case DSL_LINKING: return "enlazando"; case DSL_LINKED: return "enlazado"; case DSL_BACKOFF: return "espera de reintento"; }
    return "?";
}
const char* dsl_reason_name(dsl_reason r) {
    switch (r) {
    case DSL_R_NONE: return "";
    case DSL_R_USER: return "desconexión manual";
    case DSL_R_NO_REPLY: return "el reflector no respondió";
    case DSL_R_LINK_LOST: return "sin paquetes del reflector";
    case DSL_R_NETWORK: return "red";
    case DSL_R_REFUSED: return "el reflector rechazó el enlace";
    case DSL_R_REMOTE_UNLINK: return "el reflector cerró el enlace";
    }
    return "?";
}

static void emit(dsl* l, dsl_reason r, uint32_t retry) {
    if (!l->ev) return;
    dsl_event e; memset(&e, 0, sizeof e);
    e.kind = 1; e.state = l->state; e.reason = r; e.retry_ms = retry;
    l->ev(l->ctx, &e);
}

static void send_link(dsl* l, uint64_t now) {
    uint8_t b[DSTAR_MAX_PACKET];
    size_t n;
    if (l->cfg.proto == DSTAR_DPLUS && l->dplus_phase == 1) n = dsn_build_dplus_login(l->cfg.mycall, b);
    else n = dsn_build_link(l->cfg.proto, l->cfg.mycall, l->cfg.local_module, l->cfg.reflector, l->cfg.reflector_module, b, sizeof b);
    if (n) l->send(l->ctx, b, n);
    if (!l->link_sent_at) l->link_sent_at = now;
}

static void send_keepalive(dsl* l) {
    uint8_t b[32];
    size_t n = dsn_build_keepalive(l->cfg.proto, l->cfg.mycall, l->cfg.local_module, l->cfg.reflector, l->cfg.reflector_module, b, sizeof b);
    if (n) { l->send(l->ctx, b, n); l->st.keepalives_out++; }
}

static uint32_t jitter(dsl* l, uint32_t ms) {
    l->rng ^= l->rng << 13; l->rng ^= l->rng >> 17; l->rng ^= l->rng << 5;
    int32_t span = (int32_t)(ms / 5u);
    int32_t off = span ? (int32_t)(l->rng % (uint32_t)(2 * span + 1)) - span : 0;
    return (uint32_t)((int32_t)ms + off);
}

static void backoff(dsl* l, dsl_reason r, uint64_t now) {
    l->backoff_ms = l->backoff_ms ? l->backoff_ms * 2 : l->cfg.backoff_min_ms;
    if (l->backoff_ms > l->cfg.backoff_max_ms) l->backoff_ms = l->cfg.backoff_max_ms;
    uint32_t w = jitter(l, l->backoff_ms);
    l->state = DSL_BACKOFF; l->retry_at = now + w; l->tx_allowed = 0; l->dplus_stream_ok = 0;
    emit(l, r, w);
}

static void linking(dsl* l, uint64_t now) {
    l->state = DSL_LINKING; l->attempts = 0; l->dplus_phase = 0; l->link_sent_at = 0; l->dplus_stream_ok = 0;
    send_link(l, now);
    l->next_try = now + l->cfg.link_retry_ms;
    emit(l, DSL_R_NONE, 0);
}

void dsl_start(dsl* l, uint64_t now) { if (!l) return; l->manual_stop = 0; l->backoff_ms = 0; linking(l, now); }

void dsl_stop(dsl* l, uint64_t now) {
    (void)now;
    if (!l) return;
    l->manual_stop = 1; l->tx_allowed = 0;
    if (l->state == DSL_LINKED || l->state == DSL_LINKING) {
        uint8_t b[32];
        size_t n = dsn_build_unlink(l->cfg.proto, l->cfg.mycall, l->cfg.local_module, l->cfg.reflector, l->cfg.reflector_module, b, sizeof b);
        for (int i = 0; i < 2 && n; i++) l->send(l->ctx, b, n);
    }
    l->state = DSL_IDLE;
    emit(l, DSL_R_USER, 0);
}

void dsl_network_restored(dsl* l, uint64_t now) {
    if (!l || l->manual_stop) return;
    if (l->state == DSL_BACKOFF) { l->backoff_ms = 0; linking(l, now); }
}

void dsl_tick(dsl* l, uint64_t now) {
    if (!l) return;
    switch (l->state) {
    case DSL_IDLE: break;
    case DSL_LINKING:
        if (now >= l->next_try) {
            if (++l->attempts >= l->cfg.link_attempts) { backoff(l, DSL_R_NO_REPLY, now); break; }
            send_link(l, now);
            l->next_try = now + l->cfg.link_retry_ms;
        }
        break;
    case DSL_LINKED:
        if (now - l->last_rx >= l->cfg.lost_ms) { l->st.losses++; backoff(l, DSL_R_LINK_LOST, now); break; }
        if (now >= l->next_keepalive) { send_keepalive(l); l->next_keepalive = now + l->cfg.keepalive_ms; }
        break;
    case DSL_BACKOFF:
        if (!l->manual_stop && now >= l->retry_at) linking(l, now);
        break;
    }
}

static void linked(dsl* l, uint64_t now) {
    l->last_rx = now;
    if (l->state != DSL_LINKED) {
        l->state = DSL_LINKED; l->backoff_ms = 0; l->st.links++;
        if (l->link_sent_at && now >= l->link_sent_at) l->st.link_rtt_ms = (uint32_t)(now - l->link_sent_at);
        send_keepalive(l);
        l->next_keepalive = now + l->cfg.keepalive_ms;
        emit(l, DSL_R_NONE, 0);
    }
}

static void refused(dsl* l) {
    l->st.refused++;
    l->state = DSL_IDLE; l->tx_allowed = 0; l->manual_stop = 1;
    emit(l, DSL_R_REFUSED, 0);
}

/* DPlus reflectors send the traffic of every module: keep the streams of the linked one. */
static int dplus_accept(dsl* l, const dsn_packet* p) {
    if (p->type == DSN_HEADER) {
        char want[DSTAR_CALL_LEN + 1];
        dstar_callsign_module(want, l->cfg.reflector, l->cfg.reflector_module);
        if (memcmp(p->header.rpt1, want, 8) == 0 || memcmp(p->header.rpt2, want, 8) == 0) {
            l->dplus_stream[0] = p->stream[0]; l->dplus_stream[1] = p->stream[1]; l->dplus_stream_ok = 1;
            return 1;
        }
        return 0;
    }
    if (l->dplus_stream_ok && p->stream[0] == l->dplus_stream[0] && p->stream[1] == l->dplus_stream[1]) return 1;
    /* Voice of a stream whose header was not seen (late entry, or a reflector that refreshes its client list after the
     * header went out, as xlxd does once per second): accepted as late entry. One link carries one module, so only a
     * reflector that multiplexed several modules into it could pass another module here; the session rebuilds the
     * header from the slow data and shows its RPT2. */
    if (p->type == DSN_VOICE && !p->last) {
        l->dplus_stream[0] = p->stream[0]; l->dplus_stream[1] = p->stream[1]; l->dplus_stream_ok = 1;
        return 1;
    }
    return 0;
}

void dsl_handle(dsl* l, const uint8_t* d, size_t n, uint64_t now) {
    if (!l || l->state == DSL_IDLE) return;
    dsn_packet p;
    switch (dsn_parse(l->cfg.proto, d, n, &p)) {
    case DSN_ACK:
        if (l->state == DSL_LINKING) linked(l, now); else l->last_rx = now;
        break;
    case DSN_NAK:
    case DSN_DPLUS_BUSY:
        if (l->state == DSL_LINKING) refused(l);
        break;
    case DSN_DPLUS_CONNECTED:
        if (l->state == DSL_LINKING && l->dplus_phase == 0) {
            l->dplus_phase = 1;
            send_link(l, now);                          /* login */
            l->next_try = now + l->cfg.link_retry_ms;
        }
        break;
    case DSN_DPLUS_OK:
        if (l->state == DSL_LINKING) linked(l, now);
        break;
    case DSN_KEEPALIVE:
        l->st.keepalives_in++;
        if (l->state == DSL_LINKED) l->last_rx = now;
        break;
    case DSN_UNLINK:
    case DSN_DISCONNECTED:
        if (l->state == DSL_LINKED) { l->st.losses++; backoff(l, DSL_R_REMOTE_UNLINK, now); }
        break;
    case DSN_HEADER:
    case DSN_VOICE:
        if (l->state != DSL_LINKED) { l->st.other_in++; break; }
        l->last_rx = now;
        if (l->cfg.proto == DSTAR_DPLUS && !dplus_accept(l, &p)) { l->st.other_module++; break; }
        l->st.data_in++;
        if (l->ev) { dsl_event e; memset(&e, 0, sizeof e); e.kind = 2; e.state = l->state; e.packet = &p; l->ev(l->ctx, &e); }
        break;
    default:
        l->st.other_in++;
        break;
    }
}

int dsl_send_data(dsl* l, const uint8_t* pkt, size_t n) {
    if (!l || l->state != DSL_LINKED) return -1;
    if (!l->tx_allowed) return -2;
    if (!pkt || n == 0 || n > DSTAR_MAX_PACKET) return -1;
    l->send(l->ctx, pkt, n);
    l->st.data_out++;
    return 0;
}

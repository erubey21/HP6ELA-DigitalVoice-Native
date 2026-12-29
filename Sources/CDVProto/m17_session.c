/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "dvproto/m17_session.h"
#include <string.h>

void m17s_default_config(m17s_config* c) {
    c->conn_retry_ms = 1000; c->conn_attempts = 5; c->keepalive_timeout_ms = 30000;
    c->backoff_min_ms = 2000; c->backoff_max_ms = 60000; c->disc_timeout_ms = 2000;
    c->rx_stream_timeout_ms = 1000; c->tot_ms = 180000; c->auto_reconnect = 1;
}

static void emit(m17s* s, m17s_event* e) { if (s->cb.event) s->cb.event(s->cb.ctx, e); }
static void send(m17s* s, uint64_t now, const uint8_t* b, size_t n) {
    if (n && s->cb.send) { s->cb.send(s->cb.ctx, b, n); s->t_last_send = now; }
}

static void set_state(m17s* s, uint64_t now, m17s_state st, m17s_reason r) {
    s->state = st; s->t_state = now;
    m17s_event e; memset(&e, 0, sizeof e);
    e.kind = M17E_STATE; e.state = st; e.reason = r;
    emit(s, &e);
}

static void rx_finish(m17s* s, m17s_rx_end_reason why) {
    if (!s->rx_active) return;
    m17s_event e; memset(&e, 0, sizeof e);
    e.kind = M17E_RX_END; e.sid = s->rx_sid; e.rx_end = why;
    e.frames = s->rx_frames; e.lost = s->rx_lost; e.duplicates = s->rx_dup; e.late = s->rx_late;
    s->rx_active = 0;
    emit(s, &e);
}

static void send_frame(m17s* s, uint64_t now, const uint8_t* payload, int last) {
    uint8_t b[M17_STREAM_PKT_LEN];
    memcpy(s->tx.payload, payload ? payload : (const uint8_t[M17_PAYLOAD_LEN]){0}, M17_PAYLOAD_LEN);
    uint16_t fn = (uint16_t)(s->tx_frames & M17_FN_MASK);
    s->tx.fn = last ? (uint16_t)(fn | M17_FN_LAST) : fn;
    send(s, now, b, m17_build_stream(b, sizeof b, &s->tx));
    s->tx_frames++;
}

static void tx_finish(m17s* s, uint64_t now, m17s_tx_end_reason why, int send_last, const uint8_t* payload) {
    if (!s->tx_active) return;
    if (send_last) send_frame(s, now, payload, 1);
    m17s_event e; memset(&e, 0, sizeof e);
    e.kind = M17E_TX_END; e.sid = s->tx.sid; e.tx_end = why; e.frames = s->tx_frames;
    s->tx_active = 0;
    emit(s, &e);
}

m17s_status m17s_init(m17s* s, const m17s_config* cfg, const m17s_callbacks* cb,
                      const char* callsign, char module, int listen_only) {
    if (!s || !cb) return M17S_ERR_ARG;
    memset(s, 0, sizeof *s);
    if (cfg) s->cfg = *cfg; else m17s_default_config(&s->cfg);
    s->cb = *cb;
    if (module < 'A' || module > 'Z') return M17S_ERR_ARG;
    if (m17_addr_encode(callsign, s->addr) != M17_ADDR_STANDARD) return M17S_ERR_ARG;
    s->module = module; s->listen_only = listen_only ? 1 : 0; s->state = M17S_IDLE;
    return M17S_OK;
}

static void send_link(m17s* s, uint64_t now) {
    uint8_t b[16];
    send(s, now, b, m17_build_link(b, sizeof b, s->addr, s->module, s->listen_only));
    s->attempts++; s->t_next_retry = now + s->cfg.conn_retry_ms;
}

m17s_status m17s_connect(m17s* s, uint64_t now) {
    if (!s) return M17S_ERR_ARG;
    if (s->state == M17S_LINKED || s->state == M17S_CONNECTING) return M17S_ERR_STATE;
    s->attempts = 0; s->backoff_ms = 0;
    set_state(s, now, M17S_CONNECTING, M17R_USER);
    send_link(s, now);
    return M17S_OK;
}

m17s_status m17s_disconnect(m17s* s, uint64_t now) {
    if (!s) return M17S_ERR_ARG;
    tx_finish(s, now, M17TX_END_DISCONNECT, s->state == M17S_LINKED, NULL);
    rx_finish(s, M17RX_END_LINK);
    if (s->state == M17S_LINKED || s->state == M17S_CONNECTING) {
        uint8_t b[16];
        send(s, now, b, m17_build_disc(b, sizeof b, s->addr));
        set_state(s, now, M17S_DISCONNECTING, M17R_USER);
    } else {
        set_state(s, now, M17S_IDLE, M17R_USER);
    }
    return M17S_OK;
}

static void lose_link(m17s* s, uint64_t now, m17s_reason r) {
    /* Se intenta la trama final aunque el reflector probablemente no responda. */
    tx_finish(s, now, M17TX_END_LINK, 1, NULL);
    rx_finish(s, M17RX_END_LINK);
    if (s->cfg.auto_reconnect) {
        s->backoff_ms = s->backoff_ms ? s->backoff_ms * 2 : s->cfg.backoff_min_ms;
        if (s->backoff_ms > s->cfg.backoff_max_ms) s->backoff_ms = s->cfg.backoff_max_ms;
        s->t_next_retry = now + s->backoff_ms;
        set_state(s, now, M17S_BACKOFF, r);
    } else {
        set_state(s, now, M17S_IDLE, r);
    }
}

static void on_stream(m17s* s, uint64_t now, const m17_stream_frame* f) {
    if (s->state != M17S_LINKED) return;
    if (!memcmp(f->lsd.src, s->addr, M17_ADDR_LEN) && s->tx_active) return;  /* eco propio durante TX */
    uint16_t fn = f->fn & M17_FN_MASK;
    int last = (f->fn & M17_FN_LAST) != 0;
    if (s->rx_active && f->sid != s->rx_sid) rx_finish(s, M17RX_END_SUPERSEDED);
    m17s_event e; memset(&e, 0, sizeof e);
    if (!s->rx_active) {
        s->rx_active = 1; s->rx_sid = f->sid; s->rx_frames = s->rx_lost = s->rx_dup = s->rx_late = 0;
        e.kind = M17E_RX_START; e.sid = f->sid; e.type = m17_type_decode(f->lsd.type);
        m17_addr_decode(f->lsd.src, e.src); m17_addr_decode(f->lsd.dst, e.dst);
        emit(s, &e);
        s->rx_last_fn = (uint16_t)((fn - 1) & M17_FN_MASK);   /* la primera trama observada fija la base */
        s->rx_seen = 0;
        memset(&e, 0, sizeof e);
    }
    s->rx_last_t = now;
    uint16_t delta = (uint16_t)((fn - s->rx_last_fn) & M17_FN_MASK);
    e.sid = f->sid; e.fn = fn; e.payload = f->payload; e.type = m17_type_decode(f->lsd.type);
    if (delta == 0) { s->rx_dup++; if (last) rx_finish(s, M17RX_END_FLAG); return; }
    if (delta > 0x4000u) {                       /* trama anterior a la última vista */
        uint16_t back = (uint16_t)((s->rx_last_fn - fn) & M17_FN_MASK);
        if (back < 32u && !(s->rx_seen & (1u << back))) {
            s->rx_seen |= 1u << back;               /* reordenada: se recupera y se entrega marcada */
            if (s->rx_lost) s->rx_lost--;
            s->rx_late++; s->rx_frames++;
            e.kind = M17E_RX_VOICE; e.late = 1;
            emit(s, &e);
        } else if (back < 32u) {
            s->rx_dup++;
        } else {
            s->rx_late++;                           /* fuera de la ventana: descartada */
        }
        if (last) rx_finish(s, M17RX_END_FLAG);
        return;
    }
    uint32_t lost = (uint32_t)delta - 1u;
    s->rx_seen = (delta >= 32u ? 0u : (s->rx_seen << delta)) | 1u;
    s->rx_lost += lost; s->rx_frames++; s->rx_last_fn = fn;
    e.kind = M17E_RX_VOICE; e.lost = lost;
    emit(s, &e);
    if (last) rx_finish(s, M17RX_END_FLAG);
}

void m17s_input(m17s* s, uint64_t now, const uint8_t* buf, size_t len) {
    if (!s) return;
    m17_packet p;
    if (m17_parse(buf, len, &p) != M17_PARSE_OK) { s->bad_datagrams++; return; }
    switch (p.kind) {
    case M17_PKT_ACKN:
        if (s->state == M17S_CONNECTING) { s->t_keepalive = now; s->backoff_ms = 0; set_state(s, now, M17S_LINKED, M17R_ACKN); }
        break;
    case M17_PKT_NACK:
        if (s->state == M17S_CONNECTING) set_state(s, now, M17S_REFUSED, M17R_NACK);
        break;
    case M17_PKT_PING: case M17_PKT_PONG:
        if (s->state == M17S_LINKED) {
            uint8_t b[16];
            s->t_keepalive = now;
            send(s, now, b, m17_build_pong(b, sizeof b, s->addr));
            m17s_event e; memset(&e, 0, sizeof e); e.kind = M17E_KEEPALIVE; emit(s, &e);
        }
        break;
    case M17_PKT_DISC:
        if (s->state == M17S_LINKED || s->state == M17S_CONNECTING) {
            tx_finish(s, now, M17TX_END_LINK, 0, NULL);
            rx_finish(s, M17RX_END_LINK);
            set_state(s, now, M17S_REFUSED, M17R_DISC_BY_REFLECTOR);
        }
        break;
    case M17_PKT_DISC_ACK:
        if (s->state == M17S_DISCONNECTING) set_state(s, now, M17S_IDLE, M17R_DISC_ACK);
        break;
    case M17_PKT_STREAM:
        on_stream(s, now, &p.stream);
        break;
    default:   /* CONN/LSTN/M17P no se esperan en un cliente */
        break;
    }
}

void m17s_tick(m17s* s, uint64_t now) {
    if (!s) return;
    switch (s->state) {
    case M17S_CONNECTING:
        if (now >= s->t_next_retry) {
            if (s->attempts >= s->cfg.conn_attempts) lose_link(s, now, M17R_NO_ANSWER);
            else send_link(s, now);
        }
        break;
    case M17S_LINKED:
        if (now - s->t_keepalive > s->cfg.keepalive_timeout_ms) { lose_link(s, now, M17R_KEEPALIVE_TIMEOUT); break; }
        if (s->rx_active && now - s->rx_last_t > s->cfg.rx_stream_timeout_ms) rx_finish(s, M17RX_END_TIMEOUT);
        if (s->tx_active && now - s->tx_start_t >= s->cfg.tot_ms) tx_finish(s, now, M17TX_END_TOT, 1, NULL);
        break;
    case M17S_BACKOFF:
        if (now >= s->t_next_retry) {
            s->attempts = 0;
            set_state(s, now, M17S_CONNECTING, M17R_RETRY);
            send_link(s, now);
        }
        break;
    case M17S_DISCONNECTING:
        if (now - s->t_state > s->cfg.disc_timeout_ms) set_state(s, now, M17S_IDLE, M17R_DISC_TIMEOUT);
        break;
    default:
        break;
    }
}

m17s_status m17s_tx_begin(m17s* s, uint64_t now, const char* dst, m17_payload payload, uint16_t sid, int allow_over_rx) {
    if (!s || !dst || sid == 0 || (payload != M17_PAYLOAD_C2_3200 && payload != M17_PAYLOAD_C2_1600)) return M17S_ERR_ARG;
    if (s->state != M17S_LINKED) return M17S_ERR_STATE;
    if (s->listen_only) return M17S_ERR_LISTEN_ONLY;
    if (s->tx_active) return M17S_ERR_TX_BUSY;
    if (s->rx_active && !allow_over_rx) return M17S_ERR_RX_BUSY;
    memset(&s->tx, 0, sizeof s->tx);
    m17_addr_kind k = m17_addr_encode(dst, s->tx.lsd.dst);
    if (k == M17_ADDR_INVALID) return M17S_ERR_ARG;
    memcpy(s->tx.lsd.src, s->addr, M17_ADDR_LEN);
    s->tx.lsd.type = m17_type_voice(payload, 0);
    s->tx.sid = sid;
    s->tx_active = 1; s->tx_start_t = now; s->tx_frames = 0;
    m17s_event e; memset(&e, 0, sizeof e); e.kind = M17E_TX_START; e.sid = sid; emit(s, &e);
    return M17S_OK;
}

m17s_status m17s_tx_frame(m17s* s, uint64_t now, const uint8_t payload[M17_PAYLOAD_LEN]) {
    if (!s || !payload) return M17S_ERR_ARG;
    if (!s->tx_active) return M17S_ERR_NO_TX;
    if (s->state != M17S_LINKED) { tx_finish(s, now, M17TX_END_LINK, 0, NULL); return M17S_ERR_STATE; }
    if (now - s->tx_start_t >= s->cfg.tot_ms) { tx_finish(s, now, M17TX_END_TOT, 1, NULL); return M17S_ERR_TOT; }
    send_frame(s, now, payload, 0);
    return M17S_OK;
}

m17s_status m17s_tx_end(m17s* s, uint64_t now, const uint8_t* payload) {
    if (!s) return M17S_ERR_ARG;
    if (!s->tx_active) return M17S_ERR_NO_TX;
    tx_finish(s, now, M17TX_END_USER, s->state == M17S_LINKED, payload);
    return M17S_OK;
}

const char* m17s_state_text(m17s_state st) {
    static const char* t[] = {"inactivo", "conectando", "enlazado", "reintento programado", "rechazado", "desconectando"};
    return (unsigned)st < 6 ? t[st] : "?";
}
const char* m17s_reason_text(m17s_reason r) {
    static const char* t[] = {"", "usuario", "ACKN", "NACK", "sin respuesta", "sin keepalive", "DISC del reflector",
                              "DISC confirmado", "DISC sin confirmar", "reintento"};
    return (unsigned)r < 10 ? t[r] : "?";
}

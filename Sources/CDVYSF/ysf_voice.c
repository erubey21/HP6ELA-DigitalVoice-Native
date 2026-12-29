/*
 * HP6ELA Digital Voice Native — puente de voz YSF DN y enlace con el reflector (fase E). Véase ysf_voice.h.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include "dvysf/ysf_voice.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "dvcodec/dv_vocoder.h"

static void fieldcpy(char* dst, const char* src) {
    size_t n = src ? strlen(src) : 0;
    if (n > YSF_CALLSIGN_LEN) n = YSF_CALLSIGN_LEN;
    memcpy(dst, src ? src : "", n);
    dst[n] = 0;
}
static void trim_field(char* dst, const uint8_t* src) {   /* campo de 10 bytes de CSD/DCH → texto */
    memcpy(dst, src, YSF_CALLSIGN_LEN);
    dst[YSF_CALLSIGN_LEN] = 0;
    for (int i = 0; i < YSF_CALLSIGN_LEN; i++) if ((unsigned char)dst[i] < 0x20 || (unsigned char)dst[i] >= 0x7F) dst[i] = ' ';
    for (int i = YSF_CALLSIGN_LEN - 1; i >= 0 && dst[i] == ' '; i--) dst[i] = 0;
}

/* ================================================================ RX */
struct ysfv_rx {
    dvv_decoder* dec;           /* AMBE+2 (DN) */
    dvv_decoder* imbe;          /* IMBE (VW), phase F */
    int active;
    int have_counter;
    uint8_t last_counter;
    int post_end;             /* llamada recién cerrada: absorber duplicados/tardíos de su cola */
    ysfv_rx_info cur;
};

ysfv_rx* ysfv_rx_create(void) {
    ysfv_rx* r = calloc(1, sizeof *r);
    if (!r) return NULL;
    r->dec = dvv_decoder_create(DVV_AMBE2450);
    r->imbe = dvv_decoder_create(DVV_IMBE4400);
    if (!r->dec || !r->imbe) { dvv_decoder_free(r->dec); dvv_decoder_free(r->imbe); free(r); return NULL; }
    r->cur.dt = -1; r->cur.dgid = -1;
    return r;
}
void ysfv_rx_free(ysfv_rx* r) { if (r) { dvv_decoder_free(r->dec); dvv_decoder_free(r->imbe); free(r); } }

/* Decoder of the call's current voice mode (concealment continues with the vocoder that produced the audio). */
static dvv_decoder* cur_dec(ysfv_rx* r) { return r->cur.dt == YSF_DT_VOICE_FR ? r->imbe : r->dec; }
static int voice_dt(int dt) { return dt == YSF_DT_VD_MODE2 || dt == YSF_DT_VD_MODE1 || dt == YSF_DT_VOICE_FR; }
int ysfv_rx_active(const ysfv_rx* r) { return r && r->active; }

static void begin_call(ysfv_rx* r, const ysfn_packet* p) {
    memset(&r->cur, 0, sizeof r->cur);
    r->cur.dt = -1; r->cur.dgid = -1;
    r->active = 1;
    r->post_end = 0;
    r->have_counter = 0;
    dvv_decoder_reset(r->dec);
    dvv_decoder_reset(r->imbe);
    fieldcpy(r->cur.src, p->src);
    fieldcpy(r->cur.dst, p->dst);
    fieldcpy(r->cur.gateway, p->gateway);
    r->cur.event = YSFV_EV_START;
}

static void end_call(ysfv_rx* r, int terminated) {
    r->active = 0;
    r->post_end = 1;
    r->cur.active = 0;
    r->cur.terminated = terminated;
    r->cur.event = YSFV_EV_END;
}

int ysfv_rx_packet(ysfv_rx* r, const ysfn_packet* p, int16_t* pcm, ysfv_rx_info* info) {
    if (!r || !p || p->type != YSFN_DATA || !p->frame) { if (info) { *info = r ? r->cur : (ysfv_rx_info){0}; info->event = YSFV_EV_NONE; } return 0; }
    int n = 0;
    const uint8_t* fr = p->frame;
    ysf_fich f;
    int fich_ok = ysf_fich_decode(fr, &f);

    /* Tras el terminador pueden llegar copias o paquetes atrasados de la misma llamada: no abren una llamada nueva. */
    if (!r->active && r->post_end && r->have_counter && !(fich_ok && f.fi == YSF_FI_HEADER) &&
        strncmp(p->src, r->cur.src, YSF_CALLSIGN_LEN) == 0) {
        int d = ((int)p->counter - (int)r->last_counter + 128) % 128;
        if (d == 0 || d > 64) {
            r->cur.duplicates++;
            if (info) { *info = r->cur; info->event = YSFV_EV_NONE; }
            return 0;
        }
    }

    /* Un terminador suelto (sin llamada en curso) no abre una llamada vacía. */
    if (!r->active && fich_ok && f.fi == YSF_FI_TERMINATOR) {
        if (info) { *info = r->cur; info->event = YSFV_EV_NONE; }
        return 0;
    }

    /* Llamada nueva: cabecera, o primer paquete, o cambio de origen en la red. */
    int newcall = !r->active || (fich_ok && f.fi == YSF_FI_HEADER && r->cur.frames > 0) ||
                  (p->src[0] && strncmp(p->src, r->cur.src, YSF_CALLSIGN_LEN) != 0);
    if (newcall) {
        if (r->active) { /* la anterior queda cerrada sin terminador */ r->active = 0; }
        begin_call(r, p);
    } else {
        r->cur.event = YSFV_EV_NONE;
    }

    /* Contador de 7 bits: pérdidas, duplicados y tardíos. */
    if (r->have_counter) {
        int d = ((int)p->counter - (int)r->last_counter + 128) % 128;
        if (d == 0 || d > 64) {                         /* repetido o anterior: descartar */
            r->cur.duplicates++;
            if (info) { *info = r->cur; }
            return n * YSFV_FRAME_SAMPLES;
        }
        int miss = d - 1;
        if (miss > 0) {
            r->cur.lost += (uint32_t)miss;
            if (miss > YSFV_MAX_LOST) miss = YSFV_MAX_LOST;
            for (int m = 0; m < miss * YSF_VCH_PER_FRAME; m++) {
                dvv_conceal(cur_dec(r), pcm + n * YSFV_FRAME_SAMPLES, NULL);
                n++; r->cur.concealed++;
            }
        }
    }
    r->have_counter = 1;
    r->last_counter = p->counter;

    if (!fich_ok) {
        r->cur.fich_invalid++;
        /* Sin FICH no se sabe el tipo de trama: si la llamada ya es DN, se oculta la trama (5 × 20 ms). */
        if (voice_dt(r->cur.dt)) {
            for (int m = 0; m < YSF_VCH_PER_FRAME; m++) { dvv_conceal(cur_dec(r), pcm + n * YSFV_FRAME_SAMPLES, NULL); n++; r->cur.concealed++; }
        }
    } else {
        r->cur.dgid = f.sq;
        if (f.fi == YSF_FI_HEADER || f.fi == YSF_FI_TERMINATOR) {
            uint8_t c1[20], c2[20];
            int v = ysf_csd_decode(fr, c1, c2);
            if ((v & 1) && !r->cur.src[0]) trim_field(r->cur.src, c1 + 10);
            if ((v & 1) && !r->cur.dst[0]) trim_field(r->cur.dst, c1);
        } else if (f.fi == YSF_FI_COMMUNICATIONS) {
            r->cur.dt = f.dt;
            if (f.dt == YSF_DT_VD_MODE2) {
                if (f.fn == 1 && !r->cur.src[0]) { uint8_t d[10]; if (ysf_vd2_dch_decode(fr, d)) trim_field(r->cur.src, d); }
                for (int i = 0; i < YSF_VCH_PER_FRAME; i++) {
                    uint8_t fec[YSF_AMBE_FEC_BYTES];
                    int fixed = ysf_vd2_vch_get(fr, i, fec);
                    if (fixed > 0) r->cur.fixed_triplets += (uint32_t)fixed;
                    dvv_decode_fec(r->dec, fec, pcm + n * YSFV_FRAME_SAMPLES, NULL);
                    n++; r->cur.frames++;
                }
            } else if (f.dt == YSF_DT_VD_MODE1) {
                for (int i = 0; i < YSF_VCH_PER_FRAME; i++) {
                    uint8_t fec[YSF_AMBE_FEC_BYTES];
                    ysf_vd1_vch_get(fr, i, fec);
                    dvv_decode_fec(r->dec, fec, pcm + n * YSFV_FRAME_SAMPLES, NULL);
                    n++; r->cur.frames++;
                }
            } else if (f.dt == YSF_DT_VOICE_FR) {
                /* Phase F: VW (IMBE 7200x4400). FN 0 / FT 1 carries voice only in VCH 3..4 (MMDVMHost, YSF2DMR). */
                for (int i = ysf_vw_first_vch(&f); i < YSF_VCH_PER_FRAME; i++) {
                    uint8_t fec[YSF_IMBE_FEC_BYTES];
                    ysf_vw_vch_get(fr, i, fec);
                    dvv_decode_fec(r->imbe, fec, pcm + n * YSFV_FRAME_SAMPLES, NULL);
                    n++; r->cur.frames++; r->cur.vw_frames++;
                }
            } else {
                r->cur.unsupported++;     /* datos FR: no son voz */
            }
        }
    }
    r->cur.active = 1;
    int ending = p->end || (fich_ok && f.fi == YSF_FI_TERMINATOR);
    if (ending) end_call(r, 1);
    if (info) *info = r->cur;
    return n * YSFV_FRAME_SAMPLES;   /* muestras */
}

int ysfv_rx_idle(ysfv_rx* r, uint32_t ms_since_last_packet, uint32_t timeout_ms, ysfv_rx_info* info) {
    if (!r) return 0;
    if (!r->active) { if (ms_since_last_packet >= YSFV_POST_END_MS) r->post_end = 0; return 0; }
    if (ms_since_last_packet < timeout_ms) return 0;
    end_call(r, 0);
    if (info) *info = r->cur;
    return 1;
}

/* ================================================================ TX */
struct ysfv_tx {
    dvv_encoder* enc;           /* AMBE+2 (DN) */
    dvv_encoder* imbe;          /* IMBE (VW), phase F */
    int vw;                     /* 1: Voice FR («VW») for this transmission */
    char gw[YSF_CALLSIGN_LEN + 1], src[YSF_CALLSIGN_LEN + 1], dst[YSF_CALLSIGN_LEN + 1];
    uint8_t dgid;
    uint8_t counter;
    uint32_t comm;            /* tramas de comunicaciones enviadas (para FN) */
    uint8_t fec[YSF_VCH_PER_FRAME][YSF_IMBE_FEC_BYTES];   /* DN uses the first 9 bytes */
    int nf;
    int on;
    uint32_t packets, frames;
};

ysfv_tx* ysfv_tx_create(void) {
    ysfv_tx* t = calloc(1, sizeof *t);
    if (!t) return NULL;
    t->enc = dvv_encoder_create(DVV_AMBE2450);
    t->imbe = dvv_encoder_create(DVV_IMBE4400);
    if (!t->enc || !t->imbe) { dvv_encoder_free(t->enc); dvv_encoder_free(t->imbe); free(t); return NULL; }
    return t;
}
void ysfv_tx_free(ysfv_tx* t) { if (t) { dvv_encoder_free(t->enc); dvv_encoder_free(t->imbe); free(t); } }
void ysfv_tx_set_vw(ysfv_tx* t, int vw) { if (t && !t->on) t->vw = vw ? 1 : 0; }
int ysfv_tx_is_vw(const ysfv_tx* t) { return t ? t->vw : 0; }
uint32_t ysfv_tx_packets(const ysfv_tx* t) { return t ? t->packets : 0; }
uint32_t ysfv_tx_frames(const ysfv_tx* t) { return t ? t->frames : 0; }

static void csd_fields(const ysfv_tx* t, uint8_t csd1[20], uint8_t csd2[20]) {
    ysf_callsign_field(csd1, "**********");          /* destino: todos (llamada de grupo) */
    ysf_callsign_field(csd1 + 10, t->src);
    memset(csd2, ' ', 20);                            /* bajada / subida: sin repetidor */
}

static void header_like(ysfv_tx* t, uint8_t fi, int end, uint8_t out[YSFD_BYTES]) {
    uint8_t fr[YSF_FRAME_BYTES] = {0};
    ysf_sync_put(fr);
    ysf_fich fich;
    ysf_fich_default_dn(&fich, fi, 0, t->dgid);
    if (t->vw) fich.dt = YSF_DT_VOICE_FR;
    ysf_fich_encode(&fich, fr);
    uint8_t c1[20], c2[20];
    csd_fields(t, c1, c2);
    ysf_csd_encode(fr, c1, c2);
    ysfn_build_data(out, t->gw, t->src, t->dst, t->counter, end, fr);
    t->counter = (uint8_t)((t->counter + 1) & 0x7F);
    t->packets++;
}

void ysfv_tx_start(ysfv_tx* t, const char* gateway, const char* src, const char* dst, uint8_t dgid, uint8_t out[YSFD_BYTES]) {
    if (!t) return;
    dvv_encoder_reset(t->enc);
    dvv_encoder_reset(t->imbe);
    fieldcpy(t->gw, gateway);
    fieldcpy(t->src, src);
    fieldcpy(t->dst, (dst && dst[0]) ? dst : "ALL");
    t->dgid = dgid & 0x7F;
    t->counter = 0; t->comm = 0; t->nf = 0; t->packets = 0; t->frames = 0; t->on = 1;
    header_like(t, YSF_FI_HEADER, 0, out);
}

static void comm_packet(ysfv_tx* t, uint8_t out[YSFD_BYTES]) {
    uint8_t fr[YSF_FRAME_BYTES] = {0};
    ysf_sync_put(fr);
    uint8_t fn = (uint8_t)(t->comm % 7u);
    ysf_fich fich;
    ysf_fich_default_dn(&fich, YSF_FI_COMMUNICATIONS, fn, t->dgid);
    if (t->vw) {                                    /* VW: FT 6, five IMBE VCHs, no DCH (DroidStar, MMDVMHost) */
        fich.dt = YSF_DT_VOICE_FR;
        ysf_fich_encode(&fich, fr);
        for (int i = 0; i < YSF_VCH_PER_FRAME; i++) ysf_vw_vch_put(fr, i, t->fec[i]);
        ysfn_build_data(out, t->gw, t->src, t->dst, t->counter, 0, fr);
        t->counter = (uint8_t)((t->counter + 1) & 0x7F);
        t->comm++; t->packets++; t->nf = 0;
        return;
    }
    ysf_fich_encode(&fich, fr);
    uint8_t dch[10];
    switch (fn) {
    case 0: ysf_callsign_field(dch, "**********"); break;   /* destino */
    case 1: ysf_callsign_field(dch, t->src); break;          /* origen */
    default: memset(dch, ' ', 10); break;                    /* bajada, subida, Rem: vacíos */
    }
    ysf_vd2_dch_encode(fr, dch);
    for (int i = 0; i < YSF_VCH_PER_FRAME; i++) ysf_vd2_vch_put(fr, i, t->fec[i]);
    ysfn_build_data(out, t->gw, t->src, t->dst, t->counter, 0, fr);
    t->counter = (uint8_t)((t->counter + 1) & 0x7F);
    t->comm++;
    t->packets++;
    t->nf = 0;
}

int ysfv_tx_pcm(ysfv_tx* t, const int16_t pcm[YSFV_FRAME_SAMPLES], uint8_t out[YSFD_BYTES]) {
    if (!t || !t->on || !pcm) return 0;
    if (dvv_encode(t->vw ? t->imbe : t->enc, pcm, NULL, t->fec[t->nf]) != 0) return 0;
    t->frames++;
    if (++t->nf < YSF_VCH_PER_FRAME) return 0;
    comm_packet(t, out);
    return 1;
}

int ysfv_tx_finish(ysfv_tx* t, uint8_t* out) {
    if (!t || !t->on) return 0;
    int k = 0;
    if (t->nf > 0) {
        static const int16_t silence[YSFV_FRAME_SAMPLES] = {0};
        while (t->nf < YSF_VCH_PER_FRAME) { if (dvv_encode(t->vw ? t->imbe : t->enc, silence, NULL, t->fec[t->nf]) != 0) memset(t->fec[t->nf], 0, YSF_IMBE_FEC_BYTES); t->nf++; }
        comm_packet(t, out + YSFD_BYTES * k++);
    }
    header_like(t, YSF_FI_TERMINATOR, 1, out + YSFD_BYTES * k++);
    t->on = 0;
    return k;
}

/* ================================================================ enlace con el reflector */
struct ysfl {
    ysfl_config cfg;
    ysfl_send_fn send;
    ysfl_event_fn ev;
    void* ctx;
    ysfl_state state;
    uint64_t next_poll, last_reply, poll_sent_at, retry_at;
    uint32_t attempts, backoff_ms, rng;
    int tx_allowed, manual_stop;
    char reflector[YSF_CALLSIGN_LEN + 1];
    ysfl_stats st;
    uint8_t fcs_counter;            /* FCS → YSFD counter byte (+2 per frame, reset after 1 s without data) */
    uint64_t fcs_last_data;
};

void ysfl_config_init(ysfl_config* c, const char* callsign) {
    memset(c, 0, sizeof *c);
    fieldcpy(c->callsign, callsign);
    c->link_poll_ms = 1000; c->link_attempts = 10; c->poll_ms = 5000; c->lost_ms = 30000;
    c->backoff_min_ms = 2000; c->backoff_max_ms = 60000;
}

int ysfl_config_init_fcs(ysfl_config* c, const char* callsign, const char* room) {
    ysfl_config_init(c, callsign);
    c->fcs = 1;
    c->link_poll_ms = 800; c->poll_ms = 800; c->link_attempts = 12;
    snprintf(c->software, sizeof c->software, "%s", "HP6ELA-DVN");
    return fcs_room_normalize(room, c->room);
}

const char* ysfl_state_name(ysfl_state s) {
    switch (s) { case YSFL_IDLE: return "IDLE"; case YSFL_LINKING: return "LINKING"; case YSFL_LINKED: return "LINKED"; case YSFL_BACKOFF: return "BACKOFF"; }
    return "?";
}
const char* ysfl_reason_name(ysfl_reason r) {
    switch (r) {
    case YSFL_R_NONE: return "";
    case YSFL_R_USER: return "desconexión manual";
    case YSFL_R_NO_REPLY: return "el reflector no responde";
    case YSFL_R_LINK_LOST: return "enlace perdido (sin respuesta al sondeo)";
    case YSFL_R_NETWORK: return "red restablecida";
    case YSFL_R_UNLINKED_BY_REFLECTOR: return "desconectado por el reflector";
    }
    return "?";
}

ysfl* ysfl_create(const ysfl_config* c, ysfl_send_fn send, ysfl_event_fn ev, void* ctx) {
    if (!c || !send || !c->callsign[0] || !c->poll_ms || !c->link_poll_ms || c->lost_ms <= c->poll_ms || !c->backoff_min_ms ||
        c->backoff_max_ms < c->backoff_min_ms) return NULL;
    if (c->fcs) { char r[FCS_ROOM_LEN + 1]; if (!fcs_room_normalize(c->room, r)) return NULL; }
    ysfl* l = calloc(1, sizeof *l);
    if (!l) return NULL;
    l->cfg = *c; l->send = send; l->ev = ev; l->ctx = ctx; l->rng = 0x9E3779B9u;
    return l;
}
void ysfl_free(ysfl* l) { free(l); }
ysfl_state ysfl_get_state(const ysfl* l) { return l ? l->state : YSFL_IDLE; }
void ysfl_set_tx_allowed(ysfl* l, int a) { if (l) l->tx_allowed = a ? 1 : 0; }
void ysfl_get_stats(const ysfl* l, ysfl_stats* s) { if (l && s) *s = l->st; }

static void emit_state(ysfl* l, ysfl_reason r, uint32_t retry) {
    if (!l->ev) return;
    ysfl_event e; memset(&e, 0, sizeof e);
    e.kind = 1; e.state = l->state; e.reason = r; e.retry_ms = retry;
    memcpy(e.reflector, l->reflector, sizeof e.reflector);
    l->ev(l->ctx, &e);
}
static void send_fcs_info(ysfl* l) {        /* FCS: station info after the server confirms (CFCSNetwork::writeInfo) */
    uint8_t b[FCS_INFO_BYTES];
    fcsn_build_info(b, l->cfg.rx_hz, l->cfg.tx_hz, l->cfg.locator, l->cfg.software, l->cfg.id);
    l->send(l->ctx, b, sizeof b);
    l->st.options_out++;
}
static void send_options(ysfl* l) {        /* like YSFGateway: after each poll and once when linked */
    if (l->cfg.fcs || !l->cfg.options[0]) return;
    uint8_t o[YSFO_BYTES];
    ysfn_build_options(o, l->cfg.callsign, l->cfg.options);
    l->send(l->ctx, o, sizeof o);
    l->st.options_out++;
}
static void poll(ysfl* l, uint64_t now) {
    if (l->cfg.fcs) {
        uint8_t f[FCS_PING_BYTES];
        fcsn_build_ping(f, l->cfg.callsign, l->cfg.room);
        l->send(l->ctx, f, sizeof f);
    } else {
        uint8_t b[YSFP_BYTES];
        ysfn_build_poll(b, l->cfg.callsign);
        l->send(l->ctx, b, sizeof b);
    }
    l->st.polls++;
    l->poll_sent_at = now;
    send_options(l);
}
static uint32_t jitter(ysfl* l, uint32_t ms) {   /* ±20 % (xorshift) para no sincronizar reconexiones */
    l->rng ^= l->rng << 13; l->rng ^= l->rng >> 17; l->rng ^= l->rng << 5;
    int32_t span = (int32_t)(ms / 5u);
    int32_t off = span ? (int32_t)(l->rng % (uint32_t)(2 * span + 1)) - span : 0;
    return (uint32_t)((int32_t)ms + off);
}
static void go_backoff(ysfl* l, ysfl_reason r, uint64_t now) {
    l->backoff_ms = l->backoff_ms ? l->backoff_ms * 2 : l->cfg.backoff_min_ms;
    if (l->backoff_ms > l->cfg.backoff_max_ms) l->backoff_ms = l->cfg.backoff_max_ms;
    uint32_t w = jitter(l, l->backoff_ms);
    l->state = YSFL_BACKOFF;
    l->retry_at = now + w;
    l->tx_allowed = 0;               /* una reconexión nunca transmite */
    emit_state(l, r, w);
}
static void begin_linking(ysfl* l, uint64_t now) {
    l->state = YSFL_LINKING;
    l->attempts = 0;
    l->reflector[0] = 0;
    poll(l, now);
    l->next_poll = now + l->cfg.link_poll_ms;
    emit_state(l, YSFL_R_NONE, 0);
}

void ysfl_start(ysfl* l, uint64_t now) {
    if (!l) return;
    l->manual_stop = 0; l->backoff_ms = 0;
    begin_linking(l, now);
}

void ysfl_stop(ysfl* l, uint64_t now) {
    (void)now;
    if (!l) return;
    l->manual_stop = 1;
    l->tx_allowed = 0;
    if (l->cfg.fcs) {
        if (l->state == YSFL_LINKED) {                 /* CFCSNetwork::writeUnlink: only when linked, three times */
            uint8_t c[FCS_CLOSE_BYTES];
            fcsn_build_close(c);
            for (int i = 0; i < 3; i++) l->send(l->ctx, c, sizeof c);
        }
    } else if (l->state == YSFL_LINKED || l->state == YSFL_LINKING) {
        uint8_t b[YSFP_BYTES];
        ysfn_build_unlink(b, l->cfg.callsign);
        for (int i = 0; i < 3; i++) l->send(l->ctx, b, sizeof b);   /* como YSFGateway: tres veces */
    }
    l->state = YSFL_IDLE;
    emit_state(l, YSFL_R_USER, 0);
}

void ysfl_network_restored(ysfl* l, uint64_t now) {
    if (!l || l->manual_stop) return;
    if (l->state == YSFL_BACKOFF) { l->backoff_ms = 0; begin_linking(l, now); }
}

void ysfl_tick(ysfl* l, uint64_t now) {
    if (!l) return;
    switch (l->state) {
    case YSFL_IDLE: break;
    case YSFL_LINKING:
        if (now >= l->next_poll) {
            if (++l->attempts >= l->cfg.link_attempts) { go_backoff(l, YSFL_R_NO_REPLY, now); break; }
            poll(l, now);
            l->next_poll = now + l->cfg.link_poll_ms;
        }
        break;
    case YSFL_LINKED:
        if (now - l->last_reply >= l->cfg.lost_ms) { l->st.losses++; go_backoff(l, YSFL_R_LINK_LOST, now); break; }
        if (now >= l->next_poll) { poll(l, now); l->next_poll = now + l->cfg.poll_ms; }
        break;
    case YSFL_BACKOFF:
        if (!l->manual_stop && now >= l->retry_at) begin_linking(l, now);
        break;
    }
}

static void fcs_linked(ysfl* l, uint64_t now) {
    fcs_room_print(l->cfg.room, l->reflector);
    l->state = YSFL_LINKED;
    l->backoff_ms = 0;
    l->st.links++;
    l->next_poll = now + l->cfg.poll_ms;
    emit_state(l, YSFL_R_NONE, 0);
}
static void fcs_handle(ysfl* l, const uint8_t* d, size_t n, uint64_t now) {
    if (n == 7 || n == 10) {                           /* server replies (CFCSNetwork::clock) */
        l->st.replies++;
        l->last_reply = now;
        if (l->poll_sent_at && now >= l->poll_sent_at) l->st.rtt_ms = (uint32_t)(now - l->poll_sent_at);
        if (n == 7) {                                  /* links and asks for the station info, also when linked */
            if (l->state != YSFL_LINKED) fcs_linked(l, now);
            send_fcs_info(l);
        } else if (l->state == YSFL_LINKING || l->state == YSFL_BACKOFF) {
            fcs_linked(l, now);
            send_fcs_info(l);
        }
        return;
    }
    if (n == FCS_DATA_BYTES) {
        if (l->state != YSFL_LINKED) return;
        if (l->fcs_last_data && now - l->fcs_last_data >= 1000) l->fcs_counter = 0;   /* m_resetTimer (1 s) */
        l->fcs_last_data = now;
        uint8_t y[YSFD_BYTES];
        fcsn_ysfd_from_data(y, d, l->cfg.room, l->fcs_counter);
        l->fcs_counter = (uint8_t)(l->fcs_counter + 2);
        ysfn_packet p;
        if (ysfn_parse(y, sizeof y, &p) != YSFN_DATA) return;
        l->st.data_in++;
        l->last_reply = now;
        if (l->ev) { ysfl_event e; memset(&e, 0, sizeof e); e.kind = 2; e.state = l->state; e.packet = &p; l->ev(l->ctx, &e); }
        return;
    }
    l->st.other_in++;
}

void ysfl_handle(ysfl* l, const uint8_t* d, size_t n, uint64_t now) {
    if (!l || l->state == YSFL_IDLE) return;
    if (l->cfg.fcs) { if (d) fcs_handle(l, d, n, now); return; }
    ysfn_packet p;
    ysfn_type t = ysfn_parse(d, n, &p);
    switch (t) {
    case YSFN_POLL:
        l->st.replies++;
        l->last_reply = now;
        if (l->poll_sent_at && now >= l->poll_sent_at) l->st.rtt_ms = (uint32_t)(now - l->poll_sent_at);
        if (l->state != YSFL_LINKED) {
            memcpy(l->reflector, p.gateway, sizeof l->reflector);
            l->state = YSFL_LINKED;
            l->backoff_ms = 0;
            l->st.links++;
            l->next_poll = now + l->cfg.poll_ms;
            send_options(l);
            emit_state(l, YSFL_R_NONE, 0);
        }
        break;
    case YSFN_DATA:
        if (l->state != YSFL_LINKED) break;     /* solo con el enlace confirmado */
        l->st.data_in++;
        l->last_reply = now;
        if (l->ev) { ysfl_event e; memset(&e, 0, sizeof e); e.kind = 2; e.state = l->state; e.packet = &p; l->ev(l->ctx, &e); }
        break;
    case YSFN_UNLINK:
        if (l->state == YSFL_LINKED) go_backoff(l, YSFL_R_UNLINKED_BY_REFLECTOR, now);
        break;
    case YSFN_STATUS: case YSFN_INFO: case YSFN_OPTIONS:
        l->st.other_in++;
        break;
    default: break;
    }
}

int ysfl_send_data(ysfl* l, const uint8_t pkt[YSFD_BYTES]) {
    if (!l || l->state != YSFL_LINKED) return -1;
    if (!l->tx_allowed) return -2;
    if (l->cfg.fcs) {
        uint8_t f[FCS_DATA_BYTES];
        fcsn_data_from_ysfd(f, pkt, l->cfg.room);
        l->send(l->ctx, f, sizeof f);
        l->st.data_out++;
        return 0;
    }
    l->send(l->ctx, pkt, YSFD_BYTES);
    l->st.data_out++;
    return 0;
}

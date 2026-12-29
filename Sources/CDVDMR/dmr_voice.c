/* SPDX-License-Identifier: GPL-3.0-or-later
 * Voz DMR por flujo sobre el motor de producción (véase dmr_voice.h). */
#include "dvdmr/dmr_voice.h"
#include "dvcodec/dv_vocoder.h"
#include <stdlib.h>
#include <string.h>

struct dmrv_rx {
    dvv_decoder* dec; dmr_rx_track track; int active; uint32_t idle_ms;
    uint8_t frags[4][4]; int have; dmrv_rx_info cur;
};
dmrv_rx* dmrv_rx_create(void) {
    dmrv_rx* r = calloc(1, sizeof *r);
    if (!r) return NULL;
    r->dec = dvv_decoder_create(DVV_AMBE2450);
    if (!r->dec) { free(r); return NULL; }
    return r;
}
void dmrv_rx_free(dmrv_rx* r) { if (r) { dvv_decoder_free(r->dec); free(r); } }
int dmrv_rx_active(const dmrv_rx* r) { return r && r->active; }

static void sync_stats(dmrv_rx* r) {
    r->cur.lost = r->track.lost; r->cur.duplicates = r->track.duplicates; r->cur.late = r->track.late;
    const dvv_stats* s = dvv_decoder_stats(r->dec); r->cur.fec_errors = (uint32_t)s->fec_errors;
}
static void begin(dmrv_rx* r, const dmrd_packet* p, dmrv_rx_info* info) {
    memset(&r->cur, 0, sizeof r->cur);
    r->active = 1; r->have = 0; r->idle_ms = 0;
    dvv_decoder_reset(r->dec);
    r->cur.event = DMRV_EV_START; r->cur.src = p->src; r->cur.dst = p->dst; r->cur.stream = p->stream;
    r->cur.slot = p->slot; r->cur.private_call = p->private_call; r->cur.lc_source = DMRV_LC_DMRD;
    if (info) *info = r->cur;
}
static void take_lc(dmrv_rx* r, const uint8_t lc9[9], int from) {
    dmr_lc lc; dmr_lc_unpack(lc9, &lc);
    if (r->cur.lc_source == DMRV_LC_DMRD || from == DMRV_LC_HEADER) {
        r->cur.src = lc.src; r->cur.dst = lc.dst; r->cur.private_call = lc.flco == DMR_FLCO_PRIVATE; r->cur.lc_source = from;
    }
}

int dmrv_rx_packet(dmrv_rx* r, const dmrd_packet* p, int16_t* pcm, dmrv_rx_info* info) {
    if (!r || !p || !pcm) return 0;
    if (info) memset(info, 0, sizeof *info);
    int fresh = !r->active || r->cur.stream != p->stream;
    if (fresh) {
        if (p->frame_type == DMRD_FT_DATA_SYNC && p->dtype_or_n == DMR_DT_TERMINATOR_WITH_LC) return 0;  /* terminador huérfano */
        begin(r, p, info);
    }
    int miss = dmr_rx_track_packet(&r->track, p->stream, p->seq);
    if (miss < 0) { sync_stats(r); if (info) { int ev = info->event; *info = r->cur; info->event = ev; } return 0; }
    r->idle_ms = 0;
    int n = 0;
    for (int m = 0; m < miss * 3 && n < DMRV_MAX_FRAMES - 3; m++) { dvv_conceal(r->dec, pcm + n * DMRV_FRAME_SAMPLES, NULL); n++; r->cur.concealed++; }
    if (p->frame_type == DMRD_FT_DATA_SYNC) {
        uint8_t lc9[9]; int dt; uint8_t cc; int corr;
        if (dmr_lc_decode_full(p->burst, lc9, &dt, &cc, &corr) == 0)
            take_lc(r, lc9, dt == DMR_DT_TERMINATOR_WITH_LC ? DMRV_LC_TERMINATOR : DMRV_LC_HEADER);
        if (p->dtype_or_n == DMR_DT_TERMINATOR_WITH_LC) {
            sync_stats(r);
            r->cur.event = DMRV_EV_END; r->cur.terminated = 1; r->active = 0;
            if (info) *info = r->cur;
            r->track.active = 0;
            return n;
        }
    } else {
        uint8_t fec[3][9]; dmr_burst_parse_voice(p->burst, fec);
        for (int f = 0; f < 3; f++) { dvv_decode_fec(r->dec, fec[f], pcm + n * DMRV_FRAME_SAMPLES, NULL); n++; r->cur.frames++; }
        int k = p->frame_type == DMRD_FT_VOICE_SYNC ? 0 : p->dtype_or_n;
        if (k == 1) r->have = 0;
        if (k >= 1 && k <= 4) { dmr_burst_get_embedded(p->burst, r->frags[k - 1]); r->have |= 1 << (k - 1); }
        if (k == 4 && r->have == 0xF) {
            uint8_t lc9[9];
            if (dmr_emb_lc_decode(r->frags, lc9) == 0) {
                int before = r->cur.lc_source;
                take_lc(r, lc9, DMRV_LC_EMBEDDED);
                if (before == DMRV_LC_DMRD && info && info->event == DMRV_EV_NONE) { sync_stats(r); *info = r->cur; info->event = DMRV_EV_UPDATE; }
            }
            r->have = 0;
        }
    }
    sync_stats(r);
    if (info) { int ev = info->event; *info = r->cur; info->event = ev; }   /* estado vigente del flujo en cada paquete */
    return n;
}

int dmrv_rx_idle(dmrv_rx* r, uint32_t idle_ms, dmrv_rx_info* info) {
    if (!r || !r->active) return 0;
    r->idle_ms += idle_ms;
    if (r->idle_ms < 360) return 0;      /* 6 ráfagas sin paquetes: fin de llamada sin terminador */
    sync_stats(r);
    r->cur.event = DMRV_EV_END; r->cur.terminated = 0; r->active = 0; r->track.active = 0;
    if (info) *info = r->cur;
    return 1;
}

struct dmrv_tx { dvv_encoder* enc; dmr_tx_stream st; uint8_t fec[3][9]; int nf; int on; };
dmrv_tx* dmrv_tx_create(void) {
    dmrv_tx* t = calloc(1, sizeof *t);
    if (!t) return NULL;
    t->enc = dvv_encoder_create(DVV_AMBE2450);
    if (!t->enc) { free(t); return NULL; }
    return t;
}
void dmrv_tx_free(dmrv_tx* t) { if (t) { dvv_encoder_free(t->enc); free(t); } }
size_t dmrv_tx_start(dmrv_tx* t, uint32_t src, uint32_t dst, int priv, int slot, uint8_t cc, uint32_t rep, uint32_t stream, uint8_t out[DMRD_BYTES]) {
    if (!t) return 0;
    dmr_lc lc = {(uint8_t)(priv ? DMR_FLCO_PRIVATE : DMR_FLCO_GROUP), 0, 0, dst & 0xFFFFFF, src & 0xFFFFFF};
    dvv_encoder_reset(t->enc);
    dmr_tx_begin(&t->st, &lc, cc, slot, rep, stream);
    t->nf = 0; t->on = 1;
    return dmr_tx_header(&t->st, out);
}
size_t dmrv_tx_pcm(dmrv_tx* t, const int16_t pcm[DMRV_FRAME_SAMPLES], uint8_t out[DMRD_BYTES]) {
    if (!t || !t->on || !pcm) return 0;
    if (dvv_encode(t->enc, pcm, NULL, t->fec[t->nf]) != 0) return 0;
    if (++t->nf < 3) return 0;
    t->nf = 0;
    return dmr_tx_voice(&t->st, t->fec, out);
}
int dmrv_tx_finish(dmrv_tx* t, uint8_t out[2 * DMRD_BYTES]) {
    if (!t || !t->on) return 0;
    int k = 0;
    if (t->nf > 0) {
        int16_t z[DMRV_FRAME_SAMPLES]; memset(z, 0, sizeof z);
        while (t->nf > 0 && k == 0) { if (dmrv_tx_pcm(t, z, out) == DMRD_BYTES) k = 1; }
    }
    dmr_tx_terminator(&t->st, out + k * DMRD_BYTES);
    t->on = 0;
    return k + 1;
}
uint32_t dmrv_tx_bursts(const dmrv_tx* t) { return t ? t->st.bursts : 0; }

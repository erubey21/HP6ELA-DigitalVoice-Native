/*
 * HP6ELA Digital Voice Native — P25 phase 1: voice bridge (network ↔ PCM) and reflector link (phase F).
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Voice: one IMBE frame (20 ms) per network record, decoded with the phase C engine (dv_vocoder DVV_IMBE4400).
 * The network has no sequence number: continuity follows the superframe position (0..17). A repeated position is
 * a duplicate; a jump of k positions means k − 1 lost records, concealed up to P25V_MAX_LOST frames. A late record
 * cannot be told apart from a multiple loss (protocol limitation, documented).
 * Each rx/tx object owns its own vocoder context (one stream, one talker).
 *
 * Link: like P25Gateway — three polls (0xF0 + callsign) when linking, one every 5 s once linked; linked when the
 * reflector echoes our poll or sends voice; three unlinks (0xF1) when disconnecting. TX must be enabled explicitly
 * (p25l_set_tx_allowed); a reconnection disables it.
 */
#ifndef DVP25_P25_VOICE_H
#define DVP25_P25_VOICE_H
#include "dvp25/p25.h"
#ifdef __cplusplus
extern "C" {
#endif

#define P25V_FRAME_SAMPLES  160
#define P25V_MAX_LOST       9                                         /* half a superframe */
#define P25V_MAX_SAMPLES    ((P25V_MAX_LOST + 1) * P25V_FRAME_SAMPLES)
#define P25V_POST_END_MS    1000

/* ------------------------------------------------------------------ RX */
typedef enum { P25V_EV_NONE = 0, P25V_EV_START, P25V_EV_END } p25v_event;

typedef struct {
    p25v_event event;
    int active, terminated;
    uint32_t src, dst;          /* 0 until the 0x66 / 0x65 record arrives */
    int encrypted;              /* encrypted (see p25v_is_encrypted): audio muted */
    int has_alg;                /* an LDU2 0x70 record arrived */
    uint8_t algid;              /* last ALGID seen */
    uint16_t kid;               /* last key ID seen */
    int ess_unset;              /* ALGID 00, KID 0 and MI all zero: encryption sync not filled in (treated as clear) */
    uint32_t frames;            /* 20 ms frames decoded */
    uint32_t concealed;         /* frames concealed for lost records */
    uint32_t lost;              /* records lost (estimated) */
    uint32_t duplicates;
} p25v_rx_info;

/* 0.7.0: a stream is encrypted unless ALGID is 0x80 (clear) or the encryption sync was simply not filled in
 * (ALGID 0x00 with KID 0 and an all-zero message indicator). P25Gateway's own voice announcer (P25Clients 9893f49d,
 * Voice.cpp REC70) sends exactly that, and MMDVMHost ignores the network ALGID when it relays to RF, so such traffic is
 * heard on radios; muting it was a defect. Any real algorithm (ALGID not 0x80/0x00), a key ID or a non-zero MI keeps
 * the audio muted. */
int p25v_is_encrypted(uint8_t algid, uint16_t kid, int mi_nonzero);

typedef struct p25v_rx p25v_rx;
p25v_rx* p25v_rx_create(void);
void p25v_rx_free(p25v_rx* r);
/* Processes one parsed voice or end record. Returns samples written to pcm (≤ P25V_MAX_SAMPLES). */
int p25v_rx_packet(p25v_rx* r, const p25n_packet* p, int16_t* pcm, p25v_rx_info* info);
/* End by inactivity; also clears the post-end window. Returns 1 if it closed a call. */
int p25v_rx_idle(p25v_rx* r, uint32_t ms_since_last_packet, uint32_t timeout_ms, p25v_rx_info* info);
int p25v_rx_active(const p25v_rx* r);

/* ------------------------------------------------------------------ TX */
typedef struct p25v_tx p25v_tx;
p25v_tx* p25v_tx_create(void);
void p25v_tx_free(p25v_tx* t);
void p25v_tx_start(p25v_tx* t, uint32_t src, uint32_t tg);
/* Encodes 20 ms and writes the next record. Returns its length (0 on error). */
size_t p25v_tx_pcm(p25v_tx* t, const int16_t pcm[P25V_FRAME_SAMPLES], uint8_t out[P25_MAX_RECORD]);
/* Writes the end record (0x80). Returns its length. */
size_t p25v_tx_finish(p25v_tx* t, uint8_t out[P25_END_BYTES]);
uint32_t p25v_tx_records(const p25v_tx* t);

/* ------------------------------------------------------------------ link */
typedef enum { P25L_IDLE = 0, P25L_LINKING, P25L_LINKED, P25L_BACKOFF } p25l_state;
typedef enum { P25L_R_NONE = 0, P25L_R_USER, P25L_R_NO_REPLY, P25L_R_LINK_LOST, P25L_R_NETWORK } p25l_reason;

typedef struct {
    char callsign[P25_CALLSIGN_LEN + 1];
    uint32_t link_poll_ms, link_attempts, poll_ms, lost_ms, backoff_min_ms, backoff_max_ms;
} p25l_config;
void p25l_config_init(p25l_config* c, const char* callsign);

typedef struct {
    int kind;                       /* 1 state, 2 voice or end record */
    p25l_state state;
    p25l_reason reason;
    uint32_t retry_ms;
    const p25n_packet* packet;      /* kind 2 */
} p25l_event;

typedef struct { uint64_t polls, replies, data_in, data_out, links, losses; uint32_t rtt_ms; } p25l_stats;

typedef int (*p25l_send_fn)(void* ctx, const uint8_t* d, size_t n);
typedef void (*p25l_event_fn)(void* ctx, const p25l_event* e);
typedef struct p25l p25l;

p25l* p25l_create(const p25l_config* c, p25l_send_fn send, p25l_event_fn ev, void* ctx);
void p25l_free(p25l* l);
void p25l_start(p25l* l, uint64_t now_ms);
void p25l_stop(p25l* l, uint64_t now_ms);
void p25l_tick(p25l* l, uint64_t now_ms);
void p25l_handle(p25l* l, const uint8_t* d, size_t n, uint64_t now_ms);
void p25l_network_restored(p25l* l, uint64_t now_ms);
p25l_state p25l_get_state(const p25l* l);
void p25l_set_tx_allowed(p25l* l, int allowed);
int p25l_send_data(p25l* l, const uint8_t* pkt, size_t n);   /* 0, −1 not linked, −2 TX disabled */
void p25l_get_stats(const p25l* l, p25l_stats* s);
const char* p25l_state_name(p25l_state s);
const char* p25l_reason_name(p25l_reason r);

#ifdef __cplusplus
}
#endif
#endif

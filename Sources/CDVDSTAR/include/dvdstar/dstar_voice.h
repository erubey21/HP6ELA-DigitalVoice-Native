/*
 * HP6ELA Digital Voice Native — D-STAR voice streams (network ↔ PCM) and reflector link (phase I).
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Voice: AMBE 2400 with FEC through the phase C engine (dv_vocoder DVV_DSTAR_2400, dvv_dstar_dv_to_fec). Checked in
 * Lab/dstar against frames produced by a DVSI chip (ircDDBGateway announcement files): 0 FEC errors on 7217 frames,
 * every indexed word decoded, and the encoder reproduces the chip's pitch code within ±2 steps on 97–98 % of the voiced
 * frames. Each rx/tx object owns its own vocoder context (one stream, one talker).
 *
 * Sequence: frames carry 0..20; a repeated number is a duplicate; a jump forward of k (1..DSV_MAX_LOST) means k lost
 * frames, concealed by repeating the last parameters; a number behind the last one (within half a superframe) is a late
 * packet: counted and dropped (the audio has already been played). Late entry (voice without a header) starts the call
 * with an unknown station and recovers the header from the slow data when its CRC checks.
 *
 * Link: DExtra and DCS send the link request until ACK (NAK = refused, no retry); DPlus sends the connect, then the login
 * after the echo, linked on OKRW (BUSY = refused). Keepalives every 10 s (DExtra), 1 s (DPlus) and 5 s (DCS), like
 * ircDDBGateway. A link with no packet from the reflector for `lost_ms` (60 s DExtra/DCS, 30 s DPlus, as the
 * gateway's poll inactivity timers) is lost and retried with backoff. TX must be
 * enabled explicitly (dsl_set_tx_allowed) and a reconnection disables it. A DPlus link can carry several modules
 * (ircDDBGateway filters them): only headers whose RPT1 or RPT2 names the linked module are accepted; voice of a
 * stream whose header was not seen is accepted as late entry (see dplus_accept).
 */
#ifndef DVDSTAR_DSTAR_VOICE_H
#define DVDSTAR_DSTAR_VOICE_H
#include "dvdstar/dstar.h"
#ifdef __cplusplus
extern "C" {
#endif

#define DSV_FRAME_SAMPLES   160
#define DSV_MAX_LOST        10
#define DSV_MAX_SAMPLES     ((DSV_MAX_LOST + 1) * DSV_FRAME_SAMPLES)
#define DSV_POST_END_MS     1000
#define DSV_PROTECTED_BITS  48              /* Golay(24,12) C0 + C1 per AMBE 3600x2400 frame (MMDVMHost BER basis) */

/* ------------------------------------------------------------------ RX */
typedef enum { DSV_EV_NONE = 0, DSV_EV_START, DSV_EV_END, DSV_EV_UPDATE } dsv_event;

typedef struct {
    dsv_event event;
    int active, terminated;
    int has_header;                 /* header known (header packet, DCS packet or slow data) */
    int late_entry;                 /* the call started without a header */
    int header_from_slow_data;
    dstar_header header;
    uint8_t stream[2];
    char text[DSTAR_TEXT_LEN + 1];  /* slow data text (complete) or DCS text field; empty if none */
    char gps[DSTAR_GPS_LEN + 1];
    uint32_t frames;                /* 20 ms frames decoded */
    uint32_t concealed;
    uint32_t lost;
    uint32_t duplicates;
    uint32_t out_of_order;
    uint32_t fec_errors;            /* corrected FEC errors (protected bits) */
    uint32_t bad_frames;            /* frames the FEC could not repair (repeated or muted by the decoder) */
    uint32_t header_crc_errors;     /* header packets dropped for a wrong CRC */
} dsv_rx_info;

typedef struct dsv_rx dsv_rx;
dsv_rx* dsv_rx_create(void);
void dsv_rx_free(dsv_rx* r);
/* Processes one parsed header or voice packet. Returns samples written to pcm (≤ DSV_MAX_SAMPLES). When the packet
 * belongs to a new stream while another is active, the old call is closed first and reported in *ended
 * (ended->event = DSV_EV_END); `ended` may be NULL. */
int dsv_rx_packet(dsv_rx* r, const dsn_packet* p, int16_t* pcm, dsv_rx_info* info, dsv_rx_info* ended);
/* End by inactivity; also clears the post-end window. Returns 1 if it closed a call. */
int dsv_rx_idle(dsv_rx* r, uint32_t ms_since_last_packet, uint32_t timeout_ms, dsv_rx_info* info);
int dsv_rx_active(const dsv_rx* r);

/* ------------------------------------------------------------------ TX */
typedef struct dsv_tx dsv_tx;
dsv_tx* dsv_tx_create(void);
void dsv_tx_free(dsv_tx* t);
/* New transmission: stream id (non-zero), header and optional 20-character text. */
void dsv_tx_start(dsv_tx* t, dstar_proto p, const uint8_t stream[2], const dstar_header* h, const char* text);
/* Header packet (DExtra/DPlus); 0 for DCS (every DCS voice packet carries the header). */
size_t dsv_tx_header(dsv_tx* t, uint8_t* out, size_t cap);
/* Encodes 20 ms and writes the next voice packet. Returns its length (0 on error). */
size_t dsv_tx_pcm(dsv_tx* t, const int16_t pcm[DSV_FRAME_SAMPLES], uint8_t* out, size_t cap);
/* Writes the end packet. Returns its length. */
size_t dsv_tx_finish(dsv_tx* t, uint8_t* out, size_t cap);
uint32_t dsv_tx_frames(const dsv_tx* t);

/* ------------------------------------------------------------------ link */
typedef enum { DSL_IDLE = 0, DSL_LINKING, DSL_LINKED, DSL_BACKOFF } dsl_state;
typedef enum { DSL_R_NONE = 0, DSL_R_USER, DSL_R_NO_REPLY, DSL_R_LINK_LOST, DSL_R_NETWORK, DSL_R_REFUSED, DSL_R_REMOTE_UNLINK } dsl_reason;

typedef struct {
    dstar_proto proto;
    char mycall[DSTAR_CALL_LEN + 1];
    char local_module;              /* own module letter (RPT1), 'A'..'Z' */
    char reflector[7];              /* "XRF757" */
    char reflector_module;          /* 'A'..'Z' */
    uint32_t link_retry_ms, link_attempts, keepalive_ms, lost_ms, backoff_min_ms, backoff_max_ms;
} dsl_config;
/* Defaults for the protocol (keepalive and inactivity as ircDDBGateway; 3 link attempts 2 s apart;
 * backoff 5–60 s). Returns 0 if a field is not valid. */
int dsl_config_init(dsl_config* c, dstar_proto p, const char* mycall, char local_module, const char* reflector, char reflector_module);

typedef struct {
    int kind;                       /* 1 state, 2 header or voice packet */
    dsl_state state;
    dsl_reason reason;
    uint32_t retry_ms;
    const dsn_packet* packet;       /* kind 2 */
} dsl_event;

typedef struct {
    uint64_t keepalives_out, keepalives_in, data_in, data_out, other_in, links, losses, refused, other_module;
    uint32_t link_rtt_ms;           /* link request → acceptance, last link */
} dsl_stats;

typedef int (*dsl_send_fn)(void* ctx, const uint8_t* d, size_t n);
typedef void (*dsl_event_fn)(void* ctx, const dsl_event* e);
typedef struct dsl dsl;

dsl* dsl_create(const dsl_config* c, dsl_send_fn send, dsl_event_fn ev, void* ctx);
void dsl_free(dsl* l);
void dsl_start(dsl* l, uint64_t now_ms);
void dsl_stop(dsl* l, uint64_t now_ms);
void dsl_tick(dsl* l, uint64_t now_ms);
void dsl_handle(dsl* l, const uint8_t* d, size_t n, uint64_t now_ms);
void dsl_network_restored(dsl* l, uint64_t now_ms);
dsl_state dsl_get_state(const dsl* l);
void dsl_set_tx_allowed(dsl* l, int allowed);
int dsl_send_data(dsl* l, const uint8_t* pkt, size_t n);   /* 0, −1 not linked, −2 TX disabled */
void dsl_get_stats(const dsl* l, dsl_stats* s);
const char* dsl_state_name(dsl_state s);
const char* dsl_reason_name(dsl_reason r);
const char* dstar_proto_name(dstar_proto p);

#ifdef __cplusplus
}
#endif
#endif

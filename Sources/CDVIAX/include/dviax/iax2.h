/*
 * HP6ELA Digital Voice Native — IAX2 client core for AllStarLink (phase G, native-0.7.0).
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Written from RFC 5456 (IAX: Inter-Asterisk eXchange Version 2) and checked against a stock Asterisk chan_iax2 in an
 * isolated laboratory (Lab/iax). Covers what a node-less AllStarLink application needs:
 *   - full frames (12-byte header, reliable: ACK, implicit ack by ISeqno, retransmission, VNAK) and mini voice frames;
 *   - call setup NEW → [CALLTOKEN] → AUTHREQ (MD5 challenge) → AUTHREP → ACCEPT → RINGING/ANSWER, HANGUP/REJECT;
 *   - PING/PONG, LAGRQ/LAGRP, keepalive and link loss;
 *   - G.711 µ-law voice at 8 kHz, 20 ms (160 bytes), the AllStarLink standard codec;
 *   - CONTROL RADIO_KEY (12) / RADIO_UNKEY (13), which app_rpt uses to key a link (PTT) and to signal remote RX;
 *   - TEXT frames (app_rpt sends "!NEWKEY!" when it answers; a client may ignore it, see app_rpt rpt_exec).
 * The AllStarLink authentication (ASL002 App Authentication token in CALLERID(name) = "TOKEN/CALLSIGN" for the
 * [allstar-public] context, or IAX Direct user/secret) is decided by the caller; this core only carries the IEs.
 * No sockets and no clock: the caller passes datagrams and milliseconds (portable to iOS).
 */
#ifndef DVIAX_IAX2_H
#define DVIAX_IAX2_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ------------------------------------------------------------------ constants (RFC 5456) */
enum { IAX2_FT_DTMF = 1, IAX2_FT_VOICE = 2, IAX2_FT_VIDEO = 3, IAX2_FT_CONTROL = 4, IAX2_FT_NULL = 5, IAX2_FT_IAX = 6,
       IAX2_FT_TEXT = 7, IAX2_FT_IMAGE = 8, IAX2_FT_HTML = 9, IAX2_FT_CNG = 10, IAX2_FT_MODEM = 11, IAX2_FT_DTMF_BEGIN = 12 };
enum { IAX2_NEW = 1, IAX2_PING = 2, IAX2_PONG = 3, IAX2_ACK = 4, IAX2_HANGUP = 5, IAX2_REJECT = 6, IAX2_ACCEPT = 7,
       IAX2_AUTHREQ = 8, IAX2_AUTHREP = 9, IAX2_INVAL = 10, IAX2_LAGRQ = 11, IAX2_LAGRP = 12, IAX2_VNAK = 18,
       IAX2_TXCNT = 23, IAX2_TXACC = 24, IAX2_QUELCH = 28, IAX2_UNQUELCH = 29, IAX2_POKE = 30, IAX2_UNSUPPORT = 33,
       IAX2_CALLTOKEN = 40 };
enum { IAX2_CTL_HANGUP = 1, IAX2_CTL_RINGING = 3, IAX2_CTL_ANSWER = 4, IAX2_CTL_BUSY = 5, IAX2_CTL_CONGESTION = 8,
       IAX2_CTL_RADIO_KEY = 12, IAX2_CTL_RADIO_UNKEY = 13, IAX2_CTL_PROGRESS = 14, IAX2_CTL_PROCEEDING = 15 };
enum { IAX2_IE_CALLED_NUMBER = 1, IAX2_IE_CALLING_NUMBER = 2, IAX2_IE_CALLING_ANI = 3, IAX2_IE_CALLING_NAME = 4,
       IAX2_IE_CALLED_CONTEXT = 5, IAX2_IE_USERNAME = 6, IAX2_IE_PASSWORD = 7, IAX2_IE_CAPABILITY = 8, IAX2_IE_FORMAT = 9,
       IAX2_IE_LANGUAGE = 10, IAX2_IE_VERSION = 11, IAX2_IE_AUTHMETHODS = 14, IAX2_IE_CHALLENGE = 15, IAX2_IE_MD5_RESULT = 16,
       IAX2_IE_APPARENT_ADDR = 18, IAX2_IE_REFRESH = 19, IAX2_IE_CAUSE = 22, IAX2_IE_DATETIME = 31,
       IAX2_IE_CAUSECODE = 42, IAX2_IE_CODEC_PREFS = 45,
       /* RR_DROPPED (49) is a 4-byte counter in RFC 5456; the AllStarLink Parrot (node 2002) sends its REJECT cause there
          as text, so a non-4-byte printable IE 49 is read as a cause when no CAUSE (22) is present. */
       IAX2_IE_RR_DROPPED = 49, IAX2_IE_CALLTOKEN = 54, IAX2_IE_CAPABILITY2 = 55, IAX2_IE_FORMAT2 = 56 };
#define IAX2_AUTH_PLAINTEXT 0x0001
#define IAX2_AUTH_MD5       0x0002
#define IAX2_AUTH_RSA       0x0004
#define IAX2_FORMAT_ULAW    0x00000004u        /* AST_FORMAT_ULAW (1 << 2) */
#define IAX2_PROTO_VERSION  2
#define IAX2_PORT           4569
#define IAX2_FULL_HDR       12
#define IAX2_MINI_HDR       4
#define IAX2_MAX_FRAME      1500
#define IAX2_VOICE_SAMPLES  160                 /* 20 ms at 8 kHz */
#define IAX2_MAX_STR        80
/* Subclass byte 0xFF is Asterisk's -1 (compress_subclass(-1)): a CONTROL frame with it means "stop indications" and
   chan_iax2 sends one right after ANSWER. Found in the Lab/iax trace of the 0.7.0 development (it was first rejected,
   which opened a sequence gap). */
#define IAX2_SUBCLASS_NONE  0xFFFFFFFFu

/* ------------------------------------------------------------------ frames */
typedef struct {
    int full;                 /* 1 full frame, 0 mini frame */
    uint16_t scall, dcall;    /* call numbers (15 bits); dcall only in full frames */
    int retransmitted;        /* R bit */
    uint32_t ts;              /* full: 32-bit; mini: low 16 bits */
    uint8_t oseq, iseq;
    uint8_t type;
    uint32_t subclass;        /* decoded: with the C bit set this is 1 << (value & 0x7F); 0xFF is IAX2_SUBCLASS_NONE */
    const uint8_t* data;      /* payload (IEs, voice, text) inside the caller's buffer */
    size_t len;
} iax2_frame;

/* Parses one datagram. Returns 0 if valid, −1 otherwise (too short, meta/video frames, bad C-bit subclass). */
int iax2_parse(const uint8_t* d, size_t n, iax2_frame* f);
/* Builds a full frame. subclass < 128 is written as is; larger powers of two use the C bit. Returns its length or 0. */
size_t iax2_build_full(uint8_t* out, size_t cap, uint16_t scall, uint16_t dcall, int retrans, uint32_t ts, uint8_t oseq,
                       uint8_t iseq, uint8_t type, uint32_t subclass, const uint8_t* payload, size_t plen);
/* Builds a mini voice frame. Returns its length or 0. */
size_t iax2_build_mini(uint8_t* out, size_t cap, uint16_t scall, uint32_t ts, const uint8_t* payload, size_t plen);

/* ------------------------------------------------------------------ information elements */
typedef struct { uint8_t* buf; size_t len, cap; int overflow; } iax2_ie_writer;
void iax2_ie_init(iax2_ie_writer* w, uint8_t* buf, size_t cap);
void iax2_ie_raw(iax2_ie_writer* w, uint8_t id, const void* data, size_t n);
void iax2_ie_str(iax2_ie_writer* w, uint8_t id, const char* s);
void iax2_ie_u8(iax2_ie_writer* w, uint8_t id, uint8_t v);
void iax2_ie_u16(iax2_ie_writer* w, uint8_t id, uint16_t v);
void iax2_ie_u32(iax2_ie_writer* w, uint8_t id, uint32_t v);

typedef struct {
    char called_number[IAX2_MAX_STR], calling_number[IAX2_MAX_STR], calling_name[IAX2_MAX_STR], username[IAX2_MAX_STR];
    char challenge[IAX2_MAX_STR], md5_result[IAX2_MAX_STR], cause[IAX2_MAX_STR];
    int has_authmethods, has_format, has_capability, has_version, has_causecode, has_calltoken;
    uint16_t authmethods, version;
    uint32_t format, capability;
    uint8_t causecode;
    uint8_t calltoken[200]; size_t calltoken_len;
} iax2_ies;
/* Parses an IE list. Returns 0, or −1 if an element runs past the end. Unknown elements are skipped. */
int iax2_parse_ies(const uint8_t* d, size_t n, iax2_ies* ies);

/* ------------------------------------------------------------------ helpers */
/* MD5 (RFC 1321). */
void iax2_md5(const uint8_t* data, size_t n, uint8_t out[16]);
/* IAX2 MD5 authentication: lower-case hex of MD5(challenge ‖ secret) (RFC 5456 §8.6.16). */
void iax2_md5_response(const char* challenge, const char* secret, char out[33]);
/* G.711 µ-law (ITU-T G.711). */
uint8_t iax2_ulaw_encode(int16_t pcm);
int16_t iax2_ulaw_decode(uint8_t u);

/* ------------------------------------------------------------------ client call */
typedef enum { IAXC_IDLE = 0, IAXC_CALLING, IAXC_AUTHENTICATING, IAXC_RINGING, IAXC_UP, IAXC_ENDED } iaxc_state;
typedef enum { IAXC_R_NONE = 0, IAXC_R_USER, IAXC_R_REJECTED, IAXC_R_HANGUP, IAXC_R_TIMEOUT, IAXC_R_LOST, IAXC_R_NO_AUTH,
               IAXC_R_FORMAT } iaxc_reason;

typedef struct {
    char username[IAX2_MAX_STR];       /* IAX2 user (e.g. "allstar-public" for App Authentication, or an IAX Direct user) */
    char secret[IAX2_MAX_STR];         /* its secret ("allstar" for [allstar-public] in ASL3 iax.conf) */
    char called_number[IAX2_MAX_STR];  /* extension: the node number (IAX Direct), "s" for [allstar-public]; empty omits the IE */
    char called_context[IAX2_MAX_STR]; /* optional */
    char calling_number[IAX2_MAX_STR]; /* caller ID number: target node for [allstar-public], "0" for apps */
    char calling_name[IAX2_MAX_STR];   /* caller ID name: "TOKEN/CALLSIGN" (ASL002) or the callsign */
    uint16_t local_call;               /* our source call number 1..32767 (0 = derived from a seed) */
    uint32_t setup_timeout_ms;         /* 15000 */
    uint32_t lost_ms;                  /* 30000 without any frame while up */
    uint32_t ping_ms;                  /* 10000 */
    uint32_t retrans_ms;               /* first retransmission (500, doubled each time) */
    uint32_t retrans_max;              /* tries before giving up (6) */
} iaxc_config;
void iaxc_config_init(iaxc_config* c);

typedef enum { IAXC_EV_STATE = 1, IAXC_EV_AUDIO, IAXC_EV_KEY, IAXC_EV_TEXT } iaxc_event_kind;
typedef struct {
    iaxc_event_kind kind;
    iaxc_state state;
    iaxc_reason reason;
    char detail[IAX2_MAX_STR];        /* cause text from the peer, if any */
    const int16_t* pcm; size_t samples;   /* AUDIO: decoded µ-law */
    int keyed;                        /* KEY: 1 RADIO_KEY (remote talking), 0 RADIO_UNKEY */
    const char* text; size_t text_len;    /* TEXT */
} iaxc_event;

typedef struct iaxc iaxc;
typedef int (*iaxc_send_fn)(void* ctx, const uint8_t* d, size_t n);
typedef void (*iaxc_event_fn)(void* ctx, const iaxc_event* e);
iaxc* iaxc_create(const iaxc_config* c, iaxc_send_fn send, iaxc_event_fn ev, void* ctx);
void iaxc_free(iaxc* c);
void iaxc_start(iaxc* c, uint64_t now_ms);                  /* sends NEW */
void iaxc_hangup(iaxc* c, uint64_t now_ms);                 /* sends HANGUP (if a call exists) */
void iaxc_tick(iaxc* c, uint64_t now_ms);
void iaxc_handle(iaxc* c, const uint8_t* d, size_t n, uint64_t now_ms);
iaxc_state iaxc_get_state(const iaxc* c);
/* TX is refused (−2) until enabled; −1 if the call is not up. */
void iaxc_set_tx_allowed(iaxc* c, int allowed);
int iaxc_key(iaxc* c, int on, uint64_t now_ms);            /* RADIO_KEY / RADIO_UNKEY */
int iaxc_send_pcm(iaxc* c, const int16_t pcm[IAX2_VOICE_SAMPLES], uint64_t now_ms);
int iaxc_send_text(iaxc* c, const char* text, uint64_t now_ms);
/* Call-setup milestones (iaxc_stats.milestones) for diagnostics: which step of NEW → CALLTOKEN → NEW → AUTHREQ →
   AUTHREP → ACCEPT → ANSWER was reached, and how the peer ended it. Never carries IE values. */
enum {
    IAXC_M_NEW_SENT = 1u << 0,     /* first NEW sent */
    IAXC_M_CALLTOKEN = 1u << 1,    /* CALLTOKEN challenge received */
    IAXC_M_NEW_TOKEN = 1u << 2,    /* NEW resent with the token */
    IAXC_M_PEER_ACK = 1u << 3,     /* the peer acknowledged our NEW with an explicit ACK during setup */
    IAXC_M_AUTHREQ = 1u << 4,      /* AUTHREQ received */
    IAXC_M_AUTHREP = 1u << 5,      /* AUTHREP (MD5) sent */
    IAXC_M_ACCEPT = 1u << 6,       /* ACCEPT received */
    IAXC_M_ANSWER = 1u << 7,       /* ANSWER received: call up */
    IAXC_M_REJECT = 1u << 8,       /* REJECT received */
    IAXC_M_HANGUP = 1u << 9,       /* HANGUP received */
    IAXC_M_INVAL = 1u << 10,       /* INVAL received */
    IAXC_M_APATHETIC = 1u << 11    /* the REJECT/HANGUP/INVAL named no call of ours (destination call 0) */
};
typedef struct {
    uint64_t frames_in, frames_out, voice_in, voice_out, acks_in, retransmits, vnaks_in, pings_in, pongs_in, keys_in, texts_in, calltokens;
    uint32_t rtt_ms, format;
    uint16_t remote_call;
    uint32_t milestones;           /* IAXC_M_* */
    uint64_t foreign_in;           /* full frames dropped because their destination call was not ours */
} iaxc_stats;
void iaxc_get_stats(const iaxc* c, iaxc_stats* s);
const char* iaxc_state_name(iaxc_state s);
const char* iaxc_reason_name(iaxc_reason r);

#ifdef __cplusplus
}
#endif
#endif

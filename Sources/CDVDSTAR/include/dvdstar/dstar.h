/*
 * HP6ELA Digital Voice Native — D-STAR: radio header, slow data and the reflector network packets (phase I).
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Facts used (no code copied; formats cross-checked in Lab/dstar against xlxd and MMDVMHost):
 *   - Radio header, 41 bytes: flag1..3, RPT2 (destination repeater, 8), RPT1 (departure repeater, 8), UR (8), MY (8),
 *     MY suffix (4), CRC (2). CRC: CCITT reflected (polynomial 0x8408), initial 0xFFFF, complemented, stored low byte
 *     first (= CRC-16/X-25) over the first 39 bytes (ircDDBGateway CCCITTChecksum, MMDVMHost CCRC::addCCITT161).
 *   - Voice frame every 20 ms: 9 AMBE bytes (dv_vocoder dvv_dstar_*) + 3 slow data bytes. 21 frames per superframe;
 *     frame 0 carries the data sync 55 2D 16 (not scrambled), frames 1..20 carry slow data XORed with 70 4F 93.
 *     Slow data travels in 6-byte blocks (two consecutive frames): byte 0 = type (high nibble) and length (low nibble).
 *     0x40..0x43 text message blocks (4 × 5 characters = 20), 0x50 header fragments (41 header bytes in blocks of
 *     up to 5), 0x30 GPS / DPRS text, 0xC0 squelch code, 0x66 filler.
 *   - End of transmission on the network: the sequence byte carries 0x40; AMBE 55 C8 7A 00×6, slow data 25 1A C6.
 *   - DExtra (XRF, UDP 30001) and DPlus (REF, UDP 20001) carry the same "DSVT" packets: 12-byte prefix
 *     "DSVT" 0x10|0x20 00 00 00 20 00 01 02, stream id (2 bytes, opaque), sequence (0x80 for the header), then the
 *     41-byte header (56 bytes) or 9 AMBE + 3 slow data bytes (27 bytes). DPlus adds a 2-byte length/flag prefix:
 *     3A 80 (header, 58), 1D 80 (voice, 29), 20 80 (last voice, 32).
 *   - DCS (UDP 30051): every voice packet is 100 bytes, "0001" + header without CRC (39) + stream id (2) + sequence (1)
 *     + AMBE (9) + slow data (3) + 24-bit counter + 0x01 + 0x00 + 0x21 + 20-character text + zero padding.
 *   - Link, keepalive and unlink packets: see dsn_build_* below.
 */
#ifndef DVDSTAR_DSTAR_H
#define DVDSTAR_DSTAR_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

#define DSTAR_CALL_LEN        8
#define DSTAR_SUFFIX_LEN      4
#define DSTAR_HEADER_BYTES    41
#define DSTAR_AMBE_BYTES      9
#define DSTAR_SLOW_BYTES      3
#define DSTAR_FRAMES          21          /* frames per superframe (420 ms) */
#define DSTAR_TEXT_LEN        20
#define DSTAR_GPS_LEN         64
#define DSTAR_MAX_PACKET      520         /* DCS link request is 519 bytes */
#define DSTAR_DEXTRA_PORT     30001
#define DSTAR_DPLUS_PORT      20001
#define DSTAR_DCS_PORT        30051

typedef enum { DSTAR_DEXTRA = 1, DSTAR_DPLUS = 2, DSTAR_DCS = 3 } dstar_proto;

/* ------------------------------------------------------------------ header */
typedef struct {
    uint8_t flag[3];
    char rpt2[DSTAR_CALL_LEN + 1];      /* fields keep their padding: exactly 8 characters (4 for the suffix) */
    char rpt1[DSTAR_CALL_LEN + 1];
    char ur[DSTAR_CALL_LEN + 1];
    char my[DSTAR_CALL_LEN + 1];
    char suffix[DSTAR_SUFFIX_LEN + 1];
    uint16_t crc;                       /* as received (low byte first on the wire) */
    int crc_ok;                         /* 1 if the received CRC matches; DCS carries no CRC: 1 when computed */
} dstar_header;

/* CRC-16/X-25 of the first n bytes. */
uint16_t dstar_crc(const uint8_t* d, size_t n);
/* Fixed-width field: upper case, printable ASCII only, space padded to `len`, NUL terminated (dst holds len + 1). */
void dstar_field(char* dst, const char* src, size_t len);
/* Callsign of `len` characters with `module` (space for none) in the last position: "HP6ELA B". */
void dstar_callsign_module(char dst[DSTAR_CALL_LEN + 1], const char* call, char module);
/* Fills a header for a transmission: flags 0, RPT2 = reflector + module, RPT1 = own callsign + local module,
 * UR = "CQCQCQ  ", MY = own callsign, suffix. */
void dstar_header_make(dstar_header* h, const char* mycall, const char* suffix, char local_module,
                       const char* reflector, char reflector_module);
/* 41 bytes with the CRC computed. */
void dstar_header_pack(const dstar_header* h, uint8_t out[DSTAR_HEADER_BYTES]);
/* Reads 41 bytes; returns crc_ok (1/0). `with_crc` 0 for DCS (39 bytes, no CRC field; crc_ok set to 1). */
int dstar_header_unpack(const uint8_t* in, int with_crc, dstar_header* h);
/* A received header field is acceptable (printable ASCII, letters/digits/space/'/'). */
int dstar_header_plausible(const dstar_header* h);

/* ------------------------------------------------------------------ slow data */
extern const uint8_t dstar_sync_bytes[3];      /* 55 2D 16 */
extern const uint8_t dstar_end_ambe[9];        /* 55 C8 7A 00 00 00 00 00 00 */
extern const uint8_t dstar_end_slow[3];        /* 25 1A C6 (scrambled 55 55 55) */
extern const uint8_t dstar_silence_ambe[9];    /* 9E 8D 32 88 26 1A 3F 61 E8 */

typedef struct {
    /* received text message (complete when all four blocks arrived) */
    char text[DSTAR_TEXT_LEN + 1];
    uint8_t text_blocks;                /* bit i = block i received */
    int text_complete;
    /* header rebuilt from slow data (late entry) */
    uint8_t hdr[DSTAR_HEADER_BYTES];
    int hdr_len;
    int hdr_ok;                         /* 41 bytes with a valid CRC */
    dstar_header header;
    /* GPS / DPRS text as received (not interpreted) */
    char gps[DSTAR_GPS_LEN + 1];
    int gps_len;
    uint8_t squelch;                    /* last squelch code, 0 if none */
    uint32_t blocks, unknown_blocks;
    /* internals */
    uint8_t half[3];
    int have_half;
    int last_seq;
} dstar_slow_rx;

void dstar_slow_rx_reset(dstar_slow_rx* s);
/* Feeds the 3 slow data bytes of frame `seq` (0..20, the 0x40 end flag removed). Returns 1 when a block completed. */
int dstar_slow_rx_frame(dstar_slow_rx* s, int seq, const uint8_t slow[3]);

typedef struct {
    uint8_t stream[96];                 /* text blocks (24) + header blocks (54); 0 bytes = filler only */
    int len, pos;
} dstar_slow_tx;

/* Builds the cycle: text message (if any, up to 20 characters) and the header in 0x50 blocks. */
void dstar_slow_tx_init(dstar_slow_tx* s, const dstar_header* h, const char* text);
/* Slow data bytes for frame `seq` (0..20): sync for 0, scrambled blocks otherwise. */
void dstar_slow_tx_frame(dstar_slow_tx* s, int seq, uint8_t out[3]);

/* ------------------------------------------------------------------ network packets */
typedef enum {
    DSN_INVALID = 0,
    DSN_ACK,                /* DExtra / DCS link accepted */
    DSN_NAK,                /* DExtra / DCS link refused */
    DSN_UNLINK,             /* reflector closes the link (DExtra 11-byte, DCS 19/11-byte, DPlus 05 00 18 00 00) */
    DSN_DISCONNECTED,       /* DExtra "DISCONNECTED" */
    DSN_KEEPALIVE,
    DSN_DPLUS_CONNECTED,    /* DPlus 05 00 18 00 01 echoed */
    DSN_DPLUS_OK,           /* DPlus login accepted (OKRW) */
    DSN_DPLUS_BUSY,         /* DPlus login refused (BUSY or any other reply) */
    DSN_HEADER,
    DSN_VOICE
} dsn_type;

typedef struct {
    dsn_type type;
    uint8_t stream[2];                  /* opaque stream id, wire order */
    uint8_t seq;                        /* 0..20 */
    int last;                           /* end-of-transmission flag */
    int has_header;                     /* DSN_HEADER, and every DCS voice packet */
    dstar_header header;
    const uint8_t* ambe;                /* voice: 9 bytes inside the caller's buffer */
    const uint8_t* slow;                /* voice: 3 bytes */
    uint32_t dcs_counter;               /* DCS 24-bit packet counter */
    char dcs_text[DSTAR_TEXT_LEN + 1];  /* DCS text field (0x21 marker present), trailing spaces removed */
    char peer[DSTAR_CALL_LEN + 1];      /* keepalive / ack: callsign field from the reflector */
} dsn_packet;

dsn_type dsn_parse(dstar_proto p, const uint8_t* d, size_t n, dsn_packet* out);

/* Link request. DExtra: 11 bytes (callsign 7 + space, local module, reflector module, 0). DCS: 519 bytes (same 11,
 * reflector name at 11..18, HTML at 19..518). DPlus: the 5-byte connect (05 00 18 00 01); the login follows the echo. */
size_t dsn_build_link(dstar_proto p, const char* mycall, char local_module, const char* reflector, char reflector_module,
                      uint8_t* out, size_t cap);
/* DPlus login, 28 bytes: 1C C0 04 00, callsign (16 bytes, NUL padded), "DV019999". */
size_t dsn_build_dplus_login(const char* mycall, uint8_t out[28]);
/* Unlink. DExtra: 11 bytes with a space as reflector module. DCS: 19 bytes. DPlus: 05 00 18 00 00. */
size_t dsn_build_unlink(dstar_proto p, const char* mycall, char local_module, const char* reflector, char reflector_module,
                        uint8_t* out, size_t cap);
/* Keepalive. DExtra: callsign (8) + 0 = 9 bytes. DPlus: 03 60 00. DCS: callsign + module (8), 0, reflector + module (8)
 * = 17 bytes. */
size_t dsn_build_keepalive(dstar_proto p, const char* mycall, char local_module, const char* reflector, char reflector_module,
                           uint8_t* out, size_t cap);
/* Header packet (DExtra 56, DPlus 58). DCS has none (every voice packet carries the header): returns 0. */
size_t dsn_build_header(dstar_proto p, const uint8_t stream[2], const dstar_header* h, uint8_t* out, size_t cap);
/* Voice packet. `last` sends the end pattern (ambe/slow ignored). DCS needs `h`, `counter` and `text`. */
size_t dsn_build_voice(dstar_proto p, const uint8_t stream[2], int seq, int last, const uint8_t ambe[9], const uint8_t slow[3],
                       const dstar_header* h, uint32_t counter, const char* text, uint8_t* out, size_t cap);

/* DPlus registration (ircDDBGateway CDPlusAuthenticator): TCP to auth.dstargateway.org:20001, one 56-byte request with
 * the callsign (no password), then the server sends packets "len(2, low 12 bits) C0|x 01 …" listing gateways and
 * reflectors in 26-byte entries (address 16, name 8, flags; bit 7 of byte 25 = active). REF reflectors accept a DPlus
 * login only from addresses registered this way. */
size_t dsn_build_dplus_auth(const char* mycall, uint8_t out[56]);
/* Parses the concatenated reply. Returns the number of packets (−1 if malformed); entries and active REF counts. */
int dsn_parse_dplus_auth(const uint8_t* d, size_t n, uint32_t* entries, uint32_t* active_ref);

/* Reflector name of 3 letters + 3 characters ("XRF757", "REF001", "DCS006", "XLX299"). */
int dstar_valid_reflector(const char* name);
/* Module letter A..Z. */
int dstar_valid_module(char m);
/* Station callsign acceptable on D-STAR networks (3–7 characters, letters and digits, at least one digit, not all
 * digits, not starting with a digit pair that cannot be a prefix). */
int dstar_valid_callsign(const char* call);

#ifdef __cplusplus
}
#endif
#endif

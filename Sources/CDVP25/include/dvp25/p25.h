/*
 * HP6ELA Digital Voice Native — P25 phase 1: network records used by P25Gateway / P25Reflector (phase F).
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Wire format (facts of the DFSI-style records exchanged by MMDVMHost, P25Gateway, P25Reflector and P25Parrot):
 *   - Poll   0xF0 + callsign (10 chars, space padded) = 11 bytes, every 5 s; the reflector echoes it.
 *   - Unlink 0xF1 + callsign = 11 bytes (sent three times).
 *   - Voice: 18 records per superframe, one IMBE frame (88 parameter bits, 11 bytes) each:
 *       LDU1 0x62..0x6A, LDU2 0x6B..0x73. 0x64 carries LCF/MFId, 0x65 the destination (TG), 0x66 the source ID,
 *       0x6D..0x6F the message indicator, 0x70 the algorithm and key IDs, 0x6A/0x73 the low-speed data.
 *   - End of transmission: 0x80, 17 bytes.
 * The IMBE carried on the network is the 88-bit parameter vector u0..u7 (de-whitened, without FEC), the same layout
 * as dv_vocoder's DVV_IMBE4400 parameters (cross-checked against MMDVMHost CP25Audio in Lab/p25).
 */
#ifndef DVP25_P25_H
#define DVP25_P25_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

#define P25_CALLSIGN_LEN    10
#define P25_IMBE_BYTES      11
#define P25_POLL_BYTES      11
#define P25_END_BYTES       17
#define P25_MAX_RECORD      22
#define P25_RECORDS         18          /* records (IMBE frames) per LDU1 + LDU2 superframe = 360 ms */
#define P25_LCF_GROUP       0x00
#define P25_ALGID_CLEAR     0x80

typedef enum {
    P25N_INVALID = 0,
    P25N_POLL,          /* 0xF0 */
    P25N_UNLINK,        /* 0xF1 */
    P25N_VOICE,         /* 0x62..0x73 */
    P25N_END            /* 0x80 */
} p25n_type;

typedef struct {
    p25n_type type;
    uint8_t record;                     /* first byte */
    int index;                          /* voice: 0..17 (0x62 → 0 … 0x73 → 17); −1 otherwise */
    const uint8_t* imbe;                /* voice: 11 bytes inside the caller's buffer */
    char callsign[P25_CALLSIGN_LEN + 1];/* poll / unlink, trailing spaces removed */
    int has_dst, has_src, has_lc, has_alg;
    int has_mi;                         /* 0x6D/0x6E/0x6F: one third of the message indicator */
    int mi_part;                        /* 0..2 */
    uint8_t mi[3];
    uint32_t dst, src;                  /* 24 bits */
    uint8_t lcf, mfid;
    uint8_t algid;
    uint16_t kid;
} p25n_packet;

/* Expected length of a record from its first byte (0 if unknown). */
size_t p25n_record_length(uint8_t record);
/* Record type byte for superframe position 0..17. */
uint8_t p25n_record_for_index(int index);
/* Parses one datagram; rejects wrong lengths. */
p25n_type p25n_parse(const uint8_t* d, size_t n, p25n_packet* p);

void p25n_build_poll(uint8_t out[P25_POLL_BYTES], const char* callsign);
void p25n_build_unlink(uint8_t out[P25_POLL_BYTES], const char* callsign);
/* Builds the voice record for superframe position `index` (0..17) carrying `imbe`; group call to `dst` from `src`,
 * clear voice (ALGID 0x80, zero MI). Returns the record length. */
size_t p25n_build_voice(int index, const uint8_t imbe[P25_IMBE_BYTES], uint32_t dst, uint32_t src,
                        uint8_t out[P25_MAX_RECORD]);
void p25n_build_end(uint8_t out[P25_END_BYTES]);

/* Callsign field: upper case, space padded to 10 characters. */
void p25_callsign_field(uint8_t out[P25_CALLSIGN_LEN], const char* s);

#ifdef __cplusplus
}
#endif
#endif

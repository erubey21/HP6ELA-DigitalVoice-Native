/*
 * HP6ELA Digital Voice Native — D-STAR core tests (phase I): header and CRC, slow data, DExtra/DPlus/DCS packets,
 * voice streams (loss, duplicates, late packets, late entry, new stream) and the three reflector links.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "dvcodec/dv_vocoder.h"
#include "dvdstar/dstar.h"
#include "dvdstar/dstar_voice.h"

#define DS_PI 3.14159265358979323846
static int checks, fails;
#define CHECK(c, ...) do { checks++; if (!(c)) { if (++fails <= 40) { printf("FALLO %s:%d ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } } while (0)

/* ---------------------------------------------------------------- header and CRC */
/* Independent table-driven CRC with the first entries of the CCITT table used by ircDDBGateway (CCITTChecksum.cpp:
 * 0x0000, 0x1189, 0x2312, 0x329b …) generated here from the reflected polynomial. */
static uint16_t crc_table_ref(const uint8_t* d, size_t n) {
    static uint16_t tab[256]; static int init;
    if (!init) {
        for (int i = 0; i < 256; i++) { uint16_t c = (uint16_t)i; for (int b = 0; b < 8; b++) c = (c & 1) ? (uint16_t)((c >> 1) ^ 0x8408) : (uint16_t)(c >> 1); tab[i] = c; }
        init = 1;
    }
    uint16_t crc = 0xFFFF;
    for (size_t i = 0; i < n; i++) crc = (uint16_t)((crc >> 8) ^ tab[(crc ^ d[i]) & 0xFF]);
    return (uint16_t)~crc;
}

static void test_header(void) {
    CHECK(dstar_crc((const uint8_t*)"123456789", 9) == 0x906E, "CRC-16/X-25 de \"123456789\" = 0x906E (0x%04X)", dstar_crc((const uint8_t*)"123456789", 9));
    {
        /* the table the gateway uses starts 0x0000 0x1189 0x2312 0x329b (CCITTChecksum.cpp) */
        uint16_t t1 = 0, t2 = 0, t3 = 0;
        for (int i = 1; i <= 3; i++) { uint16_t c = (uint16_t)i; for (int b = 0; b < 8; b++) c = (c & 1) ? (uint16_t)((c >> 1) ^ 0x8408) : (uint16_t)(c >> 1); if (i == 1) t1 = c; else if (i == 2) t2 = c; else t3 = c; }
        CHECK(t1 == 0x1189 && t2 == 0x2312 && t3 == 0x329b, "tabla CCITT reflejada como la del gateway");
    }
    dstar_header h;
    dstar_header_make(&h, "hp6ela", "MAC", 'B', "XRF757", 'c');
    CHECK(memcmp(h.rpt2, "XRF757 C", 8) == 0 && memcmp(h.rpt1, "HP6ELA B", 8) == 0, "RPT2/RPT1 con módulo");
    CHECK(memcmp(h.ur, "CQCQCQ  ", 8) == 0 && memcmp(h.my, "HP6ELA  ", 8) == 0 && memcmp(h.suffix, "MAC ", 4) == 0, "UR, MY y sufijo");
    uint8_t b[DSTAR_HEADER_BYTES];
    dstar_header_pack(&h, b);
    uint16_t ref = crc_table_ref(b, 39);
    CHECK(b[39] == (ref & 0xFF) && b[40] == (ref >> 8), "CRC en el orden de la red (byte bajo primero)");
    CHECK(memcmp(b + 3, "XRF757 C", 8) == 0 && memcmp(b + 11, "HP6ELA B", 8) == 0 && memcmp(b + 27, "HP6ELA  ", 8) == 0, "orden de campos");
    dstar_header r;
    CHECK(dstar_header_unpack(b, 1, &r) == 1 && r.crc_ok && memcmp(r.my, "HP6ELA  ", 8) == 0, "ida y vuelta de la cabecera");
    CHECK(dstar_header_plausible(&r), "cabecera plausible");
    for (int i = 0; i < 41; i++) {
        uint8_t c[41]; memcpy(c, b, 41); c[i] ^= 0x01;
        dstar_header x;
        CHECK(dstar_header_unpack(c, 1, &x) == 0, "byte %d alterado: CRC no válido", i);
    }
    /* DCS: 39 bytes, no CRC field */
    dstar_header d;
    CHECK(dstar_header_unpack(b, 0, &d) == 1 && d.crc == ref, "DCS: sin CRC en la red, calculado");
    CHECK(dstar_valid_reflector("XRF757") && dstar_valid_reflector("REF00B") && dstar_valid_reflector("XLX299") && dstar_valid_reflector("DCS006"), "nombres de reflector");
    CHECK(!dstar_valid_reflector("XRF75") && !dstar_valid_reflector("ABC123") && !dstar_valid_reflector("xrf757") && !dstar_valid_reflector("XRF75_"), "nombres no válidos");
    CHECK(dstar_valid_callsign("HP6ELA") && dstar_valid_callsign("W1AW") && !dstar_valid_callsign("ABCDEF") && !dstar_valid_callsign("123") && !dstar_valid_callsign("HP6ELA12"), "indicativos");
}

/* ---------------------------------------------------------------- slow data */
static void test_slow_data(void) {
    dstar_header h;
    dstar_header_make(&h, "HP6ELA", "    ", 'B', "XRF757", 'C');
    dstar_slow_tx tx;
    dstar_slow_tx_init(&tx, NULL, NULL);
    uint8_t s[3];
    dstar_slow_tx_frame(&tx, 0, s);
    CHECK(memcmp(s, dstar_sync_bytes, 3) == 0, "trama 0: sincronismo 55 2D 16 sin aleatorizar");
    dstar_slow_tx_frame(&tx, 1, s);
    CHECK(s[0] == 0x16 && s[1] == 0x29 && s[2] == 0xF5, "relleno 0x66 aleatorizado = 16 29 F5 (NULL_SLOW_DATA_BYTES del gateway)");

    dstar_slow_tx_init(&tx, &h, "Panama HP6ELA test");
    CHECK(tx.len == 24 + 54, "ciclo: 4 bloques de texto + 9 de cabecera (%d bytes)", tx.len);
    dstar_slow_rx rx; dstar_slow_rx_reset(&rx);
    for (int f = 0; f < DSTAR_FRAMES * 4; f++) { dstar_slow_tx_frame(&tx, f % DSTAR_FRAMES, s); dstar_slow_rx_frame(&rx, f % DSTAR_FRAMES, s); }
    CHECK(rx.text_complete && memcmp(rx.text, "PANAMA HP6ELA TEST  ", 20) == 0, "texto recibido: «%s»", rx.text);
    CHECK(rx.hdr_ok && memcmp(rx.header.my, "HP6ELA  ", 8) == 0 && memcmp(rx.header.rpt2, "XRF757 C", 8) == 0, "cabecera reconstruida desde los datos lentos");

    /* late entry: start in the middle of the cycle */
    for (int start = 1; start < 40; start += 3) {
        dstar_slow_tx_init(&tx, &h, "LATE ENTRY");
        dstar_slow_rx_reset(&rx);
        int got = -1;
        for (int f = 0; f < DSTAR_FRAMES * 8; f++) {
            dstar_slow_tx_frame(&tx, f % DSTAR_FRAMES, s);
            if (f >= start) dstar_slow_rx_frame(&rx, f % DSTAR_FRAMES, s);
            if (rx.hdr_ok && got < 0) got = f;
        }
        CHECK(got >= 0 && got - start <= DSTAR_FRAMES * 4, "entrada tardía desde la trama %d: cabecera en %d tramas", start, got - start);
    }

    /* a corrupted header byte is never accepted */
    dstar_slow_tx_init(&tx, &h, NULL);
    dstar_slow_rx_reset(&rx);
    for (int f = 0; f < DSTAR_FRAMES * 3; f++) {
        dstar_slow_tx_frame(&tx, f % DSTAR_FRAMES, s);
        if (f % DSTAR_FRAMES == 5) s[1] ^= 0x10;       /* inside a header block, every superframe */
        dstar_slow_rx_frame(&rx, f % DSTAR_FRAMES, s);
    }
    CHECK(!rx.hdr_ok, "cabecera alterada en los datos lentos: rechazada");

    /* GPS text and squelch blocks */
    dstar_slow_rx_reset(&rx);
    const uint8_t blocks[3][6] = {{0x35, '$', 'G', 'P', 'G', 'G'}, {0x33, 'A', ',', '1', 0x66, 0x66}, {0xC2, 0x07, 0x00, 0x66, 0x66, 0x66}};
    int seq = 1;
    for (int b = 0; b < 3; b++) {
        uint8_t a[3] = {(uint8_t)(blocks[b][0] ^ 0x70), (uint8_t)(blocks[b][1] ^ 0x4F), (uint8_t)(blocks[b][2] ^ 0x93)};
        uint8_t c[3] = {(uint8_t)(blocks[b][3] ^ 0x70), (uint8_t)(blocks[b][4] ^ 0x4F), (uint8_t)(blocks[b][5] ^ 0x93)};
        dstar_slow_rx_frame(&rx, seq++, a); dstar_slow_rx_frame(&rx, seq++, c);
    }
    CHECK(strcmp(rx.gps, "$GPGGA,1") == 0 && rx.squelch == 0x07, "GPS «%s» y código de silenciador", rx.gps);
    /* a lost first half drops the block */
    dstar_slow_rx_reset(&rx);
    uint8_t x[3] = {0x40 ^ 0x70, 'A' ^ 0x4F, 'B' ^ 0x93};
    dstar_slow_rx_frame(&rx, 2, x);
    CHECK(rx.blocks == 0, "media trama sin su primera mitad: descartada");
}

/* ---------------------------------------------------------------- packets */
static void test_packets(void) {
    uint8_t b[DSTAR_MAX_PACKET];
    dsn_packet p;
    size_t n = dsn_build_link(DSTAR_DEXTRA, "HP6ELA", 'B', "XRF757", 'C', b, sizeof b);
    CHECK(n == 11 && memcmp(b, "HP6ELA  BC\0", 11) == 0, "DExtra: enlace de 11 bytes (indicativo de 7 + espacio, módulos, 0)");
    n = dsn_build_unlink(DSTAR_DEXTRA, "HP6ELA", 'B', "XRF757", 'C', b, sizeof b);
    CHECK(n == 11 && b[9] == ' ' && b[10] == 0, "DExtra: desenlace con espacio como módulo");
    n = dsn_build_keepalive(DSTAR_DEXTRA, "HP6ELA", 'B', "XRF757", 'C', b, sizeof b);
    CHECK(n == 9 && memcmp(b, "HP6ELA  \0", 9) == 0, "DExtra: keepalive de 9 bytes");
    n = dsn_build_link(DSTAR_DCS, "HP6ELA", 'B', "DCS006", 'C', b, sizeof b);
    CHECK(n == 519 && memcmp(b, "HP6ELA  BC\0DCS006  ", 19) == 0 && memcmp(b + 19, "<table", 6) == 0 && b[518] == 0, "DCS: enlace de 519 bytes con nombre y HTML");
    n = dsn_build_unlink(DSTAR_DCS, "HP6ELA", 'B', "DCS006", 'C', b, sizeof b);
    CHECK(n == 19 && memcmp(b, "HP6ELA  B \0DCS006  ", 19) == 0, "DCS: desenlace de 19 bytes");
    n = dsn_build_keepalive(DSTAR_DCS, "HP6ELA", 'B', "DCS006", 'C', b, sizeof b);
    CHECK(n == 17 && memcmp(b, "HP6ELA B\0DCS006 C", 17) == 0, "DCS: keepalive de 17 bytes");
    n = dsn_build_link(DSTAR_DPLUS, "HP6ELA", 'B', "REF001", 'C', b, sizeof b);
    CHECK(n == 5 && memcmp(b, "\x05\x00\x18\x00\x01", 5) == 0, "DPlus: conexión");
    n = dsn_build_dplus_login("HP6ELA", b);
    CHECK(n == 28 && memcmp(b, "\x1C\xC0\x04\x00HP6ELA\0\0", 12) == 0 && memcmp(b + 20, "DV019999", 8) == 0, "DPlus: login de 28 bytes");
    n = dsn_build_unlink(DSTAR_DPLUS, "HP6ELA", 'B', "REF001", 'C', b, sizeof b);
    CHECK(n == 5 && b[4] == 0, "DPlus: desconexión");
    n = dsn_build_keepalive(DSTAR_DPLUS, "HP6ELA", 'B', "REF001", 'C', b, sizeof b);
    CHECK(n == 3 && memcmp(b, "\x03\x60\x00", 3) == 0, "DPlus: keepalive");

    /* replies from reflectors */
    CHECK(dsn_parse(DSTAR_DEXTRA, (const uint8_t*)"HP6ELA  BCACK", 14, &p) == DSN_ACK, "DExtra ACK");
    CHECK(dsn_parse(DSTAR_DEXTRA, (const uint8_t*)"HP6ELA  BCNAK", 14, &p) == DSN_NAK, "DExtra NAK");
    CHECK(dsn_parse(DSTAR_DEXTRA, (const uint8_t*)"XRF757  ", 9, &p) == DSN_KEEPALIVE && strcmp(p.peer, "XRF757") == 0, "DExtra keepalive del reflector");
    CHECK(dsn_parse(DSTAR_DEXTRA, (const uint8_t*)"DISCONNECTED", 12, &p) == DSN_DISCONNECTED, "DExtra DISCONNECTED");
    CHECK(dsn_parse(DSTAR_DEXTRA, (const uint8_t*)"XRF757  CB", 11, &p) == DSN_ACK, "DExtra ACK de revisión 2 (XRF)");
    CHECK(dsn_parse(DSTAR_DCS, (const uint8_t*)"HP6ELA  BCACK", 14, &p) == DSN_ACK, "DCS ACK");
    CHECK(dsn_parse(DSTAR_DCS, (const uint8_t*)"DCS006CHP6ELA BB\x0A\x00   ", 22, &p) == DSN_KEEPALIVE, "DCS keepalive de 22 bytes (xlxd)");
    CHECK(dsn_parse(DSTAR_DPLUS, (const uint8_t*)"\x08\xC0\x04\x00OKRW", 8, &p) == DSN_DPLUS_OK, "DPlus OKRW");
    CHECK(dsn_parse(DSTAR_DPLUS, (const uint8_t*)"\x08\xC0\x04\x00" "BUSY", 8, &p) == DSN_DPLUS_BUSY, "DPlus BUSY");
    CHECK(dsn_parse(DSTAR_DPLUS, (const uint8_t*)"\x05\x00\x18\x00\x01", 5, &p) == DSN_DPLUS_CONNECTED, "DPlus eco de conexión");

    /* header and voice packets */
    dstar_header h; dstar_header_make(&h, "HP6ELA", "    ", 'B', "XRF757", 'C');
    const uint8_t st[2] = {0x34, 0x12};
    uint8_t ambe[9] = {1, 2, 3, 4, 5, 6, 7, 8, 9}, slow[3] = {0xAA, 0xBB, 0xCC};
    for (int pr = 1; pr <= 3; pr++) {
        dstar_proto pp = (dstar_proto)pr;
        n = dsn_build_header(pp, st, &h, b, sizeof b);
        if (pp == DSTAR_DCS) CHECK(n == 0, "DCS sin paquete de cabecera");
        else {
            CHECK(n == (pp == DSTAR_DPLUS ? 58u : 56u), "%s: cabecera de %zu bytes", dstar_proto_name(pp), n);
            CHECK(dsn_parse(pp, b, n, &p) == DSN_HEADER && p.header.crc_ok && memcmp(p.header.my, "HP6ELA  ", 8) == 0 && p.stream[0] == 0x34, "%s: cabecera analizada", dstar_proto_name(pp));
            b[(pp == DSTAR_DPLUS ? 2 : 0) + 20] ^= 1;
            CHECK(dsn_parse(pp, b, n, &p) == DSN_HEADER && !p.header.crc_ok, "%s: cabecera alterada → CRC no válido", dstar_proto_name(pp));
        }
        for (int seq = 0; seq < 21; seq++) {
            n = dsn_build_voice(pp, st, seq, 0, ambe, slow, &h, 1000u + (uint32_t)seq, "HELLO", b, sizeof b);
            CHECK(n == (pp == DSTAR_DCS ? 100u : pp == DSTAR_DPLUS ? 29u : 27u), "%s: voz %d de %zu bytes", dstar_proto_name(pp), seq, n);
            CHECK(dsn_parse(pp, b, n, &p) == DSN_VOICE && p.seq == seq && !p.last && memcmp(p.ambe, ambe, 9) == 0 && memcmp(p.slow, slow, 3) == 0,
                  "%s: voz %d analizada", dstar_proto_name(pp), seq);
            if (pp == DSTAR_DCS) CHECK(p.has_header && p.dcs_counter == 1000u + (uint32_t)seq && strcmp(p.dcs_text, "HELLO") == 0 && b[63] == 0x21 && b[61] == 0x01, "DCS: cabecera, contador y texto");
        }
        n = dsn_build_voice(pp, st, 7, 1, NULL, NULL, &h, 5, "", b, sizeof b);
        CHECK(n == (pp == DSTAR_DCS ? 100u : pp == DSTAR_DPLUS ? 32u : 27u) && dsn_parse(pp, b, n, &p) == DSN_VOICE && p.last && p.seq == 7, "%s: fin de transmisión", dstar_proto_name(pp));
        if (pp == DSTAR_DEXTRA) CHECK(memcmp(b + 15, dstar_end_ambe, 9) == 0 && memcmp(b + 24, dstar_end_slow, 3) == 0, "DExtra: patrón de fin");
        CHECK(dsn_parse(pp, b, n - 1, &p) == DSN_INVALID || pp == DSTAR_DCS, "%s: longitud corta rechazada", dstar_proto_name(pp));
    }

    /* DPlus registration request and reply */
    uint8_t au[56];
    CHECK(dsn_build_dplus_auth("hp6ela", au) == 56 && au[0] == 0x38 && au[1] == 0xC0 && au[2] == 0x01 && memcmp(au + 4, "HP6ELA  DV019999", 16) == 0
          && memcmp(au + 28, "W7IB2", 5) == 0 && memcmp(au + 40, "DHS0257", 7) == 0 && au[55] == ' ', "DPlus: petición de registro de 56 bytes");
    {
        uint8_t r[8 + 3 * 26 + 8 + 26]; memset(r, 0, sizeof r);
        size_t l1 = 8 + 3 * 26;
        r[0] = (uint8_t)l1; r[1] = 0xC0; r[2] = 0x01;
        const char* names[3] = {"REF001  ", "XRF002  ", "REF030  "};
        for (int i = 0; i < 3; i++) {
            uint8_t* e = r + 8 + i * 26; memset(e, ' ', 26);
            memcpy(e, "192.0.2.1", 9); memcpy(e + 16, names[i], 8); e[25] = i == 2 ? 0x00 : 0x80;
        }
        uint8_t* q = r + l1; q[0] = 8 + 26; q[1] = 0xC0; q[2] = 0x01;
        memset(q + 8, ' ', 26); memcpy(q + 8, "198.51.100.9", 12); memcpy(q + 8 + 16, "REF100  ", 8); q[8 + 25] = 0x80;
        uint32_t ne = 0, na = 0;
        CHECK(dsn_parse_dplus_auth(r, sizeof r, &ne, &na) == 2 && ne == 4 && na == 2, "DPlus: respuesta de registro (%u entradas, %u REF activos)", ne, na);
        r[2] = 0x02;
        CHECK(dsn_parse_dplus_auth(r, sizeof r, &ne, &na) == -1, "DPlus: respuesta mal formada");
        CHECK(dsn_parse_dplus_auth(r, 1, &ne, &na) == 0, "DPlus: respuesta vacía");
    }

    /* random datagrams never crash and never produce out-of-range fields */
    uint32_t rng = 12345;
    for (int i = 0; i < 200000; i++) {
        size_t len = (size_t)(rng % 120); rng = rng * 1664525u + 1013904223u;
        for (size_t k = 0; k < len; k++) { b[k] = (uint8_t)(rng >> 24); rng = rng * 1664525u + 1013904223u; }
        if (i % 7 == 0 && len >= 4) memcpy(b, (i % 2) ? "DSVT" : "0001", 4);
        for (int pr = 1; pr <= 3; pr++) {
            dsn_type t = dsn_parse((dstar_proto)pr, b, len, &p);
            if (t == DSN_VOICE) CHECK(p.seq < 21 && p.ambe && p.slow, "aleatorio: voz con campos válidos");
        }
    }
}

/* ---------------------------------------------------------------- voice */
static void speech(int16_t* pcm, int frame) {
    for (int i = 0; i < 160; i++) {
        double t = (frame * 160 + i) / 8000.0;
        double f0 = 130 + 30 * sin(2 * DS_PI * 0.8 * t), env = 0.55 + 0.45 * sin(2 * DS_PI * 3 * t), s = 0;
        for (int h = 1; h <= 10; h++) s += sin(2 * DS_PI * f0 * h * t) / h;
        pcm[i] = (int16_t)(5000 * env * s);
    }
}

typedef struct { uint8_t d[DSTAR_MAX_PACKET]; size_t n; } pkt;

static int make_stream(dstar_proto pp, pkt* out, int frames, const char* text) {
    dsv_tx* tx = dsv_tx_create();
    dstar_header h; dstar_header_make(&h, "HP6ELA", "    ", 'B', pp == DSTAR_DPLUS ? "REF001" : pp == DSTAR_DCS ? "DCS006" : "XRF757", 'C');
    const uint8_t st[2] = {0x21, 0x43};
    dsv_tx_start(tx, pp, st, &h, text);
    int k = 0;
    size_t n = dsv_tx_header(tx, out[k].d, sizeof out[k].d);
    if (n) out[k++].n = n;
    for (int f = 0; f < frames; f++) {
        int16_t pcm[160]; speech(pcm, f);
        out[k].n = dsv_tx_pcm(tx, pcm, out[k].d, sizeof out[k].d); k++;
    }
    out[k].n = dsv_tx_finish(tx, out[k].d, sizeof out[k].d); k++;
    CHECK(dsv_tx_frames(tx) == (uint32_t)frames, "%s: tramas codificadas", dstar_proto_name(pp));
    dsv_tx_free(tx);
    return k;
}

static void test_voice(void) {
    pkt* s = calloc(200, sizeof(pkt));
    int16_t* pcm = calloc(DSV_MAX_SAMPLES, sizeof(int16_t));
    for (int pr = 1; pr <= 3; pr++) {
        dstar_proto pp = (dstar_proto)pr;
        int k = make_stream(pp, s, 105, "VOICE TEST");
        dsv_rx* rx = dsv_rx_create();
        dsv_rx_info info, ended;
        int starts = 0, ends = 0; long samples = 0; double energy = 0;
        for (int i = 0; i < k; i++) {
            dsn_packet p;
            CHECK(dsn_parse(pp, s[i].d, s[i].n, &p) != DSN_INVALID, "%s: paquete %d válido", dstar_proto_name(pp), i);
            int m = dsv_rx_packet(rx, &p, pcm, &info, &ended);
            if (info.event == DSV_EV_START) starts++;
            if (info.event == DSV_EV_END) ends++;
            samples += m;
            for (int j = 0; j < m; j++) energy += (double)pcm[j] * pcm[j];
        }
        CHECK(starts == 1 && ends == 1 && info.terminated, "%s: una llamada con terminador", dstar_proto_name(pp));
        CHECK(info.frames == 105 && info.lost == 0 && info.duplicates == 0 && info.concealed == 0 && samples == 105 * 160, "%s: 105 tramas sin pérdidas", dstar_proto_name(pp));
        CHECK(info.has_header && memcmp(info.header.my, "HP6ELA  ", 8) == 0, "%s: indicativo", dstar_proto_name(pp));
        CHECK(strcmp(info.text, "VOICE TEST          ") == 0 || strncmp(info.text, "VOICE TEST", 10) == 0, "%s: texto «%s»", dstar_proto_name(pp), info.text);
        CHECK(info.fec_errors == 0 && info.bad_frames == 0, "%s: sin errores de FEC", dstar_proto_name(pp));
        double rms = sqrt(energy / (double)(samples ? samples : 1));
        CHECK(rms > 500, "%s: audio decodificado con voz (RMS %.0f)", dstar_proto_name(pp), rms);
        /* stragglers of the ended stream are ignored */
        dsn_packet p; dsn_parse(pp, s[k - 2].d, s[k - 2].n, &p);
        dsv_rx_packet(rx, &p, pcm, &info, &ended);
        CHECK(!dsv_rx_active(rx), "%s: paquete rezagado tras el fin ignorado", dstar_proto_name(pp));
        dsv_rx_free(rx);
    }

    /* loss, duplicates and late packets (DExtra) */
    int k = make_stream(DSTAR_DEXTRA, s, 60, NULL);
    dsv_rx* rx = dsv_rx_create();
    dsv_rx_info info, ended;
    for (int i = 0; i < k; i++) {
        if (i == 10 || i == 11 || i == 12) continue;                       /* 3 frames lost */
        dsn_packet p; dsn_parse(DSTAR_DEXTRA, s[i].d, s[i].n, &p);
        dsv_rx_packet(rx, &p, pcm, &info, &ended);
        if (i == 20) dsv_rx_packet(rx, &p, pcm, &info, &ended);            /* duplicate */
        if (i == 30) { dsn_packet q; dsn_parse(DSTAR_DEXTRA, s[28].d, s[28].n, &q); dsv_rx_packet(rx, &q, pcm, &info, &ended); }  /* late */
    }
    CHECK(info.lost == 3 && info.concealed == 3 && info.duplicates == 1 && info.out_of_order == 1 && info.frames == 57 && info.terminated,
          "pérdidas %u, ocultadas %u, duplicados %u, tardíos %u, tramas %u", info.lost, info.concealed, info.duplicates, info.out_of_order, info.frames);
    dsv_rx_free(rx);

    /* late entry: no header packet; the header comes from the slow data */
    k = make_stream(DSTAR_DEXTRA, s, 120, "LATE");
    rx = dsv_rx_create();
    int updated = 0;
    for (int i = 5; i < k; i++) {
        dsn_packet p; dsn_parse(DSTAR_DEXTRA, s[i].d, s[i].n, &p);
        dsv_rx_packet(rx, &p, pcm, &info, &ended);
        if (info.event == DSV_EV_UPDATE) updated++;
    }
    CHECK(info.late_entry && info.has_header && info.header_from_slow_data && updated >= 1 && memcmp(info.header.my, "HP6ELA  ", 8) == 0,
          "entrada tardía: cabecera recuperada de los datos lentos");
    dsv_rx_free(rx);

    /* a new stream closes the previous call; a header with a wrong CRC is dropped */
    k = make_stream(DSTAR_DEXTRA, s, 30, NULL);
    rx = dsv_rx_create();
    for (int i = 0; i < 15; i++) { dsn_packet p; dsn_parse(DSTAR_DEXTRA, s[i].d, s[i].n, &p); dsv_rx_packet(rx, &p, pcm, &info, &ended); }
    pkt other = s[0]; other.d[12] = 0x99;                                   /* another stream id */
    dsn_packet p; dsn_parse(DSTAR_DEXTRA, other.d, other.n, &p);
    dsv_rx_packet(rx, &p, pcm, &info, &ended);
    CHECK(ended.event == DSV_EV_END && !ended.terminated && ended.frames == 14 && info.event == DSV_EV_START, "flujo nuevo: la llamada anterior se cierra");
    pkt bad = s[0]; bad.d[12] = 0x77; bad.d[30] ^= 0x20;
    dsn_parse(DSTAR_DEXTRA, bad.d, bad.n, &p);
    dsv_rx_packet(rx, &p, pcm, &info, &ended);
    CHECK(info.header_crc_errors == 1 && info.event == DSV_EV_NONE, "cabecera con CRC erróneo descartada");
    CHECK(dsv_rx_idle(rx, 2000, 1500, &info) == 1 && info.event == DSV_EV_END && !info.terminated, "fin por inactividad");
    dsv_rx_free(rx);
    free(s); free(pcm);
}

/* ---------------------------------------------------------------- links */
typedef struct { pkt out[64]; int n; dsl_event last; int states; dsl_state seen[32]; int packets; } sim;
static int sim_send(void* c, const uint8_t* d, size_t n) { sim* s = c; if (s->n < 64) { memcpy(s->out[s->n].d, d, n); s->out[s->n].n = n; s->n++; } return 0; }
static void sim_ev(void* c, const dsl_event* e) { sim* s = c; if (e->kind == 1) { s->last = *e; if (s->states < 32) s->seen[s->states++] = e->state; } else s->packets++; }

static void test_links(void) {
    dsl_config c;
    CHECK(!dsl_config_init(&c, DSTAR_DEXTRA, "HP6ELA", 'b', "XRF757", 'C'), "módulo local en minúscula no válido");
    CHECK(!dsl_config_init(&c, DSTAR_DEXTRA, "HP6ELA", 'B', "XYZ757", 'C'), "reflector no válido");
    CHECK(!dsl_config_init(&c, DSTAR_DEXTRA, "ABCDEF", 'B', "XRF757", 'C'), "indicativo no válido");

    for (int pr = 1; pr <= 3; pr++) {
        dstar_proto pp = (dstar_proto)pr;
        const char* ref = pp == DSTAR_DPLUS ? "REF001" : pp == DSTAR_DCS ? "DCS006" : "XRF757";
        CHECK(dsl_config_init(&c, pp, "hp6ela", 'B', ref, 'C'), "%s: configuración", dstar_proto_name(pp));
        sim* s = calloc(1, sizeof *s);
        dsl* l = dsl_create(&c, sim_send, sim_ev, s);
        uint64_t t = 1000;
        dsl_start(l, t);
        CHECK(dsl_get_state(l) == DSL_LINKING && s->n == 1 && s->out[0].n == (pp == DSTAR_DCS ? 519u : pp == DSTAR_DPLUS ? 5u : 11u), "%s: petición de enlace", dstar_proto_name(pp));
        CHECK(dsl_send_data(l, (const uint8_t*)"x", 1) == -1, "%s: sin enlace no se envía voz", dstar_proto_name(pp));
        if (pp == DSTAR_DPLUS) {
            dsl_handle(l, (const uint8_t*)"\x05\x00\x18\x00\x01", 5, t + 50);
            CHECK(s->n == 2 && s->out[1].n == 28, "DPlus: login tras el eco");
            dsl_handle(l, (const uint8_t*)"\x08\xC0\x04\x00OKRW", 8, t + 100);
        } else {
            dsl_handle(l, (const uint8_t*)"HP6ELA  BCACK", 14, t + 100);
        }
        CHECK(dsl_get_state(l) == DSL_LINKED && s->last.state == DSL_LINKED, "%s: enlazado", dstar_proto_name(pp));
        dsl_stats st; dsl_get_stats(l, &st);
        CHECK(st.link_rtt_ms == 100 && st.links == 1, "%s: RTT del enlace %u ms", dstar_proto_name(pp), st.link_rtt_ms);
        CHECK(dsl_send_data(l, (const uint8_t*)"x", 1) == -2, "%s: TX deshabilitada en el núcleo", dstar_proto_name(pp));
        dsl_set_tx_allowed(l, 1);
        CHECK(dsl_send_data(l, (const uint8_t*)"x", 1) == 0, "%s: TX habilitada", dstar_proto_name(pp));
        /* keepalives */
        int before = s->n;
        uint32_t ka = pp == DSTAR_DPLUS ? 1000 : pp == DSTAR_DCS ? 5000 : 10000;
        for (uint64_t x = t + 100; x <= t + 100 + 3 * ka; x += 100) { dsl_tick(l, x); if (x % 2000 == 0) dsl_handle(l, (const uint8_t*)"\x03\x60\x00", 3, x); if (pp != DSTAR_DPLUS && x % 2000 == 0) dsl_handle(l, (const uint8_t*)"XRF757  ", 9, x); }
        CHECK(s->n - before >= 3 && s->n - before <= 4, "%s: keepalives cada %u ms (%d)", dstar_proto_name(pp), ka, s->n - before);
        t += 100 + 3 * ka;
        /* voice from the reflector reaches the session (DPlus: only the linked module) */
        dstar_header h; dstar_header_make(&h, "W1AW", "    ", 'B', ref, pp == DSTAR_DPLUS ? 'B' : 'C');
        uint8_t b[DSTAR_MAX_PACKET]; const uint8_t sid[2] = {1, 2};
        uint8_t ambe[9] = {0}, slow[3] = {0};
        int p0 = s->packets;
        size_t n = pp == DSTAR_DCS ? dsn_build_voice(pp, sid, 0, 0, ambe, slow, &h, 0, "", b, sizeof b) : dsn_build_header(pp, sid, &h, b, sizeof b);
        dsl_handle(l, b, n, t);
        n = dsn_build_voice(pp, sid, 1, 0, ambe, slow, &h, 1, "", b, sizeof b);
        dsl_handle(l, b, n, t);
        if (pp == DSTAR_DPLUS) {
            CHECK(s->packets == p0 + 1, "DPlus: cabecera del módulo B descartada; su voz pasa como entrada tardía (%d)", s->packets - p0);
            p0 = s->packets;
            dstar_header_make(&h, "W1AW", "    ", 'B', ref, 'C');
            n = dsn_build_header(pp, sid, &h, b, sizeof b); dsl_handle(l, b, n, t);
            n = dsn_build_voice(pp, sid, 1, 0, ambe, slow, &h, 1, "", b, sizeof b); dsl_handle(l, b, n, t);
        }
        CHECK(s->packets == p0 + 2, "%s: cabecera y voz entregadas (%d)", dstar_proto_name(pp), s->packets - p0);
        /* silence from the reflector: link lost, TX disabled, retried with backoff */
        uint64_t lost = c.lost_ms;
        dsl_tick(l, t + lost);
        CHECK(dsl_get_state(l) == DSL_BACKOFF && s->last.reason == DSL_R_LINK_LOST, "%s: enlace perdido", dstar_proto_name(pp));
        CHECK(dsl_send_data(l, (const uint8_t*)"x", 1) == -1, "%s: tras la pérdida no se envía", dstar_proto_name(pp));
        dsl_network_restored(l, t + lost + 1);
        CHECK(dsl_get_state(l) == DSL_LINKING, "%s: red restablecida → enlazando", dstar_proto_name(pp));
        if (pp == DSTAR_DPLUS) { dsl_handle(l, (const uint8_t*)"\x05\x00\x18\x00\x01", 5, t + lost + 2); dsl_handle(l, (const uint8_t*)"\x08\xC0\x04\x00OKRW", 8, t + lost + 3); }
        else dsl_handle(l, (const uint8_t*)"HP6ELA  BCACK", 14, t + lost + 3);
        CHECK(dsl_get_state(l) == DSL_LINKED && dsl_send_data(l, (const uint8_t*)"x", 1) == -2, "%s: reenlazado con la TX deshabilitada", dstar_proto_name(pp));
        /* the reflector closes the link */
        if (pp == DSTAR_DPLUS) dsl_handle(l, (const uint8_t*)"\x05\x00\x18\x00\x00", 5, t + lost + 100);
        else if (pp == DSTAR_DCS) dsl_handle(l, (const uint8_t*)"HP6ELA B\0DCS006 \0\0\0", 19, t + lost + 100);
        else dsl_handle(l, (const uint8_t*)"DISCONNECTED", 12, t + lost + 100);
        CHECK(dsl_get_state(l) == DSL_BACKOFF && s->last.reason == DSL_R_REMOTE_UNLINK, "%s: desenlace remoto", dstar_proto_name(pp));
        /* manual stop sends the unlink */
        s->n = 0;
        dsl_stop(l, t + lost + 200);
        CHECK(dsl_get_state(l) == DSL_IDLE && s->n == 0, "%s: parada en espera sin enviar", dstar_proto_name(pp));
        dsl_start(l, t + lost + 10000);
        if (pp == DSTAR_DPLUS) { dsl_handle(l, (const uint8_t*)"\x05\x00\x18\x00\x01", 5, t + lost + 10001); dsl_handle(l, (const uint8_t*)"\x08\xC0\x04\x00OKRW", 8, t + lost + 10002); }
        else dsl_handle(l, (const uint8_t*)"HP6ELA  BCACK", 14, t + lost + 10002);
        s->n = 0;
        dsl_stop(l, t + lost + 10100);
        CHECK(s->n == 2 && s->out[0].n == (pp == DSTAR_DCS ? 19u : pp == DSTAR_DPLUS ? 5u : 11u), "%s: desenlace al parar", dstar_proto_name(pp));
        dsl_free(l);

        /* refusal: no retries */
        memset(s, 0, sizeof *s);
        l = dsl_create(&c, sim_send, sim_ev, s);
        dsl_start(l, 0);
        if (pp == DSTAR_DPLUS) { dsl_handle(l, (const uint8_t*)"\x05\x00\x18\x00\x01", 5, 10); dsl_handle(l, (const uint8_t*)"\x08\xC0\x04\x00" "BUSY", 8, 20); }
        else dsl_handle(l, (const uint8_t*)"HP6ELA  BCNAK", 14, 20);
        int sent = s->n;
        for (uint64_t x = 0; x < 200000; x += 500) dsl_tick(l, x);
        CHECK(dsl_get_state(l) == DSL_IDLE && s->last.reason == DSL_R_REFUSED && s->n == sent, "%s: rechazo sin reintentos", dstar_proto_name(pp));
        dsl_free(l);

        /* no reply: three attempts, then backoff */
        memset(s, 0, sizeof *s);
        l = dsl_create(&c, sim_send, sim_ev, s);
        dsl_start(l, 0);
        for (uint64_t x = 0; x <= 6000; x += 100) dsl_tick(l, x);
        CHECK(dsl_get_state(l) == DSL_BACKOFF && s->last.reason == DSL_R_NO_REPLY && s->n == 3, "%s: tres intentos y espera (%d)", dstar_proto_name(pp), s->n);
        dsl_free(l);
        free(s);
    }
}

int main(void) {
    test_header();
    test_slow_data();
    test_packets();
    test_voice();
    test_links();
    printf("test_dstar: %d comprobaciones, %d fallos\n", checks, fails);
    return fails ? 1 : 0;
}

// SPDX-License-Identifier: GPL-3.0-or-later
// Phase I lab: the D-STAR core (Sources/CDVDSTAR) against a real xlxd reflector (LX3JL/xlxd, built from source and
// run on the loopback interface by run_xlxd_lab.sh). Three clients of this core link to module C over the three
// protocols (DExtra, DCS, DPlus) and transmit to each other through the reflector. Because xlxd relays D-STAR to
// D-STAR without transcoding, every AMBE frame received must be byte-identical to the frame sent: this checks the
// packet formats of both directions of each protocol against an independent implementation. The audio is real speech
// (frames of a DVSI chip from ircDDBGateway, decoded and re-encoded by this project's encoder).
//
// Usage: xlxd_lab <data/en_US.ambe> [quick]
// Output: one line per check ("OK …" / "FALLO …") and "RESULTADO GLOBAL: OK|FALLO".
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#include "dvcodec/dv_vocoder.h"
#include "dvdstar/dstar.h"
#include "dvdstar/dstar_voice.h"

static int fails, oks;
#define CHECK(c, ...) do { if (c) { oks++; printf("OK    "); } else { fails++; printf("FALLO "); } printf(__VA_ARGS__); printf("\n"); fflush(stdout); } while (0)

static uint64_t now_ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (uint64_t)t.tv_sec * 1000u + (uint64_t)t.tv_nsec / 1000000u; }

#define MAXF 400
typedef struct {
    const char* name;
    dstar_proto proto;
    char call[8], module, refmod;
    int fd;
    struct sockaddr_in to;
    dsl* link;
    dsv_rx* rx;
    dsl_state state; dsl_reason reason;
    int calls, ends, terminated;
    char last_my[9], last_text[21];
    uint8_t rx_ambe[MAXF][9];
    int rx_n;
    double rx_energy; long rx_samples;
} client;

static int csend(void* ctx, const uint8_t* d, size_t n) {
    client* c = ctx;
    return (int)sendto(c->fd, d, n, 0, (struct sockaddr*)&c->to, sizeof c->to);
}

static void cevent(void* ctx, const dsl_event* e) {
    client* c = ctx;
    if (e->kind == 1) { c->state = e->state; c->reason = e->reason; return; }
    const dsn_packet* p = e->packet;
    static int16_t pcm[DSV_MAX_SAMPLES];
    dsv_rx_info info, ended;
    int n = dsv_rx_packet(c->rx, p, pcm, &info, &ended);
    if (ended.event == DSV_EV_END) c->ends++;
    if (info.event == DSV_EV_START) c->calls++;
    if (info.event == DSV_EV_END) { c->ends++; c->terminated = info.terminated; }
    if (info.has_header) { memcpy(c->last_my, info.header.my, 8); c->last_my[8] = 0; }
    if (info.text[0]) { memcpy(c->last_text, info.text, 20); c->last_text[20] = 0; }
    if (p->type == DSN_VOICE && !p->last && c->rx_n < MAXF) memcpy(c->rx_ambe[c->rx_n++], p->ambe, 9);
    for (int i = 0; i < n; i++) c->rx_energy += (double)pcm[i] * pcm[i];
    c->rx_samples += n;
}

static void cinit(client* c, const char* name, dstar_proto p, const char* call, char module, char refmod, int port) {
    memset(c, 0, sizeof *c);
    c->name = name; c->proto = p; strncpy(c->call, call, 7); c->module = module; c->refmod = refmod;
    c->fd = socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in me; memset(&me, 0, sizeof me); me.sin_family = AF_INET; me.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    bind(c->fd, (struct sockaddr*)&me, sizeof me);
    fcntl(c->fd, F_SETFL, O_NONBLOCK);
    c->to.sin_family = AF_INET; c->to.sin_port = htons((uint16_t)port); c->to.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    dsl_config cfg;
    if (!dsl_config_init(&cfg, p, call, module, "XLX999", refmod)) { printf("configuración no válida para %s\n", name); exit(2); }
    c->link = dsl_create(&cfg, csend, cevent, c);
    c->rx = dsv_rx_create();
}

static void creset_rx(client* c) { c->calls = c->ends = c->terminated = 0; c->rx_n = 0; c->rx_energy = 0; c->rx_samples = 0; c->last_my[0] = c->last_text[0] = 0; }

static client* all[8]; static int nall;

static void pump(uint64_t t) {
    struct pollfd pf[8];
    for (int i = 0; i < nall; i++) { pf[i].fd = all[i]->fd; pf[i].events = POLLIN; }
    poll(pf, (nfds_t)nall, 2);
    for (int i = 0; i < nall; i++) {
        uint8_t b[2048];
        for (;;) {
            ssize_t n = recv(all[i]->fd, b, sizeof b, 0);
            if (n <= 0) break;
            dsl_handle(all[i]->link, b, (size_t)n, t);
        }
        dsl_tick(all[i]->link, t);
    }
}

static void wait_ms(uint64_t ms) { uint64_t end = now_ms() + ms; while (now_ms() < end) pump(now_ms()); }

/* real speech: the DVSI frames decoded to PCM */
static int16_t* speech; static int speech_frames;

static int sent_n; static uint8_t sent_ambe[MAXF][9];

/* Transmits `frames` frames from `c` (header, voice every 20 ms, end), keeping the AMBE bytes sent. */
static int transmit(client* c, int frames, const char* text) {
    dsv_tx* tx = dsv_tx_create();
    dstar_header h; dstar_header_make(&h, c->call, "LAB ", c->module, "XLX999", c->refmod);
    uint8_t sid[2] = {(uint8_t)(rand() & 0xFF), (uint8_t)(1 + (rand() % 254))};
    dsv_tx_start(tx, c->proto, sid, &h, text);
    dsl_set_tx_allowed(c->link, 1);
    uint8_t b[DSTAR_MAX_PACKET]; size_t n; int errs = 0;
    sent_n = 0;
    if ((n = dsv_tx_header(tx, b, sizeof b))) errs += dsl_send_data(c->link, b, n) != 0;
    uint64_t t = now_ms();
    size_t off = c->proto == DSTAR_DCS ? 46 : c->proto == DSTAR_DPLUS ? 17 : 15;
    for (int f = 0; f < frames; f++) {
        n = dsv_tx_pcm(tx, speech + (size_t)(f % speech_frames) * 160, b, sizeof b);
        if (sent_n < MAXF) memcpy(sent_ambe[sent_n++], b + off, 9);
        errs += dsl_send_data(c->link, b, n) != 0;
        t += 20;
        while (now_ms() < t) pump(now_ms());
    }
    n = dsv_tx_finish(tx, b, sizeof b);
    errs += dsl_send_data(c->link, b, n) != 0;
    dsl_set_tx_allowed(c->link, 0);
    dsv_tx_free(tx);
    wait_ms(1500);           /* xlxd refreshes its DPlus client list once per second */
    return errs;
}

/* longest run of received frames identical to the frames sent, in order */
static int identical_run(const client* c) {
    int best = 0;
    for (int s = 0; s < sent_n; s++) {
        for (int r = 0; r < c->rx_n; r++) {
            int k = 0;
            while (s + k < sent_n && r + k < c->rx_n && memcmp(sent_ambe[s + k], c->rx_ambe[r + k], 9) == 0) k++;
            if (k > best) best = k;
        }
        if (best == sent_n) break;
    }
    return best;
}

static void expect_rx(const client* c, const char* call, int frames) {
    int run = identical_run(c);
    double rms = c->rx_samples ? sqrt(c->rx_energy / (double)c->rx_samples) : 0;
    CHECK(c->calls == 1 && c->ends >= 1 && c->terminated, "%s recibe de %s: una llamada con terminador (llamadas %d, fines %d)", c->name, call, c->calls, c->ends);
    CHECK(c->rx_n >= frames - 2 && run >= frames - 2, "%s recibe de %s: %d tramas, %d idénticas a las enviadas (de %d)", c->name, call, c->rx_n, run, frames);
    CHECK(strncmp(c->last_my, call, strlen(call)) == 0, "%s: MYCALL «%s»", c->name, c->last_my);
    CHECK(rms > 300, "%s: audio decodificado con voz (RMS %.0f)", c->name, rms);
}

int main(int argc, char** argv) {
    if (argc < 2) { fprintf(stderr, "uso: %s data/en_US.ambe [quick]\n", argv[0]); return 2; }
    int quick = argc > 2 && strcmp(argv[2], "quick") == 0;
    FILE* f = fopen(argv[1], "rb"); if (!f) { perror(argv[1]); return 2; }
    static uint8_t buf[40000]; size_t len = fread(buf, 1, sizeof buf, f); fclose(f);
    speech_frames = (int)((len - 4) / 9); if (speech_frames > 600) speech_frames = 600;
    speech = calloc((size_t)speech_frames * 160, sizeof(int16_t));
    dvv_decoder* dec = dvv_decoder_create(DVV_DSTAR_2400);
    for (int i = 0; i < speech_frames; i++) { uint8_t fec[9]; dvv_frame_info fi; dvv_dstar_dv_to_fec(buf + 4 + i * 9, fec); dvv_decode_fec(dec, fec, speech + (size_t)i * 160, &fi); }
    dvv_decoder_free(dec);
    srand(7);

    static client A, B, C, D, E;
    cinit(&A, "A (DExtra)", DSTAR_DEXTRA, "XX1AA", 'B', 'C', DSTAR_DEXTRA_PORT);
    cinit(&B, "B (DCS)", DSTAR_DCS, "XX2BB", 'B', 'C', DSTAR_DCS_PORT);
    cinit(&C, "C (DPlus)", DSTAR_DPLUS, "XX3CC", 'B', 'C', DSTAR_DPLUS_PORT);
    all[nall++] = &A; all[nall++] = &B; all[nall++] = &C;
    uint64_t t0 = now_ms();
    dsl_start(A.link, t0); dsl_start(B.link, t0); dsl_start(C.link, t0);
    while (now_ms() - t0 < 6000 && !(A.state == DSL_LINKED && B.state == DSL_LINKED && C.state == DSL_LINKED)) pump(now_ms());
    dsl_stats s;
    dsl_get_stats(A.link, &s); CHECK(A.state == DSL_LINKED, "DExtra enlazado con xlxd (ACK, %u ms)", s.link_rtt_ms);
    dsl_get_stats(B.link, &s); CHECK(B.state == DSL_LINKED, "DCS enlazado con xlxd (ACK, %u ms)", s.link_rtt_ms);
    dsl_get_stats(C.link, &s); CHECK(C.state == DSL_LINKED, "DPlus enlazado con xlxd (eco + OKRW, %u ms)", s.link_rtt_ms);
    wait_ms(500);

    /* 1: DExtra → DCS (DPlus has no module yet: xlxd assigns it with its first transmission) */
    creset_rx(&A); creset_rx(&B); creset_rx(&C);
    CHECK(transmit(&A, 150, "HP6ELA LAB DEXTRA") == 0, "A transmite 150 tramas por DExtra sin errores de envío");
    expect_rx(&B, "XX1AA", 150);
    CHECK(C.calls == 0, "C (DPlus) no recibe antes de transmitir (xlxd fija su módulo con la primera TX)");

    /* 2: DPlus → DExtra and DCS */
    creset_rx(&A); creset_rx(&B); creset_rx(&C);
    CHECK(transmit(&C, 100, "HP6ELA LAB DPLUS") == 0, "C transmite 100 tramas por DPlus");
    expect_rx(&A, "XX3CC", 100);
    expect_rx(&B, "XX3CC", 100);
    CHECK(strncmp(A.last_text, "HP6ELA LAB DPLUS", 16) == 0, "A recibe el mensaje de texto de los datos lentos: «%s»", A.last_text);

    /* 3: DCS → DExtra and DPlus */
    creset_rx(&A); creset_rx(&B); creset_rx(&C);
    CHECK(transmit(&B, 100, "HP6ELA LAB DCS") == 0, "B transmite 100 tramas por DCS");
    expect_rx(&A, "XX2BB", 100);
    expect_rx(&C, "XX2BB", 100);

    /* 4: another module hears nothing; a blacklisted station is refused */
    cinit(&E, "E (DExtra, módulo D)", DSTAR_DEXTRA, "XX5EE", 'B', 'D', DSTAR_DEXTRA_PORT);
    cinit(&D, "D (DExtra, lista negra)", DSTAR_DEXTRA, "XX9ZZ", 'B', 'C', DSTAR_DEXTRA_PORT);
    all[nall++] = &E; all[nall++] = &D;
    dsl_start(E.link, now_ms()); dsl_start(D.link, now_ms());
    wait_ms(2500);
    CHECK(E.state == DSL_LINKED, "E enlazado al módulo D");
    CHECK(D.state == DSL_IDLE && D.reason == DSL_R_REFUSED, "D (en la lista negra de xlxd) rechazado con NAK, sin reintentos (estado %s)", dsl_state_name(D.state));
    creset_rx(&A); creset_rx(&B); creset_rx(&C); creset_rx(&E);
    transmit(&A, 50, "");
    CHECK(E.calls == 0 && E.rx_n == 0, "E (módulo D) no recibe el tráfico del módulo C");
    CHECK(B.rx_n >= 48 && C.rx_n >= 48, "B y C reciben la TX de A (%d, %d)", B.rx_n, C.rx_n);

    /* 5: keepalives hold every link past xlxd's inactivity timeouts (DExtra and DCS 60 s, DPlus 30 s) */
    if (!quick) {
        wait_ms(65000);
        CHECK(A.state == DSL_LINKED && B.state == DSL_LINKED && C.state == DSL_LINKED, "tras 65 s sin tráfico los tres enlaces siguen activos");
        creset_rx(&A); creset_rx(&B); creset_rx(&C);
        transmit(&A, 40, "");
        CHECK(B.rx_n >= 38 && C.rx_n >= 38, "xlxd sigue reenviando a B y C después de 65 s (%d, %d)", B.rx_n, C.rx_n);
        dsl_get_stats(A.link, &s); CHECK(s.keepalives_in > 0 && s.losses == 0, "A: %llu keepalives del reflector, sin pérdidas", (unsigned long long)s.keepalives_in);
    }

    /* 6: unlink: after A leaves, its traffic no longer reaches B */
    dsl_stop(A.link, now_ms());
    wait_ms(1500);
    CHECK(dsl_get_state(A.link) == DSL_IDLE, "A desenlazado");
    creset_rx(&A); creset_rx(&B);
    dsl_set_tx_allowed(A.link, 1);
    uint8_t junk[27]; memset(junk, 0, sizeof junk);
    CHECK(dsl_send_data(A.link, junk, sizeof junk) == -1, "A desenlazado no puede enviar voz");
    transmit(&B, 30, "");
    CHECK(A.calls == 0, "A desenlazado no recibe");

    dsl_stop(B.link, now_ms()); dsl_stop(C.link, now_ms()); dsl_stop(E.link, now_ms());
    wait_ms(500);
    printf("comprobaciones: %d OK, %d fallos\nRESULTADO GLOBAL: %s\n", oks, fails, fails ? "FALLO" : "OK");
    return fails ? 1 : 0;
}

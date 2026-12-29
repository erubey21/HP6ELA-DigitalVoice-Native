// P25 lab client on the PRODUCTION core (Sources/CDVP25 + Sources/CDVCodec/dv_vocoder.c).
// Lab only: transmits to 127.0.0.1 exclusively. Output: one JSON line per event.
//   p25_client --port P --callsign C --id N --tg T [--tx in.s16 --ref ref.s16] [--rx out.s16]
//              [--rx-drop %] [--rx-dup %] [--try-tx-blocked] [--lost-ms N --hold-s S --until-relinked]
// SPDX-License-Identifier: GPL-3.0-or-later
#define _POSIX_C_SOURCE 200809L
#if defined(__APPLE__)
#define _DARWIN_C_SOURCE   /* CLOCK_UPTIME_RAW */
#endif
#include "dvp25/p25.h"
#include "dvp25/p25_voice.h"
#include "dvcodec/dv_vocoder.h"
#include <arpa/inet.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

static int sock = -1; static struct sockaddr_in peer;
static double drop_pct = 0, dup_pct = 0;
static FILE* rxout = NULL; static p25v_rx* rx = NULL;
static unsigned rs = 9151;
static unsigned rnd(void) { rs ^= rs << 13; rs ^= rs >> 17; rs ^= rs << 5; return rs; }
/* Same clock as the app (DispatchTime.uptimeNanoseconds = mach_absolute_time, stops during sleep) on macOS; 0.6.2. */
#if defined(__APPLE__)
#define LAB_CLOCK CLOCK_UPTIME_RAW
#else
#define LAB_CLOCK CLOCK_MONOTONIC
#endif
static uint64_t now_ms(void) { struct timespec t; clock_gettime(LAB_CLOCK, &t); return (uint64_t)t.tv_sec * 1000 + (uint64_t)t.tv_nsec / 1000000; }
static p25l_state st = P25L_IDLE; static int links = 0, losses = 0, echo_done = 0; static uint64_t last_rx = 0;

static int on_send(void* c, const uint8_t* d, size_t n) { (void)c; return (int)sendto(sock, d, n, 0, (struct sockaddr*)&peer, sizeof peer); }

static void rx_deliver(const p25n_packet* p) {
    static int16_t pcm[P25V_MAX_SAMPLES];
    p25v_rx_info i;
    int n = p25v_rx_packet(rx, p, pcm, &i);
    if (n > 0 && rxout) fwrite(pcm, 2, (size_t)n, rxout);
    last_rx = now_ms();
    if (i.event == P25V_EV_START) printf("{\"ev\":\"rx_start\"}\n");
    if (i.event == P25V_EV_END) {
        printf("{\"ev\":\"rx_end\",\"src\":%u,\"dst\":%u,\"frames\":%u,\"concealed\":%u,\"lost\":%u,\"dup\":%u,\"encrypted\":%d,\"terminated\":%d}\n",
               i.src, i.dst, i.frames, i.concealed, i.lost, i.duplicates, i.encrypted, i.terminated);
        echo_done = 1;
    }
    fflush(stdout);
}

static void on_event(void* c, const p25l_event* e) {
    (void)c;
    if (e->kind == 1) {
        st = e->state;
        if (e->state == P25L_LINKED) links++;
        if (e->state == P25L_BACKOFF && e->reason == P25L_R_LINK_LOST) losses++;
        printf("{\"ev\":\"state\",\"state\":\"%s\",\"reason\":\"%s\",\"retry_ms\":%u}\n", p25l_state_name(e->state), p25l_reason_name(e->reason), e->retry_ms);
        fflush(stdout);
        return;
    }
    if (e->kind == 2 && e->packet) {
        if (e->packet->type == P25N_VOICE && rnd() % 10000 < (unsigned)(drop_pct * 100)) return;
        rx_deliver(e->packet);
        if (e->packet->type == P25N_VOICE && rnd() % 10000 < (unsigned)(dup_pct * 100)) rx_deliver(e->packet);
    }
}

static void pump(p25l* l, int ms) {
    uint64_t end = now_ms() + (uint64_t)ms;
    do {
        struct pollfd pf = {sock, POLLIN, 0};
        if (poll(&pf, 1, 5) > 0) {
            uint8_t b[512]; struct sockaddr_in from; socklen_t fl = sizeof from;
            ssize_t n = recvfrom(sock, b, sizeof b, 0, (struct sockaddr*)&from, &fl);
            if (n > 0 && from.sin_addr.s_addr == peer.sin_addr.s_addr && from.sin_port == peer.sin_port) p25l_handle(l, b, (size_t)n, now_ms());
        }
        p25l_tick(l, now_ms());
        p25v_rx_info i;
        if (p25v_rx_idle(rx, (uint32_t)(now_ms() - last_rx), 1500, &i)) {
            echo_done = 1;
            printf("{\"ev\":\"rx_end\",\"idle\":1,\"frames\":%u,\"concealed\":%u,\"lost\":%u,\"dup\":%u}\n", i.frames, i.concealed, i.lost, i.duplicates); fflush(stdout);
        }
    } while (now_ms() < end);
}

int main(int argc, char** argv) {
    int port = 42011, id = 1230001, tg = 10100; const char* call = "HP6ELA"; const char* txin = NULL; const char* refout = NULL; const char* rxpath = NULL;
    uint32_t lost_ms = 30000; int hold_s = 0, try_blocked = 0, until_relinked = 0;
    for (int i = 1; i < argc; i++) {
        const char* a = argv[i]; const char* v = i + 1 < argc ? argv[i + 1] : "";
        if (!strcmp(a, "--port")) { port = atoi(v); i++; } else if (!strcmp(a, "--callsign")) { call = v; i++; }
        else if (!strcmp(a, "--id")) { id = atoi(v); i++; } else if (!strcmp(a, "--tg")) { tg = atoi(v); i++; }
        else if (!strcmp(a, "--tx")) { txin = v; i++; } else if (!strcmp(a, "--ref")) { refout = v; i++; } else if (!strcmp(a, "--rx")) { rxpath = v; i++; }
        else if (!strcmp(a, "--rx-drop")) { drop_pct = atof(v); i++; } else if (!strcmp(a, "--rx-dup")) { dup_pct = atof(v); i++; }
        else if (!strcmp(a, "--lost-ms")) { lost_ms = (uint32_t)atoi(v); i++; } else if (!strcmp(a, "--hold-s")) { hold_s = atoi(v); i++; }
        else if (!strcmp(a, "--try-tx-blocked")) try_blocked = 1; else if (!strcmp(a, "--until-relinked")) until_relinked = 1;
    }
    sock = socket(AF_INET, SOCK_DGRAM, 0);
    memset(&peer, 0, sizeof peer); peer.sin_family = AF_INET; peer.sin_port = htons((uint16_t)port);
    inet_pton(AF_INET, "127.0.0.1", &peer.sin_addr);
    if ((ntohl(peer.sin_addr.s_addr) >> 24) != 127) { fprintf(stderr, "solo laboratorio (127/8)\n"); return 2; }
    rx = p25v_rx_create();
    if (rxpath) rxout = fopen(rxpath, "wb");
    p25l_config c; p25l_config_init(&c, call); c.lost_ms = lost_ms; if (lost_ms < 10000) c.poll_ms = 1000;
    p25l* l = p25l_create(&c, on_send, on_event, NULL);
    if (!l) { fprintf(stderr, "configuración no válida\n"); return 2; }
    p25l_start(l, now_ms());
    for (int i = 0; i < 400 && st != P25L_LINKED; i++) pump(l, 25);
    if (st != P25L_LINKED) { printf("{\"ev\":\"fail\",\"why\":\"sin enlace\"}\n"); return 1; }
    p25l_stats s0; p25l_get_stats(l, &s0);
    printf("{\"ev\":\"linked\",\"tg\":%d,\"rtt_ms\":%u}\n", tg, s0.rtt_ms); fflush(stdout);
    if (try_blocked) {   // TX not enabled: the core must send nothing
        uint8_t rec[P25_MAX_RECORD]; size_t n = p25n_build_voice(0, (const uint8_t[11]){0}, (uint32_t)tg, (uint32_t)id, rec);
        int rc = p25l_send_data(l, rec, n);
        p25l_stats s; p25l_get_stats(l, &s);
        printf("{\"ev\":\"tx_blocked\",\"rc\":%d,\"data_out\":%llu}\n", rc, (unsigned long long)s.data_out);
        pump(l, 4000);
        printf("{\"ev\":\"after_blocked\",\"echo\":%d}\n", echo_done); fflush(stdout);
    }
    if (txin) {
        pump(l, 1500);   // let a previous parrot playback finish
        echo_done = 0;
        FILE* f = fopen(txin, "rb"); if (!f) { perror(txin); return 2; }
        FILE* rf = refout ? fopen(refout, "wb") : NULL;
        dvv_encoder* re = dvv_encoder_create(DVV_IMBE4400); dvv_decoder* rd = dvv_decoder_create(DVV_IMBE4400);
        p25v_tx* t = p25v_tx_create(); uint8_t rec[P25_MAX_RECORD];
        p25l_set_tx_allowed(l, 1);
        p25v_tx_start(t, (uint32_t)id, (uint32_t)tg);
        int16_t fr[160]; int frames = 0; uint64_t t0 = now_ms();
        while (fread(fr, 2, 160, f) == 160) {
            size_t n = p25v_tx_pcm(t, fr, rec); if (n) p25l_send_data(l, rec, n);
            if (rf) { uint8_t prm[11]; int16_t o[160]; dvv_encode(re, fr, prm, NULL); dvv_decode_params(rd, prm, o, NULL); fwrite(o, 2, 160, rf); }
            frames++;
            uint64_t due = t0 + (uint64_t)frames * 20; int64_t w = (int64_t)due - (int64_t)now_ms(); if (w > 0) pump(l, (int)w);
        }
        uint8_t end[P25_END_BYTES]; size_t en = p25v_tx_finish(t, end); p25l_send_data(l, end, en);
        if (rf) fclose(rf);
        p25l_set_tx_allowed(l, 0);
        p25l_stats s; p25l_get_stats(l, &s);
        printf("{\"ev\":\"tx_end\",\"frames\":%d,\"records\":%u,\"data_out\":%llu}\n", frames, p25v_tx_records(t), (unsigned long long)s.data_out); fflush(stdout);
        fclose(f); p25v_tx_free(t); dvv_encoder_free(re); dvv_decoder_free(rd);
        uint64_t limit = now_ms() + (uint64_t)(frames * 20 + 15000);
        while (!echo_done && now_ms() < limit) pump(l, 50);
        if (!echo_done) printf("{\"ev\":\"no_echo\"}\n");
    }
    if (hold_s > 0) {
        uint64_t limit = now_ms() + (uint64_t)hold_s * 1000; int seen = 0;
        while (now_ms() < limit) { pump(l, 100); if (losses > 0) seen = 1; if (until_relinked && seen && st == P25L_LINKED) break; }
        printf("{\"ev\":\"hold_end\",\"state\":\"%s\",\"links\":%d,\"losses\":%d}\n", p25l_state_name(st), links, losses);
    }
    p25l_stop(l, now_ms());
    p25l_stats s; p25l_get_stats(l, &s);
    printf("{\"ev\":\"summary\",\"polls\":%llu,\"replies\":%llu,\"data_in\":%llu,\"data_out\":%llu,\"links\":%d,\"losses\":%d,\"rtt_ms\":%u}\n",
           (unsigned long long)s.polls, (unsigned long long)s.replies, (unsigned long long)s.data_in, (unsigned long long)s.data_out, links, losses, s.rtt_ms);
    if (rxout) fclose(rxout);
    p25l_free(l); p25v_rx_free(rx); close(sock);
    return 0;
}

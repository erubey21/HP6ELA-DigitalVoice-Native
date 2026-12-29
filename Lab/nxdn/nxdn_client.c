// Cliente NXDN de laboratorio sobre el NÚCLEO DE PRODUCCIÓN (Sources/CDVNXDN + Sources/CDVCodec/dv_vocoder.c).
// Solo laboratorio: transmite únicamente a 127.0.0.1. Salida: una línea JSON por evento.
//   nxdn_client --port P --callsign C --id N --tg T [--tx in.s16 --ref ref.s16] [--rx out.s16]
//               [--rx-drop %] [--rx-dup %] [--try-tx-blocked] [--lost-ms N --hold-s S --until-relinked]
// SPDX-License-Identifier: GPL-3.0-or-later
#define _POSIX_C_SOURCE 200809L
#if defined(__APPLE__)
#define _DARWIN_C_SOURCE   /* CLOCK_UPTIME_RAW */
#endif
#include "dvnxdn/nxdn.h"
#include "dvnxdn/nxdn_voice.h"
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
static FILE* rxout = NULL; static nxdnv_rx* rx = NULL;
static unsigned rs = 4243;
static unsigned rnd(void) { rs ^= rs << 13; rs ^= rs >> 17; rs ^= rs << 5; return rs; }
/* Same clock as the app (DispatchTime.uptimeNanoseconds = mach_absolute_time, stops during sleep) on macOS; 0.6.2. */
#if defined(__APPLE__)
#define LAB_CLOCK CLOCK_UPTIME_RAW
#else
#define LAB_CLOCK CLOCK_MONOTONIC
#endif
static uint64_t now_ms(void) { struct timespec t; clock_gettime(LAB_CLOCK, &t); return (uint64_t)t.tv_sec * 1000 + (uint64_t)t.tv_nsec / 1000000; }
static nxdnl_state st = NXDNL_IDLE; static int links = 0, losses = 0, echo_done = 0; static uint64_t last_rx = 0;

static int on_send(void* c, const uint8_t* d, size_t n) { (void)c; return (int)sendto(sock, d, n, 0, (struct sockaddr*)&peer, sizeof peer); }

static void rx_deliver(const uint8_t* pkt) {
    nxdnn_packet p;
    if (nxdnn_parse(pkt, NXDND_BYTES, &p) != NXDNN_DATA) return;
    static int16_t pcm[NXDNV_MAX_SAMPLES];
    nxdnv_rx_info i;
    int n = nxdnv_rx_packet(rx, &p, pcm, &i);
    if (n > 0 && rxout) fwrite(pcm, 2, (size_t)n, rxout);
    last_rx = now_ms();
    if (i.event == NXDNV_EV_START) printf("{\"ev\":\"rx_start\",\"src\":%u,\"dst\":%u,\"grp\":%d}\n", i.src, i.dst, i.grp);
    if (i.event == NXDNV_EV_END) {
        printf("{\"ev\":\"rx_end\",\"src\":%u,\"dst\":%u,\"frames\":%u,\"concealed\":%u,\"lost\":%u,\"dup\":%u,\"bad_lich\":%u,\"bad_sacch\":%u,\"bad_facch\":%u,\"terminated\":%d}\n",
               i.src, i.dst, i.frames, i.concealed, i.lost, i.duplicates, i.bad_lich, i.bad_sacch, i.bad_facch, i.terminated);
        echo_done = 1;
    }
    fflush(stdout);
}

static void on_event(void* c, const nxdnl_event* e) {
    (void)c;
    if (e->kind == 1) {
        st = e->state;
        if (e->state == NXDNL_LINKED) links++;
        if (e->state == NXDNL_BACKOFF && e->reason == NXDNL_R_LINK_LOST) losses++;
        printf("{\"ev\":\"state\",\"state\":\"%s\",\"reason\":\"%s\",\"retry_ms\":%u}\n", nxdnl_state_name(e->state), nxdnl_reason_name(e->reason), e->retry_ms);
        fflush(stdout);
        return;
    }
    if (e->kind == 2 && e->packet) {
        uint8_t pkt[NXDND_BYTES];
        memcpy(pkt, "NXDND", 5);
        pkt[5] = (uint8_t)(e->packet->src >> 8); pkt[6] = (uint8_t)e->packet->src;
        pkt[7] = (uint8_t)(e->packet->dst >> 8); pkt[8] = (uint8_t)e->packet->dst;
        pkt[9] = e->packet->flags; memcpy(pkt + 10, e->packet->frame, NXDN_NET_FRAME_BYTES);
        if (rnd() % 10000 < (unsigned)(drop_pct * 100)) return;
        rx_deliver(pkt);
        if (rnd() % 10000 < (unsigned)(dup_pct * 100)) rx_deliver(pkt);
    }
}

static void pump(nxdnl* l, int ms) {
    uint64_t end = now_ms() + (uint64_t)ms;
    do {
        struct pollfd pf = {sock, POLLIN, 0};
        if (poll(&pf, 1, 5) > 0) {
            uint8_t b[512]; struct sockaddr_in from; socklen_t fl = sizeof from;
            ssize_t n = recvfrom(sock, b, sizeof b, 0, (struct sockaddr*)&from, &fl);
            if (n > 0 && from.sin_addr.s_addr == peer.sin_addr.s_addr && from.sin_port == peer.sin_port) nxdnl_handle(l, b, (size_t)n, now_ms());
        }
        nxdnl_tick(l, now_ms());
        nxdnv_rx_info i;
        if (nxdnv_rx_idle(rx, (uint32_t)(now_ms() - last_rx), 1500, &i)) {
            echo_done = 1;
            printf("{\"ev\":\"rx_end\",\"idle\":1,\"frames\":%u,\"concealed\":%u,\"lost\":%u,\"dup\":%u}\n", i.frames, i.concealed, i.lost, i.duplicates); fflush(stdout);
        }
    } while (now_ms() < end);
}

int main(int argc, char** argv) {
    int port = 41400, id = 12345, tg = 7144; const char* call = "HP6ELA"; const char* txin = NULL; const char* refout = NULL; const char* rxpath = NULL;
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
    rx = nxdnv_rx_create();
    if (rxpath) rxout = fopen(rxpath, "wb");
    nxdnl_config c; nxdnl_config_init(&c, call, (uint16_t)tg); c.lost_ms = lost_ms; if (lost_ms < 10000) c.poll_ms = 1000;
    nxdnl* l = nxdnl_create(&c, on_send, on_event, NULL);
    if (!l) { fprintf(stderr, "configuración no válida\n"); return 2; }
    nxdnl_start(l, now_ms());
    for (int i = 0; i < 400 && st != NXDNL_LINKED; i++) pump(l, 25);
    if (st != NXDNL_LINKED) { printf("{\"ev\":\"fail\",\"why\":\"sin enlace\"}\n"); return 1; }
    nxdnl_stats s0; nxdnl_get_stats(l, &s0);
    printf("{\"ev\":\"linked\",\"tg\":%d,\"rtt_ms\":%u}\n", tg, s0.rtt_ms); fflush(stdout);
    if (try_blocked) {
        uint8_t pkt[NXDND_BYTES]; nxdnv_tx* t = nxdnv_tx_create(); nxdnv_tx_start(t, (uint16_t)id, (uint16_t)tg, 1, pkt);
        int rc = nxdnl_send_data(l, pkt);
        nxdnl_stats s; nxdnl_get_stats(l, &s);
        printf("{\"ev\":\"tx_blocked\",\"rc\":%d,\"data_out\":%llu}\n", rc, (unsigned long long)s.data_out);
        nxdnv_tx_free(t);
        pump(l, 4000);
        printf("{\"ev\":\"after_blocked\",\"echo\":%d}\n", echo_done); fflush(stdout);
    }
    if (txin) {
        pump(l, 1500);   // NXDNParrot cierra su reproducción anterior después del último paquete: no pisarla
        echo_done = 0;
        FILE* f = fopen(txin, "rb"); if (!f) { perror(txin); return 2; }
        FILE* rf = refout ? fopen(refout, "wb") : NULL;
        dvv_encoder* re = dvv_encoder_create(DVV_AMBE2450); dvv_decoder* rd = dvv_decoder_create(DVV_AMBE2450);
        nxdnv_tx* t = nxdnv_tx_create(); uint8_t pkt[NXDND_BYTES];
        nxdnl_set_tx_allowed(l, 1);
        nxdnv_tx_start(t, (uint16_t)id, (uint16_t)tg, 1, pkt); nxdnl_send_data(l, pkt);
        int16_t fr[160]; int frames = 0; uint64_t t0 = now_ms();
        while (fread(fr, 2, 160, f) == 160) {
            if (nxdnv_tx_pcm(t, fr, pkt)) nxdnl_send_data(l, pkt);
            if (rf) { uint8_t prm[7]; int16_t o[160]; dvv_encode(re, fr, prm, NULL); dvv_decode_params(rd, prm, o, NULL); fwrite(o, 2, 160, rf); }
            frames++;
            uint64_t due = t0 + (uint64_t)frames * 20; int64_t w = (int64_t)due - (int64_t)now_ms(); if (w > 0) pump(l, (int)w);
        }
        uint8_t fin[2][NXDND_BYTES]; int k = nxdnv_tx_finish(t, &fin[0][0]);
        for (int i = 0; i < k; i++) nxdnl_send_data(l, fin[i]);
        if (rf) {
            int pad = (4 - frames % 4) % 4; int16_t z[160] = {0};
            for (int i = 0; i < pad; i++) { uint8_t prm[7]; int16_t o[160]; dvv_encode(re, z, prm, NULL); dvv_decode_params(rd, prm, o, NULL); fwrite(o, 2, 160, rf); }
            fclose(rf);
        }
        nxdnl_set_tx_allowed(l, 0);
        nxdnl_stats s; nxdnl_get_stats(l, &s);
        printf("{\"ev\":\"tx_end\",\"frames\":%d,\"packets\":%u,\"data_out\":%llu}\n", frames, nxdnv_tx_packets(t), (unsigned long long)s.data_out); fflush(stdout);
        fclose(f); nxdnv_tx_free(t); dvv_encoder_free(re); dvv_decoder_free(rd);
        uint64_t limit = now_ms() + (uint64_t)(frames * 20 + 15000);
        while (!echo_done && now_ms() < limit) pump(l, 50);
        if (!echo_done) printf("{\"ev\":\"no_echo\"}\n");
    }
    if (hold_s > 0) {
        uint64_t limit = now_ms() + (uint64_t)hold_s * 1000; int seen = 0;
        while (now_ms() < limit) { pump(l, 100); if (losses > 0) seen = 1; if (until_relinked && seen && st == NXDNL_LINKED) break; }
        printf("{\"ev\":\"hold_end\",\"state\":\"%s\",\"links\":%d,\"losses\":%d}\n", nxdnl_state_name(st), links, losses);
    }
    nxdnl_stop(l, now_ms());
    nxdnl_stats s; nxdnl_get_stats(l, &s);
    printf("{\"ev\":\"summary\",\"polls\":%llu,\"replies\":%llu,\"data_in\":%llu,\"data_out\":%llu,\"other_tg\":%llu,\"links\":%d,\"losses\":%d,\"rtt_ms\":%u}\n",
           (unsigned long long)s.polls, (unsigned long long)s.replies, (unsigned long long)s.data_in, (unsigned long long)s.data_out,
           (unsigned long long)s.data_other_tg, links, losses, s.rtt_ms);
    if (rxout) fclose(rxout);
    nxdnl_free(l); nxdnv_rx_free(rx); close(sock);
    return 0;
}

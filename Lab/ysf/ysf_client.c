// Cliente YSF de laboratorio sobre el NÚCLEO DE PRODUCCIÓN (Sources/CDVYSF + Sources/CDVCodec/dv_vocoder.c).
// Solo laboratorio: transmite únicamente a direcciones de bucle local (127.0.0.0/8). Salida: una línea JSON por evento.
//   ysf_client --port P --callsign C [--tx in.s16 --ref ref.s16] [--rx out.s16] [--lost-ms N] [--hold-s S]
//              [--rx-drop %] [--rx-dup %] [--rx-swap %] [--try-tx-blocked] [--until-relinked]
//              [--vw] [--dgid N] [--options TEXT] [--no-echo-wait]   (phase F: pYSFReflector3 multi-room lab)
// SPDX-License-Identifier: GPL-3.0-or-later
#define _POSIX_C_SOURCE 200809L
#if defined(__APPLE__)
#define _DARWIN_C_SOURCE   /* CLOCK_UPTIME_RAW */
#endif
#include "dvysf/ysf.h"
#include "dvysf/ysf_voice.h"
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
static double drop_pct = 0, dup_pct = 0, swap_pct = 0;
static FILE* rxout = NULL; static ysfv_rx* rx = NULL;
static unsigned rs = 4242;
static unsigned rnd(void) { rs ^= rs << 13; rs ^= rs >> 17; rs ^= rs << 5; return rs; }
/* Same clock as the app (DispatchTime.uptimeNanoseconds = mach_absolute_time, stops during sleep) on macOS; 0.6.2. */
#if defined(__APPLE__)
#define LAB_CLOCK CLOCK_UPTIME_RAW
#else
#define LAB_CLOCK CLOCK_MONOTONIC
#endif
static uint64_t now_ms(void) { struct timespec t; clock_gettime(LAB_CLOCK, &t); return (uint64_t)t.tv_sec * 1000 + (uint64_t)t.tv_nsec / 1000000; }
static ysfl_state st = YSFL_IDLE; static char refl[16] = ""; static int links = 0, losses = 0, echo_done = 0;
static ysfv_rx_info last; static uint64_t last_rx = 0; static int held = 0; static uint8_t heldpkt[YSFD_BYTES];

static int on_send(void* c, const uint8_t* d, size_t n) { (void)c; return (int)sendto(sock, d, n, 0, (struct sockaddr*)&peer, sizeof peer); }

static void rx_deliver(const uint8_t* pkt) {
    ysfn_packet p;
    if (ysfn_parse(pkt, YSFD_BYTES, &p) != YSFN_DATA) return;
    if (getenv("YSF_LAB_TRACE")) { ysf_fich f; int ok = ysf_fich_decode(p.frame, &f);
        printf("{\"ev\":\"pkt\",\"n\":%u,\"end\":%d,\"fich\":%d,\"fi\":%d,\"fn\":%d}\n", p.counter, p.end, ok, ok ? f.fi : -1, ok ? f.fn : -1); }
    static int16_t pcm[YSFV_MAX_SAMPLES];
    ysfv_rx_info info;
    int n = ysfv_rx_packet(rx, &p, pcm, &info);
    if (n > 0 && rxout) fwrite(pcm, 2, (size_t)n, rxout);
    last = info; last_rx = now_ms();
    if (info.event == YSFV_EV_START) printf("{\"ev\":\"rx_start\",\"src\":\"%s\",\"dst\":\"%s\",\"gw\":\"%s\"}\n", info.src, info.dst, info.gateway);
    if (info.event == YSFV_EV_END) {
        printf("{\"ev\":\"rx_end\",\"src\":\"%s\",\"frames\":%u,\"concealed\":%u,\"lost\":%u,\"dup\":%u,\"fixed\":%u,\"fich_bad\":%u,\"dt\":%d,\"dgid\":%d,\"vw_frames\":%u,\"terminated\":%d}\n",
               info.src, info.frames, info.concealed, info.lost, info.duplicates, info.fixed_triplets, info.fich_invalid, info.dt, info.dgid, info.vw_frames, info.terminated);
        echo_done = 1;
    }
    fflush(stdout);
}

static void on_event(void* c, const ysfl_event* e) {
    (void)c;
    if (e->kind == 1) {
        st = e->state;
        if (e->state == YSFL_LINKED) { links++; snprintf(refl, sizeof refl, "%s", e->reflector); }
        if (e->state == YSFL_BACKOFF && e->reason == YSFL_R_LINK_LOST) losses++;
        printf("{\"ev\":\"state\",\"state\":\"%s\",\"reason\":\"%s\",\"retry_ms\":%u,\"reflector\":\"%s\"}\n",
               ysfl_state_name(e->state), ysfl_reason_name(e->reason), e->retry_ms, e->reflector);
        fflush(stdout);
        return;
    }
    if (e->kind == 2 && e->packet) {
        uint8_t pkt[YSFD_BYTES];
        ysfn_build_data(pkt, e->packet->gateway, e->packet->src, e->packet->dst, e->packet->counter, e->packet->end, e->packet->frame);
        if (rnd() % 10000 < (unsigned)(drop_pct * 100)) return;                       // pérdida
        if (rnd() % 10000 < (unsigned)(swap_pct * 100) && !held) { memcpy(heldpkt, pkt, YSFD_BYTES); held = 1; return; }  // retraso
        rx_deliver(pkt);
        if (rnd() % 10000 < (unsigned)(dup_pct * 100)) rx_deliver(pkt);                // duplicado
        if (held) { held = 0; rx_deliver(heldpkt); }                                    // tardío
    }
}

static void pump(ysfl* l, int ms) {
    uint64_t end = now_ms() + (uint64_t)ms;
    do {
        struct pollfd pf = {sock, POLLIN, 0};
        if (poll(&pf, 1, 5) > 0) {
            uint8_t b[512]; struct sockaddr_in from; socklen_t fl = sizeof from;
            ssize_t n = recvfrom(sock, b, sizeof b, 0, (struct sockaddr*)&from, &fl);
            if (n > 0 && from.sin_addr.s_addr == peer.sin_addr.s_addr && from.sin_port == peer.sin_port) ysfl_handle(l, b, (size_t)n, now_ms());
        }
        ysfl_tick(l, now_ms());
        if (rx) { ysfv_rx_info i; if (ysfv_rx_idle(rx, (uint32_t)(now_ms() - last_rx), 1500, &i)) { last = i; echo_done = 1;
            printf("{\"ev\":\"rx_end\",\"idle\":1,\"frames\":%u,\"concealed\":%u,\"lost\":%u,\"dup\":%u}\n", i.frames, i.concealed, i.lost, i.duplicates); fflush(stdout); } }
    } while (now_ms() < end);
}

int main(int argc, char** argv) {
    int vw = 0, dgid = 0, no_echo_wait = 0; const char* options = NULL;
    int port = 42000; const char* call = "HP6ELA"; const char* txin = NULL; const char* refout = NULL; const char* rxpath = NULL;
    uint32_t lost_ms = 30000; int hold_s = 0, try_blocked = 0, until_relinked = 0;
    for (int i = 1; i < argc; i++) {
        const char* a = argv[i]; const char* v = i + 1 < argc ? argv[i + 1] : "";
        if (!strcmp(a, "--port")) { port = atoi(v); i++; } else if (!strcmp(a, "--callsign")) { call = v; i++; }
        else if (!strcmp(a, "--tx")) { txin = v; i++; } else if (!strcmp(a, "--ref")) { refout = v; i++; } else if (!strcmp(a, "--rx")) { rxpath = v; i++; }
        else if (!strcmp(a, "--lost-ms")) { lost_ms = (uint32_t)atoi(v); i++; } else if (!strcmp(a, "--hold-s")) { hold_s = atoi(v); i++; }
        else if (!strcmp(a, "--rx-drop")) { drop_pct = atof(v); i++; } else if (!strcmp(a, "--rx-dup")) { dup_pct = atof(v); i++; }
        else if (!strcmp(a, "--rx-swap")) { swap_pct = atof(v); i++; } else if (!strcmp(a, "--try-tx-blocked")) try_blocked = 1;
        else if (!strcmp(a, "--until-relinked")) until_relinked = 1;
        else if (!strcmp(a, "--vw")) vw = 1;   /* phase F: Voice FR («VW», IMBE) */
        else if (!strcmp(a, "--dgid")) { dgid = atoi(v); i++; } else if (!strcmp(a, "--options")) { options = v; i++; }
        else if (!strcmp(a, "--no-echo-wait")) no_echo_wait = 1;
    }
    sock = socket(AF_INET, SOCK_DGRAM, 0);
    memset(&peer, 0, sizeof peer); peer.sin_family = AF_INET; peer.sin_port = htons((uint16_t)port);
    inet_pton(AF_INET, "127.0.0.1", &peer.sin_addr);
    if ((ntohl(peer.sin_addr.s_addr) >> 24) != 127) { fprintf(stderr, "solo laboratorio (127/8)\n"); return 2; }
    rx = ysfv_rx_create();
    if (rxpath) rxout = fopen(rxpath, "wb");
    ysfl_config c; ysfl_config_init(&c, call); c.lost_ms = lost_ms; if (lost_ms < 10000) c.poll_ms = 1000;
    if (options) snprintf(c.options, sizeof c.options, "%s", options);
    if (dgid < 0 || dgid > 99) { fprintf(stderr, "DG-ID 0-99\n"); return 2; }
    ysfl* l = ysfl_create(&c, on_send, on_event, NULL);
    if (!l) { fprintf(stderr, "configuración no válida\n"); return 2; }
    ysfl_start(l, now_ms());
    for (int i = 0; i < 400 && st != YSFL_LINKED; i++) pump(l, 25);
    if (st != YSFL_LINKED) { printf("{\"ev\":\"fail\",\"why\":\"sin enlace\"}\n"); return 1; }
    ysfl_stats s0; ysfl_get_stats(l, &s0);
    printf("{\"ev\":\"linked\",\"reflector\":\"%s\",\"rtt_ms\":%u}\n", refl, s0.rtt_ms); fflush(stdout);

    if (try_blocked) {   // sin habilitar la TX: el núcleo no debe enviar nada
        uint8_t pkt[YSFD_BYTES]; ysfv_tx* t = ysfv_tx_create(); ysfv_tx_start(t, call, call, NULL, 0, pkt);
        int rc = ysfl_send_data(l, pkt);
        ysfl_stats s; ysfl_get_stats(l, &s);
        printf("{\"ev\":\"tx_blocked\",\"rc\":%d,\"data_out\":%llu}\n", rc, (unsigned long long)s.data_out);
        ysfv_tx_free(t);
        pump(l, 4000);
        printf("{\"ev\":\"after_blocked\",\"echo\":%d}\n", echo_done); fflush(stdout);
    }

    if (txin) {
        pump(l, 1500);   // YSFParrot termina su reproducción anterior 100 ms después del último paquete: no pisarla
        echo_done = 0;
        FILE* f = fopen(txin, "rb"); if (!f) { perror(txin); return 2; }
        FILE* rf = refout ? fopen(refout, "wb") : NULL;
        dvv_kind kind = vw ? DVV_IMBE4400 : DVV_AMBE2450;
        dvv_encoder* re = dvv_encoder_create(kind); dvv_decoder* rd = dvv_decoder_create(kind);
        ysfv_tx* t = ysfv_tx_create(); uint8_t pkt[YSFD_BYTES];
        ysfv_tx_set_vw(t, vw);
        ysfl_set_tx_allowed(l, 1);
        ysfv_tx_start(t, call, call, NULL, (uint8_t)dgid, pkt); ysfl_send_data(l, pkt);
        int16_t fr[160]; int frames = 0; uint64_t t0 = now_ms();
        while (fread(fr, 2, 160, f) == 160) {
            if (ysfv_tx_pcm(t, fr, pkt)) ysfl_send_data(l, pkt);
            if (rf) { uint8_t fec[18]; int16_t o[160]; dvv_encode(re, fr, NULL, fec); dvv_decode_fec(rd, fec, o, NULL); fwrite(o, 2, 160, rf); }
            frames++;
            uint64_t due = t0 + (uint64_t)frames * 20; int64_t w = (int64_t)due - (int64_t)now_ms(); if (w > 0) pump(l, (int)w);
        }
        uint8_t fin[2][YSFD_BYTES]; int k = ysfv_tx_finish(t, &fin[0][0]);
        for (int i = 0; i < k; i++) ysfl_send_data(l, fin[i]);
        if (rf) {   // la trama incompleta se completó con silencio: la referencia también
            int pad = (5 - frames % 5) % 5; int16_t z[160] = {0};
            for (int i = 0; i < pad; i++) { uint8_t fec[18]; int16_t o[160]; dvv_encode(re, z, NULL, fec); dvv_decode_fec(rd, fec, o, NULL); fwrite(o, 2, 160, rf); }
            fclose(rf);
        }
        ysfl_set_tx_allowed(l, 0);
        ysfl_stats s; ysfl_get_stats(l, &s);
        printf("{\"ev\":\"tx_end\",\"mode\":\"%s\",\"frames\":%d,\"packets\":%u,\"data_out\":%llu}\n", vw ? "VW" : "DN", frames, ysfv_tx_packets(t), (unsigned long long)s.data_out); fflush(stdout);
        fclose(f); ysfv_tx_free(t); dvv_encoder_free(re); dvv_decoder_free(rd);
        if (!no_echo_wait) {
        uint64_t limit = now_ms() + (uint64_t)(frames * 20 + 15000);
        while (!echo_done && now_ms() < limit) pump(l, 50);
        if (!echo_done) printf("{\"ev\":\"no_echo\"}\n");
        } else pump(l, 500);
    }
    if (hold_s > 0) {
        uint64_t limit = now_ms() + (uint64_t)hold_s * 1000;
        int seen_lost = 0;
        while (now_ms() < limit) { pump(l, 100); if (losses > 0) seen_lost = 1; if (until_relinked && seen_lost && st == YSFL_LINKED) break; }
        printf("{\"ev\":\"hold_end\",\"state\":\"%s\",\"links\":%d,\"losses\":%d}\n", ysfl_state_name(st), links, losses);
    }
    ysfl_stop(l, now_ms());
    ysfl_stats s; ysfl_get_stats(l, &s);
    printf("{\"ev\":\"summary\",\"polls\":%llu,\"replies\":%llu,\"data_in\":%llu,\"data_out\":%llu,\"links\":%d,\"losses\":%d,\"rtt_ms\":%u}\n",
           (unsigned long long)s.polls, (unsigned long long)s.replies, (unsigned long long)s.data_in, (unsigned long long)s.data_out, links, losses, s.rtt_ms);
    if (rxout) fclose(rxout);
    ysfl_free(l); ysfv_rx_free(rx); close(sock);
    return 0;
}

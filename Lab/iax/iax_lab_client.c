/*
 * HP6ELA IAX2 lab client (phase G): drives the production core (Sources/CDVIAX/iax2.c) against a stock Asterisk on
 * 127.0.0.1. Never used against public nodes. The secret is read from an environment variable, never from argv.
 *   iax_lab_client --port N --user U --secret-env VAR [--called EXT] [--cnum NUM] [--cname NAME] [--tx-ms 2000]
 *                  [--drop-out PCT] [--drop-in PCT] [--seed S] [--hold-ms 1500]
 * Prints key=value lines (states, rx/tx counts, echo level, retransmissions) for Lab/iax/run_iax_lab.sh.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#if defined(__APPLE__)
#define _DARWIN_C_SOURCE
#else
#define _POSIX_C_SOURCE 200809L
#endif
#include "dviax/iax2.h"

#include <arpa/inet.h>
#include <math.h>
#include <netinet/in.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

static int sock;
static struct sockaddr_in peer;
static int drop_out, drop_in;
static unsigned rng = 1;
static char states[256];
static long rx_samples, rx_frames, keys_on, keys_off, texts, dropped_out, dropped_in;
static double rx_peak;
static char last_text[128], end_detail[IAX2_MAX_STR];
static int ended, up;
static iaxc_reason end_reason;

static int trace;
static void trace_frame(const char* dir, const uint8_t* d, size_t n) {
    iax2_frame f;
    if (!trace) return;
    if (iax2_parse(d, n, &f) != 0) {
        fprintf(stderr, "%s UNPARSED %zu:", dir, n);
        for (size_t i = 0; i < n && i < 24; i++) fprintf(stderr, " %02x", d[i]);
        fprintf(stderr, "\n");
        return;
    }
    if (f.full)
        fprintf(stderr, "%s full s=%u d=%u R=%d ts=%u o=%u i=%u type=%u sub=%u len=%zu\n", dir, f.scall, f.dcall, f.retransmitted,
                f.ts, f.oseq, f.iseq, f.type, f.subclass, f.len);
    else
        fprintf(stderr, "%s mini s=%u ts=%u len=%zu\n", dir, f.scall, f.ts, f.len);
}
static unsigned rnd(void) { rng = rng * 1103515245u + 12345u; return (rng >> 16) & 0x7FFF; }
static uint64_t now_ms(void) {
    struct timespec ts;
#if defined(__APPLE__)
    clock_gettime(CLOCK_UPTIME_RAW, &ts);
#else
    clock_gettime(CLOCK_MONOTONIC, &ts);
#endif
    return (uint64_t)ts.tv_sec * 1000u + (uint64_t)ts.tv_nsec / 1000000u;
}
static int do_send(void* ctx, const uint8_t* d, size_t n) {
    (void)ctx;
    if (drop_out && (int)(rnd() % 100) < drop_out) { dropped_out++; return 0; }
    trace_frame(">", d, n);
    return sendto(sock, d, n, 0, (struct sockaddr*)&peer, sizeof peer) == (ssize_t)n ? 0 : -1;
}
static void on_event(void* ctx, const iaxc_event* e) {
    (void)ctx;
    switch (e->kind) {
    case IAXC_EV_STATE:
        if (strlen(states) + 20 < sizeof states) { strcat(states, states[0] ? ">" : ""); strcat(states, iaxc_state_name(e->state)); }
        if (e->state == IAXC_UP) up = 1;
        if (e->state == IAXC_ENDED) { ended = 1; end_reason = e->reason; snprintf(end_detail, sizeof end_detail, "%s", e->detail); }
        break;
    case IAXC_EV_AUDIO:
        rx_frames++;
        rx_samples += (long)e->samples;
        for (size_t i = 0; i < e->samples; i++) {
            double a = fabs((double)e->pcm[i]) / 32768.0;
            if (a > rx_peak) rx_peak = a;
        }
        break;
    case IAXC_EV_KEY: if (e->keyed) keys_on++; else keys_off++; break;
    case IAXC_EV_TEXT:
        texts++;
        snprintf(last_text, sizeof last_text, "%.*s", (int)(e->text_len < 100 ? e->text_len : 100), e->text);
        break;
    }
}

static void pump(iaxc* c, uint64_t until) {
    uint8_t buf[2048];
    for (;;) {
        uint64_t t = now_ms();
        if (t >= until) return;
        uint64_t wait = until - t > 10 ? 10 : until - t;
        fd_set rf;
        FD_ZERO(&rf);
        FD_SET(sock, &rf);
        struct timeval tv = {0, (suseconds_t)(wait * 1000)};
        if (select(sock + 1, &rf, NULL, NULL, &tv) > 0) {
            ssize_t n = recv(sock, buf, sizeof buf, 0);
            if (n > 0) {
                if (drop_in && (int)(rnd() % 100) < drop_in) dropped_in++;
                else { trace_frame("<", buf, (size_t)n); iaxc_handle(c, buf, (size_t)n, now_ms()); }
            }
        }
        iaxc_tick(c, now_ms());
    }
}

int main(int argc, char** argv) {
    iaxc_config cfg;
    iaxc_config_init(&cfg);
    int port = IAX2_PORT, tx_ms = 2000, hold_ms = 1500;
    const char* secret_env = NULL;
    for (int i = 1; i + 1 < argc; i += 2) {
        const char *k = argv[i], *v = argv[i + 1];
        if (!strcmp(k, "--port")) port = atoi(v);
        else if (!strcmp(k, "--user")) snprintf(cfg.username, sizeof cfg.username, "%s", v);
        else if (!strcmp(k, "--secret-env")) secret_env = v;
        else if (!strcmp(k, "--called")) snprintf(cfg.called_number, sizeof cfg.called_number, "%s", v);
        else if (!strcmp(k, "--cnum")) snprintf(cfg.calling_number, sizeof cfg.calling_number, "%s", v);
        else if (!strcmp(k, "--cname")) snprintf(cfg.calling_name, sizeof cfg.calling_name, "%s", v);
        else if (!strcmp(k, "--tx-ms")) tx_ms = atoi(v);
        else if (!strcmp(k, "--hold-ms")) hold_ms = atoi(v);
        else if (!strcmp(k, "--drop-out")) drop_out = atoi(v);
        else if (!strcmp(k, "--drop-in")) drop_in = atoi(v);
        else if (!strcmp(k, "--seed")) rng = (unsigned)atoi(v);
        else { fprintf(stderr, "opción desconocida %s\n", k); return 2; }
    }
    trace = getenv("IAX_LAB_TRACE") != NULL;
    const char* sec = secret_env ? getenv(secret_env) : NULL;
    if (!sec) { fprintf(stderr, "falta el secreto en la variable de entorno\n"); return 2; }
    snprintf(cfg.secret, sizeof cfg.secret, "%s", sec);
    cfg.local_call = (uint16_t)(1 + (getpid() % 32000));
    sock = socket(AF_INET, SOCK_DGRAM, 0);
    memset(&peer, 0, sizeof peer);
    peer.sin_family = AF_INET;
    peer.sin_port = htons((uint16_t)port);
    peer.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    iaxc* c = iaxc_create(&cfg, do_send, on_event, NULL);
    if (!c) { fprintf(stderr, "configuración inválida\n"); return 2; }
    uint64_t t0 = now_ms();
    iaxc_start(c, t0);
    while (!up && !ended && now_ms() - t0 < 20000) pump(c, now_ms() + 20);
    uint64_t t_up = now_ms() - t0;
    long tx_frames = 0, rx_before_tx = 0;
    int key_rc = 0, refused_rc = 0;
    if (up && !ended) {
        refused_rc = iaxc_key(c, 1, now_ms());              /* must be refused: TX not enabled yet */
        pump(c, now_ms() + 500);
        rx_before_tx = rx_frames;
        iaxc_set_tx_allowed(c, 1);
        key_rc = iaxc_key(c, 1, now_ms());
        int16_t pcm[IAX2_VOICE_SAMPLES];
        uint64_t next = now_ms();
        for (int f = 0; f < tx_ms / 20 && !ended; f++) {
            for (int i = 0; i < IAX2_VOICE_SAMPLES; i++) {
                double ph = 2.0 * 3.14159265358979 * 1000.0 * (double)(f * IAX2_VOICE_SAMPLES + i) / 8000.0;
                pcm[i] = (int16_t)(12000.0 * sin(ph));
            }
            if (iaxc_send_pcm(c, pcm, now_ms()) == 0) tx_frames++;
            next += 20;
            pump(c, next);
        }
        iaxc_key(c, 0, now_ms());
        pump(c, now_ms() + (uint64_t)hold_ms);
        iaxc_hangup(c, now_ms());
        pump(c, now_ms() + 600);
    } else {
        pump(c, now_ms() + 300);
    }
    iaxc_stats st;
    iaxc_get_stats(c, &st);
    printf("states=%s\n", states);
    printf("ended=%d reason=%s detail=%s\n", ended, iaxc_reason_name(end_reason), end_detail);
    printf("up_ms=%llu refused_rc=%d key_rc=%d\n", (unsigned long long)t_up, refused_rc, key_rc);
    printf("tx_frames=%ld rx_frames=%ld rx_before_tx=%ld rx_samples=%ld rx_peak=%.3f\n", tx_frames, rx_frames, rx_before_tx, rx_samples, rx_peak);
    printf("keys_on=%ld keys_off=%ld texts=%ld last_text=%s\n", keys_on, keys_off, texts, last_text);
    printf("frames_in=%llu frames_out=%llu retransmits=%llu vnaks_in=%llu rtt_ms=%u format=%u remote_call=%u\n",
           (unsigned long long)st.frames_in, (unsigned long long)st.frames_out, (unsigned long long)st.retransmits,
           (unsigned long long)st.vnaks_in, st.rtt_ms, st.format, st.remote_call);
    printf("dropped_out=%ld dropped_in=%ld calltokens=%llu milestones=0x%x foreign_in=%llu\n", dropped_out, dropped_in,
           (unsigned long long)st.calltokens, st.milestones, (unsigned long long)st.foreign_in);
    iaxc_free(c);
    close(sock);
    return 0;
}

// Cliente DMR de laboratorio sobre el NÚCLEO DE PRODUCCIÓN (Sources/CDVDMR + Sources/CDVCodec/dv_vocoder.c).
// Solo para el laboratorio: transmite únicamente a direcciones de bucle local (127.0.0.0/8).
// La contraseña se lee de un archivo (--pwfile), nunca de la línea de órdenes, y no se imprime.
// Salida: una línea JSON por evento.
// SPDX-License-Identifier: GPL-3.0-or-later
#define _POSIX_C_SOURCE 200809L
#include "dvdmr/dmr.h"
#include "dvdmr/dmr_hb.h"
#include "dvcodec/dv_vocoder.h"
#include <arpa/inet.h>
#include <netdb.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

static int sock = -1; static struct sockaddr_storage peer; static socklen_t peerlen;
static double drop_pct = 0, dup_pct = 0, swap_pct = 0;
static FILE* rxout = NULL; static dvv_decoder* dec = NULL; static dmr_rx_track track;
static uint8_t frags[4][4]; static int have_frag = 0; static int rx_frames = 0, rx_conceal = 0, rx_headers = 0, rx_terms = 0, emb_ok = 0;
static unsigned rx_src = 0, rx_dst = 0; static int rx_slot = 0, rx_private = 0;
static unsigned rs = 777;
static unsigned rnd(void) { rs ^= rs << 13; rs ^= rs >> 17; rs ^= rs << 5; return rs; }
static uint64_t now_ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (uint64_t)t.tv_sec * 1000 + (uint64_t)t.tv_nsec / 1000000; }

static int on_send(void* ctx, const uint8_t* d, size_t n) { (void)ctx; return (int)sendto(sock, d, n, 0, (struct sockaddr*)&peer, peerlen); }

static void out_pcm(const int16_t* p) { if (rxout) fwrite(p, 2, 160, rxout); }

static void handle_dmrd(const dmrd_packet* p) {
    int miss = dmr_rx_track_packet(&track, p->stream, p->seq);
    if (miss < 0) return;
    for (int m = 0; m < miss * 3; m++) { int16_t pcm[160]; dvv_conceal(dec, pcm, NULL); out_pcm(pcm); rx_conceal++; }
    if (p->frame_type == DMRD_FT_DATA_SYNC) {
        uint8_t lc9[9]; int dt; uint8_t cc; int corr;
        int ok = dmr_lc_decode_full(p->burst, lc9, &dt, &cc, &corr);
        dmr_lc lc; dmr_lc_unpack(lc9, &lc);
        if (dt == DMR_DT_VOICE_LC_HEADER) { rx_headers++; dvv_decoder_reset(dec); have_frag = 0; }
        if (dt == DMR_DT_TERMINATOR_WITH_LC) rx_terms++;
        printf("{\"ev\":\"lc\",\"tipo\":%d,\"valido\":%s,\"src\":%u,\"dst\":%u,\"flco\":%u,\"cc\":%u,\"slot\":%d,\"privada\":%d,\"dmrd_src\":%u,\"dmrd_dst\":%u}\n",
               dt, ok == 0 ? "true" : "false", lc.src, lc.dst, lc.flco, cc, p->slot, p->private_call, p->src, p->dst);
        rx_src = p->src; rx_dst = p->dst; rx_slot = p->slot; rx_private = p->private_call;
        return;
    }
    uint8_t fec[3][9]; dmr_burst_parse_voice(p->burst, fec);
    for (int f = 0; f < 3; f++) { int16_t pcm[160]; dvv_decode_fec(dec, fec[f], pcm, NULL); out_pcm(pcm); rx_frames++; }
    int n = p->frame_type == DMRD_FT_VOICE_SYNC ? 0 : p->dtype_or_n;
    if (n >= 1 && n <= 4) { dmr_burst_get_embedded(p->burst, frags[n - 1]); have_frag |= 1 << (n - 1); }
    if (n == 4 && have_frag == 0xF) {
        uint8_t lc9[9];
        if (dmr_emb_lc_decode(frags, lc9) == 0) {
            dmr_lc lc; dmr_lc_unpack(lc9, &lc);
            if (!emb_ok) printf("{\"ev\":\"lc_embebido\",\"src\":%u,\"dst\":%u,\"flco\":%u}\n", lc.src, lc.dst, lc.flco);
            emb_ok++;
        }
        have_frag = 0;
    }
}

static void on_event(void* ctx, const dmrhb_event* e) {
    (void)ctx;
    switch (e->kind) {
        case DMRHB_EV_STATE:
            printf("{\"ev\":\"estado\",\"t\":%llu,\"estado\":\"%s\",\"motivo\":\"%s\",\"espera_ms\":%u,\"intento\":%u}\n",
                   (unsigned long long)now_ms(), dmrhb_state_name(e->state), dmrhb_reason_name(e->reason), e->retry_ms, e->attempt);
            break;
        case DMRHB_EV_OPTIONS_SENT:
            printf("{\"ev\":\"opciones_enviadas\",\"modo\":\"%s\",\"longitud\":%d}\n", e->opt_mode == DMRHB_OPT_SELFSERVICE ? "SelfService" : "local", e->options_len);
            break;
        case DMRHB_EV_PONG: break;
        case DMRHB_EV_DMRD: {
            if (drop_pct > 0 && (rnd() % 10000) < drop_pct * 100) return;
            static dmrd_packet held; static int holding = 0;
            if (swap_pct > 0 && !holding && (rnd() % 10000) < swap_pct * 100) { held = *e->dmrd; holding = 1; return; }
            handle_dmrd(e->dmrd);
            if (dup_pct > 0 && (rnd() % 10000) < dup_pct * 100) handle_dmrd(e->dmrd);
            if (holding) { holding = 0; handle_dmrd(&held); }
            break;
        }
        default: break;
    }
    fflush(stdout);
}

int main(int argc, char** argv) {
    const char *host = "127.0.0.1", *port = "62131", *call = "HP6ELA", *pwfile = NULL, *mode = "self", *opts = "", *txfile = NULL, *rxfile = NULL;
    unsigned id = 123456705u, tg = 714; int slot = 2, priv = 0; double seconds = 10, tx_at = 2.0; int wrongpw = 0, cc = 1;
    for (int i = 1; i < argc; i++) {
        const char* a = argv[i]; const char* v = i + 1 < argc ? argv[i + 1] : "";
        if (!strcmp(a, "--host")) host = v, i++; else if (!strcmp(a, "--port")) port = v, i++;
        else if (!strcmp(a, "--id")) id = (unsigned)strtoul(v, 0, 10), i++; else if (!strcmp(a, "--call")) call = v, i++;
        else if (!strcmp(a, "--pwfile")) pwfile = v, i++; else if (!strcmp(a, "--mode")) mode = v, i++;
        else if (!strcmp(a, "--options")) opts = v, i++; else if (!strcmp(a, "--tx")) txfile = v, i++;
        else if (!strcmp(a, "--rx")) rxfile = v, i++; else if (!strcmp(a, "--tg")) tg = (unsigned)strtoul(v, 0, 10), i++;
        else if (!strcmp(a, "--slot")) slot = atoi(v), i++; else if (!strcmp(a, "--private")) priv = 1;
        else if (!strcmp(a, "--seconds")) seconds = atof(v), i++; else if (!strcmp(a, "--tx-at")) tx_at = atof(v), i++;
        else if (!strcmp(a, "--wrong-password")) wrongpw = 1; else if (!strcmp(a, "--cc")) cc = atoi(v), i++;
        else if (!strcmp(a, "--drop")) drop_pct = atof(v), i++; else if (!strcmp(a, "--dup")) dup_pct = atof(v), i++;
        else if (!strcmp(a, "--swap")) swap_pct = atof(v), i++;
    }
    char pw[128] = {0};
    if (pwfile) { FILE* f = fopen(pwfile, "r"); if (!f || !fgets(pw, sizeof pw, f)) { fprintf(stderr, "sin contraseña\n"); return 2; } fclose(f); pw[strcspn(pw, "\r\n")] = 0; }
    if (wrongpw) { size_t l = strlen(pw); if (l) pw[l - 1] ^= 1; }
    struct addrinfo hints = {0}, *res; hints.ai_family = AF_UNSPEC; hints.ai_socktype = SOCK_DGRAM;
    if (getaddrinfo(host, port, &hints, &res) != 0) { printf("{\"ev\":\"dns\",\"ok\":false}\n"); return 2; }
    memcpy(&peer, res->ai_addr, res->ai_addrlen); peerlen = res->ai_addrlen;
    char ip[64]; getnameinfo(res->ai_addr, res->ai_addrlen, ip, sizeof ip, NULL, 0, NI_NUMERICHOST);
    printf("{\"ev\":\"dns\",\"ok\":true,\"ip\":\"%s\"}\n", ip);
    int loop = strncmp(ip, "127.", 4) == 0 || !strcmp(ip, "::1");
    sock = socket(res->ai_family, SOCK_DGRAM, 0); freeaddrinfo(res);
    dmrhb_config c; dmrhb_config_defaults(&c);
    snprintf(c.callsign, sizeof c.callsign, "%s", call); c.repeater_id = id; c.color_code = (uint8_t)cc;
    c.opt_mode = !strcmp(mode, "self") ? DMRHB_OPT_SELFSERVICE : !strcmp(mode, "local") ? DMRHB_OPT_LOCAL : DMRHB_OPT_NONE;
    snprintf(c.local_options, sizeof c.local_options, "%s", opts);
    snprintf(c.package, sizeof c.package, "%s", "HP6ELA-DV-Native lab");
    dmrhb* s = dmrhb_create(&c, on_send, on_event, NULL);
    if (!s) { printf("{\"ev\":\"config\",\"ok\":false}\n"); return 2; }
    dmrhb_set_password(s, pw, strlen(pw)); memset(pw, 0, sizeof pw);
    dec = dvv_decoder_create(DVV_AMBE2450);
    if (rxfile) rxout = fopen(rxfile, "wb");
    FILE* tx = txfile ? fopen(txfile, "rb") : NULL;
    dvv_encoder* enc = tx ? dvv_encoder_create(DVV_AMBE2450) : NULL;
    if (tx && loop) dmrhb_set_tx_allowed(s, 1);
    uint64_t t0 = now_ms(), next_burst = 0; int tx_state = 0; dmr_tx_stream st; int tx_bursts = 0;
    dmrhb_start(s, t0);
    while (now_ms() - t0 < (uint64_t)(seconds * 1000)) {
        struct pollfd pfd = {sock, POLLIN, 0};
        if (poll(&pfd, 1, 10) > 0) { uint8_t b[600]; ssize_t n = recv(sock, b, sizeof b, 0); if (n > 0) dmrhb_handle_datagram(s, b, (size_t)n, now_ms()); }
        uint64_t now = now_ms();
        dmrhb_tick(s, now);
        if (tx && dmrhb_get_state(s) == DMRHB_RUNNING && now - t0 >= (uint64_t)(tx_at * 1000)) {
            uint8_t pkt[DMRD_BYTES];
            if (tx_state == 0) {
                dmr_lc lc = {(uint8_t)(priv ? DMR_FLCO_PRIVATE : DMR_FLCO_GROUP), 0, 0, tg, id / 100};
                dmr_tx_begin(&st, &lc, (uint8_t)cc, slot, id, 0x5A000000u | (rnd() & 0xFFFFFF));
                dmr_tx_header(&st, pkt); dmrhb_send_dmrd(s, pkt, DMRD_BYTES); tx_state = 1; next_burst = now + 60;
            } else if (tx_state == 1 && now >= next_burst) {
                uint8_t fec[3][9]; int16_t pcm[160]; int got = 1;
                for (int f = 0; f < 3; f++) { if (fread(pcm, 2, 160, tx) != 160) { got = 0; break; } dvv_encode(enc, pcm, NULL, fec[f]); }
                if (got) { dmr_tx_voice(&st, fec, pkt); dmrhb_send_dmrd(s, pkt, DMRD_BYTES); tx_bursts++; next_burst += 60; }
                else { dmr_tx_terminator(&st, pkt); dmrhb_send_dmrd(s, pkt, DMRD_BYTES); tx_state = 2;
                       printf("{\"ev\":\"tx_fin\",\"rafagas\":%d,\"tramas\":%d}\n", tx_bursts, tx_bursts * 3); }
            }
        }
        fflush(stdout);
    }
    dmrhb_stats sx; dmrhb_get_stats(s, &sx);
    printf("{\"ev\":\"resumen\",\"estado\":\"%s\",\"dmrd_rx\":%llu,\"dmrd_tx\":%llu,\"pings\":%llu,\"pongs\":%llu,\"rtt_ms\":%u,\"inicios_sesion\":%llu,"
           "\"rx_tramas\":%d,\"ocultadas\":%d,\"cabeceras\":%d,\"terminadores\":%d,\"lc_embebidos\":%d,\"perdidas\":%u,\"duplicadas\":%u,\"tardias\":%u,"
           "\"ultimo_src\":%u,\"ultimo_dst\":%u,\"ultimo_slot\":%d,\"ultima_privada\":%d}\n",
           dmrhb_state_name(dmrhb_get_state(s)), (unsigned long long)sx.dmrd_in, (unsigned long long)sx.dmrd_out, (unsigned long long)sx.pings,
           (unsigned long long)sx.pongs, sx.last_rtt_ms, (unsigned long long)sx.logins, rx_frames, rx_conceal, rx_headers, rx_terms, emb_ok,
           track.lost, track.duplicates, track.late, rx_src, rx_dst, rx_slot, rx_private);
    dmrhb_stop(s, now_ms());
    dmrhb_destroy(s); dvv_decoder_free(dec); if (enc) dvv_encoder_free(enc); if (rxout) fclose(rxout); if (tx) fclose(tx);
    close(sock);
    return 0;
}

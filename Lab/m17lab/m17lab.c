/* SPDX-License-Identifier: GPL-3.0-or-later
 * Laboratorio M17: clientes HP6ELA (núcleo CDVProto + Codec 2) contra un mrefd local independiente.
 * Solo 127.0.0.1. No es parte de la aplicación. Uso:
 *   m17lab <puerto_reflector> <voz.s16 8 kHz> <directorio_salida>
 * Escribe resultados en JSON por escenario en stdout y PCM recibidos en el directorio de salida. */
#define _POSIX_C_SOURCE 200809L
#include "dvproto/m17_session.h"
#include "dvcodec/m17_voice.h"
#include <arpa/inet.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

static uint64_t now_ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (uint64_t)t.tv_sec * 1000u + (uint64_t)t.tv_nsec / 1000000u; }

typedef struct {
    const char* name; int fd; m17s s; m17v* dec; m17v_rate mode;
    FILE* out; int pings, rx_starts, rx_voice, rx_ends, tx_ends; m17s_event last_end, last_txend, last_state, last_start;
    long sent_dgrams;
} client;

static void cb_send(void* c, const uint8_t* b, size_t n) { client* k = c; if (send(k->fd, b, n, 0) == (ssize_t)n) k->sent_dgrams++; }
static void cb_event(void* c, const m17s_event* e) {
    client* k = c;
    switch (e->kind) {
    case M17E_KEEPALIVE: k->pings++; break;
    case M17E_STATE: k->last_state = *e; break;
    case M17E_RX_START: k->rx_starts++; k->last_start = *e;
        m17v_destroy(k->dec); k->dec = m17v_create(e->type.payload == M17_PAYLOAD_C2_1600 ? M17V_1600 : M17V_3200); break;
    case M17E_RX_VOICE: {
        k->rx_voice++;
        if (k->dec && k->out) { int16_t pcm[M17V_SAMPLES]; m17v_decode(k->dec, e->payload, pcm);
            fwrite(pcm, 2, M17V_SAMPLES, k->out); }
        break; }
    case M17E_RX_END: k->rx_ends++; k->last_end = *e; break;
    case M17E_TX_END: k->tx_ends++; k->last_txend = *e; break;
    default: break;
    }
}

static int open_client(client* k, const char* name, const char* cs, char mod, int listen, int port) {
    memset(k, 0, sizeof *k); k->name = name;
    k->fd = socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons((uint16_t)port) };
    inet_pton(AF_INET, "127.0.0.1", &a.sin_addr);
    if (connect(k->fd, (struct sockaddr*)&a, sizeof a) < 0) return -1;
    m17s_callbacks cb = { k, cb_send, cb_event };
    return m17s_init(&k->s, NULL, &cb, cs, mod, listen) == M17S_OK ? 0 : -1;
}

static void pump(client** cs, int n, uint64_t ms) {
    uint64_t end = now_ms() + ms;
    do {
        struct pollfd p[8];
        for (int i = 0; i < n; i++) { p[i].fd = cs[i]->fd; p[i].events = POLLIN; }
        poll(p, (nfds_t)n, 5);
        uint64_t t = now_ms();
        for (int i = 0; i < n; i++) {
            if (p[i].revents & POLLIN) { uint8_t b[2048]; ssize_t r = recv(cs[i]->fd, b, sizeof b, 0); if (r > 0) m17s_input(&cs[i]->s, t, b, (size_t)r); }
            m17s_tick(&cs[i]->s, t);
        }
    } while (now_ms() < end);
}

/* Transmite pcm (n muestras) desde tx con ritmo de 40 ms, bombeando todos los clientes. Devuelve tramas de voz enviadas. */
static int transmit(client* tx, client** all, int nall, const char* dst, m17v_rate mode, const int16_t* pcm, size_t n,
                    uint16_t sid, FILE* sent_payloads, int* tx_status_out) {
    m17v* enc = m17v_create(mode);
    int st = m17s_tx_begin(&tx->s, now_ms(), dst, mode == M17V_1600 ? M17_PAYLOAD_C2_1600 : M17_PAYLOAD_C2_3200, sid, 0);
    if (st != M17S_OK) { m17v_destroy(enc); *tx_status_out = st; return 0; }
    int frames = 0; uint64_t t0 = now_ms(); uint8_t pay[16];
    for (size_t off = 0; off + M17V_SAMPLES <= n; off += M17V_SAMPLES) {
        m17v_encode(enc, pcm + off, pay);
        if (sent_payloads) fwrite(pay, 1, 16, sent_payloads);
        st = m17s_tx_frame(&tx->s, now_ms(), pay);
        if (st != M17S_OK) break;
        frames++;
        uint64_t due = t0 + 40u * (uint64_t)frames, t = now_ms();
        pump(all, nall, due > t ? due - t : 0);
    }
    if (st == M17S_OK) { int16_t z[M17V_SAMPLES] = {0}; m17v_encode(enc, z, pay); st = m17s_tx_end(&tx->s, now_ms(), pay); }
    *tx_status_out = st;
    m17v_destroy(enc);
    return frames;
}

static int16_t* load(const char* p, size_t* n) {
    FILE* f = fopen(p, "rb"); if (!f) return NULL;
    fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
    int16_t* b = malloc((size_t)sz); *n = fread(b, 2, (size_t)sz / 2, f); fclose(f); return b;
}

#define RES(fmt, ...) printf("{\"escenario\":\"%s\"," fmt "}\n", __VA_ARGS__)

int main(int argc, char** argv) {
    if (argc < 4) { fprintf(stderr, "uso: %s puerto voz.s16 dir\n", argv[0]); return 2; }
    int port = atoi(argv[1]); size_t n; int16_t* pcm = load(argv[2], &n);
    if (!pcm) return 2;
    char path[512]; int ok = 1;
    client A, B, C;
    if (open_client(&A, "A", "HP6ELA", 'C', 0, port) || open_client(&B, "B", "HP6LAB", 'C', 1, port) || open_client(&C, "C", "HP6TST", 'Z', 0, port)) return 3;
    client* all[] = { &A, &B };

    /* 1. Enlace CONN (A) y LSTN (B) */
    m17s_connect(&A.s, now_ms()); m17s_connect(&B.s, now_ms());
    pump(all, 2, 1500);
    int s1 = A.s.state == M17S_LINKED && B.s.state == M17S_LINKED; ok &= s1;
    RES("\"A\":\"%s\",\"B_lstn\":\"%s\",\"resultado\":\"%s\"", "enlace", m17s_state_text(A.s.state), m17s_state_text(B.s.state), s1 ? "ok" : "fallo");

    /* 2. NACK: módulo inexistente */
    client* only_c[] = { &C };
    m17s_connect(&C.s, now_ms()); pump(only_c, 1, 1500);
    int s2 = C.s.state == M17S_REFUSED && C.s.cfg.conn_attempts > 0; ok &= s2;
    RES("\"estado\":\"%s\",\"motivo\":\"%s\",\"resultado\":\"%s\"", "nack_modulo_Z", m17s_state_text(C.s.state), m17s_reason_text(C.last_state.reason), s2 ? "ok" : "fallo");

    /* 3. Keepalive: 7 s enlazados */
    int pa = A.pings, pb = B.pings; pump(all, 2, 7000);
    int s3 = A.pings - pa >= 2 && B.pings - pb >= 2 && A.s.state == M17S_LINKED; ok &= s3;
    RES("\"ping_A\":%d,\"ping_B\":%d,\"resultado\":\"%s\"", "keepalive_7s", A.pings - pa, B.pings - pb, s3 ? "ok" : "fallo");

    /* 4. Voz 3200 A -> reflector -> B */
    snprintf(path, sizeof path, "%s/rx_B_3200.s16", argv[3]); B.out = fopen(path, "wb");
    snprintf(path, sizeof path, "%s/tx_A_3200.c2m17", argv[3]); FILE* sp = fopen(path, "wb");
    int txst; int frames = transmit(&A, all, 2, "M17-HPL C", M17V_3200, pcm, n, 0x4A31, sp, &txst);
    pump(all, 2, 1500); fclose(sp); fclose(B.out); B.out = NULL;
    int s4 = txst == M17S_OK && B.last_end.rx_end == M17RX_END_FLAG && B.last_end.frames == (uint32_t)frames + 1 && B.last_end.lost == 0
             && !strcmp(B.last_start.src, "HP6ELA"); ok &= s4;
    RES("\"tramas_voz_enviadas\":%d,\"tramas_recibidas\":%u,\"perdidas\":%u,\"duplicadas\":%u,\"fin\":\"%s\",\"src\":\"%s\",\"dst\":\"%s\",\"resultado\":\"%s\"",
        "voz_3200_A_a_B", frames + 1, B.last_end.frames, B.last_end.lost, B.last_end.duplicates,
        B.last_end.rx_end == M17RX_END_FLAG ? "marca_final" : "otro", B.last_start.src, B.last_start.dst, s4 ? "ok" : "fallo");

    /* 5. TX desde cliente LSTN: rechazo local */
    int st5 = m17s_tx_begin(&B.s, now_ms(), "M17-HPL C", M17_PAYLOAD_C2_3200, 0x1111, 0);
    int s5 = st5 == M17S_ERR_LISTEN_ONLY; ok &= s5;
    RES("\"codigo\":%d,\"resultado\":\"%s\"", "tx_desde_lstn", st5, s5 ? "ok" : "fallo");

    /* 6. Voz 1600 */
    snprintf(path, sizeof path, "%s/rx_B_1600.s16", argv[3]); B.out = fopen(path, "wb");
    size_t n6 = n > 8000u * 4 ? 8000u * 4 : n;
    frames = transmit(&A, all, 2, "M17-HPL C", M17V_1600, pcm, n6, 0x4A32, NULL, &txst);
    pump(all, 2, 1500); fclose(B.out); B.out = NULL;
    int s6 = txst == M17S_OK && B.last_end.frames == (uint32_t)frames + 1 && B.last_end.lost == 0 && B.last_start.type.payload == M17_PAYLOAD_C2_1600; ok &= s6;
    RES("\"tramas_enviadas\":%d,\"tramas_recibidas\":%u,\"tipo\":\"%s\",\"resultado\":\"%s\"", "voz_1600_A_a_B", frames + 1, B.last_end.frames,
        B.last_start.type.payload == M17_PAYLOAD_C2_1600 ? "c2_1600" : "otro", s6 ? "ok" : "fallo");

    /* 7. Parrot: A -> #PARROT -> A */
    snprintf(path, sizeof path, "%s/rx_A_parrot.s16", argv[3]); A.out = fopen(path, "wb");
    size_t n7 = n > 8000u * 3 ? 8000u * 3 : n;
    int rx_before = A.rx_ends;
    frames = transmit(&A, all, 2, "#PARROT", M17V_3200, pcm, n7, 0x4A33, NULL, &txst);
    pump(all, 2, (uint64_t)(frames + 1) * 40u + 4000u); fclose(A.out); A.out = NULL;
    int s7 = A.rx_ends > rx_before && A.last_end.frames >= (uint32_t)frames && A.last_end.lost == 0; ok &= s7;
    RES("\"tramas_enviadas\":%d,\"tramas_devueltas\":%u,\"perdidas\":%u,\"src_eco\":\"%s\",\"resultado\":\"%s\"", "parrot", frames + 1,
        A.rx_ends > rx_before ? A.last_end.frames : 0, A.last_end.lost, A.last_start.src, s7 ? "ok" : "fallo");

    /* 8. TOT local de 2 s */
    A.s.cfg.tot_ms = 2000;
    frames = transmit(&A, all, 2, "M17-HPL C", M17V_3200, pcm, n, 0x4A34, NULL, &txst);
    pump(all, 2, 1500);
    int s8 = (txst == M17S_ERR_TOT || txst == M17S_ERR_NO_TX) && A.last_txend.tx_end == M17TX_END_TOT && B.last_end.rx_end == M17RX_END_FLAG && frames <= 51; ok &= s8;
    RES("\"tramas_antes_tot\":%d,\"codigo_tx\":%d,\"fin_tx\":\"%s\",\"B_fin\":\"%s\",\"resultado\":\"%s\"", "tot_2s", frames, txst,
        A.last_txend.tx_end == M17TX_END_TOT ? "tot" : "otro", B.last_end.rx_end == M17RX_END_FLAG ? "marca_final" : "otro", s8 ? "ok" : "fallo");
    A.s.cfg.tot_ms = 180000;

    /* 9. Desconexión */
    m17s_disconnect(&A.s, now_ms()); m17s_disconnect(&B.s, now_ms()); pump(all, 2, 1500);
    int s9 = A.s.state == M17S_IDLE && A.last_state.reason == M17R_DISC_ACK && B.s.state == M17S_IDLE; ok &= s9;
    RES("\"A\":\"%s\",\"motivo\":\"%s\",\"resultado\":\"%s\"", "desconexion", m17s_state_text(A.s.state), m17s_reason_text(A.last_state.reason), s9 ? "ok" : "fallo");

    printf("{\"resumen\":\"%s\",\"datagramas_invalidos_A\":%u,\"datagramas_invalidos_B\":%u}\n", ok ? "ok" : "fallo", A.s.bad_datagrams, B.s.bad_datagrams);
    return ok ? 0 : 1;
}

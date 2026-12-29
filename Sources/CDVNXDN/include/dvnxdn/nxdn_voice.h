/*
 * HP6ELA Digital Voice Native — NXDN: puente de voz (red ↔ PCM) y enlace con el reflector (fase E).
 *
 * Voz: 4 tramas AMBE+2 de 20 ms por paquete (80 ms). La red no lleva FEC de vocoder ni número de secuencia:
 * la continuidad se sigue con la posición del superbloque del SACCH (3, 2, 1, 0, 3, …). Repetida = duplicado;
 * saltos de 1–2 posiciones = paquetes perdidos (se ocultan). Un paquete atrasado no se distingue de una pérdida
 * múltiple (limitación del protocolo, documentada).
 * Estados de vocoder independientes por flujo: cada ysfv/nxdnv tiene su propio codificador/decodificador.
 *
 * Enlace: como NXDNGateway — NXDNP + indicativo + TG al iniciar y cada 5 s; enlazado al recibir NXDNP o NXDND del
 * reflector; NXDNU × 3 al desconectar. Solo se aceptan datos de grupo al TG enlazado (igual que NXDNGateway).
 * La TX debe habilitarse expresamente (nxdnl_set_tx_allowed); la reconexión la deshabilita.
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#ifndef DVNXDN_NXDN_VOICE_H
#define DVNXDN_NXDN_VOICE_H

#include "dvnxdn/nxdn.h"

#ifdef __cplusplus
extern "C" {
#endif

#define NXDNV_FRAME_SAMPLES 160
#define NXDNV_MAX_LOST      2
#define NXDNV_MAX_SAMPLES   ((NXDNV_MAX_LOST + 1) * NXDN_VOICE_PER_FRAME * NXDNV_FRAME_SAMPLES)
#define NXDNV_POST_END_MS   1000

/* ------------------------------------------------------------------ RX */
typedef enum { NXDNV_EV_NONE = 0, NXDNV_EV_START, NXDNV_EV_END } nxdnv_event;

typedef struct {
    nxdnv_event event;
    int active, terminated;
    uint16_t src, dst;
    int grp;
    uint32_t frames;            /* tramas de 20 ms decodificadas */
    uint32_t concealed;         /* tramas ocultadas (pérdidas o mitades con FACCH1) */
    uint32_t lost;              /* paquetes perdidos estimados */
    uint32_t duplicates;
    uint32_t bad_lich, bad_sacch, bad_facch;
    uint32_t data_frames;       /* tramas de datos (no voz): ignoradas */
} nxdnv_rx_info;

typedef struct nxdnv_rx nxdnv_rx;
nxdnv_rx* nxdnv_rx_create(void);
void nxdnv_rx_free(nxdnv_rx* r);
/* Procesa un NXDND ya validado. Devuelve las muestras escritas en pcm (≤ NXDNV_MAX_SAMPLES). */
int nxdnv_rx_packet(nxdnv_rx* r, const nxdnn_packet* p, int16_t* pcm, nxdnv_rx_info* info);
/* Fin por inactividad; también limpia la ventana posterior al fin. 1 si cerró una llamada. */
int nxdnv_rx_idle(nxdnv_rx* r, uint32_t ms_since_last_packet, uint32_t timeout_ms, nxdnv_rx_info* info);
int nxdnv_rx_active(const nxdnv_rx* r);

/* ------------------------------------------------------------------ TX */
typedef struct nxdnv_tx nxdnv_tx;
nxdnv_tx* nxdnv_tx_create(void);
void nxdnv_tx_free(nxdnv_tx* t);
void nxdnv_tx_start(nxdnv_tx* t, uint16_t src, uint16_t tg, uint8_t ran, uint8_t out[NXDND_BYTES]);
/* 1 cuando hay un paquete de voz listo (cada 4 tramas de 20 ms). */
int nxdnv_tx_pcm(nxdnv_tx* t, const int16_t pcm[NXDNV_FRAME_SAMPLES], uint8_t out[NXDND_BYTES]);
/* Completa con silencio y añade el terminador. Devuelve 1..2 paquetes. */
int nxdnv_tx_finish(nxdnv_tx* t, uint8_t* out);    /* out: 2 × NXDND_BYTES */
uint32_t nxdnv_tx_packets(const nxdnv_tx* t);
uint32_t nxdnv_tx_frames(const nxdnv_tx* t);

/* ------------------------------------------------------------------ enlace */
typedef enum { NXDNL_IDLE = 0, NXDNL_LINKING, NXDNL_LINKED, NXDNL_BACKOFF } nxdnl_state;
typedef enum { NXDNL_R_NONE = 0, NXDNL_R_USER, NXDNL_R_NO_REPLY, NXDNL_R_LINK_LOST, NXDNL_R_NETWORK } nxdnl_reason;

typedef struct {
    char callsign[NXDN_CALLSIGN_LEN + 1];
    uint16_t tg;
    uint32_t link_poll_ms, link_attempts, poll_ms, lost_ms, backoff_min_ms, backoff_max_ms;
} nxdnl_config;
void nxdnl_config_init(nxdnl_config* c, const char* callsign, uint16_t tg);

typedef struct {
    int kind;                       /* 1 estado, 2 datos */
    nxdnl_state state;
    nxdnl_reason reason;
    uint32_t retry_ms;
    const nxdnn_packet* packet;     /* kind 2 */
} nxdnl_event;

typedef struct { uint64_t polls, replies, data_in, data_out, data_other_tg, links, losses; uint32_t rtt_ms; } nxdnl_stats;

typedef int (*nxdnl_send_fn)(void* ctx, const uint8_t* d, size_t n);
typedef void (*nxdnl_event_fn)(void* ctx, const nxdnl_event* e);
typedef struct nxdnl nxdnl;

nxdnl* nxdnl_create(const nxdnl_config* c, nxdnl_send_fn send, nxdnl_event_fn ev, void* ctx);
void nxdnl_free(nxdnl* l);
void nxdnl_start(nxdnl* l, uint64_t now_ms);
void nxdnl_stop(nxdnl* l, uint64_t now_ms);
void nxdnl_tick(nxdnl* l, uint64_t now_ms);
void nxdnl_handle(nxdnl* l, const uint8_t* d, size_t n, uint64_t now_ms);
void nxdnl_network_restored(nxdnl* l, uint64_t now_ms);
nxdnl_state nxdnl_get_state(const nxdnl* l);
void nxdnl_set_tx_allowed(nxdnl* l, int allowed);
int nxdnl_send_data(nxdnl* l, const uint8_t pkt[NXDND_BYTES]);   /* 0, -1 sin enlace, -2 TX bloqueada */
void nxdnl_get_stats(const nxdnl* l, nxdnl_stats* s);
const char* nxdnl_state_name(nxdnl_state s);
const char* nxdnl_reason_name(nxdnl_reason r);

#ifdef __cplusplus
}
#endif
#endif

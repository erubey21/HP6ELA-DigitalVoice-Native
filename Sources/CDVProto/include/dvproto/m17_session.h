/*
 * HP6ELA Digital Voice Native — máquina de estados de un cliente de reflector M17.
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Sin E/S, sin hilos y sin memoria dinámica. El llamador:
 *   - entrega cada datagrama recibido del reflector con m17s_input();
 *   - llama a m17s_tick() periódicamente (p. ej. cada 20 ms);
 *   - envía los datagramas que la sesión pide mediante el callback send();
 *   - recibe eventos mediante el callback event().
 * El reloj es en milisegundos monótonos y lo aporta el llamador (pruebas deterministas).
 * Un objeto de sesión no es reentrante: úsese desde una sola cola/actor.
 */
#ifndef DVPROTO_M17_SESSION_H
#define DVPROTO_M17_SESSION_H

#include "m17.h"   /* relativo a este archivo: válido con o sin -I include */

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    M17S_IDLE = 0,
    M17S_CONNECTING,
    M17S_LINKED,
    M17S_BACKOFF,        /* enlace perdido o sin respuesta: reintento programado */
    M17S_REFUSED,        /* NACK o DISC del reflector: no se reintenta sin orden del usuario */
    M17S_DISCONNECTING
} m17s_state;

typedef enum {
    M17R_NONE = 0, M17R_USER, M17R_ACKN, M17R_NACK, M17R_NO_ANSWER, M17R_KEEPALIVE_TIMEOUT,
    M17R_DISC_BY_REFLECTOR, M17R_DISC_ACK, M17R_DISC_TIMEOUT, M17R_RETRY
} m17s_reason;

typedef enum {
    M17E_STATE = 1,        /* state, reason */
    M17E_RX_START,         /* sid, src, dst, type */
    M17E_RX_VOICE,         /* sid, fn, payload, lost (huecos nuevos antes de ésta), late=1 si llega reordenada */
    M17E_RX_END,           /* sid, rx_end, frames, lost (neto), duplicates, late (reordenadas recuperadas o descartadas) */
    M17E_TX_START,         /* sid */
    M17E_TX_END,           /* sid, tx_end, frames */
    M17E_KEEPALIVE         /* PING recibido y PONG enviado */
} m17s_event_kind;

typedef enum { M17RX_END_FLAG = 1, M17RX_END_TIMEOUT, M17RX_END_SUPERSEDED, M17RX_END_LINK } m17s_rx_end_reason;
typedef enum { M17TX_END_USER = 1, M17TX_END_TOT, M17TX_END_LINK, M17TX_END_DISCONNECT } m17s_tx_end_reason;

typedef struct {
    m17s_event_kind kind;
    m17s_state state;
    m17s_reason reason;
    uint16_t sid;
    uint16_t fn;
    char src[11];
    char dst[11];
    m17_type_info type;
    const uint8_t* payload;   /* válido solo durante el callback */
    uint32_t lost;
    uint32_t frames;
    uint32_t duplicates;
    uint32_t late;
    m17s_rx_end_reason rx_end;
    m17s_tx_end_reason tx_end;
} m17s_event;

typedef struct {
    void* ctx;
    void (*send)(void* ctx, const uint8_t* buf, size_t len);
    void (*event)(void* ctx, const m17s_event* ev);
} m17s_callbacks;

typedef struct {
    uint32_t conn_retry_ms;          /* 1000: reenvío de CONN/LSTN mientras no hay respuesta */
    uint32_t conn_attempts;          /* 5 */
    uint32_t keepalive_timeout_ms;   /* 30000: mrefd envía PING cada ~3 s y declara 30 s */
    uint32_t backoff_min_ms;         /* 2000 */
    uint32_t backoff_max_ms;         /* 60000 */
    uint32_t disc_timeout_ms;        /* 2000 */
    uint32_t rx_stream_timeout_ms;   /* 1000 sin tramas = fin de flujo sin marca */
    uint32_t tot_ms;                 /* 180000 */
    int auto_reconnect;              /* 1 */
} m17s_config;

void m17s_default_config(m17s_config* c);

typedef struct {
    m17s_config cfg;
    m17s_callbacks cb;
    uint8_t addr[M17_ADDR_LEN];
    char module;
    int listen_only;
    m17s_state state;
    uint64_t t_state, t_last_send, t_keepalive, t_next_retry;
    uint32_t attempts, backoff_ms;
    /* RX */
    int rx_active;
    uint16_t rx_sid, rx_last_fn;
    uint64_t rx_last_t;
    uint32_t rx_frames, rx_lost, rx_dup, rx_late;
    uint32_t rx_seen;              /* bit i: se recibió la trama rx_last_fn - i (ventana de reordenación de 32) */
    /* TX */
    int tx_active;
    m17_stream_frame tx;
    uint64_t tx_start_t;
    uint32_t tx_frames;
    /* estadísticas de parser */
    uint32_t bad_datagrams;
} m17s;

typedef enum {
    M17S_OK = 0,
    M17S_ERR_ARG = -1,
    M17S_ERR_STATE = -2,       /* no enlazado o desconectando */
    M17S_ERR_LISTEN_ONLY = -3,
    M17S_ERR_TX_BUSY = -4,
    M17S_ERR_NO_TX = -5,
    M17S_ERR_RX_BUSY = -6,     /* hay un flujo entrante activo en el módulo */
    M17S_ERR_TOT = -7          /* la trama no se envió: venció el TOT y se cerró la transmisión */
} m17s_status;

m17s_status m17s_init(m17s* s, const m17s_config* cfg, const m17s_callbacks* cb,
                      const char* callsign, char module, int listen_only);
m17s_status m17s_connect(m17s* s, uint64_t now);
m17s_status m17s_disconnect(m17s* s, uint64_t now);
void m17s_input(m17s* s, uint64_t now, const uint8_t* buf, size_t len);
void m17s_tick(m17s* s, uint64_t now);

/* TX. sid: aleatorio y distinto de 0 (el llamador usa un generador criptográfico).
 * allow_over_rx = 0 impide abrir TX mientras otro flujo ocupa el módulo. */
m17s_status m17s_tx_begin(m17s* s, uint64_t now, const char* dst, m17_payload payload, uint16_t sid, int allow_over_rx);
m17s_status m17s_tx_frame(m17s* s, uint64_t now, const uint8_t payload[M17_PAYLOAD_LEN]);
/* Envía la trama final (FN con M17_FN_LAST). payload NULL = 16 bytes a cero. */
m17s_status m17s_tx_end(m17s* s, uint64_t now, const uint8_t* payload);

const char* m17s_state_text(m17s_state st);
const char* m17s_reason_text(m17s_reason r);

#ifdef __cplusplus
}
#endif
#endif

/*
 * HP6ELA Digital Voice Native — puente de voz YSF DN ↔ PCM (fase E) y enlace con el reflector.
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Voz: usa el motor de vocoders de la fase C (dv_vocoder, AMBE+2 2450 sobre mbelib-neo). Cada VCH YSF se convierte en
 * la trama AMBE+2 con FEC de 72 bits equivalente (ysf_vd2_vch_get) y se decodifica igual que en DMR; al transmitir,
 * dvv_encode entrega esa trama y ysf_vd2_vch_put la coloca en el VCH. Una trama YSF = 5 × 20 ms = 100 ms.
 *
 * RX: una llamada empieza con la cabecera o con la primera trama de comunicaciones de un origen nuevo; termina con el
 *     terminador (FI 2), el bit de fin del paquete de red o tras ysfv_rx_idle() sin paquetes. El contador de 7 bits del
 *     paquete de red detecta pérdidas (se ocultan hasta 3 paquetes = 15 tramas), duplicados y paquetes tardíos.
 *     V/D modo 1 también se decodifica. Fase F: voz FR («VW», IMBE 7200x4400) se decodifica con su propio contexto
 *     IMBE; el modo de la llamada (DN/VW) se detecta por el DT del FICH. Datos FR: se informan y no se decodifican.
 * TX: cabecera, tramas de comunicaciones V/D modo 2 (FN 0–6 con destino, origen, bajada, subida…), terminador con el
 *     bit de fin. El enlace solo envía datos si la TX está habilitada (ysfl_set_tx_allowed) y el enlace está activo.
 */
#ifndef DVYSF_YSF_VOICE_H
#define DVYSF_YSF_VOICE_H
#include <stddef.h>
#include <stdint.h>
#include "dvysf/ysf.h"
#ifdef __cplusplus
extern "C" {
#endif

#define YSFV_FRAME_SAMPLES   160
/* Durante este tiempo tras el fin de una llamada, las copias y paquetes atrasados del mismo origen se descartan. */
#define YSFV_POST_END_MS 1000
#define YSFV_MAX_LOST        3                                   /* paquetes perdidos que se ocultan */
#define YSFV_MAX_SAMPLES     ((YSFV_MAX_LOST + 1) * YSF_VCH_PER_FRAME * YSFV_FRAME_SAMPLES)

enum { YSFV_EV_NONE = 0, YSFV_EV_START = 1, YSFV_EV_END = 2, YSFV_EV_UPDATE = 3 };

typedef struct {
    int event;                       /* YSFV_EV_* de este paquete */
    int active;                      /* hay una llamada en curso */
    char src[YSF_CALLSIGN_LEN + 1];  /* origen (paquete de red; si falta, CSD/DCH) */
    char dst[YSF_CALLSIGN_LEN + 1];
    char gateway[YSF_CALLSIGN_LEN + 1];
    int dt;                          /* tipo de datos de la última trama con FICH válido (−1 desconocido) */
    int dgid;                        /* DG-ID del FICH (−1 desconocido) */
    uint32_t frames;                 /* tramas de voz de 20 ms decodificadas */
    uint32_t concealed;              /* tramas ocultadas por pérdidas */
    uint32_t lost;                   /* paquetes perdidos */
    uint32_t duplicates;             /* paquetes duplicados o tardíos descartados */
    uint32_t fixed_triplets;         /* tripletes VCH corregidos por mayoría */
    uint32_t fich_invalid;           /* tramas con FICH no decodificable */
    uint32_t unsupported;            /* tramas de datos FR: no decodificadas */
    uint32_t vw_frames;              /* tramas de 20 ms de voz FR («VW», IMBE) decodificadas (fase F) */
    int terminated;                  /* terminó con terminador / bit de fin */
} ysfv_rx_info;

typedef struct ysfv_rx ysfv_rx;
ysfv_rx* ysfv_rx_create(void);
void ysfv_rx_free(ysfv_rx* r);
/* Procesa un paquete YSFD ya analizado. Escribe hasta YSFV_MAX_SAMPLES muestras y devuelve cuántas (0 si nada). */
int ysfv_rx_packet(ysfv_rx* r, const ysfn_packet* p, int16_t* pcm, ysfv_rx_info* info);
/* Fin por inactividad: llamar periódicamente; devuelve 1 si cerró la llamada (info con EV_END). */
int ysfv_rx_idle(ysfv_rx* r, uint32_t ms_since_last_packet, uint32_t timeout_ms, ysfv_rx_info* info);
int ysfv_rx_active(const ysfv_rx* r);

typedef struct ysfv_tx ysfv_tx;
ysfv_tx* ysfv_tx_create(void);
void ysfv_tx_free(ysfv_tx* t);
/* Empieza una transmisión: escribe el paquete de cabecera. dst NULL o "" = «ALL». */
/* Phase F: choose Voice FR («VW», IMBE) instead of DN (AMBE+2) for the next transmission; ignored while one is on. */
void ysfv_tx_set_vw(ysfv_tx* t, int vw);
int ysfv_tx_is_vw(const ysfv_tx* t);
void ysfv_tx_start(ysfv_tx* t, const char* gateway, const char* src, const char* dst, uint8_t dgid, uint8_t out[YSFD_BYTES]);
/* Añade 20 ms de PCM; devuelve 1 cuando hay un paquete de comunicaciones listo en out (cada 5 tramas). */
int ysfv_tx_pcm(ysfv_tx* t, const int16_t pcm[YSFV_FRAME_SAMPLES], uint8_t out[YSFD_BYTES]);
/* Termina: completa la trama pendiente con silencio (si la hay) y añade el terminador. Devuelve 1 o 2 paquetes. */
int ysfv_tx_finish(ysfv_tx* t, uint8_t* out);      /* out: 2 × YSFD_BYTES (puntero plano: importable en Swift) */
uint32_t ysfv_tx_packets(const ysfv_tx* t);   /* paquetes generados en esta transmisión */
uint32_t ysfv_tx_frames(const ysfv_tx* t);    /* tramas de voz codificadas */

/* ---------------------------------------------------------------- enlace con el reflector */
typedef enum { YSFL_IDLE = 0, YSFL_LINKING, YSFL_LINKED, YSFL_BACKOFF } ysfl_state;
typedef enum {
    YSFL_R_NONE = 0, YSFL_R_USER, YSFL_R_NO_REPLY, YSFL_R_LINK_LOST, YSFL_R_NETWORK, YSFL_R_UNLINKED_BY_REFLECTOR
} ysfl_reason;

typedef struct {
    char callsign[YSF_CALLSIGN_LEN + 1];
    uint32_t link_poll_ms;       /* sondeo mientras se enlaza (1000) */
    uint32_t link_attempts;      /* sondeos antes de pasar a espera (10) */
    uint32_t poll_ms;            /* sondeo con el enlace activo (5000, como YSFGateway) */
    uint32_t lost_ms;            /* sin respuesta del reflector → enlace perdido (30000) */
    uint32_t backoff_min_ms;     /* 2000 */
    uint32_t backoff_max_ms;     /* 60000 */
    char options[YSF_OPTIONS_LEN + 1];   /* optional YSFO text (e.g. "31" = start DG-ID on pYSFReflector3); empty = never sent */
    /* Phase G: the same link speaks FCS when fcs = 1 (PING/CLOSE/INFO/130-byte DATA, see ysf.h). */
    int fcs;
    char room[FCS_ROOM_LEN + 1];         /* "FCS00290" */
    uint32_t rx_hz, tx_hz, id;           /* station info sent to FCS servers (0 = not stated) */
    char locator[7];
    char software[13];
} ysfl_config;
void ysfl_config_init(ysfl_config* c, const char* callsign);
/* FCS defaults (ping every 800 ms while linking and linked, like YSFGateway). Returns 0 if the room is not valid. */
int ysfl_config_init_fcs(ysfl_config* c, const char* callsign, const char* room);

typedef struct {
    int kind;                    /* 1 cambio de estado; 2 paquete de datos recibido */
    ysfl_state state;
    ysfl_reason reason;
    uint32_t retry_ms;
    char reflector[YSF_CALLSIGN_LEN + 1];   /* nombre devuelto por el reflector en su YSFP */
    const ysfn_packet* packet;
} ysfl_event;

typedef struct ysfl ysfl;
typedef int (*ysfl_send_fn)(void* ctx, const uint8_t* d, size_t n);
typedef void (*ysfl_event_fn)(void* ctx, const ysfl_event* e);
ysfl* ysfl_create(const ysfl_config* c, ysfl_send_fn send, ysfl_event_fn ev, void* ctx);
void ysfl_free(ysfl* l);
void ysfl_start(ysfl* l, uint64_t now_ms);
void ysfl_stop(ysfl* l, uint64_t now_ms);           /* envía YSFU tres veces; sin reintentos */
void ysfl_tick(ysfl* l, uint64_t now_ms);
void ysfl_handle(ysfl* l, const uint8_t* d, size_t n, uint64_t now_ms);
void ysfl_network_restored(ysfl* l, uint64_t now_ms);
ysfl_state ysfl_get_state(const ysfl* l);
void ysfl_set_tx_allowed(ysfl* l, int allowed);
int ysfl_send_data(ysfl* l, const uint8_t pkt[YSFD_BYTES]);   /* 0 enviado; −2 TX no habilitada; −1 sin enlace */
typedef struct { uint64_t polls, replies, data_in, data_out, other_in, links, losses, options_out; uint32_t rtt_ms; } ysfl_stats;
void ysfl_get_stats(const ysfl* l, ysfl_stats* s);
const char* ysfl_state_name(ysfl_state s);
const char* ysfl_reason_name(ysfl_reason r);

#ifdef __cplusplus
}
#endif
#endif

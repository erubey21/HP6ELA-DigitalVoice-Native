/*
 * Voz DMR por flujo: DMRD ↔ PCM con el motor de producción de la fase C (AMBE+2 2450, mbelib-neo).
 * SPDX-License-Identifier: GPL-3.0-or-later
 * RX: seguimiento de secuencia (pérdidas ocultadas, duplicados y tardíos descartados), LC de cabecera, embebido y de
 * terminador, inicio y fin de llamada (por terminador o por silencio de red). TX: cabecera, supertramas con LC
 * embebido y terminador; una ráfaga cada tres tramas de 20 ms. Un contexto por ranura; sin estado global.
 */
#ifndef DVDMR_DMR_VOICE_H
#define DVDMR_DMR_VOICE_H
#include "dmr.h"
#ifdef __cplusplus
extern "C" {
#endif

#define DMRV_FRAME_SAMPLES 160
#define DMRV_MAX_FRAMES 39      /* 12 ráfagas ocultadas × 3 + 3 */

enum { DMRV_EV_NONE = 0, DMRV_EV_START = 1, DMRV_EV_END = 2, DMRV_EV_UPDATE = 3 };
enum { DMRV_LC_NONE = 0, DMRV_LC_HEADER = 1, DMRV_LC_EMBEDDED = 2, DMRV_LC_TERMINATOR = 3, DMRV_LC_DMRD = 4 };

typedef struct {
    int event;                  /* DMRV_EV_* */
    uint32_t src, dst, stream;  /* del LC cuando es válido; si no, de la cabecera DMRD */
    int slot, private_call;
    int lc_source;              /* de dónde salen src/dst: DMRV_LC_* */
    uint32_t frames, concealed, lost, duplicates, late, fec_errors;
    int terminated;             /* fin por terminador (1) o por silencio de red (0) */
} dmrv_rx_info;

typedef struct dmrv_rx dmrv_rx;
dmrv_rx* dmrv_rx_create(void);
void dmrv_rx_free(dmrv_rx* r);
/* Procesa un DMRD; escribe hasta DMRV_MAX_FRAMES tramas de 160 muestras en pcm y devuelve cuántas.
 * info recibe siempre el estado vigente del flujo; info.event indica si este paquete inicia, actualiza o cierra la llamada. */
int dmrv_rx_packet(dmrv_rx* r, const dmrd_packet* p, int16_t* pcm, dmrv_rx_info* info);
/* Llamar periódicamente: si la llamada lleva idle_ms sin paquetes, la cierra (info.event = END). */
int dmrv_rx_idle(dmrv_rx* r, uint32_t idle_ms, dmrv_rx_info* info);
int dmrv_rx_active(const dmrv_rx* r);

typedef struct dmrv_tx dmrv_tx;
dmrv_tx* dmrv_tx_create(void);
void dmrv_tx_free(dmrv_tx* t);
/* Cabecera de voz (55 bytes en out). */
size_t dmrv_tx_start(dmrv_tx* t, uint32_t src, uint32_t dst, int private_call, int slot, uint8_t cc, uint32_t repeater, uint32_t stream, uint8_t out[DMRD_BYTES]);
/* Una trama de 160 muestras; devuelve 55 cuando completa una ráfaga (3 tramas), si no 0. */
size_t dmrv_tx_pcm(dmrv_tx* t, const int16_t pcm[DMRV_FRAME_SAMPLES], uint8_t out[DMRD_BYTES]);
/* Completa la ráfaga pendiente con silencio (si la hay) y añade el terminador: escribe 1 o 2 paquetes en out (55 cada uno). */
int dmrv_tx_finish(dmrv_tx* t, uint8_t out[2 * DMRD_BYTES]);
uint32_t dmrv_tx_bursts(const dmrv_tx* t);

#ifdef __cplusplus
}
#endif
#endif

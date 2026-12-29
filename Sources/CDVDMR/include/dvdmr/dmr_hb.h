/*
 * Sesión Homebrew/MMDVM del lado repetidor (cliente) — fase D.
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Secuencia: RPTL → RPTACK(sal) → RPTK(SHA-256(sal‖contraseña)) → RPTACK → RPTC → RPTACK → [RPTO → RPTACK] → RUNNING.
 * Formatos y respuestas contrastados con MMDVMHost/DMRGateway y con el servidor ADN DMR Peer Server 2.7.1
 * (udp_hbp.py, self_service_bridge.py).
 *
 * Opciones (ADN, confirmado por HP3ICC y por el código del servidor):
 *   - SELFSERVICE: RPTO = «PASS=<contraseña del master>» y nada más (el servidor exige ≥ 6 caracteres y rechaza
 *     PASS combinado con otras opciones). La cadena se compone en memoria al enviarla y se borra después.
 *   - LOCAL: RPTO = cadena de opciones del cliente; nunca contiene PASS. Atención: en ADN, enviar opciones locales
 *     borra en el servidor la contraseña del autoservicio (solo queda el acceso por IP).
 *   - NONE: no se envía RPTO (en ADN el servidor toma entonces las opciones de su base de datos).
 *
 * Política de reconexión: cada paso del inicio de sesión se repite cada step_retry_ms hasta step_retries veces;
 * después, espera exponencial con fluctuación (±20 %) entre backoff_min_ms y backoff_max_ms. Contraseña o indicativo
 * rechazados → REFUSED, sin reintentos automáticos (evita bucles y bloqueos en el servidor). stop() es manual y
 * suspende toda reconexión. Ningún evento de reconexión transmite voz.
 *
 * Ningún evento ni registro contiene la contraseña ni el contenido de RPTO. No es reentrante ni seguro entre hilos.
 */
#ifndef DVDMR_DMR_HB_H
#define DVDMR_DMR_HB_H
#include "dmr.h"
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    DMRHB_IDLE = 0, DMRHB_LOGIN, DMRHB_AUTH, DMRHB_CONFIG, DMRHB_OPTIONS, DMRHB_RUNNING, DMRHB_BACKOFF, DMRHB_REFUSED
} dmrhb_state;

typedef enum { DMRHB_OPT_NONE = 0, DMRHB_OPT_SELFSERVICE = 1, DMRHB_OPT_LOCAL = 2 } dmrhb_opt_mode;

typedef enum {
    DMRHB_R_NONE = 0, DMRHB_R_MANUAL, DMRHB_R_STEP_TIMEOUT, DMRHB_R_LOGIN_REJECTED, DMRHB_R_AUTH_REJECTED,
    DMRHB_R_CONFIG_REJECTED, DMRHB_R_OPTIONS_REJECTED, DMRHB_R_KEEPALIVE_TIMEOUT, DMRHB_R_SERVER_CLOSED,
    DMRHB_R_SERVER_NAK, DMRHB_R_BAD_CONFIG, DMRHB_R_NETWORK
} dmrhb_reason;

typedef struct {
    char callsign[9];          /* hasta 8 */
    uint32_t repeater_id;      /* DMR ID × 100 + ESSID, p. ej. 123456705 */
    uint32_t rx_freq, tx_freq; /* Hz; simplex: iguales */
    uint8_t power;             /* 0..99 */
    uint8_t color_code;        /* 0..15 */
    double latitude, longitude;
    int height;
    char location[21], description[20], url[125], software[41], package[41];
    char slots;                /* '4' simplex (TS2); '1', '2', '3' dúplex */
    dmrhb_opt_mode opt_mode;
    char local_options[256];   /* solo DMRHB_OPT_LOCAL */
    uint32_t step_retry_ms, step_retries, ping_ms, keepalive_timeout_ms, backoff_min_ms, backoff_max_ms;
} dmrhb_config;

void dmrhb_config_defaults(dmrhb_config* c);
/* Atajo para Swift (evita las matrices de longitud fija): valores por defecto + campos de texto. 0 o -1. */
int dmrhb_config_init(dmrhb_config* c, const char* callsign, uint32_t repeater_id, uint8_t color_code, char slots,
                      int opt_mode, const char* local_options, const char* package);

typedef enum { DMRHB_EV_STATE = 1, DMRHB_EV_DMRD, DMRHB_EV_PONG, DMRHB_EV_OPTIONS_SENT, DMRHB_EV_BEACON_REQUEST } dmrhb_ev_kind;

typedef struct {
    dmrhb_ev_kind kind;
    dmrhb_state state;
    dmrhb_reason reason;
    uint32_t retry_ms;         /* BACKOFF: espera hasta el próximo intento */
    uint32_t attempt;          /* número de intento de inicio de sesión desde el último éxito */
    uint32_t rtt_ms;           /* PONG: ida y vuelta RPTPING → MSTPONG */
    const dmrd_packet* dmrd;   /* DMRD: válido solo durante la llamada */
    dmrhb_opt_mode opt_mode;   /* OPTIONS_SENT */
    int options_len;           /* OPTIONS_SENT: longitud (nunca el contenido) */
} dmrhb_event;

typedef int (*dmrhb_send_fn)(void* ctx, const uint8_t* data, size_t len);
typedef void (*dmrhb_event_fn)(void* ctx, const dmrhb_event* ev);

typedef struct dmrhb dmrhb;

/* NULL si la configuración no es válida (p. ej. PASS dentro de opciones locales o ID fuera de rango). */
dmrhb* dmrhb_create(const dmrhb_config* cfg, dmrhb_send_fn send, dmrhb_event_fn event, void* ctx);
void dmrhb_destroy(dmrhb* s);                                   /* borra la contraseña de la memoria */
int dmrhb_set_password(dmrhb* s, const char* pw, size_t len);    /* copia en memoria; 0 o -1 */
const char* dmrhb_validate_config(const dmrhb_config* cfg, size_t password_len);  /* NULL o motivo legible */

int dmrhb_start(dmrhb* s, uint64_t now_ms);     /* inicia (o reinicia) el inicio de sesión */
void dmrhb_stop(dmrhb* s, uint64_t now_ms);     /* manual: RPTCL y sin reconexión automática */
void dmrhb_tick(dmrhb* s, uint64_t now_ms);     /* llamar cada 20–100 ms */
void dmrhb_handle_datagram(dmrhb* s, const uint8_t* data, size_t len, uint64_t now_ms);
void dmrhb_network_restored(dmrhb* s, uint64_t now_ms);  /* acorta la espera si está en BACKOFF */

/* Transmisión: solo en RUNNING y con TX permitida por la capa superior. 0, -1 (estado) o -2 (TX bloqueada). */
void dmrhb_set_tx_allowed(dmrhb* s, int allowed);
int dmrhb_send_dmrd(dmrhb* s, const uint8_t* pkt, size_t len);

dmrhb_state dmrhb_get_state(const dmrhb* s);
uint32_t dmrhb_repeater_id(const dmrhb* s);
const char* dmrhb_state_name(dmrhb_state st);
const char* dmrhb_reason_name(dmrhb_reason r);

typedef struct {
    uint64_t datagrams_in, datagrams_out, dmrd_in, dmrd_out, bad_datagrams, pings, pongs, logins, naks;
    uint32_t last_rtt_ms;
} dmrhb_stats;
void dmrhb_get_stats(const dmrhb* s, dmrhb_stats* out);

/* SHA-256 (expuesto para las pruebas). */
void dmrhb_sha256(const uint8_t* data, size_t len, uint8_t out[32]);

#ifdef __cplusplus
}
#endif
#endif

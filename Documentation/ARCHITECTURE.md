# Arquitectura — HP6ELA Digital Voice Native

## 1. Principios
1. **HP6ELA Digital Voice Remote 0.4.0** es otra aplicación (modo remoto por el DVSwitch del VPS) y es intocable. Este paquete, **HP6ELA Digital Voice Native**, puede consumir su biblioteca DVCore como dependencia opcional de solo lectura, sin bifurcarla.
2. **La lógica de protocolo está en C portable, sin E/S, sin hilos y sin memoria dinámica, con el reloj inyectado.**
   - Se prueba en Linux y en macOS, con sanitizadores y con fuzzing.
   - Se contrasta con reflectores independientes en el laboratorio.
   - Se integra en Swift sin capas intermedias.
3. Swift (SwiftUI, Network.framework y AVFoundation) se encarga de la coordinación, la E/S, el audio, la interfaz, Keychain y la persistencia.
4. Hay un contexto de vocoder por flujo RX y por transmisión. No se comparte estado entre hablantes ni entre protocolos.
5. La seguridad no depende de la interfaz:
   - el TOT, el fin por pérdida de enlace y el terminador los aplica el núcleo, con el temporizador de su propia cola;
   - la TX está deshabilitada por defecto;
   - hay tres niveles de habilitación.

## 2. Módulos

```
┌────────────────────────── HP6ELA Digital Voice (SwiftUI, fase B) ─────────────────────────────┐
│  Paneles de redes · RX · TX · Gateway Activity · Diagnóstico · menú de estado                 │
└───────────────┬──────────────────────────────────────────────────────────────┬────────────────┘
                │ DVBackend (protocolo común, eventos AsyncStream)             │
      ┌─────────▼──────────┐   HybridCoordinator (reglas puras)   ┌────────────▼─────────────┐
      │  DVLocalBackend     │◄── asignación por protocolo ───────►│  DVRemoteBackend         │
      │  M17LocalBackend    │    sesión única por familia         │  (DVCore 0.4.0: SSH,     │
      │  (DMR/YSF/NXDN/P25/ │    TX exclusiva global              │   RX Monitor, RC, TX GW) │
      │   D-STAR: fases D–G)│                                      └──────────────────────────┘
      └──┬──────────┬───────┘
         │          │ JitterBuffer (por flujo) · cola TX acotada (200 ms) · reloj 20 ms
   ┌─────▼────┐ ┌───▼─────────┐  ┌──────────────────┐
   │ CDVProto │ │ CDVCodec    │  │ DatagramTransport │ Network.framework UDP «conectado»
   │ (C)      │ │ (C: Codec 2;│  │ (inyectable)      │ (valida el origen de los datagramas)
   │ M17 hoy  │ │ mbelib-neo  │  └──────────────────┘
   └──────────┘ │ en fase C)  │
                └─────────────┘
```

| Módulo | Estado (native-0.1.0) | Contenido |
|---|---|---|
| CDVProto | **Implementado y probado** (C, Linux) | Direcciones M17, CRC, TYPE (ambos diseños), analizador/constructores IP, sesión de cliente de reflector |
| CDVCodec | **Implementado y probado** (C, Linux) | `m17v_*` sobre Codec 2 3200/1600 |
| DVBackend | Escrito (Swift, sin compilar aquí) | `DVBackend`, eventos, `DVTarget`, `HybridCoordinator` |
| DVLocalBackend | Escrito (Swift, sin compilar aquí) | `M17LocalBackend`, `NWUDPTransport`, `JitterBuffer`, `M17TXPolicy` |
| DVRemoteBackend | Esqueleto (Swift) | Correspondencia DVProtocol ↔ TXMode de Remote 0.4.0 |
| dvnative-m17 | Escrito (Swift) | CLI de laboratorio del backend M17 |
| DVAudioEngine | **0.2.0** | MicCapture (copia adaptada de Remote 0.4.0), AudioPlayer, AudioDevices, TXAudioProcessor/PTT/TOT (copia literal) |
| DVDirectory (DVDirectoryService) | **0.2.0** | Directorio M17 con reglas de HostGuard, caché atómica y last-known-good |
| DVActivity (DVActivityStore) | **0.2.0** | Gateway Activity en SQLite del sistema, CSV, retención |
| HP6ELADigitalVoiceNative (app) | **0.2.0** | SwiftUI: tarjeta M17, RX, TX, Gateway Activity, directorio, ajustes, diagnóstico |
| **CDVDMR** | **0.4.0** (C, probado: 24 203 comprobaciones y 2612/2612 frente a MMDVMHost) | `dmr.c` (ráfagas, FEC, LC, EMB, DMRD), `dmr_hb.c` (sesión Homebrew con estados y reintentos), `dmr_voice.c` (DMRD ↔ PCM sobre `dv_vocoder`) |
| **DVDMR** | **0.4.0** (Swift, sin AppKit) | `DMRProfile`, `DMROptions` (calculadora), `DMRSession` (cola serie y reloj de 20 ms), `DMRLoopbackMaster` (pruebas) |
| **DVCredentials** | **0.4.0** (Swift, Security.framework) | `Keychain` (contraseñas solo en el llavero) y `redact` |
| DVProtocolLab | Fase H | Laboratorio integrado |

Los nombres de la especificación se adaptan así:

- DVCodecEngine es CDVCodec, más el envoltorio Swift en la fase C;
- DVProtocolEngine es CDVProto;
- DVHybridCoordinator es `HybridCoordinator`.

## 3. Flujos
**RX autónomo:**

1. UDP (Network.framework, solo desde el host:puerto del reflector, ≤ 1500 B).
2. `m17s_input`: validación de longitud, magia y CRC, más el estado de la sesión.
3. Seguimiento del flujo:
   - SID;
   - número de trama con ventana de reordenación de 32;
   - duplicados;
   - pérdidas;
   - marca de fin o tiempo de espera de 1 s.
4. `JitterBuffer` (por flujo; profundidad inicial de 3 tramas = 120 ms).
5. Codec 2.
6. PCM a 8 kHz.
7. Audio de salida (fase B: conversión a la frecuencia del dispositivo, volumen por protocolo, AUTO y prioridad).

**TX autónomo:**

1. Micrófono (AVAudioEngine, como en Remote 0.4.0).
2. Conversión a 8 kHz mono.
3. Acondicionamiento (ganancia y limitador, como `TXAudioProcessor` de Remote 0.4.0).
4. `sendPCM` y Codec 2 cada 320 muestras.
5. Cola acotada a 5 tramas: si el micrófono se adelanta, se descartan las más antiguas.
6. El reloj de la cola envía una trama cada 40 ms con `m17s_tx_frame`.
7. Fin: trama con FN | 0x8000.

El TOT (180 s por defecto) lo vigila `m17s_tick` aunque la interfaz no haga nada.

**Estados de TX visibles:**

- `requested`;
- `localActive(streamID)`;
- `ended(reason)`.

`acceptedByNetwork` no se emite en M17, porque el protocolo no confirma la TX. Enviar un datagrama no se presenta como aceptación.

## 4. Sesión M17
Estados: IDLE → CONNECTING → LINKED, con salida a BACKOFF, REFUSED o DISCONNECTING.

| Situación | Comportamiento |
|---|---|
| Conexión | CONN (o LSTN si es solo escucha), reenviado cada 1 s, hasta 5 intentos |
| ACKN | LINKED |
| NACK | REFUSED, sin reintento automático |
| Keepalive | PING → PONG; 30 s sin keepalive → BACKOFF exponencial de 2 s a 60 s y reintento |
| DISC del reflector (10 B) | REFUSED (por ejemplo, lista negra) |
| Desconexión propia | DISC; IDLE con el acuse de 4 B o a los 2 s |
| Bloqueos de TX | Sin enlace, en LSTN, con otro flujo ocupando el módulo o con un TX ya activo |
| Pérdida de enlace o DISC durante TX | Fin de TX con motivo |

## 5. Modo híbrido
`HybridCoordinator` contiene las reglas, sin E/S:

- Por defecto todo va por el backend remoto.
- Cambiar de backend exige confirmación del usuario, que no haya TX y que la familia no tenga sesión abierta.
- Hay una sola sesión por familia (`ysf` agrupa DN, VW y FCS; `dstar`, REF, XRF y DCS). Así se evitan duplicados del mismo indicativo por dos rutas.
- Hay una sola TX en toda la aplicación.
- No cambia destinos de forma automática.

## 6. Hilos y tiempo real
- Cada backend serializa su estado en una `DispatchQueue` propia. El núcleo C no es reentrante y sus callbacks son síncronos.
- El callback de audio de Core Audio no llama al backend; se comunica con colas sin bloqueo en la fase B.
- `sendPCM` y los eventos se entregan por `async` y `AsyncStream` con tope de 512 eventos.

## 7. Vocoders (fase C, implementado en 0.3.0)
- `CDVCodec/dv_vocoder.c` envuelve mbelib-neo sin exponer su API a Swift (el mapa de módulo solo publica `dv_vocoder.h` y `m17_voice.h`). Una función por tramo:
  - PCM ↔ parámetros (49/88 bits, MSB primero): `dvv_encode`, `dvv_decode_params`;
  - parámetros ↔ FEC (72/144 bits en orden de vectores de código c0…cN): `dvv_encode`, `dvv_decode_fec`;
  - FEC ↔ trama de protocolo: en el módulo de cada protocolo (fases D–G), nunca compartida entre DMR, NXDN y YSF. Excepción: los 9 bytes DV de D-STAR (`dvv_dstar_*`).
- Contextos: `dvv_encoder` y `dvv_decoder` por flujo; cada uno guarda sus `mbe_parms` (actual, anterior, realzado), su envolvente del limitador y sus contadores. Sin estado global ni hilos; cada contexto pertenece a la cola de su flujo.
- Salida: coma flotante de mbelib-neo (escala int16/7) → normalización → limitador de pico por trama (techo −1 dBFS = 29203, ataque inmediato, liberación 0,5 dB por trama) → int16 con redondeo. Las rutas `short` de mbelib-neo, que saturan, no se usan.
- Tramas irrecuperables: las banderas REPEAT, MUTE y ERASURE de mbelib-neo (comportamiento DVSI) se cuentan por flujo.
- Pérdida de paquetes: `dvv_conceal` = `mbe_useLastMbeParms` + `repeatCount` → síntesis con los parámetros repetidos o, al llegar al máximo de repeticiones, ruido de confort.
- Swift: `DVVocoder` (`VocoderEncoder`, `VocoderDecoder`, `VocoderEngine.benchmark`, `ProcessMetrics`). Los backends DMR, YSF, NXDN, P25 y D-STAR lo usarán con un decodificador por flujo RX y un codificador por transmisión.
- Las cinco capas de la especificación (parámetros, bits sin proteger, bits con FEC, trama de protocolo, datagrama) llevan tipos distintos en C para que no se mezclen por error.

## 8. DMR (fase D, implementado en Native 0.4.0; QSO real con HP3ICC en Native 0.4.4)

```
App (macOS)                DMRController (@MainActor) ── DMRViews · MenuBarExtra · Ajustes (SMAppService)
                                 │ armado/confirmación TX, Keychain, Gateway Activity
DVDMR (Swift, portable)    DMRSession ── cola serie, reloj 20 ms, AsyncStream<DMREvent>, TOT 180 s
                                 │ DatagramTransport (NWUDPTransport en producción; DMRLoopbackMaster en pruebas)
CDVDMR (C, portable)       dmr_hb (estados LOGIN→AUTH→CONFIG→OPTIONS→RUNNING, BACKOFF, REFUSED)
                           dmr_voice (RX: seguimiento, ocultación y LC; TX: cabecera, supertramas y terminador)
                           dmr.c (Golay, QR, Hamming, BPTC, RS, LC, EMB, sync, AMBE A/B/C, DMRD)
CDVCodec (C)               dv_vocoder (AMBE+2 2450 sobre mbelib-neo, validado en 0.3.0)
```

- **Un solo modo de red activo** (M17 o DMR) y una sola TX global. No hay puentes entre modos dentro de la app.
- **Tiempo real:** el núcleo C no reserva memoria por paquete. El PCM de RX va a `AudioPlayer` (el mismo de M17) y el de TX sale de `MicCapture` a través de `AudioRouting`.

## 9. Preparación para iOS
Todo lo que está por debajo de la app es portable y no importa AppKit: los núcleos C, `DVVocoder`, `DVBackend`, `DVLocalBackend`, `DVDMR`, `DVCredentials`, `DVDirectory` y `DVActivity`.

Lo específico de macOS se limita a `HP6ELADigitalVoiceNative`:
- `MenuBarExtra` y SMAppService;
- `NSWorkspace` (suspensión y reactivación);
- `NSPasteboard`, `NSSavePanel` y la elección de dispositivos de audio con CoreAudio HAL.

Véase `IOS-PORTING.md`.

## 10. Estado de la app sin interfaz (0.4.2)
`DVAppState` (solo Foundation y Observation, portable a iOS):
- `MenuBarInsertion`: estado del icono de la barra de menús, inmune a los ecos de AppKit.
- `MainThreadWatchdog`: vigilante del hilo principal para la prueba de arranque.

Regla aplicada desde 0.4.2: ningún binding que AppKit pueda reescribir durante una actualización (KVO) escribe directamente en un struct observable grande como `settings`. Esos bindings pasan por un objeto pequeño que compara el valor antes de mutarlo.

## 0.5.0 — módulos de la fase E

| Módulo | Contenido |
|---|---|
| **CDVYSF** (C) | `ysf.c`: códigos (CRC, Golay, convolucional, Viterbi), FICH, CSD, DCH, VCH VD1 y VD2, red YSFD/YSFP/YSFU. `ysf_voice.c`: RX (pérdidas, duplicados, ventana posterior al fin), TX con DG-ID y enlace con el reflector |
| **CDVNXDN** (C) | `nxdn.c`: CRC6 y CRC12, LICH, trama de red (SACCH, FACCH1, voz de 49 bits), NXDNP/NXDNU/NXDND. `nxdn_voice.c`: RX (superbloque), TX (cabecera, voz, terminador) y enlace |
| **DVYSF / DVNXDN** (Swift, sin AppKit) | `YSFSession` / `NXDNSession` (cola serie, reloj de 20 ms, TOT, política), perfiles y reflectores en memoria para XCTest |
| **DVBackend/ReflectorSession.swift** | Tipos comunes: `ReflectorVoiceSession`, `ReflectorEvent`, `ReflectorCall`, `ReflectorTXStats` |
| **DVDirectory** | `HostDirectoryStore` (YSF, NXDN; P25, DCS y FCS preparados) y `RadioIDStore` |
| App | `ReflectorController` (uno por modo) y `ReflectorViews` |

Todos reutilizan `dv_vocoder` (mbelib-neo) con estados de codificador y decodificador independientes por sesión y flujo. No hay puentes entre protocolos.

# Plan de desarrollo (ROADMAP)

Actualizado: 2026-12-11 (con resultados reales del M5). Versión de referencia estable de compilación: **HP6ELA Digital Voice Native 0.5.2** (Release ARM64 validada el 2026-12-10). Estrategia aprobada por el operador.
Estrategia: OPEN-SOURCE-STRATEGY.md · Comparativa: BENCHMARK-UNIFIED-RADIOS.md · Arquitectura: MULTIPLATFORM-ARCHITECTURE.md · Licencias: LICENSING-AND-PATENTS.md.

## Revisión correctiva — native-0.8.1 (**estable**, 2026-12-19, campaña `app-20261219-173839`)
- 0.8.0 superó la campaña del M5 y se conserva como respaldo funcional.
- 0.8.1 corrige el directorio M17:
  - designadores URF/VEX;
  - JSON oficial y analizadores TXT/JSON independientes;
  - validación IPv4/IPv6/DNS/puertos;
  - fuentes desactualizadas y retiradas;
  - discrepancias revisables;
  - excepción ATS solo para datafiles.2ham.link.
- Para promover: campaña del M5 y una prueba de enlace con un reflector URF o VEX.

## Fase H.1 — native-0.8.0 (candidata, 2026-12-19; campaña del M5 superada)
Hecho:
- índice DMR/NXDN ID;
- TS1 y TS2 independientes;
- origen NET/LOCAL/RF/N/D;
- estadística por protocolo (N/D sin dato);
- Last Heard en memoria con persistencia en segundo plano, filtros, CSV y columnas ocultables.

Para promover a 0.8.0 estable: campaña completa del M5 y pruebas reales (TS1/TS2 simultáneos con perfil dúplex, RSSI informado en el aire).

Siguiente línea (H.2, condicionada al hardware): controlador opcional de módem MMDVM dúplex sobre `RadioModem`. Antes hay que tener un hotspot concreto y verificar su firmware y protocolo serie; no se implementa sin ellos.

## 0. Principios fundamentales (decididos por el operador)
1. Aplicación **gratuita, sin suscripción**.
2. **Procesamiento local** de la voz digital (vocoders en el dispositivo).
3. **Conexión directa** a las redes, sin intermediarios obligatorios.
4. **Masters y reflectores personalizados** además de los directorios.
5. **PTT directo y TOT configurable.**
6. **Código compartido** entre macOS, iOS y iPadOS.
7. **DVSwitch propio** únicamente como alternativa opcional.
8. **Monitorización simultánea** de varios protocolos.
9. **D-STAR como última fase** de protocolos.

Licencia: GPL-3.0-or-later, condicionada a la auditoría de licencias y patentes (LICENSING-AND-PATENTS.md).

### Dos aplicaciones distintas
- **HP6ELA Digital Voice Remote 0.4.0**: otra aplicación (modo remoto por el DVSwitch del VPS). Estable; no se modifica.
- **HP6ELA Digital Voice Native** (`native-x.y.z`): esta aplicación. Native 0.4.4 hizo el QSO DMR real; Native 0.5.2 es la referencia de compilación.

## 1. Reglas del plan
- **Desarrollo incremental.** Cada fase cerrada sube la versión menor (`native-0.x.y`). Nada validado cambia sin pruebas de regresión.
- **Validación antes de entregar:** comprobaciones previas (`check_scripts.sh`), pruebas C con ASan/UBSan, compilación y XCTest en Xcode del M5, paquete con SHA-256. Después, el operador ejecuta `build_app.sh --campaign --firma-local`.
- **Niveles de estado:** I (implementado), L (laboratorio), C (compilado y campaña en el M5), R (RX real), Q (QSO real: TX recibida por una estación independiente). Un protocolo solo se declara funcional con **Q**.
- **TX pública:** nunca automática; la primera transmisión pública de cada protocolo la inicia el operador.
- **Sin puentes automáticos entre protocolos. Sin cambios en el VPS ni en HP6ELA Digital Voice Remote 0.4.0** salvo autorización expresa.
- **2.0.0** solo cuando se cumplan los criterios de ACCEPTANCE.md para los protocolos que declare; puede declarar menos protocolos autónomos que los previstos.

### Cambio de numeración (2026-12-11)
La antigua fase G (D-STAR y FCS) se divide: **FCS pasa a la fase G** con AllStarLink y **D-STAR pasa a la fase I**, última fase de protocolos. Las antiguas fases H (híbrido) e I (2.0.0) pasan a J y K. Se añade la fase H (paridad de uso) y las líneas paralelas iOS, código abierto e investigación.

## 2. Estado de partida (native-0.5.2)
| Protocolo | Nivel | Siguiente escalón |
|---|---|---|
| DMR (ADN) | **Q**: QSO bidireccional real con HP3ICC (Native 0.4.4); operativo en 0.5.2 según el operador | Campaña prolongada de estabilidad |
| M17 | **R** (M17-199 A, Native 0.2.1). En 0.5.2 el PTT quedaba bloqueado (LSTN); corregido en 0.5.3 | Prueba real del PTT con 0.5.3; Q iniciada por el operador |
| YSF DN | **Q** según el operador (Native 0.5.2, YSF 24542 PA-Chiriquí-Link, 2026-12-12) | Mantener en la regresión de cada fase |
| NXDN | **Q** según el operador (Native 0.5.2, TG 7144, 2026-12-12) | Mantener en la regresión de cada fase |
| YSF VW | **L** (native-0.6.0: xcheck con MMDVMHost, YSFParrot oficial con eco idéntico) | C en el M5 (campaña de 0.6.0); R/Q iniciadas por el operador en un reflector que acepte VW |
| P25 | **L** (native-0.6.0: núcleo propio, xcheck con MMDVMHost/DroidStar, P25Parrot oficial con eco idéntico) | C en el M5; R en un reflector P25 público (solo RX); Q iniciada por el operador |
| FCS, AllStarLink | **L** en native-0.7.0 (fase G); AllStarLink corregido en 0.7.2 (Parrot 2002) | C en el M5; R/TX iniciadas por el operador |
| D-STAR | — | Fase I (la última) |

Compilación: `build_app.sh --campaign --firma-local` de 0.5.2 en el M5 (2026-12-10): **resultado global OK**. Verificación previa 11/0, XCTest 68/68, 0 advertencias, arranque OK, 194 MB, firma local verificada, campaña de 75 registros, DMG `17a3dee8…336ec8` (TEST-RESULTS.md).

## 3. Prioridades
| Prioridad | Significado |
|---|---|
| **P0** | Bloquea la siguiente fase o afecta a la seguridad de la TX |
| **P1** | Brecha principal frente a Unified Radios en uso diario |
| **P2** | Mejora importante, no bloqueante |
| **P3** | Fase posterior o investigación |

## 4. Fases

### Cierre de la fase E — native-0.5.x (P0)
1. ~~`build_app.sh --campaign --firma-local` de 0.5.2 en el M5~~ — **hecho** (2026-12-10, resultado global OK).
2. ~~RX y TX reales en YSF 24542 y NXDN TG 7144~~ — **hecho** con Native 0.5.2 (operador, 2026-12-12).
3. ~~DMR con 0.5.2 en la red real~~ — operativo (operador, 2026-12-12).
4. PTT de M17: corregido en 0.5.3 (conexión CONN derivada de «Solo recepción»); falta la prueba real iniciada por el operador.

**Aceptación:** YSF DN y NXDN en nivel R con registro en Gateway Activity y, si HP3ICC está disponible, en nivel Q; DMR sigue en Q con 0.5.2; 0 regresiones en las 68 XCTest y en las 67 089 comprobaciones C.

### Fase F — P25 y YSF VW — native-0.6 (P1) — **implementada en native-0.6.0 (nivel L)**
- `CDVP25`: IMBE con entrelazado P25 (anexo H), LDU1/LDU2 y protocolo de P25Gateway.
- YSF VW con IMBE (IMBE_INTERLEAVE) sobre el núcleo YSF existente.
- Oráculos: `regenerateIMBE` de MMDVMHost y blip25 (FullRate7200x4400); P25Parrot y YSFParrot oficiales en el laboratorio.
- Directorio P25 desde Pi-Star/DVRef (CC BY 4.0) con last-known-good.

**Aceptación:** contraste bit a bit 100 % con los oráculos; eco idéntico con P25Parrot; campaña acústica IMBE; XCTest con controles negativos; nivel C en el M5. **Riesgos:** variantes de TG por reflector; IMBE de entrada ruidosa (medir con la campaña).

**Estado (0.6.0, 2026-12-15):** XCTest 87/87 en Xcode del M5; compatibilidad con pYSFReflector3 (HP3ICC) comprobada en el laboratorio; contraste bit a bit 100 % (parámetros IMBE 200/200 y 5002/5002 comparaciones de registros y VCH, control negativo detectado); P25Parrot e YSFParrot oficiales con eco idéntico, degradación y reconexión; XCTest de fase F. Pendiente: nivel C en el M5 (campaña de 0.6.0) y pruebas reales iniciadas por el operador. Sin semilla P25 incluida (el directorio se descarga desde Pi-Star o se añade a mano).

### Fase G — FCS y AllStarLink — native-0.7 (P2)
- FCS sobre el núcleo YSF, solo cuando la conexión esté validada contra un servidor real o un laboratorio fiel.
- `CDVIAX`: cliente IAX2 mínimo (RFC 5456) para nodos AllStarLink con las credenciales del nodo del propio operador; códecs evaluados antes (LICENSING-AND-PATENTS §3). Referencias: DroidStar `iax.cpp`/`iaxdefines.h`, ASL3.
- Avisos antes de enlazar nodos que unen redes (sin puentes automáticos).

**Aceptación:** conexión y RX con un nodo propio o de laboratorio (Asterisk + app_rpt aislado); TX solo con autorización; credenciales solo en el llavero; nivel C. **Riesgos:** registro de ASL3 (HTTP frente a IAX), cambios de app_rpt, licencias de códecs.

**Estado (0.7.0, 2026-12-16, nivel L):**
- FCS: núcleo en `CDVYSF` (marco de red de YSFGateway `FCSNetwork.cpp`, YSFClients b709e418), mismos motores DN/VW, directorio de salas (semilla FCSRooms.txt), favoritos, entradas manuales. Contraste con el `CFCSNetwork` real 53/0.
- AllStarLink: `CDVIAX` (IAX2 propio, sin código de DroidStar), sesión `DVAllStar`, App Authentication ASL002 (sin el método WebTransceiver retirado), IAX directo, llavero, DNS SRV, directorio allmondb. Laboratorio con Asterisk de serie 10/10. Para app_rpt (necesita DAHDI) solo se leyó el código: modo X, RADIO_KEY/UNKEY y `!NEWKEY!`.
- Códec µ-law (G.711): sin patentes vigentes; ningún vocoder nuevo.
- Pendiente: nivel C (Xcode y campaña del M5) y pruebas manuales RX/TX del operador. No se declara interoperabilidad real hasta su confirmación.

### Fase H — Paridad de uso — native-0.8 (P1)
Brechas frente a Unified Radios, todas con código propio:
1. **Memorias y zonas multiprotocolo** (`DVMemories`) con búsqueda, recientes (últimas conexiones a un toque) y exportación/importación sin credenciales.
2. **Last Heard avanzado** (`DVLastHeard`): búsqueda y filtros, nombre y ubicación desde RadioID, fusión de pasadas cortas, acciones «unirse al TG», «llamada privada», «responder».
3. **PTT:** enclavamiento opcional (con TOT siempre activo), contador de TOT visible, PTT por accesorios HID/Bluetooth y teclas multimedia en macOS (`DVPTTInput`), aviso de canal ocupado.
4. **Audio:** medir la pérdida de las primeras palabras con la campaña y, si se confirma, prerrollo; AGC opcional; jitter buffer adaptativo medido.
5. **Monitorización simultánea de varios protocolos** (principio fundamental 8) con `DVAudioArbiter`: varias RX, una TX global, prioridad configurable. La arquitectura de las fases F y G no debe impedirla (una sesión por protocolo, sin estado global de RX).
6. **Accesibilidad:** VoiceOver, tamaños de texto, alto contraste.

**Aceptación:** cada función con XCTest y control negativo; TOT y bloqueo de TX no se pueden desactivar con el enclavamiento; ninguna TX automática; regresión completa de M17/DMR/YSF/NXDN. **Riesgos:** complejidad de la interfaz; el arbitraje no debe introducir latencia (medir).

### Fase I — D-STAR (REF, XRF, DCS) — native-0.9 (P2, última fase de protocolos)
- DPlus (REF, con registro y keepalive), DExtra (XRF) y DCS: cabecera con MYCALL/URCALL/RPT1/RPT2 y CRC-CCITT, datos lentos, secuencias 0–20.
- Calidad AMBE 2400 demostrada con pruebas, no por suposición (contraste con Analog_Bridge en entorno aislado solo si es necesario y autorizado).
- Referencias: DroidStar `ref.cpp`, `xrf.cpp`, `dcs.cpp`; ircDDBGateway.

**Aceptación:** laboratorio con un reflector de prueba (por ejemplo xlxd/urfd aislado); escucha comparativa; nivel C; Q solo tras autorización. **Riesgos:** registro DPlus; calidad del vocoder D-STAR en software.

### Fase J — Híbrido, remoto y estabilidad — native-0.10 (P2)
- `DVRemoteBackend` completo: envolver la ruta remota de **HP6ELA Digital Voice Remote 0.4.0** (otra aplicación: túnel SSH, RX Monitor, Reflector Control, TX Gateway) sin modificarla y, después, `DVRemoteLink` cifrado y autenticado hacia el DVSwitch propio. El DVSwitch sigue siendo opcional (principio 7) y el modo autónomo nunca exige SSH.
- Perfiles que recuerdan su backend; selección explícita local/remoto por protocolo.
- `RemoteVocoderProvider` y `DVSIHardwareProvider` (AMBE-3000 por USB).
- Suspensión y reactivación, cambio de Wi-Fi o IP, pérdida de DNS; prueba larga con seis redes; CPU y memoria.

**Aceptación:** conmutación local/remoto sin reiniciar la app; 24 h de prueba sin fugas; ningún cambio en el VPS sin autorización.

### Fase K — 2.0.0 (macOS)
Aplicación ARM64, DMG verificado, documentación, licencias, SBOM, SHA-256, manual y procedimiento de actualización y recuperación. Sin notarización mientras no haya cuenta de desarrollador. Publicación solo con las condiciones de LICENSING-AND-PATENTS.md §7.

## 5. Líneas paralelas

### iOS/iPadOS (estudio; no retrasa macOS)
| Etapa | Contenido | Requisito | Aceptación |
|---|---|---|---|
| iOS-0 (P2, ahora) | Compilar núcleos C y módulos Swift compartidos para el simulador iOS; lista de `#if os` necesarios. Desde ya, cada fase mantiene los módulos compartidos sin AppKit (principio 6) | Ninguno | XCTest de los módulos compartidos en el simulador |
| iOS-1 (P3) | Prototipo RX en primer plano (M17 y DMR) con `AVAudioSession` | Equipo gratuito (perfiles de 7 días) | RX real en iPhone en primer plano |
| iOS-2 (P3) | TX en primer plano, PTT en pantalla, TOT, Bluetooth | Ídem | Q en un protocolo desde iPhone |
| iOS-3 (P3) | Push to Talk del sistema, pantalla bloqueada, botón de acción, Siri; HP6ELA Wake Relay autohospedado | **Programa de desarrollador de pago** (Push Notifications) | Despertar por llamada en el TG con la app en segundo plano |
| iOS-4 (P3) | Interfaz iPad (`NavigationSplitView`), teclado | — | Paridad con macOS en iPad |

### Código abierto
| Etapa | Contenido | Aceptación |
|---|---|---|
| OS-1 (P1) | Auditoría para publicación: TETRA, archivos sin licencia, SBOM automático, DCO, SECURITY.md | LICENSING-AND-PATENTS §7 cumplido |
| OS-2 (P2) | Repositorio público del código fuente | Autorización escrita del operador |
| OS-3 (P3) | Binarios públicos | Decisión sobre AMBE+2 (LICENSING §4) |

### Investigación (P3)
- MMDVM directo (módem por USB, solo macOS).
- APRS, mapas y exportación ADIF.
- Sincronización opcional entre dispositivos Apple sin cuenta central.

## 6. Riesgos del plan
| Riesgo | Mitigación |
|---|---|
| Falta de validación real por depender de terceros (HP3ICC, ADN) | Escalones R/Q coordinados; laboratorio fiel mientras tanto |
| Regresiones al añadir protocolos | Núcleos independientes; pruebas C + XCTest + comprobaciones previas en cada entrega |
| Errores que solo aparecen al compilar en el Mac | Compilación en Xcode del M5 antes de empaquetar (desde 0.5.2) |
| Patentes AMBE+2 hasta 2028-05-20 | Vocoders modulares; decisión antes de publicar binarios |
| iOS exige infraestructura de avisos y cuenta de pago | Relé autohospedado opcional; RX en primer plano sin cuenta de pago |
| La competencia cambia rápido | Revisar BENCHMARK al cerrar cada fase |

## 7. Historial de las fases A–E (texto original, sin cambios)

> En este historial, «la 0.4.0» referida a SSH, VPS, DVCore, vistas copiadas o «remota» designa a **HP6ELA Digital Voice Remote 0.4.0**; «native-0.4.0» designa a la fase D de esta aplicación.

### Fase A — Auditoría y arquitectura (esta entrega, native-0.1.0)
Hecho:

- auditoría técnica y legal;
- matriz;
- arquitectura;
- selección de bibliotecas;
- núcleo M17 en C con pruebas;
- laboratorio M17 con mrefd;
- campaña preliminar de vocoders;
- backend Swift M17 escrito.

Pendiente en su Mac (es el primer paso de la fase B):

1. `Scripts/prepare-deps.sh --with-mbelib`: **hecho** el 2026-12-09.
2. `Scripts/validate.sh`: XCTest, compilación, auditoría ARM64 y campaña de vocoders, con registros en `Lab/results/mac-<fecha>/` (native-0.1.1).

### Fase B — M17 autónomo en la aplicación (native-0.2.1: validada en el M5 con RX real en M17-199 A)
1. Crear el target de la app nativa: copiar las vistas y el modelo de la 0.4.0 con su procedencia y conectarlos al `HybridCoordinator`.
2. DVAudioEngine:
   - MicCapture y AudioOutput de la 0.4.0 (copiados);
   - conversión a 8 kHz;
   - salida a la frecuencia del dispositivo;
   - volumen por protocolo;
   - reconexión al cambiar de dispositivo.
3. Tarjeta M17:
   - reflector y módulo;
   - CONN o LSTN;
   - estado;
   - motivo de reintento o rechazo;
   - destino efectivo.
4. TX M17:
   - armado y PTT con la lógica de la 0.4.0 (PTTDebouncer, TOTClock);
   - `M17TXPolicy.allowLabHosts` activable solo en Diagnóstico;
   - `authorizedPublicTX` con confirmación explícita y registro.
5. Suspensión y cierre: `NSWorkspace.willSleepNotification` y `applicationWillTerminate` llaman a `suspend()`.
6. Gateway Activity unificada:
   - SQLite con retención configurable;
   - CSV;
   - columnas Backend, Pérdidas y Tipo de evento.
7. Directorio M17: fuente con condiciones verificadas, sustitución atómica y copia last-known-good (enseñanzas de HostGuard).
8. Laboratorio:
   - mrefd en Docker (Containerfile del proyecto) o en Linux;
   - `dvnative-m17` y la app contra él;
   - RX en un reflector público (solo escucha);
   - TX pública **solo con su autorización**, primero al parrot.

### Fase C — Plataforma nativa de vocoders (native-0.3.0: implementada; pendiente de validar en el M5)
- **Hecho:** motor `dv_vocoder` (C) sobre mbelib-neo con contextos por flujo, limitador a −1 dBFS, tramas irrecuperables, ocultación de pérdidas, estadística y banco de rendimiento; `DVVocoder` (Swift); pruebas C (2213 comprobaciones) y XCTest de formato (49, 72, 88 y 144 bits), contextos, saturación y pérdidas.
- **Hecho:** campaña ampliada con el motor de producción frente a blip25 y MMDVMHost (Linux: 74 filas, todo OK).
- **Hecho:** diagnóstico de rendimiento por vocoder en la app; diseño DMR/ADN (`DMR-ADN-DESIGN.md`).
- Pendiente: `Scripts/build_app.sh --campaign` en el M5 (cifras reales de rendimiento R1 en ARM64).
- Contraste D-STAR: **vía elegida (2026-12-08)**: comparación cruzada con Analog_Bridge en un entorno aislado del VPS, solo si es estrictamente necesaria y con autorización previa, sin modificar el servidor. No se compra hardware DVSI en esta etapa. D-STAR no bloquea los demás protocolos.
- Escucha comparativa D-STAR frente a la ruta Analog_Bridge (distorsión de la 0.4.0).
- Decisión documentada sobre TETRA y sobre el riesgo de patentes de AMBE+2 (LEGAL §5).

### Fase D — DMR autónomo (ADN primero) (native-0.4.0: implementada y validada en laboratorio con ADN 2.7.1; pendiente de compilar en el M5 y de la conexión controlada a 7141)
Decisiones confirmadas por HP3ICC: ESSID 05, SelfService (solo `PASS=`) predeterminado, Parrot 9990, Simplex en TS2. Detalle en DMR-ADN-DESIGN.md.
1. Homebrew/MMDVM de cliente:
   - RPTL, RPTK (SHA-256 de salt más contraseña), RPTC, RPTPING/MSTPONG, MSTNAK/MSTCL, RPTCL;
   - DMRD (53 B);
   - reconexión con backoff.
2. Ráfagas DMR:
   - entrelazado AMBE de 72 bits en la ráfaga;
   - sincronización;
   - EMB/QR;
   - LC completo (BPTC 196,96, Hamming, RS 12,9);
   - LC embebido;
   - cabecera y terminador;
   - TS1/TS2;
   - color code;
   - llamada de grupo y privada.
3. Oráculos: MMDVMHost (regenerateDMR, DMRLC), HBLink3 como servidor de laboratorio y DroidStar como referencia.
4. Credenciales solo en Keychain. ESSID propio (por ejemplo, 1234567xx), distinto del 03 del VPS, **tras confirmarlo con ADN**.
5. Primero RX en ADN TG 714. La TX al parrot 9990, si ADN lo confirma, solo con su autorización.

### Fase E — YSF DN y NXDN (native-0.5.0: implementada y validada en laboratorio con los Parrot oficiales; pendiente del M5 y de la prueba coordinada con HP3ICC)
Protocolos propios:

- YSFP/YSFU/YSFD y FICH, blanqueo y FEC DN;
- NXDNP/NXDND/NXDNU, LICH, SACCH/FACCH y AMBE 49 + dvsi_interleave.

Pruebas cruzadas de tramas con `AMBEFEC::regenerateYSFDN` y NXDNAudio de MMDVMHost. Reflectores DVReflectors en el laboratorio.


### Texto anterior de las fases F a I (sustituido el 2026-12-11 por §4)

#### Fase F — P25 y YSF VW
- IMBE con entrelazado P25 (anexo H) y registros de voz (LDU1/LDU2) del protocolo P25Gateway.
- YSF VW con IMBE_INTERLEAVE.
- Oráculos: `regenerateIMBE` de MMDVMHost y blip25 (FullRate7200x4400).

#### Fase G — D-STAR y FCS
- DPlus (REF, con registro y keepalive), DExtra (XRF) y DCS:
  - cabecera con MYCALL/URCALL/RPT1/RPT2 y CRC-CCITT;
  - datos lentos;
  - secuencias 0–20.
- Calidad AMBE 2400 demostrada con pruebas, no por suposición.
- FCS solo cuando su conexión esté validada.

#### Fase H — Híbrido y estabilidad
- `DVRemoteBackend` completo: envolver el túnel SSH, RX Monitor, RC y TX Gateway de la 0.4.0.
- Perfiles que recuerdan su backend.
- Suspensión y reactivación, cambio de Wi-Fi o IP, pérdida de DNS.
- Prueba larga con seis redes enlazadas.
- Medición de CPU y memoria.

#### Fase I — 2.0.0
Aplicación ARM64, DMG verificado, documentación, licencias, SBOM, SHA-256, manual y procedimiento de actualización y recuperación.

No se afirma notarización sin una cuenta de desarrollador y sin el notario de Apple.

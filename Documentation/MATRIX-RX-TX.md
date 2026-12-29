# Matriz de evidencia por protocolo — fase A (2026-12-08)

> **Estado vigente (2026-12-12):** tabla «Fases E y F» al final de este documento, con los niveles I/L/C/R/Q de BENCHMARK-UNIFIED-RADIOS.md §1. La tabla «Motor autónomo» de la fase A se conserva como historial de evidencias.

Estados permitidos:

- No investigado
- Documentado
- Compilado
- Validado localmente
- Interoperabilidad comprobada
- Validado en red
- Bloqueado
- No compatible

Actualización del 2026-12-09 (native-0.3.0): el motor de vocoders de producción (`dv_vocoder` sobre mbelib-neo) está integrado en la app. La columna «ARM64» de los protocolos MBE pasa a «Integrado 0.3.0»: la campaña de mbelib-neo ya corrió en ARM64 (0.1.1) y el motor de producción está validado en Linux; su compilación en el M5 se confirma con `build_app.sh --campaign`. Ningún protocolo MBE cambia de estado de red: siguen sin backend de red y con la TX bloqueada. «N/A»: no aplica.

## Motor autónomo

| Protocolo | Red (fuente, commit) | Vocoder (fuente) | ARM64 | Vocoder RX | Vocoder TX | Tramas interoperables | Protocolo de red | Autenticación | RX lab | TX lab | RX red autorizada | TX red autorizada | Limitaciones conocidas | Respaldo |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **M17** | mrefd bdbfda4 (Packet-Description), M17_spec 9ae2874 | Codec 2 1.2.0 | Compilado (M5, 2026-12-09) | Interoperabilidad comprobada¹ | Interoperabilidad comprobada¹ | Interoperabilidad comprobada² | Interoperabilidad comprobada (mrefd de laboratorio)³ | N/A (CONN por indicativo) | Validado localmente³ | Validado localmente³ | Validado en red: RX real en M17-199 A (LU7FWM, LU4AGR, EB7SX; 0.2.1) | Bloqueado⁴ | App 0.2.1 validada en el M5 con RX real (M17-199 A, LSTN, Codec 2 3200); mrefd reescribe DST a @ALL; sin LSF firmado ni cifrado (se avisa y no se reproduce) | Remoto (0.4.0) |
| **DMR** | Homebrew (MMDVMHost e7757d2, ADN DMR Peer Server 2.7.1 156c925); HBLink3 1db2730 | mbelib-neo 2.6.15 AMBE+2 | Integrado 0.3.0⁷; DMR Native 0.4.0; compilado en el M5 (Native 0.4.x y 0.5.2) | Interoperabilidad comprobada⁵ | Interoperabilidad comprobada⁵ | Interoperabilidad comprobada frente a MMDVMHost (BPTC, LC, LC embebido, EMB, slot type, sync, AMBE A/B/C: 2612/2612)⁸ | Validado localmente con el servidor oficial ADN 2.7.1⁸ | Validado localmente (SHA-256, SelfService PASS, opciones locales, rechazo sin bucle)⁸ | Validado localmente⁸ | Validado localmente⁸ | Pendiente (conexión controlada a 7141) | Bloqueado⁴ (solo Parrot 9990 con autorización) | Puerto 62031 y LANG inglés por confirmar; ADN no reenvía la cabecera a quien se suscribe a mitad de llamada (se usa el LC embebido) | Remoto (0.4.0) |
| **YSF DN** | DroidStar ysf.cpp; YSFClients b709e41 | mbelib-neo AMBE+2 | Integrado 0.3.0⁷ | Interoperabilidad comprobada⁵ | Interoperabilidad comprobada⁵ | Documentado (49 bits + dvsi_interleave + FEC/blanqueo YSF) | Documentado | N/A | No investigado | No investigado | No investigado | Bloqueado⁴ | — | Remoto |
| **YSF VW** | DroidStar ysf.cpp; YSFClients | mbelib-neo IMBE | Integrado 0.3.0⁷ | Interoperabilidad comprobada⁵ | Interoperabilidad comprobada⁵ | Documentado (IMBE 144 b con IMBE_INTERLEAVE y blanqueo YSF) | Documentado | N/A | No investigado | No investigado | No investigado | Bloqueado⁴ | Confirmar qué reflectores aceptan VW | Remoto |
| **FCS** | DroidStar ysf.cpp (tramas de 130 B) | AMBE+2/IMBE según modo | Integrado 0.3.0⁷ | ⁵ | ⁵ | Documentado | Documentado parcialmente | N/A | No investigado | No investigado | No investigado | Bloqueado⁴ | No se presenta como funcional hasta validar su conexión | Ninguno en el VPS |
| **NXDN** | DroidStar nxdn.cpp; NXDNClients 4286c0a | mbelib-neo AMBE+2 | Integrado 0.3.0⁷ | Interoperabilidad comprobada⁵ | Interoperabilidad comprobada⁵ | Documentado (49 bits + dvsi_interleave) | Documentado | N/A | No investigado | No investigado | No investigado | Bloqueado⁴ | — | Remoto |
| **P25** | DroidStar p25.cpp; P25Clients 9893f49 | mbelib-neo IMBE | Integrado 0.3.0⁷ | Interoperabilidad comprobada⁵ | Interoperabilidad comprobada⁵ | Interoperabilidad comprobada a nivel de vectores de código (Golay, Hamming, PN)⁵; falta el entrelazado y los registros de red | Documentado | N/A | No investigado | No investigado | No investigado | Bloqueado⁴ | Solo Phase 1 de radioaficionados | Remoto |
| **D-STAR REF** | DroidStar ref.cpp; ircDDBGateway | mbelib-neo AMBE 2400 | Integrado 0.3.0⁷ | Validado localmente⁶ | Validado localmente⁶ | Interoperabilidad comprobada (9 bytes DV frente a MMDVMHost)⁶ | Documentado | Documentado (registro DPlus) | No investigado | No investigado | No investigado | Bloqueado⁴ | Sin oráculo independiente del vocoder; calidad por confirmar con escucha | Remoto (TX parcial en 0.4.0) |
| **D-STAR XRF** | DroidStar xrf.cpp | ídem | Integrado 0.3.0⁷ | ⁶ | ⁶ | ⁶ | Documentado | N/A | No investigado | No investigado | No investigado | Bloqueado⁴ | ídem | Remoto |
| **D-STAR DCS** | DroidStar dcs.cpp | ídem | Integrado 0.3.0⁷ | ⁶ | ⁶ | ⁶ | Documentado | N/A | No investigado | No investigado | No investigado | Bloqueado⁴ | ídem | Remoto |

Notas:

1. **Codec 2.** Es la implementación de referencia del propio códec. La transparencia de extremo a extremo quedó comprobada bit a bit: el PCM recibido coincide con `c2dec` sobre las cargas enviadas. Cliente propio → mrefd → cliente propio.
2. **Tramas M17.** Las direcciones y el CRC coinciden con libm17 en 200 000 casos. Las tramas de flujo, aceptadas y reenviadas por mrefd, también son conformes: mrefd valida longitud, TYPE y CRC.
3. **Laboratorio con mrefd 1.1.6 (127.0.0.1), 9/9 escenarios.** Enlace, NACK, keepalive, voz 3200 y 1600, LSTN, parrot, TOT y desconexión.
4. **TX hacia redes reales.** Está bloqueada por diseño hasta superar el laboratorio y recibir su autorización expresa.
5. **AMBE+2 e IMBE.** Cruce en ambos sentidos con blip25-vocoder, que es independiente; los vectores de código FEC son idénticos en el 100 % de las tramas.
6. **AMBE 2400.** La ida y vuelta es propia: nivel −0,1 a +0,1 dB, sin recortes y 0 errores de bits en canal limpio. La trama DV de 9 bytes tiene 0 errores según MMDVMHost.
7. **Motor de producción (0.3.0).** `dv_vocoder` con contextos por flujo y limitador a −1 dBFS. Campaña en Linux con dos voces: ida y vuelta de los tres vocoders dentro de ±0,4 dB, 0 recortes, envolvente ≥ 0,964; FEC idéntica bit a bit a blip25 (AMBE+2 e IMBE); tramas FEC codificadas por blip25 decodificadas con envolvente ≥ 0,965; trama DV de D-STAR válida para MMDVMHost en el 100 % de las tramas. D-STAR sigue sin contraste independiente del vocoder.

## HP6ELA Digital Voice Remote 0.4.0 (otra aplicación, sin cambios)
Se mantienen los resultados que usted comunicó:

- RX en los siete modos;
- TX integrada validada en seis modos;
- D-STAR parcial por ganancia y saturación.

⁸ native-0.4.0: `Lab/dmr/xcheck_mmdvm.cpp` (2612/2612) y `Lab/dmr/run_adn_lab.sh` (9/9, `Lab/results/dmr-adn-lab-linux-20261209/`). Laboratorio aislado; no sustituye la prueba en la red real.

## Fases E y F (native-0.5.0 y 0.6.0; actualizada el 2026-12-12 con las pruebas reales del operador y el laboratorio de la fase F)

| Protocolo | 1. Implementado | 2. Laboratorio | 3. ARM64 | 4. RX pública | 5. TX autorizada | 6. Bidireccional |
|---|---|---|---|---|---|---|
| DMR (ADN) — **Q** | sí | sí; regresión superada en 0.5.2 (24 203/0, arranque DMR con eco) | sí (Native 0.4.4; Native 0.5.2 Release) | sí (7141) | sí (QSO con HP3ICC, Native 0.4.4) | **sí**: QSO bidireccional real con HP3ICC, administrador de ADN Systems, confirmado por el operador (Native 0.4.4); sin campaña prolongada de estabilidad |
| M17 — **R** | sí | sí | sí (Native 0.5.2 Release; 0.5.3 en Xcode) | sí (M17-199 A, Native 0.2.1) | **0.5.2: PTT bloqueado** (conexión LSTN por preferencia antigua); corregido en 0.5.3, pendiente de prueba real | pendiente |
| YSF DN — **Q** (operador) | sí | sí: xcheck 113 901/0, YSFParrot oficial, eco idéntico; repetido en el M5 con 0.5.2 | sí (Native 0.5.2 Release) | sí (24542, Native 0.5.2) | sí (operador, 12-dic, Native 0.5.2) | **sí, según el operador**: funcionamiento real satisfactorio en YSF 24542 PA-Chiriquí-Link con Native 0.5.2; el historial registra la TX |
| NXDN — **Q** (operador) | sí | sí: xcheck 283 780/0, NXDNParrot oficial, eco idéntico; repetido en el M5 con 0.5.2 | sí (Native 0.5.2 Release) | sí (TG 7144, Native 0.5.2) | sí (operador, 12-dic, Native 0.5.2) | **sí, según el operador**: funcionamiento real satisfactorio en TG 7144 con Native 0.5.2; el historial registra la TX |
| YSF — servidor pYSFReflector3 (HP3ICC) — **L** (native-0.6.0) | sí: salas DG-ID, `YSFO` opcional | sí: reflector real aislado (DN/VW idénticos, salas, DG-ID local) | XCTest 87/87 en Xcode del M5 | pendiente (PA-Chiriqui-Link, solo RX primero) | YSF DN Q en Chiriquí Link (0.5.2) | — |
| YSF VW — **R/TX con Parrot** (operador, 0.6.2) | sí: RX DN/VW automática, TX con selector | sí: VCH frente a MMDVMHost, YSFParrot oficial con eco idéntico, degradación y reconexión | sí (0.6.2 Release, 87/87) | sí: Parrot 22022 (operador) | sí: Parrot 22022 (operador). En Chiriquí Link el audio VW fue intermitente: HP3ICC recomienda DN, que sigue siendo la TX por defecto | pendiente de QSO con otra estación |
| P25 — **R/TX** (operador: Parrot TG 38700 en 0.6.2; RX y TX satisfactorias con 0.8.0 el 19/12/2026) | sí: protocolo P25Gateway, IMBE local, directorio, favoritos, hosts manuales | sí: IMBE 200/200 y registros 5002/0 frente a MMDVMHost/DroidStar; P25Parrot oficial con eco idéntico, degradación y reconexión | sí (0.6.2 Release, 87/87) | sí: DVSwitch Parrot TG 38700 (44.15.64.11:41000). En Chiriquí Link no se oyó audio aunque el diagnóstico contó 324 tramas sin pérdidas (ver PROGRESS, 0.7.0) | sí: Parrot TG 38700 (operador) | pendiente de QSO con otra estación |
| FCS — **R/TX** (operador, 0.8.0, 19/12/2026: RX y TX satisfactorias) · antes **L** (native-0.7.0) | sí: red FCS de YSFGateway (PING/INFO/DATA 130 B/CLOSE, UDP 62500) sobre los motores de voz YSF DN/VW sin cambios; directorio de salas, favoritos, entradas manuales | sí: contraste con CFCSNetwork de YSFGateway (53/0, control negativo detectado); pruebas C (DN y VW por FCS idénticos a la ruta YSF); XCTest con servidor FCS en memoria (eco DN y VW, CLOSE ×3, sin respuesta nunca enlaza) | pendiente (Xcode del M5 con 0.7.0) | pendiente (el operador) | pendiente (el operador; DN por defecto) | pendiente |
| AllStarLink — **R/TX** (operador, 0.8.0, 19/12/2026: RX y TX satisfactorias, Parrot ASL 55553) · antes **L** (native-0.7.2) | sí: IAX2 propio (RFC 5456), µ-law, App Authentication ASL002 y IAX directo, secretos en el llavero, DNS SRV, directorio allmondb, PTT por RADIO_KEY/UNKEY | sí: Asterisk 20.6 de serie aislado con el dialplan ASL3 `[allstar-public]` y la plantilla `[iaxrpt]` (12/12, incluidas pérdidas del 8 % y controles); 273 comprobaciones C; XCTest con nodo en memoria, también en modo Parrot 2002 | parcial: 0.7.1 falló con el Parrot 2002 («Called number missing», causa confirmada con paquetes); 0.7.2 supera esa comprobación del nodo sin credenciales | pendiente (el operador con token ASL002 real; el Parrot 2002 es el destino sugerido) | pendiente (el operador) | pendiente. El manejo de RADIO_KEY por app_rpt se verificó leyendo su código, no ejecutándolo (necesita DAHDI) |
| D-STAR (fase I, la última) | no | — | — | — | — | — |

### Métricas de recepción por protocolo (native-0.8.0)
| Protocolo | Pérdida (paquetes de red) | Duplicados / fuera de secuencia | PLC | Jitter | RTT | Nivel dBFS | BER | RSSI |
|---|---|---|---|---|---|---|---|---|
| DMR | sí (3 tramas/paquete) | sí / sí | sí | sí | sí (PING/PONG) | sí | estimada (FEC AMBE+2) | solo si el origen lo informa (DMRD 53–54) |
| YSF DN/VW, FCS | sí (5) | sí (incluye tardíos) / — | sí | sí | sí (sondeo) | sí | N/D | N/D |
| NXDN | sí (4) | sí / — | sí | sí | sí | sí | N/D | N/D |
| P25 | sí (1 registro) | sí / — | sí | sí | sí | sí | N/D | N/D |
| M17 | sí | sí / — | — | N/D (búfer de reproducción) | — | sí | N/D | N/D |
| AllStarLink | N/D | N/D | N/D | sí | sí (PING IAX2) | sí | N/D | N/D |

DMR con dos ranuras: el tablero y el historial siguen TS1 y TS2 por separado. Para recibir las dos a la vez hace falta un perfil dúplex y que el master las envíe; con simplex, ADN envía solo TS2.

### Directorio M17 (native-0.8.1)
| Fuente | Formato | Prioridad | Estado comprobado el 19/12/2026 |
|---|---|---|---|
| M17 Project JSON (DVRef) | JSON | oficial HTTPS, primera | 250 válidos (181 mrefd, 64 URFD, 5 VEX) |
| M17 Project TXT (DVRef) | TXT | oficial HTTPS | 250 válidos (0.8.0 rechazaba 69: URF/VEX) |
| Pi-Star | TXT | HTTPS | 181 válidos (solo mrefd, nombres DNS) |
| kn4oqw | TXT | HTTPS; desactualizada → detrás de las actuales | 170, generada el 01/12/2026 |
| refcheck | TXT | retirada, desactivada por defecto | HTTP 404 (TXT y JSON); cierra el 01/01/2027 |
| Espejo HP3ICC datafiles.2ham.link:8888 | TXT | HTTP, última; excepción ATS solo para ese dominio | copia de la oficial |

Enlace con reflectores URF/VEX: **satisfactorio en pruebas reales del operador** (0.8.1, 19/12/2026). DVRef no publica el puerto M17 de los URFD; la lista oficial supone 17000.
En la app real (0.8.1 estable): 250 reflectores, sin descartados ni discrepancias entre fuentes activas; refcheck y kn4oqw desactivadas por el operador.

## Fase I — D-STAR (native-0.9.0-rc1, 2026-12-20)

| Protocolo | Estado |
|---|---|
| DExtra/XRF, DPlus/REF, DCS y XLX | Implementado y validado en laboratorio (xlxd real, tramas DVSI, MMDVMHost) |

Pendientes:
- Recepción real y transmisión real en los cuatro.
- REF con el indicativo registrado.

Detalle en `DSTAR-AUDIT.md` §4.

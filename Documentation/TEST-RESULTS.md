# Resultados de pruebas

## native-0.9.0-rc4c → rc5, edición pública (29/12/2026)

| Prueba | Resultado |
|---|---|
| Campaña rc4c del operador (árbol público) | 163 XCTest, 2 omitidas, 0 fallos, 0 advertencias. Verificación previa 20/20. Privacidad: 0 hallazgos |
| Hallazgo funcional | La edición pública leía las preferencias privadas (identificador compartido). Corregido en la rc5 |
| rc5 | `StorageIsolationTests` añadida. Compilación y campaña pendientes (operador) |

## native-0.9.0-rc3 → rc4, edición pública (28/12/2026)

| Prueba | Resultado |
|---|---|
| Campaña rc3 del operador (`app-20261228-101028`) | 157 XCTest, 2 omitidas, 0 fallos. RESULTADO OK. Memoria pico 376 MB. SMOKE-CPU del motor DMR 92,2 ms. Vocoders 0,13–0,16 % de carga en tiempo real |
| Pruebas reales D-STAR del operador (28/12) | REF035 E (DPlus), XRF499 E (DExtra) y DCS499 E (DCS): RX/TX y eco correctos. REF035 E: estaciones reales y Last Heard. DCS001 Z: enlace sin eco. XRF070 E: sin enlace (no confirmados como defectos) |
| rc4, suite C completa (Linux, gcc, ASan/UBSan) tras sustituir los datos personales de las pruebas | 9/9 sin fallos (dmr 24 203, nxdn 30 059, dstar 2528…) |
| rc4, `check_scripts.sh` (Linux), con la nueva auditoría de privacidad | 17 OK, 0 fallos; el árbol público da 0 hallazgos |
| rc4, compilación Swift y XCTest (incluido `PhaseJTests`) | pendiente: campaña del operador sobre el árbol público |

## native-0.9.0-rc2 → rc3 (27/12/2026)

| Prueba | Resultado |
|---|---|
| Campaña rc2 del operador | 154 XCTest, 2 omitidas, 0 fallos. 0 avisos. Firma y DMG correctos. Memoria pico 404 MB |
| Fallo funcional rc2 | La tarjeta D-STAR no se seleccionaba. Causa: `AppSettings.modes` no incluía D-STAR |
| rc3 en el M5 (Xcode) | Compilación correcta sin problemas; `NetworkModesTests` 3/3 |
| Campaña completa rc3 y selección en la app | pendientes (operador) |

## native-0.9.0-rc1 → rc2 — campañas del operador del 27/12/2026

| Campaña | Resultado |
|---|---|
| `app-20261227-120721` y `app-20261227-120950` (rc1) | Verificación previa 17/17. Suite C 9/9 sin fallos (dstar 2528). XCTest: 154 ejecutadas, 2 omitidas, **1 fallo**: `PhaseETests.swift:245`, comprobación de fase de 0.8.x sobre DCS. Se detuvo antes de la app y el DMG. BENCH-DMRID y BENCH-LASTHEARD dentro de lo habitual. 0 avisos |
| rc2 en el M5 (Xcode) | Fallo reproducido de forma aislada; tras la corrección, `HostDirectoryTests` 3/3 |
| Campaña completa rc2 | pendiente (operador) |

## native-0.9.0-rc1 — D-STAR (Linux, contenedor de desarrollo, 2026-12-19/20)

| Prueba | Resultado |
|---|---|
| Suite C completa (gcc, ASan/UBSan, -Werror) | 9/9 sin fallos: m17 517, dv_vocoder 2213, dmr 24203, ysf 10186, nxdn 30059, p25 156, **dstar 2528**, iax2 273 |
| Oráculo AMBE (7217 tramas DVSI) | 0 errores de FEC; palabras > −30 dBFS; control negativo OK |
| Contraste con MMDVMHost | CRC 2000/2000; datos lentos en ambos sentidos 2000/2000 |
| xlxd real | 38 OK (los tres protocolos, AMBE idéntico byte a byte, texto, módulos, NAK, keepalive de 65 s) |
| `check_scripts.sh` (Linux) | 15 OK, 0 fallos |
| Compilación Swift en el M5 (Xcode 27.3) | correcta; navegador de problemas sin avisos ni errores |
| XCTest D-STAR en el M5 | `DStarSessionTests` 10/10 (12,1 s) y `DStarDirectoryTests` 2/2. Una expectativa de la prueba de directorio estaba mal planteada (`bad` es un nombre DNS válido) y se corrigió en la prueba, no en el código |
| Campaña completa (154 XCTest, laboratorios, DMG) | pendiente: la lanza el operador |

## native-0.8.1 estable — campaña del operador `app-20261219-173839` (2026-12-19)
| Prueba | Resultado |
|---|---|
| XCTest | 142 ejecutadas: 140 superadas, 2 omitidas (sonda IAX en vivo y pruebas C desde Xcode, opcionales), 0 fallos |
| Verificación previa (`check_scripts.sh`) | 17 OK, 0 fallos |
| Compilación | 0 avisos únicos |
| Arranque | OK · memoria pico 346 MB · `SMOKE-RADIOID` 300 000 filas: carga 584→124 ms, ID 67→34 ns, indicativo 1,8 µs, memoria 90,1→10,2 MB, idénticos · `SMOKE-CPU` DMR 24,3 ms |
| Laboratorio | 3/3 campañas consecutivas: YSF 113 901/0, NXDN 283 780/0, P25 5002/0, FCS 53/0, pYSFReflector3 OK; campaña de vocoders OK |
| Firma y DMG | firma local persistente; DMG verificado (versión 0.8.1, ejecutable idéntico, semilla incluida); sin notarizar |
| Directorio M17 (app real) | 250 válidos (181 MREFD, 64 URFD, 5 VEX), 0 descartados, 0 discrepancias entre fuentes activas |
| Pruebas reales (operador) | URF y VEX OK · AllStarLink RX/TX OK con el Parrot 55553 · P25 y FCS operativos |

## native-0.8.1 candidata (Claude, 2026-12-19) — directorio M17
| Prueba | Resultado |
|---|---|
| Campaña 0.8.0 en el M5 (`app-20261219-123726`, operador) | **OK**: 130 XCTest (2 omitidas), 0 fallos · C sin fallos · 0 avisos · arranque OK, memoria pico 362 MB · `SMOKE-RADIOID` Release 300 000 filas: carga 580→139 ms, consulta por ID 74→35 ns, por indicativo 1,8 µs, memoria 80,6→2,2 MB (índice 17,6 MB), idénticos · `SMOKE-CPU` motor DMR 30,5 ms · `BENCH-LASTHEARD` 183,8→75,2 ms · laboratorios YSF/NXDN/P25/FCS sin fallos |
| Pruebas reales del operador con 0.8.0 (19/12/2026) | P25 RX/TX, FCS RX/TX y AllStarLink RX/TX satisfactorias, incluido el Parrot ASL 55553 |
| Lista oficial M17Hosts.txt (19/12/2026 19:58 UTC) con el analizador de 0.8.0 | 250 registros, 69 rechazados: URFxxx 64, VEXxxx 5 (`VEXBE` de 5 caracteres); ninguna línea mal formada |
| La misma lista con el analizador de 0.8.1 | 250 válidos, 0 descartados; JSON oficial: 250 válidos (una entrada solo IPv6: M17-IP6) |
| refcheck `M17Hosts.txt` y `M17Hosts.json` | HTTP 404 (página HTML), ambos |
| kn4oqw | 170 reflectores, generada 2026-12-01 22:17:45 UTC (copia de Pi-Star) |
| Pi-Star | 181 reflectores (solo mrefd), generada 2026-12-19 18:17:45 UTC |
| datafiles.2ham.link | HTTP 8888: 200, `M17Hosts.txt` y `M17Hosts.json` iguales a la oficial; HTTPS 443: certificado de otro nombre (`ERR_CERT_COMMON_NAME_INVALID`) |
| Fusión con datos reales (lógica de 0.8.1) | 251 reflectores; JSON, TXT y Pi-Star sin discrepancias; 4 diferencias, todas de kn4oqw (3 a revisar y 1 no comprobable); M17-MSK solo en kn4oqw |
| `check_scripts.sh --estatico` (Linux) | 8 OK, 0 fallos (nuevo: auditoría ATS del Info.plist) |
| Xcode en el M5: compilación de 0.8.1 | Build Succeeded, «No Issues» (0 avisos) |
| XCTest en el M5 (diamantes de Xcode) | `M17DirectoryAuditTests` 12/12 · `DirectoryTests` 3/3 · `DirectorySourcesTests` 1/1 · `HostDirectoryTests` 3/3 |
| 142 XCTest completas, Release, arranque, firma, DMG | las ejecuta `build_app.sh --campaign` |

## native-0.8.0 candidata (Claude, 2026-12-19) — fase H.1
| Prueba | Resultado |
|---|---|
| Línea base 0.7.3 (campaña del operador `app-20261216-212938`) | 111 XCTest (2 omitidas), 0 fallos; C 8/8 sin fallos; arranque OK; memoria pico 320 MB; vocoders 0,13–0,15 % de carga |
| Xcode 27.3 en el M5: compilación de la app | Build Succeeded; un aviso (variable sin usar) corregido |
| XCTest nuevas en el M5 (diamantes de Xcode) | DigitalIDIndexTests 5/5 · RXMetricsTests 5/5 · DMRSlotBoardTests 2/2 · DMRSessionSlotTests 2/2 · ActivityLogTests 5/5 |
| Clases existentes afectadas, en el M5 | DMRSessionTests 4/4 (eco del Parrot con la nueva política de audio) · ActivityStoreTests 1/1 |
| BENCH-DMRID (XCTest Debug, 100 000 filas sintéticas) | carga: 519 ms antes, 1205 ms ahora · consulta por ID: 140 ns antes, 169 ns ahora · por indicativo: 2,8 µs (antes no existía) · memoria: 43,4 MB antes, 4,1 MB ahora (índice exacto 5,9 MB) · resultados idénticos |
| BENCH-LASTHEARD (XCTest Debug, 100 comunicaciones, 5000 filas previas) | hilo principal: 194,5 ms antes (SQLite síncrono + consulta de 1000 filas), 80,0 ms ahora (memoria; disco en segundo plano) |
| Pruebas C (sin cambios en C) | iguales a 0.7.3 |
| Release, arranque, firma, DMG, campaña de vocoders y laboratorios; 130 XCTest completas | las ejecuta `build_app.sh --campaign` en el M5 |

## native-0.7.3 (Claude, 2026-12-16) — desbordamiento de pila de test_iax2
| Prueba | Resultado |
|---|---|
| Campaña de 0.7.2 en el M5 (`app-20261216-211150`, operador) | C: m17, m17_voice, dv_vocoder, dmr, ysf, nxdn, p25 sin fallos; **test_iax2: AddressSanitizer stack-overflow en main (test_iax2.c:768), código 134**; el resumen solo mostraba el código |
| Marco de `main()` de test_iax2 con clang ASan `-O1` (`-fstack-usage`) | 0.7.2: 9 177 208 B (bp − sp del M5: 0x8C09D0); 0.7.3: 172 440 B |
| Marco máximo del núcleo IAX2 de producción con ASan | 296 B (`iax2_parse_ies`); estado de la llamada en el montículo: no afectado |
| `-Wframe-larger-than=262144` con el archivo de 0.7.2 | error de compilación (protección) |
| test_iax2 con LeakSanitizer y con pila de 1 MB (Linux) | 273/0, sin fugas |
| Pruebas C completas (Linux, gcc ASan/UBSan) | m17 517/0 · dv_vocoder 2213/0 · dmr 24 203/0 · ysf 10 186/0 · nxdn 30 059/0 · p25 156/0 · iax2 273/0 |
| **Pruebas C completas en el M5** (Apple clang 21.0.0, ASan + UBSan, `MacCSuiteTests` desde Xcode) | **código 0**: m17 517/0 · m17_voice 0 fallos · dv_vocoder 2213/0 · dmr 24 203/0 · ysf 10 186/0 · nxdn 30 059/0 · p25 156/0 · **iax2 273/0**; autodiagnóstico de sanitizers detectado (código 134) |
| `check_scripts.sh` | 13 OK, 0 fallos (nuevo: el error de AddressSanitizer se nombra en el resumen) |
| Extracción del resumen con el registro real de 0.7.2 | sección «sanitizers y señales» con `ERROR: AddressSanitizer: stack-overflow`, marcos #0–#1, `SUMMARY` y «Abort trap: 6» |
| XCTest completas (111) | las ejecuta `build_app.sh --campaign` |

## native-0.7.2 (Claude, 2026-12-16) — investigación AllStarLink y corrección
| Prueba | Resultado |
|---|---|
| Sonda en vivo, Parrot 2002 (M5 → 13.216.50.205:4569, núcleo 0.7.1, Network.framework y socket BSD) | NEW → CALLTOKEN (32 car., sin «?») → NEW con token → **REJECT origen 0/destino 0, IE 49 «Called number missing»**; igual con y sin token ASL002 y con cualquier transporte; token IAX inventado → REJECT «Unknown» |
| Sonda en vivo con CALLED NUMBER `2002` o `s` | el nodo responde ACK (llamada 1776/1777) y calla 15–30 s con un token ficticio o sin token |
| Sonda en vivo con la sesión de 0.7.2 (`IAXSession`, DNS SRV) | sin número llamado: «etapa rechazo del nodo: Called number missing», 0,3 s; con `s`: «etapa negociación IAX2 … ACK … probable token ASL002 descartado (no confirmado)», 15 s; ningún token en el diagnóstico |
| Reproducción con el núcleo de 0.7.1 | timeout, 0 tramas recibidas, 7 retransmisiones, llamada remota 0 (el síntoma del operador) |
| Pruebas C (gcc, ASan/UBSan) | m17 517/0 · dv_vocoder 2213/0 · dmr 24 203/0 · ysf 10 186/0 · nxdn 30 059/0 · p25 156/0 · **iax2 273/0** |
| `check_scripts.sh` (incluye clang `-Wall -Wextra -Werror`, 26 fuentes) | 12 OK, 0 fallos |
| Laboratorio IAX2 (Asterisk 20.6 de serie, dialplan ASL3) | **12/12 + controles**; nuevos: NEW de 0.7.1 aceptado por ASL3 de serie; número del nodo como extensión → REJECT «No such context/extension» (`Lab/results/iax-linux-20261216-v072`) |
| Xcode 27.3 del M5 | compilación de la app «Build Succeeded»; destino de pruebas compilado sin avisos; en verde: `AllStarSessionTests` (5), `AllStarParrotRegressionTests` (3), `LiveIAXProbeTests` (1, con la sonda activada a mano) |
| XCTest completas (110) | las ejecuta `build_app.sh --campaign` |

## native-0.7.1 en Xcode 27.3 del M5 (Claude, 2026-12-16, antes de empaquetar)
- **Compilación Debug de la app:** «Build Succeeded», «No Issues».
- **Destino de pruebas compilado.** Clases ejecutadas desde Xcode: 14 clases, 38 pruebas, todas en verde.
  - Fase G (19): `FCSSessionTests` 4, `PhaseGDirectoryTests` 2, `AppAuthClientTests` 5, `AllStarCredentialProviderTests` 1, `NodeResolverTests` 2, `AllStarSessionTests` 5.
  - Fase F (11): `P25SessionTests` 4, `YSFVoiceWideTests` 2, `PYSFReflectorCompatTests` 3, `PhaseFDirectoryAndSafetyTests` 2.
  - Fase E (8): `YSFSessionTests` 3, `NXDNSessionTests` 2, `HostDirectoryTests` 3.
- **No ejecutado desde aquí:** el conjunto completo (106). El navegador de pruebas quedó «invalidated»; el menú Product → Test fue bloqueado por el modo automático; y una capa de Magnet impidió el control de pantalla completa. Las 106 las ejecuta `build_app.sh --campaign`.

## native-0.7.0 en el M5 (operador, 2026-12-16, `app-20261216-153844`)
- **Entorno:** macOS 27.3, Xcode 27.3, Swift 6.4.4.
- **Pruebas C:** 67 526 comprobaciones sin fallos (IAX2 192/0). Verificación previa 14/14. Sin avisos del compilador C.
- **XCTest:** sin ejecutar. La compilación Swift falló en `ReflectorController.swift:227:15` («failed to produce diagnostic for expression»). Los módulos `DVAllStar`, `DVYSF`, `DVP25` y `DVNXDN` sí compilaron.
- **Corrección:** native-0.7.1 (ver CHANGELOG).


## native-0.7.0 (Claude, 2026-12-16) — fase G, Linux (antes del M5)
| Prueba | Resultado |
|---|---|
| Pruebas C completas (gcc, ASan/UBSan) | m17 517/0 · dv_vocoder 2213/0 · dmr 24 203/0 · ysf 10 186/0 (incluye FCS) · nxdn 30 059/0 · p25 156/0 (incluye ESS) · **iax2 192/0** |
| Análisis clang `-Wall -Wextra -Werror` | 26 fuentes sin avisos (clang 18); cliente de laboratorio IAX2 sin avisos |
| `check_scripts.sh` | 12 OK, 0 fallos |
| Laboratorio de protocolos (`run_protocol_lab.sh`, voz humana) | YSF 113 901/0, NXDN 283 780/0, P25 5002/0, **FCS 53/0** contra el `CFCSNetwork` real; controles negativos detectados; Parrot oficiales OK; **RESULTADO GLOBAL OK** |
| Laboratorio IAX2 (`Lab/iax/run_iax_lab.sh`, Asterisk 20.6 de serie, dialplan ASL3) | **10/10 + control negativo**: ASL002 válido (eco 100/100, `!NEWKEY!`), token reutilizado y de otro indicativo colgados, secreto erróneo REJECT, IAX directo 100/100, CALLTOKEN 100/100, nodo inexistente, 8 % de pérdidas (127/150 con retransmisiones), sin canales abiertos, sin secretos en los registros |
| XCTest (105, de ellas 18 nuevas en `PhaseGTests`) | **pendiente de Xcode en el M5**: Swift no se compila en el entorno de desarrollo |

**Defectos que encontró el laboratorio IAX2, corregidos antes de entregar:**
- La subclase 0xFF del CONTROL que chan_iax2 envía tras ANSWER se rechazaba.
- El hueco de secuencia que dejaba causaba una tormenta de VNAK y retransmisiones (370 750 tramas recibidas en una llamada de 4 s) y pérdida de audio (83/100).
- Tras la corrección: 112 tramas enviadas en esa misma llamada y eco 100/100.
- Hay regresión en `test_iax2` (subclase −1 acusada; un solo VNAK cada 200 ms).


## native-0.6.2 (Claude, 2026-12-15) — análisis de las dos campañas de 0.6.1 en el M5
| Campaña | Compilación y XCTest | Laboratorio de protocolos | pYSF | Validez |
|---|---|---|---|---|
| `app-20261215-152435` | OK (87/87) | OK | **código 129** (SIGHUP) en el escenario de salas, tras completar las TX; sin evidencia de la causa | **No válida** (el resumen ya marcaba FALLO) |
| `app-20261215-153804` | OK (87/87) | FALLOS: NXDN y P25 reconexión, VW humana 530/1132, P25 76/468 y 155/1132 | omitido: no se pudo descargar el commit | **No válida:** el Mac entró en reposo |

**Pruebas del reposo en la segunda campaña** (fechas de los archivos):
- Hasta las 15:44:56 cada prueba duró lo normal: eco de 9,4 s en 23 s, de 22,6 s en 49 s.
- A partir de ahí, la reconexión de NXDN tardó 111 s en lugar de 9 s, y el eco VW humano 7,5 min.
- La degradación VW tardó 33 min y el eco P25 sintético 16 min. La campaña terminó a las 18:18.
- Los clientes registraron «enlace perdido» con todos los sondeos respondidos (3 de 3): un salto del reloj, no una pérdida de red.
- Los Parrot cerraron las llamadas a medias.
- Este fallo no afecta a la app: usa el reloj de actividad (`uptimeNanoseconds`), que se detiene en reposo, y reconecta al despertar.
- Se descartaron por falta de pruebas el ritmo de paquetes UDP, los búferes de los sockets y las condiciones de carrera: con el equipo despierto, todas las ejecuciones son deterministas y las duraciones coinciden con las de Linux.

**Hueco de criterio detectado:** «degradación VW con duplicados: 150/470 tramas» se daba por OK. Con el criterio nuevo (tramas = enviadas) falla. La primera campaña sigue OK con el criterio nuevo.

**Comprobación del laboratorio 0.6.2 en Linux:**
- Protocolos: **RESULTADO GLOBAL OK**, 676 s.
  - Duraciones: eco de voz sintética 22–23 s y humana 49 s, degradación 22–23 s, reconexión 9 s, TX bloqueada 4 s. Todas dentro de los límites.
- pYSF: 3 ejecuciones OK, dos de ellas sin red y con la copia local verificada.
- Control negativo de los criterios de validez (código 139, reposo, 985 s): detectado.
- Comprobación previa: 12 OK.

**Pendiente de aceptación de la fase F:** 3 campañas consecutivas superadas en el M5 con 0.6.2.

## native-0.6.1 (Claude, 2026-12-15) — corrección tras la campaña fallida de 0.6.0
- **Campaña del operador con 0.6.0** (`app-20261215-151527`):
  - comprobación previa 13/0;
  - todas las pruebas C anteriores a P25 superadas;
  - **FALLO** al compilar `test_p25.c` con Apple Clang: `n2` asignada y no leída, con `-Werror`. No se generó la app.
- **Corrección y comprobación en Linux:**
  - pruebas C completas con GCC + ASan/UBSan: m17 517/0, dv_vocoder 2213/0, dmr 24 203/0, ysf 10 126/0, nxdn 30 059/0, **p25 150/0**;
  - `clang 18 -Wall -Wextra -Werror` sobre las 24 fuentes C de las pruebas: sin avisos;
  - comprobación previa 12/0, con la nueva comprobación de clang.
- XCTest: sin cambios de código Swift ni de la biblioteca C desde la ejecución 87/87 en Xcode del M5 (2026-12-15 15:06).
- Pendiente del operador: `build_app.sh --campaign --firma-local` con 0.6.1.

## native-0.6.0 en Xcode en el M5 (Claude, 2026-12-15 15:06)
- Compilación Debug en Xcode 27.2 sin avisos ni errores y **87/87 XCTest**: las 76 anteriores, 8 de la fase F (`P25SessionTests`, `YSFVoiceWideTests`, `PhaseFDirectoryAndSafetyTests`) y 3 de `PYSFReflectorCompatTests`. Cobertura del paquete: 85 %.
- Dos fallos propios, corregidos antes de entregar:
  - `P25V_MAX_SAMPLES` es una macro compuesta que Swift no importa. Ahora el tamaño se calcula en Swift a partir de las macros simples.
  - La prueba de la fase E `testStoreMergeConflictsManualAndAtomicReplacement` exigía que P25 no estuviera operativo. Se actualizó: P25 operativo, FCS y DCS todavía no.
- Pendiente del operador: `build_app.sh --campaign --firma-local`, que hace release ARM64, arranque, firma, DMG, campaña de vocoders, laboratorio de protocolos y laboratorio pYSF en el Mac.

## native-0.6.0 en Linux (Claude, 2026-12-15) — pYSFReflector3 y carpeta temporal
- **pYSFReflector3** (HP3ICC, `dab2d6f5`, servidor aislado en 127.0.0.1; `Lab/pysf/run_pysf_lab.sh` con voz humana): **RESULTADO GLOBAL: OK**.
  - DN y VW retransmitidos en la misma sala, idénticos a la referencia local.
  - Una estación en otra sala no recibe.
  - La sala por `YSFO` funciona, y la primera TX con un DG-ID nuevo solo cambia de sala.
  - El DG-ID local no se retransmite.
  - Detalle en `INTEROP-PYSFREFLECTOR3.md`.
- **Pruebas C**: ysf **10 126/0** (20 comprobaciones nuevas de compatibilidad con pYSF y `YSFO`); el resto sin cambios. p25 149/0.
- **Comprobación previa**: 11 OK, 0 fallos. Nueva comprobación: la carpeta «HP6ELA – Development TEMP» se crea y recibe el informe con rutas que llevan espacios y Unicode.

## native-0.5.3 — campaña completa del operador en el M5 (2026-12-12 21:22, referencia de regresión)
- `build_app.sh --campaign --firma-local`: **RESULTADO OK**.
  - Comprobación previa 12/0, XCTest 76/76, 0 avisos, release arm64.
  - Arranque correcto: hilo principal sin bloqueos, 343 MB de pico.
  - Firma persistente válida, auditoría ARM64 OK, DMG verificado (`add5da31…8e`).
  - Campaña de vocoders: 75 filas OK. Protocolos: YSF 113 901/0, NXDN 283 780/0.
  - Registros: `Lab/results/app-20261212-212251/`.

## native-0.6.0 en Linux (Claude, 2026-12-12) — laboratorio de la fase F
- **Pruebas C** (`Scripts/test.sh`, ASan/UBSan): m17 517/0 · dv_vocoder 2213/0 · dmr 24 203/0 · ysf 10 106/0 (con 9 comprobaciones VW nuevas) · nxdn 30 059/0 · **p25 149/0** (nuevo).
- **Comprobación previa** (`Scripts/check_scripts.sh`): 10 OK, 0 fallos.
- **Laboratorio de protocolos** (`Lab/protocols/run_protocol_lab.sh`, voz sintética y humana, Parrot oficiales en 127.0.0.1): **RESULTADO GLOBAL: OK**.
  - Contraste bit a bit: YSF 113 901/0, NXDN 283 780/0, **P25 5002/0** (MMDVMHost CP25Audio/AMBEFEC/YSFPayload y plantillas de registros de MMDVMHost y DroidStar); controles negativos detectados (P25: 5002/5002).
  - **P25 frente a P25Parrot:** TX bloqueada sin habilitar (0 enviados); eco idéntico a la referencia con voz sintética (468/468 registros) y humana (1132/1132); degradación con pérdidas y duplicados correcta; reconexión OK.
  - **YSF VW frente a YSFParrot:** TX bloqueada; eco idéntico (468 → 470 y 1132 → 1135 tramas, relleno a múltiplos de 5 como en DN); degradación y reconexión OK.
  - Sin regresiones en YSF DN ni NXDN (eco, degradación y reconexión OK).
- Parámetros IMBE de red frente a MMDVMHost: 200/200.
- **Pendiente:** compilación y XCTest en Xcode del M5 (9 XCTest nuevas en `PhaseFTests`), campaña de 0.6.0 del operador y pruebas reales iniciadas por el operador.

## native-0.5.3 en Xcode en el M5 (Claude, 2026-12-12 21:19)
- Corrección del PTT de M17 y supervisión común del TOT. Compilación Debug en Xcode 27.2 y **76/76 XCTest** (68 anteriores + 8 nuevas en `PTTSupervisionTests`).
- Un primer intento falló por un error de compilación propio (`startTXWatch()` llamado antes de inicializar todas las propiedades en `AppModel.init`); se corrigió antes de entregar.
- Pendiente del operador: `build_app.sh --campaign --firma-local` y comprobación real del PTT de M17 (conexión CONN, sin bloqueos visibles).

## native-0.5.2 en operación real (pruebas del operador, 2026-12-12)
| Protocolo | Resultado | Evidencia |
|---|---|---|
| DMR (ADN) | Funciona (QSO bidireccional ya validado con Native 0.4.4) | Confirmación del operador |
| YSF DN | **Funcionamiento real satisfactorio** en YSF 24542 PA-Chiriquí-Link | Confirmación del operador; el historial de la app muestra TX YSF hacia 24542 PA-Chi… (12-dic 08:51) |
| NXDN | **Funcionamiento real satisfactorio** en TG 7144 | Confirmación del operador; el historial muestra TX NXDN hacia TG 7144 (12-dic 08:50–08:51) |
| M17 | **PTT bloqueado** | Confirmación del operador; captura de la app 0.5.2 (12-dic 21:17): enlazada a M17-HP3 A con «Solo escucha (LSTN)» marcado y el bloqueo «Conexión solo de escucha (LSTN)» |

**Causa del bloqueo M17 (0.5.2):** M17 conservaba una preferencia propia «Solo escucha (LSTN)», activada por defecto y guardada entre sesiones, que la simplificación del PTT de 0.5.0 no eliminó. La conexión se hacía en LSTN y `TXGate` bloqueaba el PTT, aunque la interfaz mostraba «Armada — mantenga el PTT». Corregido en 0.5.3: el modo CONN/LSTN se deriva de «Solo recepción», como en los demás protocolos.

## native-0.5.2 Release ARM64 en el M5 (ejecución del operador, 2026-12-10 05:15) — **RESULTADO GLOBAL: OK**
Orden: `Scripts/build_app.sh --campaign --firma-local`. Registros: `Lab/results/app-20261210-051546/` (resumen en `resumen.txt`). Informe comprimido: `~/Desktop/app-20261210-051546.tar.gz`. Cifras tomadas de esos registros.

| Etapa | Resultado |
|---|---|
| Entorno | macOS 27.2.1 (26B131), Xcode 27.2 (27B52), Swift 6.4.2; MacBook Pro M5 |
| Verificación previa | **11 OK, 0 fallos** (incluye la opcionalidad de `app`, 158 referencias, y `@State` de una variable por declaración, 52 archivos) |
| Pruebas C (ASan/UBSan) | 67 089 comprobaciones, 0 fallos: `test_m17` 517, `test_dv_vocoder` 2213, `test_dmr` 24 203, `test_ysf` 10 097, `test_nxdn` 30 059 |
| XCTest | **68/68**, 0 fallos (7,4 s) |
| Advertencias de compilación | **0** |
| Compilación Release | arm64; `Build complete!` (11,11 s); dependencias ARM64 reutilizadas, sin recompilar |
| Prueba de arranque | **OK**: directorio 178 entradas; dispositivos 5 entradas y 4 salidas; DMR SelfService con 30 tramas AMBE+2 → 12 DMRD → eco → 30 tramas, 0 errores; hilo principal 21 latidos, 0 bloqueos |
| Rendimiento por trama (cod./dec.) | AMBE 2400 0,042/0,011 ms; AMBE+2 0,028/0,007 ms; IMBE 0,021/0,006 ms |
| Memoria residente máxima | **194 MB** |
| Firma local persistente | Identidad «HP6ELA Digital Voice Firma Local» creada y verificada (`valid on disk`, cumple el requisito designado; identificador `net.hp6ela.digitalvoice.native`) |
| Auditoría ARM64 | arm64; 16 774 símbolos; motores Codec 2, mbelib-neo y DMR presentes; **0 símbolos TETRA** |
| DMG | Verificado (app presente, firma válida, versión 0.5.2, ejecutable idéntico, semilla incluida). SHA-256 `17a3dee8bcc788edad2dee253dde81d7414d0cdce8e4c24538e69add30336ec8` (`HP6ELA-Digital-Voice-Native-0.5.2-arm64.dmg`). Sin notarizar |
| Campaña acústica | **OK, 75 registros** en `resultados.jsonl` |
| Laboratorio YSF DN | 113 901 comparaciones, 0 fallos; control negativo: 1 fallo detectado con un bit alterado (correcto) |
| Laboratorio NXDN | 283 780 comparaciones, 0 fallos; control negativo: 2 fallos detectados con un bit alterado (correcto) |
| Parrot oficiales (YSFParrot, NXDNParrot en 127.0.0.1) | OK |

Observación (no bloqueante): durante la prueba de arranque, AppKit avisó en `smoke.log`: «Application performed a reentrant operation in its NSTableView delegate». No es una advertencia de compilación y no afectó al resultado; queda para revisión (P2) sin cambiar código en esta entrega.

Niveles tras esta ejecución: **YSF DN: C**, **NXDN: C**, **M17: R**, **DMR: Q** (por Native 0.4.4; regresión de laboratorio superada en 0.5.2).

## Native 0.4.4 — QSO DMR real (confirmación del operador)
- QSO **bidireccional real** en DMR con **HP3ICC**, administrador de ADN Systems, usando HP6ELA Digital Voice Native 0.4.4 (no HP6ELA Digital Voice Remote 0.4.0, que es otra aplicación).
- Evidencia: confirmación directa del operador durante las pruebas. Los registros de esa sesión no se han incorporado a este documento.
- Nivel DMR: **Q**. Sin campaña prolongada de estabilidad.

## native-0.5.2 en Xcode en el M5 (compilación hecha por Claude con permiso del operador, 2026-12-10 05:10)
- **Entorno:** MacBook Pro, macOS 27.2.1, Xcode 27.2; esquema `HP6ELADigitalVoiceNative-Package`, destino «My Mac», configuración Debug.
- **Primera compilación:** FALLO, con 9 errores en `ReflectorViews.swift:298` (`@State` sobre una declaración múltiple). `DMRController` ya no tenía errores.
- **Tras corregir la línea 298:** la compilación terminó sin problemas en el navegador de incidencias y las pruebas dieron **68 passed** (1 objetivo de pruebas).
- **Después:** el operador ejecutó `build_app.sh --campaign --firma-local` con resultado global OK (sección anterior).

## native-0.5.1 en el M5 (ejecución del operador, 2026-12-10 05:00)
- **Pruebas en C:** de nuevo, 67 089 comprobaciones sin fallos.
- **Swift: FALLO** en `DMRController.swift:404:41`, por un opcional sin desenvolver. Es el único error informado.
- **Estado:** corregido en 0.5.2; compilación Release validada en el M5 (sección de 0.5.2).


## native-0.5.0 en el M5 (ejecución del operador, 2026-12-10 04:53)
- **Entorno:** macOS 27.2.1, Xcode 27.2, Swift 6.4.2.
- **Verificación previa:** 9/9; simulación de fallos 15/15.
- **Respaldo:** DMG 0.4.4 respaldado (087aaea7…).
- **Pruebas en C:** reales y aprobadas, 67 089 comprobaciones sin fallos:
  - `test_m17`: 517/0;
  - `test_dv_vocoder`: 2213/0;
  - `test_dmr`: 24 203/0;
  - `test_ysf`: 10 097/0;
  - `test_nxdn`: 30 059/0.
- **Advertencias de compilación en C:** 0.
- **Swift: FALLO.** `DMRController.swift:105:44` y `:318:44`: «cannot use optional chaining on non-optional value of type 'AppModel'». No se ejecutaron XCTest, app, DMG ni campaña.
- **Estado:** corregido en 0.5.1. La compilación de 0.5.1 está **pendiente** de comprobarse en el M5.


## native-0.5.0 (entorno de desarrollo Linux x86_64, sin Swift) — 2026-12-10
**Real en este entorno:**

| Prueba | Resultado |
|---|---|
| `test_ysf` (gcc + ASan/UBSan; clang 18 -Werror con la emulación de obsolescencias del SDK de macOS) | 10 097 comprobaciones, 0 fallos |
| `test_nxdn` (ídem) | 30 059 comprobaciones, 0 fallos |
| `xcheck_ysf` frente a MMDVMHost `e7757d2b` y YSF2DMR `7328c9e9` (incluye DG-ID 00–99) | 113 901 comparaciones, 0 fallos. Control negativo: falla, como debe |
| `xcheck_nxdn` frente a MMDVMHost (CRC6, CRC12, LICH ×256, CNXDNAudio) y NXDNGateway `4286c0a8` (Voice, NXDNNetwork) | 283 780 comparaciones, 0 fallos. Control negativo: falla, como debe |
| YSFParrot oficial `b709e418`, TX sin habilitar | rc −2, 0 paquetes, sin eco |
| YSFParrot, eco de voz sintética (9,4 s) y humana (22,7 s) | **Idéntico bit a bit** a la referencia local. Humana: 1132 tramas, 229 paquetes, 1135 tramas recibidas (relleno hasta múltiplo de 5); envolvente 0,978; nivel +0,24 dB; 0 recortes |
| YSFParrot, degradación de la RX | 5 % de pérdidas → 4 perdidos, 20 tramas ocultadas. 5 % de duplicados → 7 descartados, 0 pérdidas. Reordenamiento → el tardío se descarta (pérdida + duplicado: informativo) |
| YSFParrot, detenido 5 s | Enlace perdido, espera de 2 s ±20 %, reenlace automático, 0 datos enviados |
| NXDNParrot oficial `4286c0a8` | TX bloqueada OK. Eco **idéntico bit a bit** (humana: 1132 tramas, 285 paquetes). Pérdidas 5 % → 5 perdidos, 20 ocultadas. Duplicados 5 % → 7 descartados. Reenlace OK |
| Veredicto del laboratorio de protocolos | **RESULTADO GLOBAL: OK** |

Defectos encontrados por el laboratorio y corregidos antes de la entrega:
- Una copia o un paquete atrasado tras el terminador abría una «llamada fantasma» vacía. Ahora hay una ventana de 1 s tras el fin y se ignoran los terminadores sueltos.
- El cliente de laboratorio transmitía mientras YSFParrot aún cerraba su reproducción anterior y se perdía la grabación. Ahora espera 1,5 s antes de transmitir; es un artefacto del Parrot, no del protocolo.
- clang marcó una variable sin uso en `nxdn_voice.c` (-Werror). Corregido.

**No ejecutado aquí** (lo ejecuta el comando único en el M5):
- compilación Swift;
- XCTest: 68 previstas (59 + 9 de la fase E);
- prueba de arranque;
- DMG;
- campaña en el M5.

**Pendiente del operador:**
- RX y TX reales en reflectores públicos (YSF 24542, NXDN TG 7144), coordinadas con HP3ICC.

## native-0.4.3 — 2026-12-09
**0.4.2 en el M5, comunicado por el operador:**
- Conexión y autenticación reales con 7141 (ESSID 05, SelfService).
- RX real: ID 7140001 → TG 7144, TS2, 3,2 s.
- Sin eco audible del Parrot 9990.

**En este entorno (sin Swift):**
- `check_scripts.sh` OK.
- Sin cambios en el C (24 203, 2612/2612, ADN 9/9 siguen vigentes).
- Las 9 pruebas XCTest nuevas y la prueba de arranque ampliada se ejecutan en el M5 con el comando único.

**Pendiente:** primera TX controlada al Parrot 9990 con las nuevas indicaciones. Si no hay eco, enviar el texto de «Copiar diagnóstico DMR».

## native-0.4.2 — 2026-12-09

**0.4.1 en el M5** (`app-20261209-154409`):
- OK: verificación previa 9/9, simulación 15/15, pruebas C, XCTest 44/44, 0 advertencias, compilación release y paquete .app.
- **Fallo:** prueba de arranque sin terminar en 25 s.
- `hang-sample.txt`: hilo principal ocupado en 827 de 827 muestras dentro de `updateMenuBarExtras` → KVO `isVisible` → binding (App.swift:82) → `ObservationRegistrar.willSet`. Es un bucle activo, no una espera.
- `smoke.log` vacío.

**En este entorno (Linux, sin Swift):**
- `Scripts/check_scripts.sh`: 9/9 OK (simulación 15/15 con el locale heredado y con ISO-8859-1).
- Clasificación de la etapa de arranque con ejecutables simulados: los 5 casos dan el resultado esperado.
- Motores C, campaña y laboratorio ADN: sin cambios desde 0.4.1 (24 203 comprobaciones, 2612/2612, 75 filas, 9/9).
- Las 6 pruebas XCTest nuevas y la prueba de arranque real se ejecutan en el M5 con el comando único.

## native-0.4.1 (Linux x86_64, sin Swift) — 2026-12-09

**Ejecución de Native 0.4.0 en el M5** (`Lab/results/app-20261209-151756`):
- OK: SHA-256, respaldo del DMG 0.3.0, bibliotecas ARM64, `test_m17` 517/517, `test_dv_vocoder` 2213/2213.
- **Fallo 1:** `test_dmr.c` no compiló (`sprintf` obsoleta, `-Werror`).
- **Fallo 2:** el informe comprimido no se generó (`STAGE_NAME?: unbound variable`).
- XCTest, la app y el DMG no llegaron a ejecutarse.

| Prueba | Resultado |
|---|---|
| `test_dmr` (gcc con ASan/UBSan) | **24 203 comprobaciones, 0 fallos** |
| `test_dmr` (clang, SDK de macOS emulado, `-Werror`) | 24 203 comprobaciones, 0 fallos |
| `test_m17`, `test_m17_voice`, `test_dv_vocoder` | 517/0, 0 fallos, 2213/0 |
| Todo el C propio (gcc y clang, `-Wall -Wextra -Werror` y obsolescencias del SDK emuladas) | 34 compilaciones, 0 hallazgos |
| `xcheck_dmr` frente a MMDVMHost | **2612/2612** |
| Campaña de vocoders | 75 filas, RESULTADO GLOBAL OK |
| Laboratorio ADN DMR Peer Server 2.7.1 (nueva ejecución) | **9/9 OK** (`Lab/results/dmr-adn-lab-linux-20261209b/`) |
| `Scripts/check_scripts.sh` | 9/9 OK |
| — simulación de fallos | 15/15 casos generan el informe, con el locale heredado y con ISO-8859-1 (que reproduce el ctype de macOS) |
| — informe sin Escritorio; etapa desconocida | OK; OK |
| Fallo real sin simular (etapa «entorno» en Linux, después de la verificación previa) | informe `.tar.gz` generado con `resumen.txt` y `preflight.log` |

**Comprobación de que el verificador detecta los dos errores:**
- sobre el árbol 0.4.0 original detecta `build_app.sh:44` y `test_dmr.c:19`;
- al reintroducir el defecto de la trampa, la simulación falla en todas las etapas con ISO-8859-1 («no se generó el .tar.gz»).

En la nueva ejecución del laboratorio ADN, la prueba de pérdidas, duplicados y desorden dio una correlación de envolvente de 0,75 (0,924 en la anterior). Las alteraciones son aleatorias en cada ejecución; el criterio de aceptación es el mismo y se cumple.

**Pendiente en el M5:** XCTest, compilación Swift, prueba de arranque (`SMOKE-DMR-OK`), firma, auditoría, DMG y campaña. Bash 3.2 real: el comando único ejecuta primero la verificación previa con `/bin/bash`.

## native-0.4.0 (este entorno: Linux x86_64, sin Swift) — 2026-12-09

**Pruebas C, todas con ASan/UBSan.** Las de M17 y vocoders son las mismas validadas en 0.3.0; no han cambiado.

| Prueba | Resultado |
|---|---|
| `test_m17` | 517 comprobaciones, 0 fallos |
| `test_m17_voice` | 0 fallos |
| `test_dv_vocoder` | 2213 comprobaciones, 0 fallos |
| **`test_dmr`** (nuevo) | **24 203 comprobaciones, 0 fallos** |

`test_dmr` cubre:
- vectores SHA-256 (FIPS 180-4);
- Golay, QR, Hamming, BPTC y RS con corrección de errores;
- LC completo y embebido, EMB y sincronismos;
- ráfaga de voz y DMRD;
- seguimiento de secuencia;
- sesión Homebrew contra un master simulado: inicio de sesión, contraseña errónea sin reintentos, PASS/opciones locales excluyentes, PING/PONG, MSTCL, keepalive, espera exponencial con fluctuación, desconexión manual, TX bloqueada, 20 000 datagramas aleatorios y ausencia de la contraseña en memoria liberada y en los registros;
- puente de voz TX→RX con audio idéntico al motor de producción, pérdidas, duplicados, tardíos, fin por inactividad, terminador huérfano y llamada privada en TS1.

**Contraste independiente con MMDVMHost** (`e7757d2b`, mismo código fuente compilado aparte): **2612/2612**.
- Cubre BPTC, LC completo con máscaras, LC embebido, EMB, slot type, sincronismos y colocación AMBE A/B/C.
- Comparación bit a bit en ambos sentidos (generado por nosotros y decodificado por MMDVMHost, y al revés), con errores inyectados.

**Campaña acústica** (`Lab/vocoders/run_vocoder_campaign.sh`): **75 filas, RESULTADO GLOBAL OK**. Son las 74 de 0.3.0 más `dmr_capa_frente_mmdvmhost`.

**Laboratorio con el servidor oficial ADN DMR Peer Server 2.7.1** (`Lab/dmr/run_adn_lab.sh`):
- Commit `156c9254`, Python 3.12, MariaDB local.
- Todo en 127.0.0.1, con contraseña aleatoria de laboratorio.
- Resultados en `Lab/results/dmr-adn-lab-linux-20261209/`.

| Escenario | Resultado | Detalle |
|---|---|---|
| Autenticación SelfService | OK | Conectado. El servidor oculta PASS en su registro y guarda PBKDF2 (64 hex). RPTC en modo 4 (simplex) |
| Contraseña errónea | OK | MSTNAK: rechazo con **1 intento**, sin bucle |
| Opciones locales | OK | `TS2=91` aplicado. ADN borra la contraseña de autoservicio, como hace en producción |
| Voz de grupo TS2 | OK | 300/300 tramas. LC 1234567→TG91. Audio idéntico a la referencia local. La sonda independiente de ADN (`hotspot_probe.py`) recibió el flujo. Correlación de envolvente 0,976; nivel 0,28 dB; 0 recortes |
| Voz privada | OK | LC privada hacia 7140999 |
| TG dinámico y TG 4000 | OK | TG93 recibido tras activarlo; nada tras TG 4000. Filas en `peer_dynamic_tgs` |
| Reinicio del servidor | OK | Caída detectada y reconexión automática |
| Pérdidas, duplicados y desorden | OK | 11 perdidas, 3 duplicadas, 4 tardías, 33 tramas ocultadas. Envolvente 0,924 |
| Credenciales en resultados | OK | 0 archivos contienen la contraseña |

> Alcance: laboratorio aislado con el servidor oficial. **No** demuestra la conexión al master real 7141 ni una TX recibida por una estación independiente. Esos pasos están en DMR-ADN-DESIGN §14.

**Swift (DVDMR, DVCredentials, app): no compilado aquí.** Este entorno no tiene Swift.
- Se revisó a mano y se escribió siguiendo los patrones ya compilados en 0.3.0.
- XCTest previstos: 36 de 0.3.0 + `PhaseDTests`.
- La compilación, XCTest, la prueba de arranque (`SMOKE-DMR-OK`) y el DMG se comprueban con `Scripts/build_app.sh --campaign` en el M5.

**Auditoría ARM64.** El falso aviso de 0.3.0 se reprodujo con `pipefail` y quedó corregido.
- Ahora un motor ausente es un fallo bloqueante.
- Sobre el ejecutable 0.3.0 del M5 (análisis Mach-O): 18 `_dvv_*`, 173 `_mbe_*`, 0 TETRA.

## native-0.3.0 (este entorno: Linux x86_64, 2 vCPU, sin Swift) — 2026-12-09
Real, no simulado. La compilación Swift y las cifras ARM64 se obtienen en el M5 con `Scripts/build_app.sh --campaign`.
- `test_m17`: **517/0** (sin cambios en el núcleo).
- `test_m17_voice`: 0 fallos.
- `test_dv_vocoder` (gcc, ASan/UBSan, `-Werror`): **2213 comprobaciones, 0 fallos**. Por vocoder:
  - canal limpio: 0 errores de FEC; nivel −0,35 dB (AMBE 2400), −0,36 dB (AMBE+2), −0,89 dB (IMBE) con señal sintética;
  - entrada saturada (4333 muestras a fondo de escala) y 40 tramas con ~50 % de bits erróneos: 0 muestras por encima de −1 dBFS; repeticiones 20/20/8, silencios 3/19/0, errores corregidos 257/252/369;
  - 20 tramas perdidas: 3 repetidas y 17 con ruido de confort (RMS 56–58); el flujo continúa;
  - dos flujos intercalados = cada flujo por separado (bit a bit);
  - D-STAR: FEC → DV → FEC idéntica y mismo audio.
- Rendimiento del motor (media, máximo) por trama de 20 ms: AMBE 2400 cod 0,037–0,040 ms (≤ 0,076), dec 0,014–0,015 ms (≤ 0,046); AMBE+2 cod 0,038–0,040 ms (≤ 0,132), dec 0,014–0,015 ms (≤ 0,057); IMBE cod 0,033–0,035 ms (≤ 0,500), dec 0,014 ms (≤ 0,074). Carga ≈ 0,3 % del tiempo real por flujo.
- `clang -Wall -Wextra -Wpedantic -Wconversion` sobre `dv_vocoder.c`: 0 avisos.
- Campaña con el motor de producción, voces del operador (síntesis y humana): **74 filas, RESULTADO GLOBAL OK** (`Lab/results/vocoders-produccion-linux-x86_64-20261209/`):
  - `produccion_ida_vuelta`: nivel +0,24 a +0,39 dB, 0 recortes, envolvente 0,964–0,980;
  - `produccion_fec_frente_blip25`: idéntica bit a bit (AMBE+2 33 696 y 81 504 bits; IMBE 67 392 y 163 008 bits);
  - `cruce_*_blip25_fec_a_produccion`: nivel −0,08 a +1,00 dB, envolvente 0,965–0,979;
  - `produccion_dstar_dv_mmdvmhost`: 468/468 y 1132/1132 tramas DV sin error;
  - cuatro controles negativos por voz: fallan como se espera.
- 0 símbolos TETRA en los binarios enlazados con `libmbe-neo.a`.

## native-0.2.1 en el M5 (ejecución del operador, 2026-12-09)
- 27/27 XCTest, `test_m17` 517/0, 0 advertencias, DMG verificado (app 2,4 MB, DMG 856 KB), RSS pico 163 MB, campaña OK.
- RX real en M17-199 A (xlx.argentinanetwork.ar:17000, LSTN, Codec 2 3200): LU7FWM, LU4AGR, EB7SX. Gateway Activity y persistencia correctas.
- Aviso de NSUserDefaults en el arranque y eventos repetidos de M17-002 (corregidos en 0.3.0; véase PROGRESS).

## Apple Silicon — native-0.1.1 en el M5 (ejecución del operador, 2026-12-09)
- XCTest: **16/16** (6 + 4 + 6).
- `test_m17`: **517/0**.
- `test_m17_voice`: 0 fallos.
- `build.sh`: compilación release arm64 correcta; auditoría ARM64 «OK».
- Campaña de vocoders: código 0, 58 filas. Análisis en ANALISIS-CAMPANA-M5.md:
  - FEC idéntica a blip25 en el 100 % de las tramas;
  - D-STAR sin errores frente a MMDVMHost;
  - cruces sanos;
  - controles negativos fallidos como se espera.
- Dos advertencias de Swift («weak capture … differs from implicitly-captured strong reference»), corregidas en 0.2.0.
- Una ejecución anterior (`mac-20261209-084238`) terminó con la campaña en código 2 porque no encontró las voces. La siguiente, completa, es la válida.

## native-0.2.0 en el M5 (ejecución del operador, 2026-12-09 09:14)
- Dependencias arm64 reutilizadas.
- `test_m17` 517/0 y `test_m17_voice` 0 fallos (−6,66 y −8,19 dB, iguales a 0.1.1).
- **Falló la compilación de la app**: tabla de 13 columnas, más una advertencia en MicCapture. Ambas se corrigen en 0.2.1.
- `build_app.sh` se detuvo sin paquete de diagnóstico, también corregido en 0.2.1.
- XCTest no llegó a ejecutarse.

## native-0.2.0 (este entorno, sin Swift)
- C sin cambios: `test_m17` 517/0.
- Reanálisis de la campaña con las voces del operador y la nueva alineación: veredicto OK.
- Pruebas XCTest nuevas, escritas (se ejecutarán en el M5):
  - DirectoryTests (3);
  - ActivityStoreTests (1);
  - TXGateTests (3);
  - CopiedTXAudioTests (4: las mismas comprobaciones que Remote 0.4.0 sobre la copia, más el reproductor).
- Total esperado: 27.

## Apple Silicon — MacBook Pro M5 (ejecución del operador, 2026-12-09, native-0.1.0)
Entorno: ARM64, macOS 27.2.1, Xcode 27.2, Swift 6.4.2, CMake 4.5.1, Ninja 1.13.2, Rust 1.100.1, Python 3.13.1, NumPy 2.5.5, SciPy 1.18.1.

- Paquete 0.1.0: SHA-256 correcto.
- Codec 2 1.2.0 (`06d4c11e…`), mbelib-neo 2.6.15 (`ee5c8c34…`) y pffft-neo (`fd97fd63…`) compilados de forma nativa. `libcodec2.a` y `libmbe-neo.a` son **arm64**.
- Pruebas de mbelib-neo ejecutadas. Se omitieron `test_golden_pcm_sse2` y `test_golden_pcm_avx2`, que son de x86 y no aplican en Apple Silicon. El operador no informó el recuento total.
- `test_m17`: **517 comprobaciones, 0 fallos** (ARM64).
- `test_m17_voice`: **0 fallos**. Cordura de nivel con tonos: −6,66 dB en 3200 y −8,19 dB en 1600 (en x86_64 fue −6,8 y −8,3).
- **XCTest no llegó a compilar.** SwiftPM rechazó la cabecera paraguas junto a subdirectorios en `include/`. Se corrige en native-0.1.1. `build.sh` y la campaña de vocoders no se ejecutaron.
- Remote 0.4.0 no estaba extraída, así que `DVRemoteBackend` no se compiló (es opcional en `Package.swift`).

## native-0.1.1 (corrección)
Aquí no se puede ejecutar SwiftPM. Lo verificado en este entorno:

- Los dos `module.modulemap` construyen sus módulos con Clang 18 (`-fmodules`), con y sin `-I include`.
- `test_m17` sigue en 517/0.
- `Scripts/validate.sh` completó su flujo en Linux con sustitutos de `swift`, `lipo`, `otool` y `codesign`: 58 filas de campaña.

El resultado de XCTest, la compilación y la campaña en el M5 se registrará con `Scripts/validate.sh`.

# Resultados de pruebas — native-0.1.0 (fase A, 2026-12-08)

**Entorno de todas las ejecuciones reales:** Linux x86_64 (VM Intel Xeon, 2 vCPU), GCC 13.3, Clang 18, Rust estable.
No hay compilador Swift en este entorno, así que **el código Swift no se ha compilado ni ejecutado**. Nada se ha ejecutado en Apple Silicon.

## 1. Núcleo C (real)

| Prueba | Resultado |
|---|---|
| `test_m17` (ASan+UBSan): CRC con los vectores de la especificación, direcciones, TYPE, analizador, sesión (enlace, keepalive, backoff, NACK, DISC, TX, TOT, pérdida de enlace, RX con pérdida, duplicados, reordenación y fin por tiempo), 200 000 datagramas aleatorios y 300 000 entradas en sesión | **517 comprobaciones, 0 fallos** |
| `test_m17_voice`: envoltorio Codec 2 (formato, 1600 con datos a cero, cordura de nivel con tonos: −6,8 dB en 3200 y −8,3 dB en 1600, propio de un códec de voz) | **0 fallos** |
| Cruce con libm17 6da6f3d: codificación y decodificación de direcciones y CRC en 200 000 casos aleatorios, más @ALL | **200 000/200 000 iguales** |

## 2. Vocoders (real; voces públicas de Codec 2)

Detalle: `Lab/results/vocoders-linux-x86_64-20261208/resultados.jsonl`.

- mbelib-neo 2.6.15: compilación sin advertencias y **59/59 pruebas** de su propia suite.
- Ida y vuelta mbelib-neo en canal limpio (vk5qi, 13,5 s, 678 tramas): 0 bits de parámetros erróneos tras FEC y 0 recortes.

  | Vocoder | Nivel | Envolvente |
  |---|---|---|
  | D-STAR | +0,09 dB | 0,979 |
  | AMBE+2 | +0,20 dB | 0,977 |
  | IMBE | +0,43 dB | 0,974 |

- Con BER de canal del 1 %, 3 % y 5 % (FEC de cada vocoder), los bits de parámetros erróneos tras FEC son:

  | Vocoder | 1 % | 3 % | 5 % |
  |---|---|---|---|
  | D-STAR | 0,40 % | 1,42 % | 3,07 % |
  | AMBE+2 | 0,41 % | 1,48 % | 3,18 % |
  | IMBE | 0,15 % | 1,19 % | 3,08 % |

  Envolvente entre 0,94 y 0,98. Con 5 % de BER en D-STAR aparecen 9 muestras recortadas.
- **Oráculo independiente blip25-vocoder 6180d62, a nivel de parámetros**, nivel y envolvente sobre vk5qi:

  | Ruta | Nivel | Envolvente |
  |---|---|---|
  | AMBE+2 neo → blip25 | +0,15 dB | 0,964 |
  | AMBE+2 blip25 → neo | +0,17 dB | 0,933 |
  | AMBE+2 blip25 consigo mismo | +0,12 dB | 0,934 |
  | IMBE neo → blip25 | +0,39 dB | 0,973 |
  | IMBE blip25 → neo | +0,60 dB | 0,964 |
  | IMBE blip25 consigo mismo | +0,56 dB | 0,966 |

  El control negativo (orden de bits invertido) da envolventes entre −0,49 y 0,60. La prueba discrimina.
- **FEC frente a blip25**: 678/678 vectores de código AMBE+2 (72 bits) y 678/678 IMBE (144 bits) idénticos. El resultado se repite con la segunda voz (151/151).
- **D-STAR frente a MMDVMHost e7757d2 (AMBEFEC)**: 678/678 tramas DV sin errores. Con 1 bit volteado por trama se corrigen 462 de 678; el resto cae en bits no protegidos.
- Entrada WAVE_FORMAT_EXTENSIBLE, 16 kHz y estéreo: leída y convertida (media de canales y `resample_poly`), con la conversión anotada.
- Codec 2 1.2.0 sobre vk5qi:

  | Modo | Nivel | Envolvente |
  |---|---|---|
  | 3200 | +1,47 dB | 0,975 |
  | 1600 | +0,83 dB | 0,973 |

## 3. Laboratorio M17 (real)

Detalle: `Lab/results/m17lab-linux-x86_64-20261208/`. mrefd 1.1.6 en 127.0.0.1. **9/9 escenarios superados:**

- enlace CONN y LSTN;
- NACK;
- keepalive (2 PING en 7 s);
- voz 3200: 339/339 tramas, 0 pérdidas, marca final;
- voz 1600: 101/101;
- TX rechazada en LSTN;
- parrot: 76 enviadas y 76 devueltas;
- TOT de 2 s: 50 tramas y terminador recibido por B;
- desconexión con DISC confirmado.

Además, **el PCM recibido coincide muestra a muestra (108 160 muestras) con `c2dec` aplicado a las cargas enviadas**.

## 4. Swift (no ejecutado)
Están escritas, pero no se han compilado:

- HybridCoordinatorTests (6);
- JitterBufferTests (4);
- M17BackendTests (6 desde 0.1.1: enlace y PONG, TX pública denegada, ritmo y terminador de TX, RX a través del búfer, clasificación de hosts de laboratorio, vectores C desde Swift).

Se ejecutan con `Scripts/test.sh` en su Mac. Cualquier fallo de compilación se corrige en la fase B y se registra aquí.

## 5. Simulado frente a real
- Nada de esta fase es simulado salvo el comando `lipo`, que se sustituyó por uno ficticio al ensayar `prepare-deps.sh` en Linux. Lo indica `Lab/results/vocoders-…/LEAME.md`.
- Ninguna prueba tocó el VPS ni redes públicas.

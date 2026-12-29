# Comparativa: Unified Radios, DroidStar y HP6ELA Digital Voice Native

Fecha de la investigación: 2026-12-11. Versión de referencia propia: native-0.5.2.

> Unified Radios es una **referencia funcional**: solo se estudian sus prestaciones públicas.
> No se copia su código (es cerrado), ni su identidad gráfica, textos, iconos o recursos.
> DroidStar es una **referencia técnica**: es código abierto y se lee por archivos concretos, con su licencia.
> Toda afirmación sobre terceros procede de las páginas citadas en §8, consultadas en la fecha indicada.
> Lo que esas páginas no dicen se marca «no publicado» y no se supone.

## 1. Niveles de estado usados en este documento

Para no confundir implementación con funcionamiento real, cada prestación propia se marca con el nivel más alto alcanzado:

| Nivel | Significado | Evidencia exigida |
|---|---|---|
| **I** | Implementado | Código escrito y revisado |
| **L** | Validado en laboratorio | Pruebas C/XCTest y contraste bit a bit con un oráculo independiente o un servidor oficial aislado |
| **C** | Compilado en el M5 | `build_app.sh --campaign --firma-local` completo, XCTest y campaña en el Mac del operador |
| **R** | RX real | Audio recibido de estaciones reales en una red pública |
| **Q** | QSO real | TX propia recibida por una estación independiente (Parrot o corresponsal) |

Estado de Native 0.5.2 (actualizado 2026-12-11): compilación **Release ARM64 validada en el M5** el 2026-12-10 con `build_app.sh --campaign --firma-local`: verificación previa 11/0, XCTest 68/68, 0 advertencias, arranque OK, memoria máxima 194 MB, firma local verificada, campaña de 75 registros, resultado global OK (TEST-RESULTS.md).

Niveles vigentes (2026-12-12): **DMR Q** (QSO bidireccional real con HP3ICC con Native 0.4.4; operativo en 0.5.2) · **YSF DN Q** y **NXDN Q** (funcionamiento real satisfactorio con Native 0.5.2 en YSF 24542 y TG 7144, según el operador) · **M17 R** (en 0.5.2 el PTT quedaba bloqueado por una preferencia LSTN antigua; corregido en 0.5.3, pendiente de prueba real) · **P25 L** y **YSF VW L** (Native 0.6.0, laboratorio con los Parrot oficiales; C en el M5 y pruebas reales pendientes).

Nota: HP6ELA Digital Voice **Remote 0.4.0** (modo remoto por el DVSwitch del VPS) es otra aplicación; esta comparativa trata de HP6ELA Digital Voice **Native**.

## 2. Qué es cada producto

| | Unified Radios | DroidStar | HP6ELA Digital Voice Native |
|---|---|---|---|
| Tipo | App comercial de Unified Radios LLC (Wyoming) | Cliente abierto de Doug McLain | Cliente nativo propio, GPL-3.0-or-later |
| Plataformas | Android (teléfonos, tabletas y radios con módulo RF), iPhone, iPad y navegador web (con suscripción) | Linux, Windows, macOS, Android, iOS (iOS sin USB; instalación por Sideloadly) | macOS ARM64 (Apple Silicon). iOS/iPadOS en estudio |
| Tecnología | No publicada | C++ y Qt 6 (≥ 6.5), QML, CMake | C11 (núcleos) + Swift/SwiftUI; sin Qt, Rosetta, VM ni Docker |
| Código fuente | Cerrado | Público; licencia GPL-3.0-or-later en las cabeceras (`droidstar.cpp`, `dmr.cpp`, `ysf.cpp`…) pero **sin LICENSE en la raíz**; `imbe_vocoder/` sin licencia declarada | Público dentro del proyecto; SPDX en cada archivo |
| Modelo económico | Cuenta gratuita + suscripción de 10 USD/mes (5 USD para los primeros miembros); prueba de 14 días | Gratuito; sin binarios oficiales en GitHub; «educativo y de desarrollo», sin soporte | Gratuito, sin suscripción ni cuenta |
| Cuenta | Obligatoria (correo + código de 6 cifras); indicativo y DMR ID verificados contra RadioID para la voz por red | No | No. Credenciales de cada red solo en el llavero |
| Infraestructura propia del fabricante | Listas de servidores mantenidas por Unified Radios y actualizadas a diario; Cloud Codec; portal web; página de estado | Ninguna | Ninguna obligatoria. Opcional: DVSwitch propio del operador (modo remoto) |

## 3. Protocolos y redes

| Protocolo | Unified Radios | DroidStar | HP6ELA Native 0.5.2 |
|---|---|---|---|
| M17 | Sí (reflectores y módulos A–Z) | Sí | **R** (RX real en M17-199 A, Native 0.2.1; Codec 2 3200) |
| DMR | Sí: BrandMeister, TGIF, ADN, AmComm, HamUnited, XLX, DVSPh, DMR+, FreeDMR, HBLink; llamada privada; monitorizar TG adicionales | Sí (Homebrew/MMDVM, opciones DMR+) | **Q**: QSO bidireccional real con HP3ICC en ADN 7141 (Native 0.4.4); regresión de laboratorio superada en 0.5.2; SelfService, ESSID, TS1/TS2, TG estáticos y dinámicos, TG 4000 |
| YSF DN | Sí (reflectores YSF; «el servidor es el destino») | Sí (YSF y FCS, DN y VW) | **Q** según el operador (Native 0.5.2, YSF 24542 PA-Chiriquí-Link); laboratorio 113 901/0; DG-ID 00–99 |
| YSF VW | No publicado | Sí | **L** (Native 0.6.0): RX DN/VW automática, selector DN/VW en TX; YSFParrot oficial con eco idéntico |
| FCS | No publicado | Sí | Pendiente |
| NXDN | **No figura** en la lista de modos | Sí | **Q** según el operador (Native 0.5.2, TG 7144); laboratorio 283 780/0 |
| P25 | Sí (cada reflector lleva su TG) | Sí | **L** (Native 0.6.0): reflector = TG, directorio Pi-Star/DVRef, favoritos, hosts manuales; IMBE local; P25Parrot oficial con eco idéntico |
| D-STAR | Sí: DCS y REF, con módulo | Sí: REF, XRF y DCS | Pendiente (última fase de protocolos) |
| AllStarLink | Sí: búsqueda de nodos, nodos enlazados, enlazar y desenlazar con el inicio de sesión del nodo propio | Sí: IAX2 o modo transceptor web | Pendiente |
| FM por RF | Sí, en radios Android con módulo RF | No | No es objetivo |
| MMDVM directo | No publicado | Módem MMDVM «en desarrollo» | Investigación futura |
| Hosts manuales | **No**: «sin direcciones ni puertos manuales» | Sí (pestaña Hosts) | Sí (entradas manuales validadas) |

## 4. Vocoders

| | Unified Radios | DroidStar | HP6ELA Native |
|---|---|---|---|
| Implementación | «Códecs de voz propios», el códec de la radio, **Cloud Codec** (en sus servidores) o **Home Codec** (hardware del usuario); la app muestra cuál se usa | Codec 2 (tomado de mvoice); dispositivos USB AMBE-3000 (ThumbDV, DVstick 30); carpetas `mbe/` (ISC) e `imbe_vocoder/`; interfaz `vocoder_plugin.h` | mbelib-neo 2.6.15 (AMBE 2400, AMBE+2 2450, IMBE 4400) y Codec 2 1.2.0, en local; motor `dv_vocoder` con contexto por flujo, limitador −1 dBFS, ocultación de pérdidas |
| Créditos y licencias | La página de créditos no cita ninguna biblioteca abierta ni vocoder | Por archivo | LEGAL-DEPENDENCIES.md, THIRD-PARTY-NOTICES.md, SBOM SPDX |
| Dependencia de red para el vocoder | Opcional (Cloud Codec) | No | No |

Lectura: el modo «Cloud Codec» indica que parte de la transcodificación puede hacerse fuera del dispositivo. HP6ELA no necesita servidores para el audio. La alternativa autohospedada equivalente a «Home Codec» es el DVSwitch propio del operador (modo remoto).

## 5. Prestaciones de la lista de referencia

| Prestación | Unified Radios (público) | DroidStar | HP6ELA 0.5.2 | Prioridad |
|---|---|---|---|---|
| PTT en pantalla | Sí, varios tamaños; enclavamiento opcional por toque | Sí | Sí (simplificado, sin armado manual; **C**) | — |
| PTT enclavado | Sí | No publicado | No | P1 |
| TOT configurable y contador | Mensaje «TX Time-Out»; contador de TX y temporizadores RX/TX con forma de onda | No publicado | TOT configurable; desde 0.5.3, contador del tiempo restante en todos los protocolos, aviso sonoro a 10 s y obligación de soltar el PTT tras el corte | — |
| PTT por teclado | No publicado como PTT (hay un atajo Cmd-K con teclado en iPhone/iPad) | No publicado | Sí (macOS) | — |
| PTT Bluetooth y accesorios | Botones de auriculares Bluetooth y micrófonos; «aprende» el botón (Set Up My PTT Button); en iOS: pantalla bloqueada (Push to Talk), Dynamic Island, botón de acción, Siri | No publicado | No | P1 (macOS: HID/teclado multimedia); iOS: fase iOS-3 |
| Memorias y zonas multiprotocolo | FM, DMR e IP en zonas con nombre; crear, editar y sincronizar exige suscripción | No | Favoritos por protocolo; no hay zonas | P1 |
| Directorios automáticos | Listas propias actualizadas a diario | Archivos de hosts | Pi-Star/DVRef, M17 Project, HP3ICC, con last-known-good | — |
| Entradas manuales | No | Sí | Sí | — |
| RadioID | «Base de datos de DMR ID» en el dispositivo (nombre y ciudad) | No publicado | Base local RadioID (DMR/NXDN), una descarga al día como máximo | — |
| Last Heard avanzado | Indicativo, nombre, ciudad, TG, duración, distancia y rumbo, mapa, hora local y tiempo; acciones: unirse al TG, llamada privada, devolver llamada, QRZ; fusiona pasadas cortas | Pestaña de registro | Gateway Activity (SQLite, CSV, agrupación, retención) | P1 |
| Respuesta a un TG desde el historial | Sí (tocar una llamada cambia al TG) | No publicado | No | P1 |
| Reconexión automática | Sí (espera a que vuelva Internet; TGIF con cuenta atrás) | No publicado | Sí: espera creciente 2–60 s y `PathReconnectGate` (caída ≥ 2 s) | — |
| Primeras palabras | «Nivel de TX más estable desde la primera palabra»; pulsaciones iniciales más fiables | No publicado | Cola TX acotada (200 ms); sin prerrollo medido | P1 (medir antes de cambiar) |
| AGC, limitador, jitter buffer y PLC | No publicado | No publicado | Limitador −1 dBFS, jitter buffer por flujo (3 tramas), ocultación de pérdidas; sin AGC | P2 (AGC) |
| Favoritos y recientes | Últimas tres conexiones a un toque | No publicado | Favoritos; recientes: no | P1 |
| Aviso de canal ocupado | Aviso en la barra de PTT con tono o vibración | No publicado | Bloqueo de TX durante RX: parcial | P2 |
| Eco (Parrot) | «Parrot (echo test)» por red | No publicado | Parrot 9990 DMR, Parrot YSF/NXDN de laboratorio, detección de eco a los 15 s | — |
| Monitorización multiprotocolo | Monitorizar TG adicionales en DMR | No | Un protocolo activo a la vez | P2 |
| APRS, mapas, ADIF | APRS de posición; mapas; QRZ Logbook (no ADIF publicado) | No | No | P3 |
| Sincronización entre dispositivos | Sí, por cuenta (suscripción) | No | No | P3 (sin cuenta central) |
| Accesibilidad | Texto hasta +30 %, alto contraste, VoiceOver/TalkBack, 23 temas | No publicado | SwiftUI estándar; sin auditoría | P2 |
| Diagnóstico | Página de estado del servicio | Registro | Diagnóstico copiable, contadores TX, CPU y memoria | — |
| Satélites, tiempo, aviación, comunidad | Sí (casi todo con suscripción) | No | No | Fuera de alcance |

## 6. Ventajas actuales y brechas

**Ventajas verificables de HP6ELA frente a Unified Radios**
1. Aplicación nativa de macOS ARM64. Unified Radios no publica versión de escritorio.
2. Sin cuenta, sin suscripción y sin servidores del fabricante.
3. NXDN, DG-ID 00–99 e interoperabilidad avanzada con ADN Systems (SelfService, ESSID, TG 4000), con QSO DMR real ya superado.
4. Hosts y TG manuales: el operador no depende de una lista cerrada.
5. Vocoders locales con procedencia y licencias documentadas.
6. Código abierto, SBOM y pruebas reproducibles con controles negativos.

**Brechas prioritarias (de mayor a menor impacto para el operador)**
1. Memorias y zonas multiprotocolo con recientes.
2. Last Heard con búsqueda, filtros y respuesta directa al TG o a la estación.
3. PTT enclavado, contador de TOT visible y PTT por accesorios.
4. P25 y YSF VW; después AllStarLink y FCS; D-STAR al final.
5. iOS/iPadOS (PTT en pantalla bloqueada exige infraestructura de avisos; véase MULTIPLATFORM-ARCHITECTURE.md §6).

## 7. Riesgos de esta comparativa
- Unified Radios publica versiones casi a diario (19 versiones del 17-nov al 08-dic-2026). Esta tabla caduca pronto: se revisa en cada fase.
- Las páginas de Unified Radios describen funciones, no su calidad. No se compara rendimiento de audio sin medirlo.
- «No publicado» no significa «no existe».
- La página de MMDVM_CM en `github.com/g4klx/MMDVM_CM` no se pudo leer: el servicio de lectura web alcanzó su límite (límite del servicio, no del sitio). Se mantiene la referencia ya auditada `juribeparada/MMDVM_CM` (SOURCES.md).

## 8. Referencias (consultadas el 2026-12-11)
- Unified Radios: https://unifiedradios.com/ · https://unifiedradios.com/app/ · https://unifiedradios.com/modes/ · https://unifiedradios.com/whats-new/ · https://unifiedradios.com/help/ · https://unifiedradios.com/credits · https://unifiedradios.com/get-started/
- DroidStar: https://github.com/nostar/DroidStar (commit auditado `647c148`, 2026-12-08). Archivos de referencia: `dmr.cpp`, `ysf.cpp`, `nxdn.cpp`, `p25.cpp`, `m17.cpp`, `ref.cpp`, `xrf.cpp`, `dcs.cpp`, `iax.cpp`, `iaxdefines.h`, `mode.cpp`, `vocoder_plugin.h`, `serialambe.cpp`, `serialmodem.cpp`, `audioengine.cpp`, `iosaudiosession.mm`, `httpmanager.cpp`.
- DUDE-Shield (bifurcación Qt 5 de DUDE-Star, GPL-2.0 por su `gpl-2.0.md`): https://github.com/OpenShield/DudeShield
- G4KLX: https://github.com/g4klx/MMDVMHost · https://github.com/g4klx/YSFClients · https://github.com/g4klx/P25Clients · https://github.com/g4klx/NXDNClients
- Vocoders: https://github.com/arancormonk/mbelib-neo · https://github.com/arancormonk/dsd-neo · https://github.com/drowe67/codec2
- AllStarLink: https://github.com/AllStarLink · https://allstarlink.org
- Apple Push to Talk: https://developer.apple.com/documentation/pushtotalk

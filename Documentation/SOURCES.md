# Fuentes auditadas (fase A, 2026-12-08)

Todas las revisiones se obtuvieron con `git` (clon superficial) y se fijan por commit completo. «Uso» indica cómo
interviene cada fuente en el proyecto. El código de la aplicación es propio. Ningún archivo de terceros se copió en `Sources/`.
Las herramientas de `Lab/` compilan los oráculos desde su fuente fijada, pero no los redistribuyen.

| Proyecto | URL | Commit (fecha) | Licencia (verificada en) | Uso |
|---|---|---|---|---|
| mbelib-neo **v2.6.15** (última etiqueta y última publicación) | https://github.com/arancormonk/mbelib-neo | `ee5c8c3434079a4d8c892751b6ac18758df09eb5` (2026-12-03) | GPL-2.0-or-later (LICENSE, cabeceras SPDX); porciones ISC de mbelib; PFFFT con aviso propio; tablas TETRA con licencia sin resolver (legal/status.md) | Vocoders AMBE 2400, AMBE+2 2450, IMBE 4400 (enlace estático, fase C) |
| pffft-neo (dependencia fijada de mbelib-neo) | https://github.com/arancormonk/pffft-neo | `fd97fd6368c3fbf392b27671140aee0c95d9f587` | GPL-2.0-or-later + avisos heredados (LicenseRef-PFFFT) | Transitiva de mbelib-neo |
| Codec 2 **1.2.0** | https://github.com/drowe67/codec2 | `06d4c11e699b0351765f10398abb4f663a984f36` (2023-07-20) | LGPL-2.1 (COPYING; cabecera de codec2.c: «version 2.1») | Vocoder M17 (enlace estático) |
| Codec 2, rama principal (no usada) | ídem | `310777b1c6f1af0bc7c72f5b32f80f6fd9136962` (2026-03-17) | ídem | 44 archivos cambiados desde 1.2.0; se prefiere la etiqueta publicada |
| M17_spec | https://github.com/M17-Project/M17_spec | `9ae2874d8bd44e2d32fae85f7650a23f6bcee5d3` (2026-11-19) | GPL-2.0 (LICENSE) | Direcciones base-40, CRC, LSF/TYPE (hechos de formato; sin copia de código) |
| libm17 | https://github.com/M17-Project/libm17 | `6da6f3dfdda7f38d4b7f31f4ceca11f38ca1817b` (2026-12-05) | GPL-2.0-or-later (SPDX en m17.c) | Oráculo de laboratorio (direcciones y CRC) |
| mrefd 1.1.6 | https://github.com/n7tae/mrefd | `bdbfda4da747613940ee60e7614388a7048ca729` (2026-11-13) | GPL-3.0-or-later (cabeceras) | Paquetes IP M17 (Packet-Description.md); reflector de laboratorio |
| mvoice | https://github.com/n7tae/mvoice | `c39f91eb7016920b621dc8f2072658a3f4853679` (2026-10-28) | GPL-2.0-or-later (M17Gateway.cpp) | Referencia de cliente M17 (FLTK; no se reutiliza) |
| pyM17 | https://github.com/M17-Project/pyM17 | `3c00348a3c6a0950aabf1b49f9253c31f59d6fe1` (2026-12-06) | **AGPL-3.0-only** (pyproject.toml) | Solo consulta; no se reutiliza código |
| DroidStar | https://github.com/nostar/DroidStar | `647c148d786a767a66a80aaf60cd529f197edf2f` (2026-12-08) | Sin LICENSE en la raíz; por archivo: GPL-3.0-or-later (dmr.cpp, ysf.cpp…), ISC (mbe/), LGPL-2.1 (codec2/), **sin licencia declarada** (imbe_vocoder/) | Referencia de protocolos (archivos confirmados: dmr, ysf, nxdn, p25, ref, xrf, dcs, m17, mode .cpp y vocoder_plugin.h) |
| pYSFReflector3 (HP3ICC) | https://github.com/hp3icc/pYSFReflector3 (indicado: https://gitlab.com/hp3icc/pYSFReflector3) | `dab2d6f5916cda08396901bc1af65576f58e6219` (2026-12-13) | GPL-3.0-or-later | Referencia del lado del servidor (fase F): salas DG-ID, YSFO, retransmisión DN/VW; servidor aislado de laboratorio (`Lab/pysf`). Ver `INTEROP-PYSFREFLECTOR3.md` |
| MMDVMHost (MMDVM-Host redirige al mismo repositorio) | https://github.com/g4klx/MMDVMHost | `e7757d2bc825287318c8ca51f6039ba92f21fc08` (2026-12-07) | GPL-2.0-or-later en AMBEFEC.cpp; **GPL-2.0-only** en YSFPayload.cpp («version 2 of the License», sin «or later») | Oráculo FEC (AMBEFEC) en laboratorio |
| YSFClients | https://github.com/g4klx/YSFClients | `b709e418f21000ebbad0b9599ff0158a7b216137` (2026-12-01) | GPL-2.0-or-later (YSFNetwork.cpp) | Referencia YSF/FCS (fase E) |
| NXDNClients | https://github.com/g4klx/NXDNClients | `4286c0a89d2665b4256eab3507ae38d30fa642fc` (2026-11-30) | GPL-2.0-or-later | Referencia NXDN (fase E) |
| P25Clients | https://github.com/g4klx/P25Clients | `9893f49d3597863e6143216bb573e9f773e051f7` (2026-11-30) | GPL-2.0-or-later | Referencia P25 (fase F): P25Gateway (sondeo/enlace), P25Parrot oficial como reflector de laboratorio |
| DroidStar | https://github.com/nostar/DroidStar | `647c148d786a767a66a80aaf60cd529f197edf2f` (2026-12-08) | GPL-3.0-or-later | Referencia cruzada P25 (fase F): plantillas de registros de red (`p25.cpp`) |
| P25Clients | https://github.com/g4klx/P25Clients | `9893f49d3597863e6143216bb573e9f773e051f7` (2026-11-30) | GPL-2.0-or-later | Referencia P25 (fase F) |
| DMRGateway | https://github.com/g4klx/DMRGateway | `dba831cc441d…` (HEAD consultado) | no auditado en detalle | Referencia DMR (fase D) |
| ircDDBGateway | https://github.com/g4klx/ircDDBGateway | `f5ab9f7c93c6…` (HEAD consultado) | no auditado en detalle | Referencia D-STAR (fase G) |
| DVReflectors | https://github.com/g4klx/DVReflectors | `5268858bf13449c6eabcfaf5450ced1080141620` (2026-11-20) | GPL-2.0 (LICENCE) | Reflectores de laboratorio YSF/NXDN/P25 (fases E–F) |
| HBLink3 | https://github.com/HBLink-org/hblink3 | `1db27305c29024a47f6c2243cb44c5df47198c13` (2025-10-27) | GPL-3.0-or-later | Servidor DMR de laboratorio (fase D) |
| blip25-vocoder 1.1.0 | https://github.com/OpenBLIP25/blip25-vocoder | `6180d62f2ce4822dd946fba7220ff9d1d9bf23e6` (2026-12-01) | MIT | **Oráculo independiente** IMBE y AMBE+2 (Rust) en laboratorio |
| OP25 | https://github.com/boatbod/op25 | `a43e6cd8d78be991553a5db263f9280688679fb2` (2026-11-30) | sin LICENSE en la raíz; imbe_vocoder sin licencia declarada | Solo consulta |
| mbelib (original) | https://github.com/szechyjs/mbelib | `9a04ed5c78176a9965f3d43f7aa1b1f5330e771f` (2019-05-28) | ISC (cabeceras) | Antecesor de mbelib-neo; no independiente de él |
| md380_vocoder | https://github.com/nostar/md380_vocoder | `0ebd2761d441db354f859280873d4286856f3e73` (2022-02-16) | sin licencia; usa firmware MD380 | Descartado (firmware propietario, solo ARM) |
| dynarmic | https://github.com/merryhime/dynarmic | — | no accesible por git en esta sesión | No evaluado; solo se necesitaría con md380 (descartado) |
| nlohmann/json v3.11.3 | https://github.com/nlohmann/json | etiqueta v3.11.3 | MIT | Solo para compilar mrefd en laboratorio |

## Fuentes que no se pudieron leer

- Página de publicaciones de mbelib-neo: el servicio de lectura web alcanzó su límite. Esto le ocurrió al servicio, no al sitio.
  - `releases/latest` sí se leyó: **v2.6.15, 03-dic, 11 recursos**, sin nombres visibles.
  - El flujo de publicación `.github/workflows/ci.yml` (línea ~1902) nombra los paquetes `mbelib-neo-<versión>-<plataforma>-<arquitectura>`. Por eso el de macOS sería `mbelib-neo-2.6.15-macos-arm64.tar.gz`. Es una inferencia y no se verificó.
  - La decisión no depende de ese recurso: se compila desde la fuente.
- Incidencias abiertas de mbelib-neo: GitHub bloquea la lectura automática (`robots`) y la API no está habilitada en esta sesión. No se registran. Hay que revisarlas en el navegador antes de la fase C.
- https://adn.systems/downloads: la página se genera con JavaScript y el lector solo obtuvo el título. Las reglas de acceso de ADN Systems (ESSID, contraseñas, clientes de terceros) siguen pendientes para la fase D.

## Fase C / diseño de la fase D (2026-12-09)
- DMRGateway (G4KLX), https://github.com/g4klx/DMRGateway, commit `dba831cc441d77b4e9743d198ce3971543b18f66` (2026-12-07), GPL-2.0-or-later: `DMRNetwork.cpp` (RPTL/RPTK/RPTC/RPTO/RPTPING/DMRD, temporizadores) y `DMRGateway.cpp` (formato de RPTC). Solo lectura para `DMR-ADN-DESIGN.md`.
- ADN Systems, guías de conexión Pi-Star/WPSD (adn.systems, consultadas 2026-12-09): ESSID para hotspots y autoservicio de contraseña con `Pass=` en Options. La página es dinámica; el resto de reglas se confirmará con ADN.
- mbelib-neo 2.6.15 `include/mbelib-neo/mbelib.h`: API de procesamiento en coma flotante (`mbe_process*f`), banderas `MBE_PROCESS_FLAG_*`, `mbe_useLastMbeParms`, `mbe_isMaxFrameRepeat`, `mbe_synthesizeComfortNoisef`, codificadores por contexto.

## Fase D (Native 0.4.0, 2026-12-09)
| Fuente | Versión / commit | Uso |
|---|---|---|
| ETSI TS 102 361-1 (DMR air interface) | V2.x | Estructura de ráfagas, FEC, LC, EMB, sync |
| MMDVMHost (g4klx) | `e7757d2b` | Oráculo bit a bit (DMR) y referencia de Homebrew (`DMRNetwork.cpp`: RPTL/RPTK/RPTC/RPTO/DMRD) |
| ADN DMR Peer Server (Amateur-Digital-Network) | v2.7.1 `156c9254653d02a140aebda936aaa920d035b5fc` (2026-11-29) | Servidor de laboratorio; semántica de PASS, opciones, TG dinámicos, TG 4000, SINGLE, TIMER, LANG |
| HBLink3 | `1db2730` | Referencia secundaria de Homebrew |
| HP3ICC (sysop de ADN 7141) | comunicación al operador, 2026-12-09 | ESSID 05; Parrot 9990; PASS solo para SelfService y no combinable; Simplex = TS2; idiomas ES/EN (`es_ES` confirmado) |
| M17-Project/hostfiles | `5f3005167800fe3580dc4c062024260c03237a25`; `M17Hosts.txt` y `.json` (generados cada 4 h desde DVRef, 2026-12-09 11:12:46 UTC) | Fuente oficial del directorio M17; M17-HP3 (`m17-hp3.2ham.link`, 190.140.37.105:17000, módulos A y B, patrocinador HP3ICC, verificado el 2026-12-09) |
| Espejo de HP3ICC | http://datafiles.2ham.link:8888/downloads/ | Mismo listado que la fuente oficial (comprobado el 2026-12-09) |

## Fase E (2026-12-10) — YSF DN y NXDN

| Fuente | Commit / fecha | Licencia | Uso |
|---|---|---|---|
| MMDVMHost | `e7757d2bc825287318c8ca51f6039ba92f21fc08` | GPL-2.0-or-later (YSFFICH, YSFConvolution, NXDN*); **GPL-2.0-only** en YSFPayload.cpp | Oráculo de laboratorio. Se compila aparte y no se redistribuye |
| YSFClients | `b709e418f21000ebbad0b9599ff0158a7b216137` | GPL-2.0-or-later (YSFGateway, YSFParrot) | Protocolo del reflector (estudio). El YSFParrot oficial se usa como reflector de laboratorio |
| NXDNClients | `4286c0a89d2665b4256eab3507ae38d30fa642fc` | GPL-2.0-or-later (NXDNGateway, NXDNParrot) | Protocolo del reflector. Voice.cpp y NXDNNetwork.cpp se extraen como oráculo (`Lab/nxdn/extract_nxdngw_ref.py`). El NXDNParrot oficial se usa como reflector de laboratorio |
| P25Clients | `9893f49d3597863e6143216bb573e9f773e051f7` | GPL-2.0-or-later (P25Gateway, P25Parrot) | Protocolo del reflector P25 (estudio; sin copia de código). El P25Parrot oficial se usa como reflector de laboratorio (`Lab/protocols`) |
| DroidStar | `647c148d786a767a66a80aaf60cd529f197edf2f` | GPL-3.0-or-later | Segunda referencia independiente de los registros P25 0x62–0x73/0x80 (`Lab/p25/extract_p25_templates.py`, solo laboratorio) |
| MMDVM_CM | https://github.com/juribeparada/MMDVM_CM `7328c9e9532d29cf4d9d7d24541d57f825207be4` | GPL-2.0-or-later (YSF2DMR/ModeConv.cpp) | Oráculo AMBE+2 ↔ VCH YSF (`Lab/ysf/extract_ysf2dmr_ref.py`) |
| P25Clients | `9893f49d3597863e6143216bb573e9f773e051f7` | GPL-2.0-or-later | Consultado para la fase F |
| mbelib-neo | v2.6.15 `ee5c8c34…` | GPL-2.0-or-later | Motor de vocoder existente: no se recompila |
| hp3icc/doker (GitLab) | — | — | Sin acceso desde el entorno de desarrollo (gitlab.com bloqueado). La página pública confirma el proyecto Docker (ADN, ysf2ysf, ysfreflector, DVSwitch) pero no muestra los scripts |

Ningún archivo de estos proyectos se copió en `Sources/`. El código YSF y NXDN de la app es propio y se contrasta bit a bit con estas referencias.

### Datos de directorios e identificación (consultados el 2026-12-10)

| Fuente | Condiciones | Uso |
|---|---|---|
| Pi-Star `https://www.pistar.uk/downloads/{YSF,NXDN,P25,DCS,FCS,M17}_Hosts.txt` | Generados cada hora desde la API de DVRef; datos CC-BY-4.0 con atribución | Directorio principal YSF/NXDN. Semillas mínimas en `Resources/*.seed.txt`, con atribución |
| DVRef API v2 `https://dvref.com/api/v2/{ysf,nxdn}/reflectors/` (esquema OpenAPI 2.0.3) | Acceso anónimo con User-Agent, X-DVRef-Callsign y X-DVRef-Contact; 1 consulta por recurso cada 6 h; CC-BY-4.0 (AUP) | Fuente opcional (requiere contacto) |
| hostfiles.refcheck.radio | Exige token; **cierra el 1 de enero de 2027** | No se usa (era la URL de `YSFHostsUpdate.sh` y `NXDNHostsUpdate.sh`) |
| HP3ICC `http://datafiles.ddns.net:8888/` y `http://datafiles.2ham.link:8888/downloads/` | No respondieron al navegador ni al proxy del entorno de desarrollo | Fuentes HTTP alternativas, marcadas como tales: la app lee el índice, elige el archivo del protocolo y lo valida |
| RadioID `https://radioid.net/static/user.csv` y `nxdn.csv` | Actualizados a diario. Uso personal; prohibido reflejar, republicar o usar comercialmente; clave personal gratuita recomendada (`X-API-Token`) | Base local de IDs DMR/NXDN: como mucho una descarga al día, sin reexportar |

## Fase G (native-0.7.0, 2026-12-16) — FCS y AllStarLink

| Fuente | Versión | Licencia | Uso |
|---|---|---|---|
| YSFClients `YSFGateway/FCSNetwork.cpp`, `FCSRooms.txt` | `b709e418f21000ebbad0b9599ff0158a7b216137` | GPL-2.0-or-later (código); datos de xreflector.net (lista) | Especificación de la red FCS; contraste `Lab/fcs/xcheck_fcs.cpp`; semilla `Resources/FCSHosts.seed.txt` |
| AllStarLink Standards, ASL002 App Authentication | `34be0335` (https://github.com/AllStarLink/asl-standards) | — | Protocolo del token de un solo uso; simulador `Lab/iax/mock_asl_api.py` |
| Documentación AllStarLink: https://allstarlink.github.io/adv-topics/appauth/, https://allstarlink.github.io/user-guide/externalapps/, https://allstarlink.github.io/adv-topics/dns-servers | consultada el 2026-12-16 | — | App Authentication, aplicaciones externas, DNS de nodos (SRV/A/TXT) |
| AllStarLink app_rpt (ASL3) | `5221e7e8` | GPL-2.0-only | `configs/rpt/iax.conf` y `extensions.conf` (`[allstar-public]`, `[iaxrpt]`); lectura del código de `app_rpt` (modo X, `RADIO_KEY`/`UNKEY`, `!NEWKEY!`) |
| RFC 5456 (IAX2) | 2010 | — | Especificación del núcleo `Sources/CDVIAX` |
| Asterisk | 20.6.0 (paquete de Ubuntu) | GPL-2.0-only | Par chan_iax2 de laboratorio (`Lab/iax`); no se distribuye |
| allmondb | https://allmondb.allstarlink.org/ | — | Directorio de nodos (`nodo\|indicativo\|descripción\|ubicación`), descargado por la app |

Ningún archivo de estos proyectos se copió en `Sources/`. El IAX2 de la app no deriva de DroidStar ni de Asterisk.

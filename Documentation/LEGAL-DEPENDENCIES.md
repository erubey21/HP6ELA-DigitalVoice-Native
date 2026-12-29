# Dependencias y licencias — fase A (2026-12-08)

> No soy abogado. Este documento recoge hechos verificables (textos de licencia, cabeceras, avisos de los propios proyectos) y
> riesgos abiertos. No afirma legalidad en Panamá ni libertad frente a patentes.

## 1. Componentes que entran (o entrarán) en la aplicación

| Proyecto | Autor | Versión / commit | Licencia | Archivos usados | Transitivas | Atribución | Código fuente | Patentes / firmware | Compatibilidad |
|---|---|---|---|---|---|---|---|---|---|
| Código propio HP6ELA (CDVProto, CDVCodec, DVBackend, DVLocalBackend, DVRemoteBackend) | HP6ELA | native-0.1.0 | **GPL-3.0-or-later (adoptada 2026-12-08)** | todos | — | avisos SPDX en cada archivo | se publica con los binarios | — | ver §3 |
| Codec 2 | David Rowe y colaboradores | 1.2.0 `06d4c11e…` | LGPL-2.1 | biblioteca estática `libcodec2.a`, cabeceras `codec2.h`, `version.h` | ninguna | aviso LGPL y texto de la licencia | obligatorio facilitar fuente y permitir reenlazado (cumplido al ser la app GPL y publicar fuente y scripts) | sin firmware; patentes no evaluadas | LGPL-2.1 → combinable con GPL-2/3 (cláusula 3 de LGPL-2.1) |
| mbelib-neo (fase C) | arancormonk; mbelib Author (ISC) | 2.6.15 `ee5c8c34…` | GPL-2.0-or-later; partes ISC | `libmbe-neo.a`, `mbelib.h`, `version.h` | pffft-neo `fd97fd63…` (GPL-2.0-or-later + LicenseRef-PFFFT) | LICENSE, LICENSES/ISC.txt, LicenseRef-PFFFT | obligatorio con binarios | **US 8,359,197 «Active» hasta 2028-05-20 según base de datos** (AMBE+2); lista de vigilancia en su `legal/patents.md`; tablas TETRA con licencia `NOASSERTION` | GPL-2.0-or-later → combinable con GPL-3.0 |

## 1 bis. Datos y bibliotecas del sistema (0.2.0)
- **SQLite**: biblioteca del sistema macOS (`libsqlite3`), de dominio público. No se incluye en el paquete.
- **Directorio M17** (datos, no código):
  - se descarga de las mismas tres fuentes que el m17d en producción:
    - `hostfiles.kn4oqw.com/M17Hosts.txt`;
    - `www.pistar.uk/downloads/M17_Hosts.txt`;
    - `hostfiles.refcheck.radio/M17Hosts.txt`;
  - la semilla incluida (`Resources/M17Hosts.seed.txt`, 94 entradas) es la del m17d, cuyo origen documentado es Pi-Star (`M17_Hosts.txt`), capturado en KN4OQW/waypoint `6358a67`;
  - **pendiente**: confirmar las condiciones de uso de cada lista antes de cualquier distribución pública. Para uso personal se consultan a demanda y como máximo de forma manual.
- **Código copiado de HP6ELA Digital Voice Remote 0.4.0** (otra aplicación propia, misma autoría), con su SHA-256 en la cabecera de cada archivo: `TXAudio.swift`, `MicCapture.swift`, `AudioPlayer.swift`, `AudioDevices.swift`, `Scripts/build_app.sh`, `Scripts/make_icon.py` y el icono.

## 1 ter. Cambios de Native 0.4.0
- **Código propio nuevo** (`CDVDMR`, `DVDMR`, `DVCredentials`, vistas DMR): GPL-3.0-or-later, como el resto.
  - Las tablas DMR (bases de Golay y QR, polinomio RS, máscaras, colocación AMBE A/B/C) son **hechos del estándar ETSI TS 102 361-1**, implementados de nuevo.
  - Se contrastan con MMDVMHost en el laboratorio, pero no se copia su código en la app.
  - Fase F: la tabla de entrelazado IMBE de aire (`dv_vocoder.c`, `IMBE_AIR`) es el dato normativo de TIA-102.BABA; se verifica contra MMDVMHost (GPL-2.0-or-later, compatible con GPL-3.0-or-later) en 200/200 tramas. El núcleo P25 (`Sources/CDVP25`) y VW (`Sources/CDVYSF`) son código propio; los formatos se implementan desde la documentación y se contrastan en el laboratorio.
- **SHA-256:** implementación propia (FIPS 180-4) en `dmr_hb.c`. En macOS no se usa CommonCrypto para que el núcleo siga siendo C portable.
- **Datos de directorio M17:**
  - Fuente oficial `https://m17-project.github.io/hostfiles/` (repositorio M17-Project/hostfiles, `5f30051`): datos de **DVRef** bajo **CC BY 4.0**. La atribución «M17 Project / DVRef, CC BY 4.0» se muestra en Ajustes → Fuentes y figura en THIRD-PARTY-NOTICES.
  - Espejo de HP3ICC `http://datafiles.2ham.link:8888/downloads/` (mismo contenido): se usa con permiso de su operador, sin prioridad.
- **Servicios del sistema:** Security.framework (llavero) y ServiceManagement (SMAppService), ambos de macOS. No se incluyen en el paquete.

## 1 quáter. Cambios de Native 0.7.0 (fase G)
- `Sources/CDVIAX` (IAX2) y `Sources/DVAllStar` son código propio GPL-3.0-or-later, escrito desde RFC 5456 y ASL002. No se usó código de DroidStar ni de Asterisk.
- La red FCS es código propio en `Sources/CDVYSF`; YSFClients se consultó como especificación.
- Códec G.711 µ-law: norma ITU-T, sin patentes vigentes; implementación propia. No hay vocoders nuevos.
- Datos nuevos incluidos: `Resources/FCSHosts.seed.txt` (FCSRooms.txt de YSFClients, datos de xreflector.net, con su cabecera). El directorio AllStarLink (allmondb) se descarga en el equipo del usuario y no se incluye.

## 2. Componentes solo de laboratorio (no se distribuyen dentro de la app)

| Proyecto | Licencia | Uso |
|---|---|---|
| mrefd | GPL-3.0-or-later | reflector M17 local |
| libm17 | GPL-2.0-or-later | oráculo de direcciones/CRC |
| blip25-vocoder | MIT (aviso de patente propio sobre AMBE+2) | oráculo IMBE/AMBE+2 |
| MMDVMHost (AMBEFEC, Golay24128, Hamming) | GPL-2.0-or-later en esos archivos | oráculo FEC |
| nlohmann/json | MIT | compilar mrefd |
| HBLink3, DVReflectors, YSF/NXDN/P25Clients | GPL-3.0-or-later / GPL-2.0 / GPL-2.0-or-later | laboratorios de fases D–G |
| **ADN DMR Peer Server 2.7.1** (`156c925`) | GPL-3.0-or-later | servidor de laboratorio de la fase D y sonda `tools/hotspot_probe.py`; se clona en `Lab/.deps` en cada ejecución y no se incluye |
| MariaDB y mysqlclient | GPL-2.0 | base de datos del laboratorio ADN (del sistema, no se incluye) |
| MMDVMHost DMR (BPTC19696, DMRLC, DMREmbeddedData, DMRFullLC, DMRSlotType, QR1676, RS129, Golay2087, Hamming, CRC) | GPL-2.0-or-later | contraste bit a bit de la fase D (`Lab/dmr/xcheck_mmdvm.cpp`), compilado aparte en el laboratorio |
| MMDVMHost P25/IMBE (P25Audio, P25Network, AMBEFEC) | GPL-2.0-or-later en esos archivos | contraste bit a bit de la fase F (`Lab/p25/xcheck_p25.cpp`): parámetros IMBE de red, entrelazado IMBE de aire y registros 0x62–0x73/0x80; compilado aparte en el laboratorio |
| MMDVMHost `YSFPayload.cpp` | **GPL-2.0-only** | oráculo de las VCH YSF VW en `Lab/p25/xcheck_p25.cpp`; solo laboratorio, nunca se enlaza con la app (ver §3) |
| P25Clients (P25Gateway, P25Parrot) `9893f49d` | GPL-2.0-or-later | protocolo del reflector P25 (estudio) y P25Parrot oficial como reflector de laboratorio |
| DroidStar `647c148d` (`p25.cpp`) | GPL-3.0-or-later | segunda referencia de plantillas de registros P25 (extraídas en el laboratorio); su `imbe_vocoder/` sin licencia declarada no se usa |
| YSFClients `b709e418` (`YSFGateway/FCSNetwork.cpp`, `UDPSocket.cpp`, `Timer.cpp`) | GPL-2.0-or-later | fase G: contraste FCS (`Lab/fcs/xcheck_fcs.cpp`), compilado aparte en el laboratorio |
| AllStarLink app_rpt `5221e7e8` (configuraciones `configs/rpt`) | GPL-2.0-only | fase G: especificación del modo X; fragmentos de `iax.conf`/`extensions.conf` solo en `Lab/iax/conf` |
| Asterisk 20.6 (paquete del sistema) | GPL-2.0-only | fase G: par IAX2 de laboratorio (`Lab/iax`); la app no lo enlaza ni lo incluye |
| AllStarLink Standards (ASL002) `34be0335` | — | especificación de App Authentication |

Usar software GPL en un laboratorio local no es distribuirlo.

## 3. Licencia del conjunto
- La aplicación enlazará mbelib-neo, que es GPL-2.0-or-later. Por eso **la distribución de binarios a terceros exige GPL** para la obra combinada.
- Se propone **GPL-3.0-or-later**, por tres razones:
  - es compatible con mbelib-neo (GPL-2.0-or-later), con Codec 2 (LGPL-2.1) y con código GPL-3.0-or-later, como el de DroidStar o mrefd, si algún día se reutiliza;
  - permite mantener el núcleo C propio;
  - no necesita excepciones.
- **Decisión del operador (2026-12-08):** se adopta GPL-3.0-or-later. Uso experimental y personal; **no se autoriza todavía la distribución pública de binarios**.
- Archivos **GPL-2.0-only** (por ejemplo `MMDVMHost/YSFPayload.cpp`) **no pueden combinarse con GPL-3.0**. Por eso no se copian; los formatos se implementan desde la documentación y con código propio.
- Código **sin licencia declarada** (OP25 y DroidStar `imbe_vocoder/`, `md380_vocoder`) no se incorpora.
- pyM17 (AGPL-3.0-only) no se incorpora.
- El enlace dinámico no eliminaría las obligaciones de la GPL. No se usa ese argumento.

## 4. Escenarios de uso

| Escenario | Obligaciones |
|---|---|
| Uso personal en su Mac | Ninguna de distribución. La licencia de copyright no cubre las patentes: el riesgo de patentes no depende de distribuir. |
| Distribución pública del código fuente | Avisos de copyright y licencias (THIRD-PARTY-NOTICES.md, LICENSES/), SBOM. |
| Distribución de binarios (DMG) | Ofrecer el código fuente correspondiente completo: código propio, scripts de compilación y fuentes de Codec 2 y mbelib-neo en sus commits. |
| Distribución de firmware | No aplica: no se incorpora firmware. MD380 queda excluido. |
| Mac App Store | No recomendado: los términos de la App Store se consideran en general incompatibles con la GPL. Además, la app necesita salidas UDP arbitrarias y lleva el riesgo de patentes de AMBE. Distribución prevista: DMG firmado (y notarizado, si usted dispone de cuenta de desarrollador). |

## 5. Riesgos pendientes
1. **Patentes AMBE+2 (US 8,359,197 y su familia).**
   - Ni mbelib-neo ni blip25 afirman que exista una licencia, y blip25 declara expresamente que su AMBE+2 la lee.
   - Usar AMBE+2 en software tiene riesgo patentario hasta, al menos, la fecha proyectada de 2028-05-20.
   - En Panamá no se ha evaluado si la patente tiene equivalentes.
   - **Decisión del operador (2026-12-08):** la incertidumbre sobre US 8,359,197 B2 se mantiene documentada, sin asumir su aplicabilidad ni su inaplicabilidad en Panamá. Alternativa sin este riesgo: mantener DMR, NXDN y YSF DN por el VPS, que usa el mismo tipo de vocoder software y tiene la misma cuestión de fondo, o usar hardware DVSI.
2. **IMBE y AMBE 2400.**
   - Las patentes de la lista de mbelib-neo figuran como expiradas en la base de datos, sin verificar en el registro oficial.
   - Que una patente expire no se toma como autorización.
3. **TETRA dentro de mbelib-neo.** Las tablas tienen permiso de copia sin resolver.
   - Decisión 0.3.0: se enlaza `libmbe-neo.a` de forma estática y el enlazador solo incorpora los objetos referenciados; la app no usa TETRA, así que esos objetos (`tetra_acelp_*.c.o`) no entran. Comprobado en Linux (0 símbolos TETRA en los binarios de prueba) y **verificado en cada compilación** por `Scripts/audit-arm64.sh`, que falla si aparece alguno.
   - El código fuente de mbelib-neo, que se ofrecería junto a un binario, sí contiene esas tablas: sigue siendo un punto a resolver antes de cualquier distribución pública (que no está autorizada).
4. **Marcas.** AMBE, AMBE+2 e IMBE son marcas de DVSI; NXDN es de Icom y JVC KENWOOD. Se usan solo para identificar la interoperabilidad.
5. **Directorios de reflectores.** Hay que verificar las condiciones de uso de cada lista antes de integrarla (fase B en adelante).

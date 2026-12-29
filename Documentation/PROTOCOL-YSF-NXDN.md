# Informe técnico — YSF DN y NXDN autónomos (fase E, native-0.5.0)

Este informe describe cómo HP6ELA Digital Voice Native implementa YSF DN y NXDN, y en qué referencias se apoya. Los dos protocolos funcionan sin DVSwitch, YSFGateway, NXDNGateway, MMDVMHost, Docker ni el VPS.

El documento también deja constancia de qué está **verificado** y qué **no** lo está.

## Estado de aceptación

Criterios de la fase E:

| Criterio | YSF DN | NXDN |
|---|---|---|
| 1. Implementación completada | sí (DN: VD modo 2 y modo 1 en RX; VD modo 2 en TX) | sí (voz de grupo; datos no) |
| 2. Pruebas de laboratorio satisfactorias | sí, en Linux; en el M5 lo repite el comando único | sí, en Linux; en el M5 lo repite el comando único |
| 3. Compilación ARM64 satisfactoria | pendiente del M5 (Swift no se compila en el entorno de desarrollo) | pendiente del M5 |
| 4. Recepción real desde reflectores públicos | **pendiente** (prueba coordinada) | **pendiente** |
| 5. Transmisión real autorizada | **pendiente**: la inicia el operador | **pendiente** |
| 6. Interoperabilidad bidireccional confirmada | **pendiente** (HP3ICC / Chiriquí Link) | **pendiente** |

Ningún protocolo se declara plenamente validado solo por superar las pruebas locales.

## Referencias usadas

Todas las referencias están fijadas por commit; véase `SOURCES.md`.

- **MMDVMHost** `e7757d2b`:
  - YSF: `YSFFICH`, `YSFPayload`, `YSFConvolution`, `Golay24128`, `CRC`, `AMBEFEC`.
  - NXDN: `NXDNControl`, `NXDNAudio`, `NXDNLICH`, `NXDNSACCH`, `NXDNFACCH1`, `NXDNCRC`, `NXDNDefines`, `NXDNIcomNetwork`.
- **YSFClients** `b709e418`:
  - `YSFGateway`: sondeo cada 5 s, YSFU tres veces y DG-ID en el FICH.
  - `YSFParrot`: Parrot oficial del laboratorio.
- **NXDNClients** `4286c0a8`:
  - `NXDNGateway`: `NXDNNetwork` para NXDNP, NXDNU y NXDND con sus banderas; `Voice` para las tramas de cabecera, voz y terminador generadas en red.
  - `NXDNParrot`: Parrot oficial del laboratorio.
- **MMDVM_CM** `7328c9e9`: YSF2DMR (`ModeConv`, `YSFPayload`) para la conversión AMBE+2 ↔ VCH de YSF.
- **mbelib-neo** v2.6.15: el motor de vocoder existente (`dv_vocoder.c`). No se añade ni se recompila ninguna biblioteca.
- **P25Clients** `9893f49d`: consultado para la fase F; no se usa todavía.
- **HP3ICC/doker** (GitLab): el entorno de desarrollo no tiene acceso a gitlab.com y su página pública no muestra los scripts.
  - Las fuentes de directorios se tomaron de los propios repositorios de G4KLX (`YSFHostsUpdate.sh` y `NXDNHostsUpdate.sh`), de Pi-Star y de DVRef.

## YSF DN

**Tramas** (120 bytes):
- Sincronismo `D4 71 C9 63 4D`, FICH de 25 bytes y carga de 90 bytes (5 × 18).
- **FICH:**
  - 4 octetos de campos más CRC-CCITT invertido;
  - Golay(24,12) ×4;
  - convolucional K=5 r=1/2 sobre 100 bits;
  - entrelazado de dibits.
  - El **DG-ID** es el campo SQ: octeto 3, 7 bits (`CYSFFICH::setDGId/getDGId`).
- **Cabecera y terminador:** CSD1 (destino y origen) y CSD2 (bajada y subida), con blanqueo, CRC y convolucional.
- **VD modo 2** (DN): 5 × (DCH de 40 bits + VCH de 104 bits).
  - El DCH lleva el campo según FN.
  - El VCH lleva:
    - **a** (12 bits) y **b** (12 bits), triplicados;
    - los 3 bits altos de **c**, triplicados;
    - los 22 bits restantes de **c**;
    - un bit de relleno.
  - El VCH va blanqueado con 13 octetos y entrelazado 26×4.
  - **a/b/c son los 49 bits de información de AMBE+2**. El FEC de 72 bits equivalente es Golay24(a) | Golay23(b) ⊕ PRNG(a) | c. Es el formato FEC del motor (`dvv_decode_fec` / `dvv_encode`), así que se reutiliza sin duplicar código.
  - En recepción se decide por mayoría en cada triplete y se cuentan los tripletes corregidos.
- **VD modo 1:** VCH de 9 bytes con la disposición A/B/C de DMR. Solo recepción.
- **VW (FR, IMBE) y datos FR:** se cuentan como «no soportado» y no se decodifican (fase F). FCS: fase G.

**Red** (como YSFGateway):
- `YSFP` + indicativo (14 B): sondeo al enlazar (cada 1 s, 10 intentos) y luego cada 5 s. La respuesta `YSFP` + nombre establece el enlace.
- Sin respuesta en 30 s → enlace perdido. Siguen espera creciente (2→60 s, ±20 %) y reenlace. **La reconexión nunca transmite.**
- `YSFU` ×3 al desconectar.
- `YSFD` (155 B): pasarela, origen, destino («ALL»), contador de 7 bits con bit de fin, y trama.
- `YSFS`, `YSFI` y `YSFO` se ignoran.

**Recepción** (`ysfv_rx`):
- **Contador de 7 bits:**
  - hueco de 1–3 → ocultación (5 tramas por paquete);
  - repetido o anterior → descartado y contado.
- **Llamada nueva:** con cabecera, con otro origen o tras inactividad.
- **Fin:** terminador, bit de fin o 1,5 s de silencio.
- **Ventana de 1 s tras el fin:** absorbe copias y paquetes atrasados de la llamada cerrada. Así se evitan las «llamadas fantasma», un defecto hallado con el YSFParrot oficial y corregido.
- Un terminador suelto no abre una llamada.

**Transmisión** (`ysfv_tx`), con los valores por defecto de YSF2DMR para DN (CS=2, CM=0, FT=6, DT=2):
- cabecera;
- un paquete de comunicaciones cada 5 tramas de 20 ms, con FN = 0..6 cíclico (DCH: destino `**********`, origen, campos vacíos);
- terminador con el bit de fin.

**DG-ID:**
- **TX:** 00–99, por defecto 00. Se guarda por reflector.
  - Cambiarlo termina la TX en curso. No hace falta reconectar.
- **RX:** el reflector entrega todo.
  - El «DG-ID de RX» es un silenciador local: 00 = abierto; 01–99 = solo ese DG-ID, como un equipo Yaesu.
  - No es un talkgroup y la red no filtra por él.
- El DG-ID recibido se muestra.

## NXDN

**Red del reflector** (como NXDNGateway, `NXDNNetwork.cpp`):
- `NXDNP` + indicativo(10) + TG(16, BE): 17 B, al iniciar y cada 5 s. El reflector (y NXDNParrot) responde con el mismo sondeo.
- **Enlazado** al recibir NXDNP o NXDND. Sin respuesta en 30 s → espera y reenlace sin TX.
- `NXDNU` ×3 al salir.
- `NXDND` (43 B): origen(16), destino(16), banderas (0x01 grupo, 0x02 datos, 0x04 cabecera, 0x08 terminador) y trama de 33 bytes.
- Solo se aceptan **llamadas de grupo al TG enlazado**, igual que NXDNGateway.

**Trama de red** (33 B): la red transporta la capa 3 **sin la codificación de radio** (sin convolucional, entrelazado ni aleatorizado).
- **[0] LICH:** RFCT, USC, opción de robo, dirección y paridad de `CNXDNLICH::getParity`.
- **[1..4] SACCH:**
  - estructura y RAN;
  - 18 bits del mensaje;
  - CRC6.
  - En superbloque, las 4 partes forman el VCALL de 72 bits (posición 3, 2, 1, 0).
- **[5..18] y [19..32]:** dos mitades. Cada una es:
  - un FACCH1 (capa 3 de 80 bits + CRC12; la cabecera y el terminador repiten el mismo FACCH1 en ambas mitades), o
  - dos tramas AMBE+2 de 49 bits sin FEC (98 bits).

**Vocoder:**
- Los 49 bits de red son exactamente los **parámetros de mbelib-neo** (a12|b12|c25, MSB primero). Se decodifican con `dvv_decode_params` y se codifican con `dvv_encode(…, params, …)`.
- Esto se **verificó bit a bit** contra `CNXDNAudio` de MMDVMHost: el FEC que MMDVMHost construye a partir de nuestros parámetros coincide con el FEC de nuestro motor, campo a campo (Golay24, Golay23 ⊕ PRNG y c25).
- No se asume que el formato AMBE+2 de DMR, YSF y NXDN sea intercambiable: cada uno tiene su propia disposición, comprobada por separado:
  - DMR: ráfagas entrelazadas con FEC;
  - YSF: VCH triplicado y blanqueado;
  - NXDN: parámetros sin FEC en red.

**Llamadas:**
- **TX:**
  - cabecera VCALL de grupo, idéntica bit a bit a `Voice::createHeader` de NXDNGateway;
  - voz en superbloque (LICH 0xAE, estructura C1/81/41/01 con RAN 1, VCALL en el SACCH);
  - terminador TX_REL.
- **RX:**
  - nombres en origen y destino;
  - mitades robadas por FACCH1 → ocultación (se mantiene la cadencia);
  - continuidad por la posición del superbloque:
    - posición repetida → duplicado;
    - salto de 1–2 → paquetes perdidos;
  - NXDN no tiene número de secuencia: un paquete atrasado no se distingue de una pérdida múltiple. Es una limitación del protocolo, documentada.
- El indicativo del ID de origen se resuelve con la base local de RadioID. Un ID no registrado se muestra como número.

**Identificación:**
- NXDN ID inicial: 12345, configurable de 1 a 65519.
- TG: el del reflector. Por defecto, 7144 (Chiriquí Link).

## Directorios (verificados el 2026-12-10)

| Fuente | Estado | Uso |
|---|---|---|
| Pi-Star `https://www.pistar.uk/downloads/YSF_Hosts.txt` y `NXDN_Hosts.txt` | HTTPS, se generan cada hora a partir de la API de DVRef (CC-BY-4.0) | Fuente principal |
| DVRef API `https://dvref.com/api/v2/{ysf,nxdn}/reflectors/` | Anónima con User-Agent, indicativo y contacto; una consulta cada 6 h por IP (429 + Retry-After) | Opcional: se activa con un contacto en Ajustes |
| HP3ICC `http://datafiles.ddns.net:8888/` y el espejo `http://datafiles.2ham.link:8888/downloads/` | **No respondieron** desde el entorno de desarrollo (navegador ni proxy) | La app lee el índice, elige el archivo del protocolo por patrón y lo valida. No se fijó ningún nombre de archivo |
| `hostfiles.refcheck.radio` (antigua fuente de YSFGateway y NXDNGateway) | Exige token y **cierra el 1 de enero de 2027** | No se usa |

Datos de Chiriquí Link y de los favoritos sugeridos, comprobados en los listados de Pi-Star:

| Destino | Designador | Dirección |
|---|---|---|
| YSF Chiriquí Link | 24542 `PA-Chiriqui-Link` | 190.140.37.105:42000 |
| YSF ARCA | 09140 `XX-ARCA` | 47.156.49.62:42000 |
| YSF SOMOS LATINOS | 31113 `US-SOMOSLATINOS` | 66.168.193.157:42080 |
| NXDN Chiriquí Link | TG 7144 | nxdn-hp3.2ham.link:41400 |
| P25 Chiriquí Link | 7144 | p25-hp3.2ham.link:41000 (fase F) |
| D-STAR | **DCS744** | 190.140.37.105, módulo A (fase G) |
| M17 Chiriquí Link | M17-HP3 | m17-hp3.2ham.link:17000 |

Los favoritos sugeridos **no se conectan ni transmiten solos**. Chiriquí Link no es un Parrot.

## Validación realizada

Entorno Linux de desarrollo, 2026-12-10. Las cifras exactas están en `TEST-RESULTS.md`.

- **YSF:**
  - `xcheck_ysf`: 113 901 comparaciones contra MMDVMHost y YSF2DMR, 0 fallos, con DG-ID 00–99 en cabecera, comunicaciones y terminador.
  - El control negativo falla como debe.
- **NXDN:**
  - `xcheck_nxdn`: 283 780 comparaciones contra MMDVMHost (CRC6, CRC12, LICH ×256, CNXDNAudio) y NXDNGateway (Voice, NXDNNetwork), 0 fallos.
  - El control negativo falla como debe.
- **Pruebas en C con ASan/UBSan:**
  - `test_ysf`: 10 097 comprobaciones.
  - `test_nxdn`: 30 059 comprobaciones.
  - Incluyen pérdidas, duplicados, terminadores repetidos, inactividad, cambio de origen, máquina de enlace y 20 000–30 000 datagramas aleatorios.
- **Parrot oficiales** (YSFParrot y NXDNParrot de G4KLX, en 127.0.0.1):
  - TX bloqueada sin habilitar: 0 paquetes y sin eco.
  - Eco **idéntico bit a bit** a la referencia local con voz humana y sintética.
  - Pérdidas, duplicados y reordenamiento.
  - Caída y reenlace automático sin TX.
- **XCTest** (en el M5): sesiones YSF y NXDN contra reflectores en memoria, directorios y RadioID.

No hay comparación de RF ni BER (no aplica a la red), ni prueba contra reflectores públicos (pendiente del operador).

## Fase F (native-0.6.0): P25 y YSF VW

### P25 (protocolo P25Gateway/P25Reflector)
- **Enlace:** sondeo `0xF0` + indicativo de 10 caracteres (mayúsculas, relleno con espacios), tres al enlazar y uno cada 5 s; el reflector lo devuelve. Solo el eco de nuestro propio sondeo (o voz entrante) enlaza. Al salir, `0xF1` + indicativo tres veces. Reconexión con retroceso de 2 a 60 s; enlace perdido a los 30 s sin respuesta.
- **Voz:** superbloque de 18 registros, LDU1 `0x62–0x6A` y LDU2 `0x6B–0x73`, de longitudes 22, 14, 17×6, 16 (y lo mismo en LDU2); fin de transmisión `0x80` (17 bytes). Cada registro lleva 11 bytes de IMBE: los 88 bits de parámetros u0…u7 sin blanqueo, idénticos a los de `DVV_IMBE4400`. Campos: `0x64` LCF/MFId, `0x65` TG (24 bits), `0x66` ID de origen, `0x6D–0x6F` MI, `0x70` ALGID (`0x80` = en claro) y KID; `0x6A`/`0x73` LSD.
- **RX:** pérdidas y duplicados por posición en el superbloque (hasta 9 tramas ocultadas), llamadas cifradas contadas y silenciadas, fin por `0x80` o por silencio de 1,5 s.
- **TX:** llamadas de grupo en claro al TG enlazado con el ID de origen configurado (DMR ID por defecto), siempre iniciadas por el PTT del operador.
- **Aire:** `dvv_imbe_fec_to_air`/`dvv_imbe_air_to_fec` aplican el entrelazado IMBE de TIA-102.BABA (solo para contraste y VW; la red P25 no lo usa).
- **Verificación:** parámetros IMBE 200/200 frente a MMDVMHost `CP25Audio`; `Lab/p25/xcheck_p25.cpp` 5002/5002 comparaciones (registros frente a plantillas de MMDVMHost y DroidStar, entrelazado de aire y VCH VW) con control negativo detectado; P25Parrot oficial con eco idéntico, degradación (pérdidas/duplicados) y reconexión.

### YSF VW (voz FR)
- **Formato:** FICH DT=3; cinco VCH de 18 bytes en los desplazamientos 0, 18, 36, 54 y 72 de la carga, cada una con una trama IMBE de 144 bits (entrelazado IMBE y blanqueo P25). En la trama FN=0/FT=1 solo las VCH 3 y 4 llevan voz.
- **RX:** detección automática DN/VW por el DT del FICH, con un decodificador IMBE propio de la llamada; los datos FR se siguen contando como «no soportado».
- **TX:** selector DN/VW; en VW, cabecera y terminador con FICH DT=3 y CSD, tramas de comunicación con FT=6 y cinco VCH, sin DCH.
- **Verificación:** VCH frente a MMDVMHost `CYSFPayload` (solo laboratorio, GPL-2.0-only no enlazado), YSFParrot oficial con eco idéntico (voz sintética y humana), degradación y reconexión.

**No verificado todavía:** interoperabilidad real P25 y VW en reflectores públicos (la primera TX la inicia el operador) y la compilación de 0.6.0 en el M5.

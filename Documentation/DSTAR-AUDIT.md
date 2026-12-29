# D-STAR autónomo — auditoría, diseño y matriz de interoperabilidad (fase I, native-0.9.0-rc1)

Este documento recoge el estado de D-STAR en native-0.9.0-rc1, que funciona sin DVSwitch, VPS, VPN, Analog_Bridge, servidor AMBE externo, Docker, Rosetta ni hardware AMBE.

## 1. Auditoría previa

### 1.1 Fuentes consultadas

Se consultaron como referencia; no hay código copiado literalmente.

| Fuente | Commit fijado | Licencia | Uso |
|---|---|---|---|
| ircDDBGateway (g4klx) | f5ab9f7 | GPL-2.0-or-later | Formatos de DExtra, DPlus y DCS; temporización; CRC; datos lentos; registro DPlus (`CDPlusAuthenticator`); tramas AMBE de un chip DVSI (`Data/*.ambe`) |
| xlxd (LX3JL) | 5428e412f15df6c4a3d6504069d94526f66ccd42 | GPL-3.0-or-later | Reflector real del laboratorio; comportamiento de enrutamiento |
| MMDVMHost (g4klx) | e7757d2bc825287318c8ca51f6039ba92f21fc08 | GPL-2.0-or-later | Contraste independiente de CRC y datos lentos (`CDStarSlowData`); base de 48 bits protegidos para el BER |
| mbelib-neo (ya presente) | el del árbol 0.8.1, sin recompilar | ISC/GPL (ver THIRD-PARTY-NOTICES) | AMBE 3600x2400 de D-STAR (`mbe_decodeDStarDVData`) a través de `dv_vocoder` (DVV_DSTAR_2400) |
| ARRL «D-STAR System» (JARL) | — | documento | Cabecera de radio, CRC-16/X-25, aleatorización de los datos lentos |

blip25-vocoder no cubre D-STAR.

La licencia del proyecto (GPL-3.0-or-later) es compatible con GPL-2.0-or-later y con GPL-3.0-or-later.

### 1.2 AMBE de D-STAR frente a AMBE+2 de DMR

- **D-STAR** usa AMBE 3600x2400:
  - 72 bits por trama: 48 de voz y 24 de FEC (Golay);
  - aleatorización y entrelazado propios.
- **DMR, YSF DN y NXDN** usan AMBE+2 3600x2450, con otro cuantificador y otro formato.

El código de D-STAR llama solo a DVV_DSTAR_2400 y a `dvv_dstar_dv_to_fec`/`dvv_dstar_fec_to_dv`. No reutiliza ninguna ruta AMBE+2.

### 1.3 Compatibilidad del vocoder (verificación independiente)

Se verificó con `Lab/dstar/ambe_oracle.c` sobre 7217 tramas reales de un chip DVSI (en_US, en_GB y TIME_en_US de ircDDBGateway).

**Decodificación**
- 0 errores de FEC.
- Todas las palabras indexadas superan −30 dBFS.
- Contraste de nivel entre palabras y silencios (mediana): correcto.
- Control negativo con datos alterados: casi todas las tramas quedan rotas, como se espera.

**Codificación** (nuestro codificador comparado con los códigos del chip para el mismo audio decodificado)

| Parámetro | Coincidencia |
|---|---|
| Tono (±2) | 97–98 % |
| Sonoridad | 91–95 % |
| Ganancia | 84–91 % |

**Conclusión:** el vocoder existente es compatible y se reutiliza sin cambios.

**Límite:** el eco local no cuenta como prueba de compatibilidad. La validación con radios reales queda para el operador (sección 4).

### 1.4 Formatos, protocolos y registro

**Cabecera de radio**
- 41 bytes: banderas, RPT2, RPT1, UR, MY, sufijo y CRC-16/X-25 (primero el byte bajo).
- Se verificó con 2000/2000 casos contra MMDVMHost.

**Datos lentos**
- La trama 0 lleva la sincronía 55 2D 16. Las tramas 1–20 se aleatorizan con 70 4F 93.
- Tipos de bloque: texto 0x40–0x43, cabecera 0x5n, GPS 0x30, silenciador 0xC0, relleno 0x66.
- Se verificó en ambos sentidos contra MMDVMHost (2000/2000).

**Protocolos**

| | DExtra (XRF) | DPlus (REF) | DCS |
|---|---|---|---|
| Puerto UDP | 30001 | 20001 | 30051 |
| Enlace | 11 bytes, respuesta ACK/NAK | conexión 05 00 18 00 01 + inicio de sesión de 28 bytes, respuesta OKRW/BUSY | 519 bytes, respuesta ACK/NAK |
| Keepalive | 9 bytes, cada 10 s | 03 60 00, cada 1 s | 17 bytes, cada 5 s |
| Inactividad | 60 s | 30 s | 60 s |
| Voz | DSVT: cabecera de 56 bytes + voz de 27 | DSVT con prefijo de longitud: 58/29/32 | 100 bytes, con la cabecera sin CRC en cada paquete y un texto de 20 caracteres |
| Registro | no | solo REF: TCP a auth.dstargateway.org:20001, petición de 56 bytes con el indicativo, **sin contraseña** | no |

Comportamiento común:
- 3 intentos de enlace separados 2 s.
- Reintento con espera creciente de 5 a 60 s, con dispersión aleatoria.
- Un rechazo (NAK o BUSY) no se reintenta.

**XLX** admite los tres protocolos. Se elige en el directorio de cada uno.

**Requisito de red:** un reflector REF solo acepta indicativos registrados en el sistema D-STAR (US Trust/ircDDB). La aplicación no puede comprobar ese registro; solo lo puede confirmar el reflector con OKRW o BUSY.

## 2. Diseño

| Capa | Contenido |
|---|---|
| `Sources/CDVDSTAR` (C11) | `dstar.c`: cabecera, CRC, datos lentos y paquetes. `dstar_voice.c`: RX con detección de pérdidas, duplicados, desorden, entrada tardía y cabecera recuperada de los datos lentos; TX con temporización de 20 ms; enlace `dsl` con su máquina de estados. Sin E/S ni hilos. |
| `Sources/DVDSTAR` (Swift) | `DStarSession` (ReflectorVoiceSession, como P25Session); `DPlusAuthenticator` (TCP, tiempo límite de 15 s); `DStarLoopbackReflector` para XCTest. |
| `DVDirectory` | Directorios `.dextra`, `.dplus` y `.dcs` (con XLX). Fuentes: Pi-Star por HTTPS y el espejo HP3ICC por HTTP, dentro de la excepción ATS que ya existía (no se añade ninguna). Se conserva la última copia válida, la protección de destinos verificados, las entradas manuales y las fechas, igual que en M17 0.8.1. |
| App | Modo D-STAR con protocolo, módulo del reflector, módulo propio (RPT1), sufijo, mensaje y registro DPlus. El panel de recepción muestra MYCALL, URCALL, RPT1, RPT2, texto, GPS y entrada tardía. Last Heard registra el origen, el destino (RPT2), el módulo y el texto. Diagnóstico copiable. |

**Seguridad de la transmisión**
- TX desactivada por defecto (solo recepción).
- Sin TX mientras se recibe.
- Ninguna TX automática al arrancar, compilar o probar.
- Temporizador de TX (TOT) configurable.
- Al cortar por TOT hay que soltar el PTT antes de volver a transmitir.
- La barra espaciadora funciona como PTT y no actúa mientras se escribe en un campo de texto.

**Métricas**

| Métrica | Origen |
|---|---|
| Pérdidas, duplicados y paquetes tardíos | Número de secuencia |
| Tramas ocultadas | Contador de ocultación |
| Fluctuación (jitter) y niveles | Medidos en la recepción |
| BER | Estimado con los errores de FEC corregidos sobre 48 bits protegidos por trama |

RTT y RSSI se muestran como «N/D» porque el protocolo no los transporta. No se inventa ninguna métrica.

**Sin puentes** entre protocolos ni entre modos.

## 3. Pruebas automatizadas

| Prueba | Alcance | Resultado |
|---|---|---|
| `Tests/CTests/test_dstar.c` (ASan/UBSan, -Werror) | CRC, cabecera, datos lentos con datos alterados, serialización de los tres protocolos, enlace, keepalive, reconexión, rechazo, pérdidas, duplicados y desorden, terminador, entrada tardía, protección de TX, registro DPlus | 2528/0 (Linux, gcc) |
| `Lab/dstar/ambe_oracle.c` | Vocoder frente a tramas del chip DVSI, con control negativo | OK |
| `Lab/dstar/xcheck_mmdvm.cpp` | CRC y datos lentos frente a MMDVMHost | 4/0 (2000 casos cada uno) |
| `Lab/dstar/xlxd_lab.c` + `run_xlxd_lab.sh` | xlxd real: los tres protocolos, AMBE idéntico byte a byte en las seis direcciones, texto, aislamiento de módulo, NAK por lista negra, keepalive de 65 s, desenlace | 38 OK |
| `PhaseITests.swift` (XCTest) | `DStarSession` con reflector simulado (DExtra, DPlus y DCS), rechazo, TX bloqueada durante RX, registro DPlus inyectado, analizador del registro, directorios Pi-Star, capacidades RX | 12/12 en el M5 |

## 4. Matriz de interoperabilidad D-STAR

Estados posibles: Implementado · Validado en laboratorio · Validado en recepción real · Validado en transmisión real · Pendiente.

| Función | DExtra / XRF | DPlus / REF | DCS | XLX (vía los tres) |
|---|---|---|---|---|
| Enlace, keepalive, desenlace | Validado en laboratorio (xlxd) | Validado en laboratorio (xlxd; REF real pendiente) | Validado en laboratorio (xlxd) | Validado en laboratorio (xlxd) |
| Registro DPlus | — | Implementado (petición y analizador probados; servidor real pendiente) | — | no requerido |
| RX de voz y cabecera | Validado en laboratorio | Validado en laboratorio | Validado en laboratorio | Validado en laboratorio |
| TX de voz y cabecera | Validado en laboratorio | Validado en laboratorio | Validado en laboratorio | Validado en laboratorio |
| Datos lentos (texto, cabecera) | Validado en laboratorio (MMDVMHost, xlxd) | ídem | ídem | ídem |
| Vocoder AMBE 2400 | Decodificación validada con tramas DVSI; codificación cercana al chip (1.3) | ídem | ídem | ídem |
| Recepción real | Pendiente | Pendiente | Pendiente | Pendiente |
| Transmisión real | Pendiente | Pendiente | Pendiente | Pendiente |

**Pruebas reales que debe hacer el operador** (manuales; nada transmite solo)
1. **Recepción:** enlazar con un XRF, un DCS y un XLX con tráfico. Comprobar el audio, MYCALL/RPT2, el texto y que la llamada aparece en Last Heard.
2. **Transmisión:** usar un servicio de eco o un módulo de pruebas autorizado (por ejemplo el módulo E de eco de un XLX que lo ofrezca). Confirmar que la voz llega inteligible y que otra estación la recibe (radio D-STAR o un segundo cliente).
3. **DPlus a REF:** requiere el indicativo registrado. Comprobar «registrado» en el diagnóstico y la respuesta OKRW.

0.9.0 no se declarará estable hasta que el operador confirme estas pruebas.

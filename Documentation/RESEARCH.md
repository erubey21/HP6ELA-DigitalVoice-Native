# Investigación técnica — fase A (2026-12-08)

Commits y licencias: SOURCES.md. Pruebas y su entorno: TEST-RESULTS.md. Este documento distingue:

- **documentado**: lo dice la fuente;
- **compilado**: construido aquí;
- **validado localmente**: probado aquí con la propia biblioteca;
- **interoperabilidad comprobada**: contrastado con una implementación independiente.

Todo lo ejecutado en esta fase se hizo en Linux x86_64, no en el M5.

## 1. mbelib-neo como motor de vocoders nativo

### 1.1 Versión
La última etiqueta y publicación es **v2.6.15** (2026-12-03). La 2.0.0 citada en el encargo es antigua. La rama principal solo añade cambios de CI de publicación posteriores a 2.6.15.

### 1.2 API pública real
Cabecera `include/mbelib-neo/mbelib.h`. Hay un contexto de codificador por flujo, creado y liberado por el llamador (`mbe_*EncoderAlloc/Reset/Free`).

| Vocoder | Codificación (160 muestras, 20 ms, 8 kHz) | Bits de parámetros | Trama con FEC | Empaquetado extra |
|---|---|---|---|---|
| AMBE 2400 (D-STAR) | `mbe_encodeAmbe2400Parms[Short]` | `ambe_d[49]` (bit 24 de reserva) | `mbe_encodeAmbe3600x2400Frame` → `ambe_fr[4][24]` (72 bits) | `mbe_encodeDStarDVData` → 9 bytes DV en orden de aire |
| AMBE+2 2450 (DMR, NXDN, YSF DN) | `mbe_encodeAmbe2450Parms[Short]` (devuelve VOICE o TONE) | `ambe_d[49]` | `mbe_encodeAmbe3600x2450Frame` → 72 bits (Golay 24/23 + modulación de C1) | ninguno: el entrelazado de cada protocolo es aparte |
| IMBE 4400 (P25, YSF VW) | `mbe_encodeImbe4400Parms[Short]` | `imbe_d[88]` | `mbe_encodeImbe7200x4400Frame` → `imbe_fr[8][23]` (144 bits) | ninguno |

- La decodificación usa `mbe_process*Frame[f]`, `mbe_process*Data[f]` y variantes con decisión blanda.
- El estado del decodificador son los `mbe_parms` del llamador (cur, prev, prev_enhanced), uno por flujo.
- Los parámetros van con un retardo de unos 10 ms. Hace falta una trama final de ceros para vaciar el codificador.

### 1.3 Avisos de la propia biblioteca que condicionan el diseño
- La cabecera del codificador D-STAR dice, literalmente, «on-air interoperability has not been verified».
- El README dice que los codificadores de trama reproducen bit a bit las tramas P25 y rate-33 de DVSI a partir de los bits de parámetros, pero que la interoperabilidad en el aire no está verificada.
- El README mide los tres codificadores contra las codificaciones de DVSI de los vectores de validación, decodificadas con mbelib-neo:
  - nivel dentro de 0,1 dB en AMBE+2 y D-STAR, y de 0,2 dB en IMBE;
  - distancia log-espectral 4,5–4,7 dB frente a 4,7–4,9 dB de DVSI;
  - la misma decisión de sonoridad en el 82–89 % de las bandas.
- Los vectores de DVSI no se redistribuyen; por eso esas cifras no se pueden reproducir aquí.
- Las tramas sin bandas sonoras usan códigos de tono fijos: b0 123 en D-STAR, 119 en AMBE+2 y 127 en IMBE. Su lectura en hardware DVSI no está medida para P25 ni para D-STAR con b0 123.

### 1.4 Legal (detalle en LEGAL-DEPENDENCIES.md)
- La licencia es GPL-2.0-or-later.
- `legal/patents.md` conserva AMBE+2 «habilitado» y señala la patente US 8,359,197 como «Active» hasta el 2028-05-20 según la base de datos. Lo hace sin opinión de no infracción ni exención.
- Las tablas TETRA tienen permiso de copia sin resolver (`NOASSERTION`). No afectan a los vocoders que usaremos, pero forman parte de la biblioteca compilada. Se compila tal cual; queda pendiente evaluar si TETRA puede excluirse.

### 1.5 Compilación y pruebas (aquí)
- v2.6.15 se compiló con su preset `dev-release`:
  - pffft-neo se fijó por su commit mediante `FETCHCONTENT_SOURCE_DIR`, porque el proxy bloquea codeload;
  - 0 advertencias;
  - **59/59 pruebas** superadas (2 omitidas por arquitectura).
- El CI del proyecto incluye `macos-latest` (ARM64 en GitHub) y NEON vía pffft-neo.
- **ARM64 y NEON no se ejecutaron aquí.**

### 1.6 Pruebas propias de ida y vuelta e interoperabilidad
Ver TEST-RESULTS.md §2.

- **AMBE+2 e IMBE**: interoperabilidad comprobada a nivel de bits de parámetros y de FEC frente a blip25-vocoder (Rust, MIT, autor e implementación independientes).
  - Hay cruce en ambos sentidos con calidad igual a la de cada biblioteca consigo misma.
  - Hay un control negativo: con el orden de bits erróneo, la voz queda destruida.
  - Los vectores de código FEC son idénticos en el 100 % de las tramas.
- **AMBE 2400 D-STAR**:
  - La capa de trama DV (Golay, entrelazado y aleatorizador) es interoperable frente a `AMBEFEC::regenerateDStar` de MMDVMHost: 0 errores en el 100 % de las tramas y corrección coherente al inyectar errores.
  - **No hay aquí un oráculo independiente del vocoder D-STAR.** blip25 no implementa D-STAR, y mbelib es el antecesor de mbelib-neo.
  - La calidad acústica D-STAR solo está validada localmente.

### 1.7 Conclusión sobre mbelib-neo
Es viable como motor nativo para los seis casos, en este orden de confianza:

1. AMBE+2 2450 (DMR, YSF DN, NXDN) e IMBE 4400 (P25, YSF VW): vocoder y FEC contrastados con un oráculo independiente. Falta el entrelazado propio de cada protocolo, que se valida en sus fases.
2. AMBE 2400 D-STAR: formato de trama contrastado; vocoder sin contraste independiente.

Para declararlo interoperable hace falta una de estas tres vías:

- decodificación en el VPS (Analog_Bridge con su vocoder, sin modificar nada y en una prueba aislada, con su autorización);
- un reflector de laboratorio con un cliente D-STAR independiente;
- hardware DVSI opcional.

## 2. Codec 2 y M17

### 2.1 Codec 2
- Se usa la etiqueta 1.2.0 (2023-07-20), la última publicada.
- Formato comprobado por la biblioteca en tiempo de ejecución (`codec2_samples_per_frame` y `codec2_bytes_per_frame`):

  | Modo | Muestras por trama | Bytes por trama |
  |---|---|---|
  | 3200 | 160 (20 ms) | 8 |
  | 1600 | 320 (40 ms) | 8 |

- Hay un estado de codificador y otro de decodificador por flujo (`codec2_create`).
- La carga útil M17 es de 16 bytes por trama de 40 ms:
  - en 3200, dos tramas Codec 2;
  - en 1600, una trama de 8 bytes más 8 bytes de datos.

### 2.2 M17 por radio frente a M17 por IP
- `M17_spec` 9ae2874 trata el aire: LSF, LICH, FEC convolucional y sincronización.
- Su historial (v1.5.0, 11-feb-2025) dice que se **retiró el capítulo de red IP**.
- Los paquetes IP del reflector están hoy documentados en `mrefd/Packet-Description.md` y en su código. El cliente IP no usa la FEC de radio.

### 2.3 Paquetes IP (mrefd 1.1.6)

| Paquete | Formato |
|---|---|
| `CONN` / `LSTN` | 11 B: magia, dirección de 6 B y módulo A–Z |
| `ACKN` / `NACK` | 4 B |
| `PING` / `PONG` | 10 B; el reflector los envía cada ~3 s; 30 s sin ellos indica caída |
| `DISC` | 10 B; el acuse es de 4 B |
| `M17 ` (flujo) | 54 B: magia, SID 2 B, DST 6, SRC 6, TYPE 2, META 14, FN 2, carga 16, CRC 2 sobre los 52 primeros |
| `M17P` (paquetes) | 38–859 B |

Además:
- El documento de mrefd se titula «TCP packets», pero el transporte es UDP: `udpsocket.cpp`, puerto 17000.
- mrefd valida los indicativos con expresiones regulares. Las de `CONN` y `LSTN` son distintas (`protocol.cpp:45-47`).
- `#PARROT` como DST activa el eco, de hasta 20 s.

### 2.4 Variantes de TYPE
1. La especificación (9ae2874) define:
   - bit 0: P/S;
   - bits 1–2: datos;
   - bits 3–4: cifrado;
   - bits 5–6: subtipo;
   - bits 7–10: CAN;
   - bit 11: firmado.
2. mrefd reconoce además un TYPE «V3», cuya carga útil va en el nibble alto (`frametype.cpp`).
3. mrefd **solo acepta un flujo de cliente si el bit 0 del byte bajo vale 1** (`protocol.cpp`, `GetClient`).

Decisión:
- el cliente transmite el diseño de la especificación: `0x0005` en 3200 y `0x0007` en 1600;
- en recepción interpreta ambos diseños;
- trata cualquier cifrado como no reproducible.

Observaciones sobre mrefd, sin efecto en el cliente:
- su código de «firmado» compara `t & 0x10000` sobre 16 bits, una condición que nunca se cumple;
- sus casos de cifrado AES no son alcanzables con la máscara de 2 bits.

### 2.5 Direcciones
- Base 40 con el alfabeto `" A-Z0-9-/."`.
- Hay un rango `#` (40^9 … 40^9+40^8−1) y la difusión `@ALL` = `0xFFFFFFFFFFFF`.
- La implementación propia coincide con libm17 en 200 000 casos aleatorios (codificación, decodificación y CRC).

### 2.6 Lo aprendido de m17d, sin trasladar sus limitaciones
- Se conservan el uso de LSTN para solo escucha, la tolerancia de keepalive y la secuencia CONN → TX → final.
- El núcleo nuevo es C sin E/S, con reloj inyectado. No depende de Python ni de procesos auxiliares.

## 3. DroidStar (referencia de conectividad)

- Todos los archivos pedidos existen en `647c148`: dmr.cpp, ysf.cpp, nxdn.cpp, p25.cpp, ref.cpp, xrf.cpp, dcs.cpp, m17.cpp, mode.cpp y vocoder_plugin.h.
- Los nombres de archivo de los vocoders confirman los formatos:
  - `vocoder_plugin.h` define `encode_2400x1200` y `encode_2450x1150`, que devuelven **72 bits con FEC**, y `encode_2450`, que devuelve **49 bits**;
  - DMR usa 72 bits (`dmr.cpp:595`);
  - NXDN usa 49 bits con `dvsi_interleave[49]` (`nxdn.cpp:24,183`);
  - YSF DN usa 49 bits con `dvsi_interleave` más el FEC y el blanqueo propios de YSF (`ysf.cpp:39,655`);
  - YSF VW usa IMBE 4400 con `IMBE_INTERLEAVE` y blanqueo en 144 bits (`ysf.cpp:30,944`);
  - P25 usa IMBE (`p25.cpp:259`);
  - D-STAR usa 72 bits (`ref.cpp:534`).
- Por tanto, **la trama DMR no sirve para NXDN ni para YSF**: comparten los 49 bits y su FEC difiere.
- Diferencia YSF/FCS: en DroidStar la trama YSF lleva cabecera `YSFD` y mide 155 B, y la de FCS mide 130 B (`ysf.cpp:179,799`). Los detalles de sondeo y desconexión de FCS se estudiarán en la fase G.
- DMR (Homebrew): DroidStar maneja `RPTACK`, `MSTPONG` (11 B), `MSTNAK` y `MSTCL` (reconexión) y `DMRD`, con PING cada 5 s (`dmr.cpp:103-356`). El detalle RPTL/RPTK/RPTC se documentará contra HBLink3 y MMDVMHost en la fase D.
- AMBE en DroidStar:
  - se obtiene de hardware USB (`serialambe.cpp`) o de un complemento de vocoder (`vocoder_plugin.h`), por ejemplo md380;
  - su `mbe/` es mbelib (ISC) y solo decodifica;
  - su `imbe_vocoder/` (OP25, Pavel Yazev 2009) no declara licencia.
- Licencias: GPL-3.0-or-later por archivo y ningún LICENSE en la raíz. Este proyecto no copia código de DroidStar; lo usa como referencia de formatos.

## 4. DMR y ADN Systems (preliminar)
- No se pudo leer la documentación de ADN (la página se genera con JavaScript).
- Pendiente para la fase D, ante los administradores:
  - si se admite un cliente Homebrew propio;
  - un ESSID distinto del 03 del VPS;
  - las reglas de 9990 (parrot);
  - la autenticación vigente.
- OpenBridge (servidor a servidor) queda fuera del alcance del cliente.

## 5. Alternativas de vocoder (orden pedido)
1. mbelib-neo nativo: **seleccionado**.
2. Alternativas nativas verificables:
   - blip25-vocoder (Rust, MIT) cubre IMBE y AMBE+2 «half-rate», sirve de oráculo y es una alternativa para P25 y AMBE+2. Su aviso declara que AMBE+2 «unavoidably reads on» US 8,359,197.
   - No cubre D-STAR.
3. VPS existente: respaldo por protocolo, ya validado en Remote 0.4.0.
4. Hardware DVSI: opcional; no se pide su compra.
5. md380: descartado, porque requiere firmware propietario y no lleva licencia.

## 6. ¿Puede abstraerse HP6ELA Digital Voice Remote 0.4.0 sin modificarla?
Sí.
- `DVCore` de Remote 0.4.0 ya es un producto de biblioteca SwiftPM, con RCClient, RXClient, SSHTunnel, TXCore, TXProtocol, GatewayActivity, PTTStateMachine y Keychain. El nuevo paquete lo consume como dependencia de solo lectura (`../HP6ELA-DigitalVoice`).
- `TXClient`, `MicCapture`, `AudioOutput` y `AppModel` viven en el ejecutable de Remote 0.4.0, no en DVCore. Para reutilizarlos se copiarán con su procedencia (ruta y SHA-256 del original) a DVAudioEngine y DVRemoteBackend en las fases B y H.
- Remote 0.4.0 no se toca.

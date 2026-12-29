# Interoperabilidad FCS y AllStarLink (fase G, native-0.7.0; AllStarLink corregido en native-0.7.2)

Estado: **nivel L (laboratorio)**. No se declara interoperabilidad real hasta que el operador confirme pruebas manuales de RX y TX.

## 1. FCS

### Referencia
G4KLX YSFClients `b709e418`, `YSFGateway/FCSNetwork.cpp` (GPL-2.0-or-later). Es la implementación que usan Pi-Star y los gateways MMDVM. Se consultó como especificación; el código de la app es propio (`Sources/CDVYSF/ysf.c`, `ysf_voice.c`).

### Protocolo (UDP 62500, servidor `fcsNNN.xreflector.net` para la sala `FCSNNNMM`)
| Paquete | Contenido |
|---|---|
| PING (25 B) | «PING» + indicativo (6 B) + sala (8 B) + 7 bytes a cero, cada 800 ms al enlazar y enlazado |
| Respuesta | 7 B: enlaza y pide INFO (también enlazado). 10 B: enlaza durante el enlace |
| INFO (100 B) | `%9u%9u%-6.6s%-12.12s%7u` (RX Hz, TX Hz, localizador, software, ID) + espacios |
| DATA (130 B) | trama YSF de 120 B + byte 34 de la YSFD (fin de llamada) + sala (8 B) + espacio |
| CLOSE (11 B) | «CLOSE» + espacios, ×3, solo si está enlazado |

- **RX:** el gateway convierte DATA en YSFD con el origen del CSD y el destino «FCS002-90». La app hace lo mismo y entrega la trama a los motores YSF DN/VW **sin cambios**.
- **Opciones FCSO:** no se usan.

### DN y VW (comprobado, no supuesto)
- FCS transporta la trama YSF de 120 bytes íntegra, sin mirar el FICH. DN y VW viajan igual.
- Pruebas C: la misma voz DN y VW enviada por FCS produce exactamente las mismas tramas que por la ruta YSF.
- XCTest: eco DN (10 tramas) y VW (25 tramas) por un servidor FCS en memoria, con detección automática en RX.
- **Pendiente de prueba real:** si cada sala FCS concreta reenvía VW. Por eso la TX es DN por defecto y VW se puede elegir.

### Evidencia de laboratorio
- `Lab/fcs/xcheck_fcs.cpp` ejecuta el `CFCSNetwork` real de YSFGateway en el mismo proceso que el núcleo de la app y compara byte a byte PING, INFO, DATA, CLOSE, enlace y conversión RX: **53 comparaciones, 0 fallos**; el control negativo (un bit alterado) se detecta.
- Forma parte de `Lab/protocols/run_protocol_lab.sh`.

### No existe un servidor FCS libre
No hay un servidor FCS de código abierto que se pueda montar en el laboratorio. La prueba de extremo a extremo con un servidor real la hará el operador.

## 2. AllStarLink

### Referencias verificadas
- **ASL002 App Authentication** (asl-standards `34be0335`; https://allstarlink.github.io/adv-topics/appauth/). Sustituye a WebTransceiver: la transición empezó el 5-dic-2026; las apps con el método antiguo dejan de funcionar el 3-jun-2027.
- **Aplicaciones externas** (https://allstarlink.github.io/user-guide/externalapps/).
- **ASL3 app_rpt** `5221e7e8`: `configs/rpt/iax.conf` (`[allstar-public]`, plantilla `[iaxrpt]`), `extensions.conf` y el código de `app_rpt` (modo X, RADIO_KEY/UNKEY, `!NEWKEY!`).
- **RFC 5456** (IAX2).
- **DNS de nodos AllStarLink** (https://allstarlink.github.io/adv-topics/dns-servers): registros SRV `_iax._udp.<nodo>.nodes.allstarlink.org`, A y TXT.

### Modos de acceso
| Modo | Usuario IAX | Secreto | CALLERID(name) | CALLERID(num) | Extensión |
|---|---|---|---|---|---|
| App Authentication (ASL002) | `allstar-public` | `allstar` (publicado en ASL3, no es credencial) | `TOKEN/INDICATIVO` (mayúsculas) | nodo destino | `s`, enviada en CALLED NUMBER desde 0.7.2 (antes se omitía) |
| IAX directo | el que crea el dueño del nodo (`[iaxrpt]`) | secreto de ese usuario, guardado en el llavero por nodo | indicativo | `0` | número del nodo |

- **Token ASL002:**
  - se pide justo antes de cada llamada con `POST /v1/appauth/request` (usuario, contraseña del portal, `client-id` UUIDv4 persistente);
  - como mucho 1 solicitud por segundo;
  - se considera consumido al llamar;
  - HTTP 429 se informa como límite de solicitudes;
  - `status` debe ser un booleano JSON;
  - si hay `request-id`, la respuesta debe devolver el mismo.
- **Autenticación IAX2:** MD5 de reto + secreto. Se rechaza un nodo que solo ofrezca texto plano, para que el secreto nunca viaje en claro.
- **Rechazo por el nodo:** un nodo `[allstar-public]` contesta (Answer) y cuelga a los pocos segundos si el token no es válido (camino `hangit`). La app lo explica en el aviso.

### Voz y PTT
- **Voz:** G.711 µ-law, 8 kHz, tramas de 20 ms (160 muestras).
- **Tramas:** completa al empezar y cuando cambian los 16 bits altos de la marca de tiempo; minitramas en el resto, como chan_iax2.
- **PTT:** `RADIO_KEY`, voz, `RADIO_UNKEY`. app_rpt pone `link_newkey = RADIO_KEY_ALLOWED` en las conexiones en modo X, así que exige las tramas de control. La app las envía siempre y no manda voz fuera de ellas.
- **RX:** delimitada por el `RADIO_KEY`/`RADIO_UNKEY` del nodo; si el nodo no los envía, por la llegada de audio y 1,5 s de silencio.
- **Sin TX automática.** Conectar nunca transmite. TOT común con aviso a 10 s.

### Laboratorio (`Lab/iax/run_iax_lab.sh`, solo 127.0.0.1)
- **Servidor:** Asterisk 20.6 de serie, con el `iax.conf` y el `[allstar-public]` de ASL3 copiados literalmente hasta la comprobación del token.
- **Cambios frente a un nodo real:**
  - la URL de validación apunta a un simulador local de ASL002 (`mock_asl_api.py`: tokens de un solo uso, máximo 3 vivos, 1 solicitud/s);
  - `Rpt()` se sustituye por `Answer` + `SendText(!NEWKEY!)` + `Echo`, porque app_rpt necesita DAHDI.
- **Cliente:** el núcleo de producción.
- **Resultado (2026-12-16): 10/10; en 0.7.2, 12/12** (más dos controles del número llamado: sin él, ASL3 de serie usa `s`; con el número del nodo, rechaza).

| Prueba | Resultado |
|---|---|
| ASL002 con token válido | establece; TX rechazada hasta habilitarla; eco µ-law 100/100 tramas, pico −8,8 dBFS; `!NEWKEY!` recibido |
| Token ya consumido | el nodo cuelga sin conectar (`hangit`) |
| Token de otro indicativo | el nodo cuelga |
| Secreto IAX erróneo | REJECT, nunca establece |
| IAX directo (`[iaxrpt]`) | establece, eco 100/100 |
| `requirecalltoken=yes` | intercambio CALLTOKEN y eco 100/100 |
| Nodo inexistente | colgado sin contestar |
| 8 % de pérdidas en cada sentido | establece, retransmite y mantiene el eco (127/150) |
| Canales abiertos en Asterisk al terminar | ninguno |
| Secretos en los registros | ninguno |
| Control negativo | el criterio de eco rechaza una llamada fallida |

**Defectos que encontró el laboratorio y que se corrigieron:**
- Tras ANSWER, chan_iax2 envía un CONTROL con subclase 0xFF (−1, «detener indicaciones»). El núcleo lo rechazaba: el hueco de secuencia que dejaba provocaba una tormenta de VNAK y retransmisiones (370 000 tramas) y pérdida del 17 % del audio.
- Ahora la subclase 0xFF se acepta y se acusa.
- Los VNAK se limitan a uno cada 200 ms.
- Los dos casos tienen pruebas de regresión C.

### Nodo real: Parrot 2002 (investigación de 0.7.2)
Capturas de cabeceras en `Lab/results/asl-parrot-2002-20261217`. No contienen valores de IE, salvo las causas que envía el nodo; el CALLTOKEN aparece solo con su longitud y forma.

- **DNS:** SRV `_iax._udp.2002.nodes.allstarlink.org` = `10 10 4569 2002.nodes.allstarlink.org`; A 13.216.50.205; TXT `NN=2002 IP=13.216.50.205 PT=4569`; sin AAAA.
- **No es un Asterisk de serie:**
  - CALLTOKEN de 32 caracteres sin «?» (Asterisk usa `época?sha1`), enviado con origen 1;
  - REJECT con origen 0, destino 0, marca de tiempo 0 y la causa en el IE 49 (RR_DROPPED en RFC 5456), no en CAUSE (22).
  - El CALLTOKEN es obligatorio: un NEW sin el IE también recibe CALLTOKEN.
- **Orden de comprobaciones observado:** token IAX («Unknown» si es inventado) → CALLED NUMBER («Called number missing») → ACK explícito del NEW → (con un token ASL002 ficticio o sin token) silencio, sin AUTHREQ, ACCEPT ni REJECT, y el HANGUP posterior tampoco se acusa.
- **Qué ocurre después con un token válido: no observado.** Lo mostrará la prueba manual del operador. Si el Parrot calla también con un token recién emitido, el diagnóstico de la app lo dirá como «ACK del nodo» sin AUTHREQ ni ACCEPT.
- **CALLED NUMBER:** `s` y `2002` superan la comprobación del Parrot. ASL3 de serie solo acepta `s` (comprobado en el laboratorio), por eso se envía `s`.
- **Seguridad del cambio del núcleo:** un REJECT, HANGUP o INVAL con destino 0 solo se atiende durante el establecimiento, del par del socket conectado (Network.framework filtra por dirección), si no contradice el número de llamada ya aprendido. Solo termina el intento. RFC 5456 y IAX2-security piden al servidor responder CALLTOKEN y al cliente reenviar el NEW con él; ambos se cumplen.

### Lo que no se probó ejecutando
app_rpt real (canal DAHDI, modo X). Su manejo de RADIO_KEY/UNKEY, `!NEWKEY!` y del modo de enlace se verificó **leyendo su código**. La primera conexión a un nodo real (el Parrot 2002 es el destino sugerido) la hará el operador.

## 3. Licencias y patentes
- **Sin código copiado:**
  - YSFClients y app_rpt (GPL-2.0-or-later) se usaron como especificación;
  - DroidStar no se usó para IAX2;
  - el `iax.conf`/`extensions.conf` de laboratorio reproduce fragmentos de configuración de ASL3 solo en `Lab/` y no se distribuye en la app.
- **Datos:** `Resources/FCSHosts.seed.txt` es FCSRooms.txt de YSFClients (datos de xreflector.net), con su cabecera.
- **Asterisk:** solo se ejecuta en el laboratorio; la app no lo enlaza ni lo incluye.
- **G.711 µ-law:** norma ITU-T de 1972, sin patentes vigentes. La fase G no añade vocoders.

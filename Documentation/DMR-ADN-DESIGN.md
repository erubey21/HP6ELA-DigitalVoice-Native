# Motor DMR autónomo con ADN Systems — arquitectura, requisitos y estado (fase D)

Estado (Native 0.4.0, 2026-12-09): **implementado y probado en laboratorio**. Actualización (2026-12-11): **QSO DMR bidireccional real con HP3ICC** (administrador de ADN Systems) con Native 0.4.4, confirmado por el operador (nivel Q); regresión de laboratorio superada en Native 0.5.2.
- Núcleo C idéntico bit a bit a MMDVMHost.
- Sesión, opciones y voz probadas contra el servidor oficial ADN DMR Peer Server 2.7.1 aislado: 9/9.
- Pendiente:
  - compilación y prueba de la app en el M5;
  - conexión autenticada y recepción controladas en el master real 7141;
  - una TX real recibida por una estación independiente, que exige autorización expresa y va al Parrot 9990.

Fuentes: HP3ICC (desarrollador y sysop de ADN Systems Panamá 7141; servidor 2.7.1, monitor 2.8.0) y el código oficial.
No modifica el VPS ni HP6ELA Digital Voice Remote 0.4.0.

## 1. Fuentes (leídas, no copiadas)

| Fuente | Commit / fecha | Uso |
|---|---|---|
| DMRGateway (G4KLX) `DMRNetwork.cpp`, `DMRGateway.cpp` | `dba831cc441d77b4e9743d198ce3971543b18f66` (2026-12-07), GPL-2.0-or-later | Máquina de estados de inicio de sesión, formatos RPTL/RPTK/RPTC/RPTO/RPTPING/DMRD, temporizadores |
| MMDVMHost (G4KLX) | `e7757d2bc825287318c8ca51f6039ba92f21fc08` | AMBEFEC ya usado como oráculo (fase C); capa de ráfaga DMR para la fase D |
| DroidStar `dmr.cpp` | copia en el laboratorio (fase A) | Cliente de escritorio que habla Homebrew sin módem: confirma que un cliente puro de red es viable |
| adn.systems (guías Pi-Star/WPSD) | consultadas 2026-12-09 | ESSID para hotspots y autoservicio de contraseña con `Pass=` en el campo Options |
| **HP3ICC, sysop de ADN 7141** (comunicación al operador, 2026-12-09) | — | Reglas de `PASS`, sintaxis de Options, perfil del cliente (§4–6 bis) |
| Calculadora de Opciones de 7141.adn.systems (captura del operador, 2026-12-09) | — | Campos y formato de salida (§6 bis) |
| **ADN DMR Peer Server 2.7.1** (Amateur-Digital-Network/ADN-DMR-Peer-Server, tag v2.7.1, `156c9254653d02a140aebda936aaa920d035b5fc`), GPL-3.0-or-later | 2026-11-29 | Referencia independiente: `udp_hbp.py` (inicio de sesión), `self_service_bridge.py` (PASS), `subscription_table.py` y `report/payloads.py` (opciones), `helpers.py` (TG dinámicos), `domain/dmr` (BPTC/RS/LC de dmr_utils3). Servidor de laboratorio y cliente independiente `tools/hotspot_probe.py` |

La implementación de la fase D será propia (C, como el núcleo M17) y se contrastará contra estas fuentes con pruebas
de laboratorio; si se reutiliza código GPL se respetarán sus obligaciones (el proyecto ya es GPL-3.0-or-later).

## 2. Protocolo Homebrew / MMDVM (lado repetidor), UDP

Identificador del repetidor (`id`): 4 bytes big-endian = ESSID (véase §4).

| Mensaje | Tamaño | Contenido |
|---|---|---|
| `RPTL` + id | 8 B | Solicitud de inicio de sesión |
| `RPTACK` + sal | 10 B | Respuesta del servidor con 4 bytes de sal |
| `RPTK` + id + SHA-256(sal ‖ contraseña) | 40 B | Autenticación: la contraseña **nunca** viaja en claro |
| `RPTC` + id + configuración | 302 B | `%-8.8s` indicativo, `%09u` RX Hz, `%09u` TX Hz, `%02u` potencia, `%02u` color code, `%8.8s` latitud, `%9.9s` longitud, `%03d` altura, `%-20.20s` ubicación, `%-19.19s` descripción, `%c` ranuras, `%-124.124s` URL, `%-40.40s` software, `%-40.40s` paquete |
| `RPTO` + id + opciones | 8 B + texto | Opciones (TG estáticos, etc.); solo si hay opciones |
| `RPTPING` + id | 11 B | Cada 10 s en estado RUNNING; `MSTPONG` reinicia el temporizador de 60 s |
| `MSTNAK` | — | Rechazo: si llega en WAITING_AUTHORISATION casi siempre es contraseña errónea |
| `MSTCL` / `RPTCL` + id | — | Cierre por el servidor / por el cliente |
| `RPTSBKN` | — | El servidor pide una baliza |
| `DMRD` | 55 B | Voz y datos (abajo) |

Secuencia: `RPTL → RPTACK(sal) → RPTK → RPTACK → RPTC → RPTACK → [RPTO → RPTACK] → RUNNING`. Reintento de
cada paso cada 10 s; sin respuesta en 60 s se reinicia la sesión (los mismos valores que DMRGateway).

`DMRD` (55 B): `0–3` «DMRD» · `4` secuencia · `5–7` origen · `8–10` destino · `11–14` id del repetidor ·
`15` banderas (bit 7 = ranura 2; bit 6 = llamada privada; `0x10` = sincronismo de voz; `0x20 | tipo` = sincronismo de
datos; si no, número de trama de voz A–F en los 4 bits bajos) · `16–19` identificador de flujo · `20–52` ráfaga DMR de
33 bytes (264 bits) · `53` BER · `54` RSSI.

## 3. Cadena de voz (relación con la fase C)

Ráfaga de voz DMR: 3 tramas AMBE+2 de 72 bits (216 bits) + 48 bits de sincronismo o EMB. La fase C ya entrega:
PCM ↔ parámetros (49 bits) ↔ trama FEC de 72 bits en orden de vectores de código (validada bit a bit frente a
blip25). La fase D añade solo la capa DMR: entrelazado de las 3 tramas en la ráfaga (tabla de MMDVMHost/AMBEFEC),
supertrama A–F, LC de cabecera y terminador (BPTC 196,96, RS 12,9), EMB y LC embebido, y el contador de BER a partir de
las correcciones de la FEC (aquí sí calculable, a diferencia de M17 por IP).

## 4. Identidad: indicativo, DMR ID y ESSID

Perfil inicial **confirmado** (todos los valores serán editables en la app, sin recompilar):

| Campo | Valor |
|---|---|
| Indicativo / DMR ID | HP6ELA / 1234567 |
| ESSID / Repeater ID | **05** / **123456705** (exclusivo del cliente nativo) |
| Master | 7141.adn.systems (en Pi-Star figura como `FD_ADN_7141_Panama`) |
| Puerto | UDP 62031 (**por verificar** en la primera conexión de laboratorio controlada) |
| Color Code / TS / TG inicial | 1 / 2 / 714 |
| Vocoder | AMBE+2 2450 (motor de producción de la fase C) |

- ESSID = DMR ID (7 dígitos) + sufijo de 2 dígitos. **Use un sufijo que no tenga ningún otro equipo suyo** (hotspot,
  servidor o repetidor) conectado al mismo master: si dos sesiones usan el mismo ID de repetidor, el servidor las trata
  como el mismo equipo y se expulsan mutuamente (síntoma típico: conexiones y desconexiones alternas).

## 5. Credenciales y modalidades de opciones (confirmado por HP3ICC)

Reglas de ADN 7141:
1. `PASS` sirve **solo** para habilitar el autoservicio (SelfService).
2. Su valor es **la misma contraseña** con la que el cliente se autentica ante el master.
3. `PASS` **no se combina** con ninguna otra opción DMR.
4. O se usa SelfService o se gestionan las opciones desde el cliente (como en Pi-Star): son excluyentes.

| | Modalidad A — SelfService (predeterminada) | Modalidad B — gestión local |
|---|---|---|
| `RPTO` | `PASS=<contraseña del master>` y nada más | cadena de la calculadora, p. ej. `TS2=714,7144;` |
| TG estáticos | se administran en https://7141.adn.systems; la app no los sobrescribe al reconectar | los envía la app en cada inicio de sesión |
| Contraseñas | una sola, en el llavero; `PASS` se genera en memoria al enviar `RPTO` y no se guarda en ningún otro sitio | la misma, solo para `RPTK` |
| Calculadora | deshabilitada | habilitada |
| TG estáticos mostrados | «gestionados en SelfService (no consultables por Homebrew)», nunca como confirmados | los de la cadena enviada, marcados como «enviados» hasta que la red demuestre tráfico |

TG dinámicos en ambas modalidades: el primer PTT a un TG lo enlaza en el servidor. Ese PTT es una transmisión, así que
queda sujeto a las barreras de TX. No se asume ningún otro mecanismo de suscripción.

### Credenciales

- Contraseña del servidor ADN: en el **llavero de macOS** (servicio `com.hp6ela.digitalvoice.native.dmr`, cuenta =
  servidor + ESSID). Nunca en UserDefaults, archivos, registros, informes de diagnóstico, URLs ni argumentos de proceso.
- No se copia la contraseña del VPS ni se lee su configuración. El operador la introduce en la app.
- En `RPTK` solo viaja el SHA-256 con sal. **Pero en la modalidad A la contraseña viaja en claro por UDP** dentro de
  `RPTO` (`PASS=…`): así funciona el SelfService de ADN. La app lo dirá al elegir la modalidad y en la tarjeta DMR
  («Homebrew es UDP sin cifrar; en SelfService la contraseña viaja en claro»). Nunca presentará la conexión como
  cifrada ni equivalente a SSH.
- El contenido de `RPTO` nunca se registra ni se exporta: en Gateway Activity, diagnósticos e informes aparece como
  «opciones enviadas: SelfService» o «opciones enviadas: N caracteres». Una prueba automática buscará la contraseña de
  prueba en preferencias, base de datos, registros, CSV e informes.
- Nada de contraseñas reales en el código, configuraciones distribuidas ni paquetes de prueba (el laboratorio usa una
  contraseña ficticia generada en cada ejecución).

## 6. Talkgroups, ranuras y color code

- Cliente sin RF: el color code y las frecuencias de `RPTC` son informativos (valores por defecto: CC 1, RX/TX 0 Hz
  o los que indique ADN para clientes de escritorio). Ranuras: el cliente declara la ranura de trabajo (TS2 por defecto).
- TG 714 en TS2 como destino inicial; llamadas de grupo por defecto, privadas solo bajo petición expresa.
- Sintaxis de Options confirmada por HP3ICC (estilo FreeDMR): `TS2=714,7144;` y
  `TS2=714,7144,7145,7146,7147,7148,7149,71442,714911,714999,9140;VOICE=1;LANG=es_ES;SINGLE=1;TIMER=10;`.

## 6 bis. Calculadora de opciones (modalidad B)

Reproduce los campos de la calculadora de 7141.adn.systems (captura del 2026-12-09):
- tipo Simplex o Duplex (la web muestra TS1 y TS2 con Duplex);
- listas de TG independientes para TS1 y TS2, con agregar y quitar;
- identificación de voz (`VOICE`), modo individual (`SINGLE`) y tiempo de espera del TG en minutos (`TIMER`), cada uno
  con «predeterminado del servidor»;
- idioma (`LANG`);
- vista previa en los dos formatos de la web: `Options="TS1=…;TS2=…;"` (DMRGateway) y `TS1=…;TS2=…;` (DMR Options=);
- copiar, guardar y aplicar.

Reglas de la app, sin inventar semántica:
- La calculadora web genera `TS1=0;TS2=0;` para listas vacías. La app lo reproduce y explica que `0` es el valor que
  genera la web; no le atribuye otro significado mientras ADN no lo documente.
- «Predeterminado del servidor» = el parámetro **no** se envía.
- Valores admitidos: `VOICE` y `SINGLE` solo `0` o `1` (los vistos son `1`); `LANG` solo los códigos que ADN confirme (por
  ahora `es_ES`); `TIMER` entero ≥ 0 (minutos, como rotula la web).
- Validación: TG enteros positivos de hasta 7 dígitos (los ejemplos llegan a 6: `714911`); sin duplicados dentro de la
  misma ranura; ninguna opción con `PASS`; longitud total dentro del campo de `RPTO`.
- Qué ocurre con Simplex (qué ranura usa, si acepta TS1) se confirmará con ADN antes de habilitar esa opción.

## 7. Arquitectura

```
CDVDMR (C, nuevo)                 núcleo: sesión Homebrew (estados, temporizadores), DMRD, capa de ráfaga y LC
  └─ usa CDVCodec (dv_vocoder)    AMBE+2 2450: PCM ↔ trama FEC de 72 bits (fase C)
DVLocalBackend/DMRLocalBackend    adaptador Swift (misma interfaz DVBackend que M17): cola serie, jitter, TX gate
DVCredentials (nuevo)             llavero de macOS (Security.framework), sin dependencias
HP6ELADigitalVoiceNative          tarjeta DMR (ya preparada en la tira de modos), Gateway Activity con TG/TS/BER
```

## 8. Seguridad de transmisión

Tres barreras como en M17 (TXGate en la interfaz, política en el backend, núcleo C): TX DMR deshabilitada por
defecto; primero laboratorio (servidor Homebrew local, por ejemplo un FreeDMR/HBlink en 127.0.0.1), después RX real en
ADN, y TX real solo tras autorización expresa del operador y hacia un eco o un QSO coordinado. Nunca ráfagas de
diagnóstico ni audio sintético a la red pública.

## 9. Criterios de aceptación de la fase D

1. Sesión Homebrew completa contra un servidor de laboratorio: inicio, NAK por contraseña errónea, PING/PONG, cierre.
2. Ráfagas DMRD generadas = las de MMDVMHost para las mismas tramas AMBE+2 (bit a bit).
3. RX real en ADN TG 714 TS2 con un ESSID propio, sin afectar a otros equipos del mismo operador (verificado en el
   panel de ADN: dos ESSID distintos conectados a la vez).
4. Contraseña solo en el llavero (prueba automática que busca la contraseña en preferencias, registros y diagnóstico).
5. BER y pérdida en Gateway Activity a partir de la FEC real.

## 10. Confirmado y pendiente

Confirmado por HP3ICC: ESSID 05 (123456705), master 7141.adn.systems, CC 1, TS2, TG 714, reglas de `PASS` y sintaxis
de Options. M17-HP3 tiene un puente hacia el TG 7144 de ADN: entrará en el directorio M17 cuando se verifiquen su
host, puerto y módulo. Solo servirá como referencia de RX; no sustituye las pruebas DMR, y la app no hará puentes entre
modos.

Pendiente:
- puerto UDP 62031, a confirmar en la primera conexión controlada;
- TG Parrot o destino de pruebas TX autorizado por ADN, sin suponer ninguno;
- valores de `RPTC` esperados para un cliente sin RF (frecuencias, potencia, ranuras);
- semántica de `TS1=0`, Simplex y valores admitidos de `LANG`.

## 11. Escalones de validación (no se mezclan)

1. Pruebas de laboratorio con un master simulado y, si es posible, una implementación independiente (HBlink3 o
   FreeDMR en local).
2. Conexión autenticada al master real.
3. Recepción real decodificada.
4. Transmisión local de paquetes (laboratorio).
5. Transmisión recibida y decodificada por una estación independiente, solo tras autorización expresa y hacia el
   destino que ADN indique.

## 12. Lo que dice el código oficial de ADN 2.7.1 (verificado)

| Tema | Comportamiento | Dónde |
|---|---|---|
| Autenticación | `RPTK` = SHA-256(sal de 4 bytes ‖ contraseña) en binario. Se compara con la contraseña individual del ID (tabla de usuarios) o con la frase global del master. Si falla: `MSTNAK` y el peer se elimina | `udp_hbp.py`, RPTK |
| Indicativo | Con `ALLOW_UNREG_ID: false`, el indicativo de `RPTC` debe coincidir con el registrado para los 7 primeros dígitos del ID; si no: `MSTNAK` | `udp_hbp.py`, RPTC |
| Simplex o dúplex | Simplex si `SLOTS = '4'` o RX = TX. El cliente envía `'4'` (simplex, TS2) | `helpers.derive_peer_rf_mode` |
| `PASS=` | Lo atiende el proxy de autoservicio. Exige ≥ 6 caracteres (si no, no responde). Guarda PBKDF2-SHA256 de la contraseña, responde `RPTACK` y carga las opciones desde la base de datos | `self_service_bridge._handle_rpto` |
| PASS combinado | `peer_options_static_valid` devuelve falso con PASS y no aplica TG estáticos | `report/payloads.py` |
| Opciones locales | El cliente pasa a mandar. **Se borra la contraseña de autoservicio** del ID (solo queda el acceso por IP) | `self_service_bridge._handle_rpto` |
| Sin RPTO | Tras un plazo, la base de datos manda (como un RPTO vacío) | `_schedule_rptc_fallback` |
| `TS1/TS2` | Listas separadas por comas. Se descartan como estáticos 0–5, 9 y 9990–9999; en TS2 también 0 y ≥ 16777215. `TS2=0`, `TS2=` y la clave omitida no aportan estáticos; una lista nueva da de baja los estáticos que ya no figuran | `subscription_table.options_config_for_system` |
| `TIMER` | Minutos; 0 = sin caducidad (35791394 min) | `_maybe_update_reflector_from_options` |
| `SINGLE` | 0/1, true/false. 1: un TG dinámico exclusivo por ranura. 0: varios dinámicos acumulados hasta TG 4000 | `config_coerce.parse_options_single`, `helpers.register_peer_ua_session` |
| `LANG` | Nombre de carpeta de audio del servidor (`es_ES`, `en_GB`, `en_US`…), limitado por `ANNOUNCEMENT_LANGUAGES` si el servidor lo define | `ident_use_cases._words`, carpeta `Audio/` |
| `VOICE` | Identificación periódica por voz para ese hotspot | `ident_use_cases.py` |
| TG dinámicos | Se registran con la **cabecera de voz** de una llamada de grupo (salvo TG 4000) y se guardan en MariaDB (`peer_dynamic_tgs`). Al reconectar se restauran | `udp_hbp.py`, `dynamic_tg_use_cases` |
| TG 4000 | Borra los TG dinámicos del peer | `udp_hbp.py` («clearing dynamic TGs») |
| TG 9990–9999 | Eco o Parrot: solo vuelve al peer que llamó | `_peer_should_receive_dmrd` |
| Llamadas privadas | Se repiten a todos los peers del master; decide el radio de destino | `_peer_should_receive_dmrd` |
| Entrada a mitad de llamada | Un peer suscrito por TG dinámico puede recibir la llamada sin la cabecera de voz: el LC llega embebido y en el terminador. El cliente lo resuelve con el LC embebido | laboratorio, escenario 6 |
| Registros | El servidor oculta PASS en sus registros (`PASS=*******`) | `options_redaction.py` |

## 13. Implementación (Native 0.4.0)

| Capa | Código | Pruebas |
|---|---|---|
| Ráfagas, FEC, LC, EMB, DMRD | `Sources/CDVDMR/dmr.c` | `Tests/CTests/test_dmr.c`; `Lab/dmr/xcheck_mmdvm.cpp`: 2612/2612 frente a MMDVMHost |
| Sesión Homebrew | `Sources/CDVDMR/dmr_hb.c` | master simulado y 20 000 datagramas aleatorios con ASan/UBSan; laboratorio ADN |
| Voz DMRD ↔ PCM | `Sources/CDVDMR/dmr_voice.c` (sobre `dv_vocoder`) | audio idéntico al motor de producción; pérdidas, duplicados, desorden y entrada a mitad de llamada |
| Swift | `Sources/DVDMR` (perfiles, opciones, `DMRSession`, master en memoria), `Sources/DVCredentials` | XCTest `PhaseDTests` |
| App | `DMRController.swift`, `DMRViews.swift`, tira de modos, barra de menús, Ajustes | prueba de arranque `SMOKE-DMR-OK` |
| Laboratorio | `Lab/dmr/run_adn_lab.sh` (servidor oficial 2.7.1, MariaDB local, sonda ADN) | `Lab/results/dmr-adn-lab-linux-20261209/` |

## 14. Validación controlada con ADN 7141 (siguiente paso; la ejecuta el operador)

1. Guardar en el llavero la contraseña del master (Editar… → Contraseña). No hace falta compartirla.
2. Modo DMR, perfil «ADN Systems Panamá 7141», SelfService y ESSID 05. Conectar.
   - Esperado: «Conectado (autenticado)».
   - En Gateway Activity: «Opciones: SelfService (PASS, contenido oculto)».
   - En el panel de 7141.adn.systems: el ID de repetidor de la app (DMR ID + 05) conectado a la vez que los demás equipos del operador.
3. Recepción en TG 714, TS2 (estático en SelfService o dinámico), sin transmitir.
4. Solo con autorización expresa: armar con destino Parrot 9990 y una transmisión corta. Se considera demostrada la interoperabilidad DMR cuando una estación independiente (o el Parrot de ADN) devuelve el audio y se oye.

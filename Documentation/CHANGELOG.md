# Cambios

## native-0.9.0-rc5 — candidata pública (2026-12-29, aislamiento de la edición pública)
- **Síntoma:** la campaña rc4c fue correcta (163 XCTest, 2 omitidas, 0 fallos, 0 advertencias, 20 verificaciones previas OK, 0 hallazgos de privacidad), pero al abrir la edición pública en la cuenta habitual apareció el indicativo del autor en M17.
- **Causa raíz:** el valor no está en el DMG (los valores por omisión están vacíos y la auditoría da 0 hallazgos). Las dos ediciones compartían el identificador `net.hp6ela.digitalvoice.native`, y por tanto:
  - el mismo dominio de preferencias (`settings.v1`), que contiene el indicativo;
  - la misma carpeta de Application Support (Last Heard, cachés, índice RadioID, almacén M17);
  - los mismos servicios del llavero.
- **Riesgo latente evitado:** con solo cambiar el identificador, la importación heredada de 0.5.0 habría copiado a la edición pública los ajustes del dominio privado antiguo (`com.hp6ela.digitalvoice.native`).
- **Corrección** (`DVAppState.StorageIdentity`): cada edición nombra todo su almacenamiento.

  | | Edición pública | Edición privada (sin cambios) |
  |---|---|---|
  | Identificador | `net.hp6ela.digitalvoice.native.public` (permanente) | `net.hp6ela.digitalvoice.native` |
  | Application Support | «HP6ELA Digital Voice Native Public» | «HP6ELA Digital Voice Native» |
  | Llavero | `net.hp6ela.digitalvoice.native.public.{dmr,allstar,radioid}` | los nombres de siempre |
  | Registros (subsistema) | propio | propio |
  | Importación de ajustes heredados | ninguna | solo desde `com.hp6ela.digitalvoice.native` |

  Solo el identificador privado exacto selecciona el almacenamiento privado; cualquier otro (incluido XCTest) usa el público. La ventana «Acerca de» indica la edición.
- **Pruebas** (`StorageIsolationTests`):
  - ningún nombre compartido entre ediciones;
  - la edición pública no importa nada;
  - la privada conserva sus nombres;
  - el Info.plist lleva el identificador público;
  - el código de la app no usa nombres de almacenamiento fijos fuera de `StorageIdentity`.
- **Sin cambios** en los motores de voz, los protocolos ni las dependencias. La rc3 privada no se modifica.

## native-0.9.0-rc4 — dos pruebas XCTest corregidas (2026-12-28, campaña `app-20261228-120312`: 163 ejecutadas, 2 omitidas, 2 fallos)
- **`PhaseDTests.testInvalidProfileIsRejectedBeforeConnecting`:** no es una regresión de la validación ni efecto de sustituir los ID.
  - La prueba usaba el ESSID 03, que solo era inválido porque la lista `reservedESSIDs` traía por omisión los equipos del autor ([3, 2]); la rc4 la dejó vacía.
  - `validate()` sigue rechazando los ESSID reservados y los perfiles sin identidad.
  - La prueba declara ahora la lista reservada y comprueba además, antes de conectar, el rechazo del perfil integrado sin identidad (sin enviar nada al master) y el de un DMR ID 0.
- **`PhaseJTests.testDonationLinkIsTheOfficialPayPalPage`:** `URL.path` elimina la barra final en las plataformas de Apple («/donate»); el enlace no cambia.
  - La prueba exige ahora el enlace oficial exacto, carácter por carácter.
  - Con `URLComponents` comprueba: HTTPS, el host `www.paypal.com`, la ruta «/donate/», sin puerto, usuario ni fragmento, y solo los cuatro parámetros oficiales en orden con sus valores (destinatario, `no_recurring`, concepto y USD).

## native-0.9.0-rc4 — corrección de la verificación previa (2026-12-28)
- **Síntoma:** la campaña del árbol público (`app-20261228-115852`) falló en la verificación previa con «carpeta temporal por omisión: no se generó el informe» (18 OK, 1 fallo).
- **Causa raíz:** la campaña se lanzó con `HP6ELA_TEMP_DIR` exportada. `check_scripts.sh` la heredaba, y la simulación que comprueba la carpeta temporal por omisión (en un HOME ficticio) escribía su informe en la carpeta real indicada por la variable. Por eso la prueba no encontraba el informe donde lo esperaba, y apareció un informe espurio (`app-20261228-115854.tar.gz`) en la carpeta de entregas. No era un fallo de `build_app.sh`: el aislamiento de la prueba estaba incompleto.
- **Corrección:**
  - las simulaciones parten sin `HP6ELA_TEMP_DIR`, `HP6ELA_INFORME_DIR`, `HP6ELA_RESULTADOS_DIR` ni `HP6ELA_SIMULAR_FALLO`, y cada una fija solo las variables que comprueba;
  - **prueba nueva:** con `HP6ELA_TEMP_DIR` (ruta con espacios, raya y «ñ»), el informe va a esa carpeta y no a la de omisión.
  - La prueba de la carpeta por omisión se conserva sin cambios.
- **Verificado** con y sin `HP6ELA_TEMP_DIR` exportada: las simulaciones de las 15 etapas, la carpeta por omisión y la nueva prueba pasan, y la carpeta exportada queda intacta (0 archivos).

## native-0.9.0-rc4 — candidata pública (2026-12-28, fase J: preparación de la beta pública en GitHub)
- **Base:** 0.9.0-rc3 (campaña `app-20261228-101028`: 157 XCTest, 2 omitidas, 0 fallos; RESULTADO OK; memoria pico 376 MB) y las pruebas reales D-STAR del 28/12 (REF035 E, XRF499 E y DCS499 E con RX/TX y eco). Quedan abiertos, sin confirmar como defectos, DCS001 Z (sin eco) y XRF070 E (sin enlace).
- **Identidad del operador vacía por omisión:**
  - sin indicativo, DMR ID, NXDN ID ni ESSID reservados del autor;
  - `DMRProfile.adn7141()`, `template()`, `NXDNProfile.chiriquiLink()` y `YSFProfile.chiriquiLink()` sin identidad;
  - la prueba de arranque DMR usa una identidad de bucle local.
- **Primer arranque** (`OnboardingView`):
  - pide el indicativo, y el DMR ID y el NXDN ID solo si se usan; no pide el nombre porque ningún protocolo lo envía;
  - las contraseñas se piden en el panel de cada red (llavero);
  - «Más tarde» deja recibir con la TX bloqueada;
  - nunca aparece en la prueba de arranque.
- **TX bloqueada sin los datos de cada modo:** `OperatorIdentity.missing`, en los bloqueos de M17, DMR y los reflectores.
- **Chiriquí-Link como favoritos editables,** verificados el 28/12 en los listados de Pi-Star:

  | Modo | Destino |
  |---|---|
  | M17 | M17-HP3 (módulo A) |
  | YSF | 24542 |
  | NXDN | TG 7144 |
  | P25 | 7144 (`p25-hp3.2ham.link:41000`) |
  | D-STAR | DCS744 y XRF744 (190.140.37.105, módulo A según HP3ICC) |
  | FCS | FCS00444 |
  | DMR | ADN TG 7144 |

  AllStarLink de Chiriquí-Link queda **pendiente** (sin fuente verificable).
- **Donaciones voluntarias:** «Acerca de» y Ayuda → «Apoyar el proyecto (PayPal)…» abren el enlace oficial en el navegador. No hay pagos dentro de la app.
- **Privacidad:**
  - `Scripts/privacy_audit.py`, en la verificación previa: datos personales por hash, rutas personales, claves y archivos de credenciales;
  - datos personales de las pruebas y documentos sustituidos por valores de ejemplo (1234567, 12345, «Test Operator»).
- **Firma:** `build_app.sh --distribucion` usa Developer ID o firma ad hoc; nunca Apple Development ni la firma local.
- **Documentación pública bilingüe** en la raíz: README.md, README.es.md, INSTALL, BUILD, PRIVACY, SECURITY, CONTRIBUTING, ROADMAP, CHANGELOG, THIRD-PARTY-NOTICES y notas de la beta; `.github` con FUNDING y plantillas.
- **Sin cambios** en los motores de voz, los núcleos de protocolo, la autenticación, el VPS, DVSwitch, Remote 0.4.0, F400 ni el llavero personal.

## native-0.9.0-rc3 — candidata (2026-12-27, D-STAR no se podía seleccionar)
- **Síntoma** (campaña rc2 correcta, versión 0.9.0 202612271308): al pulsar la tarjeta D-STAR no se seleccionaba, no se resaltaba en azul y no aparecía su panel. Los demás modos funcionaban.
- **Causa raíz:** había tres copias de la lista de modos.
  - La tarjeta (`DigitalMode.operational`) ya permitía D-STAR desde la rc1.
  - `AppSettings.modes`, la lista que usa `AppModel.setMode`, seguía siendo la de 0.8.1, sin "D-STAR". `setMode` ignoraba el clic en silencio: el modo activo no cambiaba, así que la tarjeta no se resaltaba y `reflectorController` no devolvía el controlador D-STAR, y su panel no aparecía.
  - La misma lista hacía que un modo D-STAR guardado volviera a M17 al arrancar.
  - El filtro de protocolos de Last Heard (`ActivityPanel.protocols`) tampoco incluía D-STAR.
- **Descartado:** el controlador, el panel, el motor y los guardias de TX de D-STAR no intervienen en el fallo. El clic no llegaba a cambiar el modo.
- **Corrección:** una sola lista, `DVAppState.NetworkModes.all`, compartida por:
  - el cambio de modo (`setMode`);
  - la restauración del modo guardado;
  - el estado habilitado de las tarjetas;
  - el filtro de Last Heard.
  Las protecciones de TX no cambian: solo recepción por defecto, sin TX durante RX, TOT y bloqueo tras TOT.
- **Prueba de regresión** (`NetworkModesTests`):
  - D-STAR es seleccionable desde cada modo y se conserva al reiniciar;
  - los nombres de las tarjetas del selector (`DigitalMode`) y de los modos de reflector, leídos del código fuente, coinciden con la lista seleccionable.
- **Verificación en el M5:** compilación correcta sin problemas; `NetworkModesTests` 3/3. La selección en la app la confirma el operador.

## native-0.9.0-rc2 — candidata (2026-12-27, corrección de la campaña de la rc1)
- **Síntoma:** las campañas `app-20261227-120721` y `app-20261227-120950` se detuvieron igual: 154 XCTest, 2 omitidas, 1 fallo en `HostDirectoryTests.testStoreMergeConflictsManualAndAtomicReplacement` (`PhaseETests.swift:245`, `XCTAssertFalse failed`). La suite C pasó entera (incluido `test_dstar` 2528/0) y hubo 0 avisos.
- **Reproducción:** esa prueba sola, en Xcode, falla en la misma línea. Todas las comprobaciones anteriores de la prueba (fusión, conflictos, entradas manuales, sustitución atómica) pasan.
- **Causa raíz:** la línea 245 fijaba un estado de fase de 0.8.x, «D-STAR DCS sigue desactivado» (`XCTAssertFalse(HostProtocol.dcs.operational)`). La integración de D-STAR en la rc1 activó a propósito los directorios DCS, DExtra y DPlus (`operational` = true), pero no actualizó esa comprobación anterior. En 0.8.1, `operational` excluía DCS.
- **Descartado:** no es un defecto del gestor de directorios ni del aislamiento de las pruebas. La prueba falla también sola, con su carpeta temporal única, y la lógica del almacén no cambió.
- **Corrección:**
  - la comprobación ahora exige el contrato de 0.9.0: DCS, DExtra y DPlus operativos, y ningún protocolo de directorio sin modo activo. Es más estricta, no más débil;
  - `HostProtocol.operational` deja de ser un `true` genérico y pasa a ser una lista explícita (switch exhaustivo), de modo que un protocolo futuro tendrá que activarse expresamente. El comportamiento no cambia.
- **Verificación en el M5:** la prueba aislada se reprodujo antes del cambio; después, `HostDirectoryTests` dio 3/3.
- **Pendiente:** la campaña completa, que lanza el operador.

## native-0.9.0-rc1 — candidata (2026-12-20, fase I: D-STAR autónomo)
- **D-STAR sin DVSwitch, servidor AMBE ni hardware AMBE.** Funciona con DExtra (XRF), DPlus (REF) y DCS; XLX con cualquiera de los tres.
  - Enlace, keepalive y desenlace con los formatos y tiempos de ircDDBGateway; reconexión con espera creciente; un rechazo no se reintenta.
  - DPlus a REF registra el indicativo en auth.dstargateway.org (TCP 20001, sin contraseña).
- **Vocoder:** AMBE 3600x2400 con el motor ya existente (mbelib-neo / `dv_vocoder`), verificado con 7217 tramas de un chip DVSI. Sin recompilar dependencias.
- **Núcleo C nuevo** (`CDVDSTAR`):
  - cabecera y CRC, datos lentos (texto, cabecera, GPS);
  - pérdidas, duplicados, desorden y entrada tardía con la cabecera recuperada de los datos lentos;
  - TX con protección.
- **Swift** (`DVDSTAR`): `DStarSession`, `DPlusAuthenticator` y reflector simulado para XCTest.
- **Directorios D-STAR:** DExtra, DPlus y DCS con XLX. Fuentes: Pi-Star por HTTPS y espejo HP3ICC por HTTP con la excepción ATS existente (sin ATS nueva).
- **App:**
  - modo D-STAR activable con protocolo, módulo, RPT1, sufijo, mensaje y registro DPlus;
  - el panel de recepción muestra MYCALL/URCALL/RPT1/RPT2, texto, GPS y entrada tardía;
  - Last Heard y diagnóstico copiable;
  - RTT y RSSI se muestran «N/D».
- **Last Heard:** una actualización de la llamada en curso (ID de P25 o cabecera tardía de D-STAR) modifica su fila en vez de crear otra.
- **Pruebas y laboratorio:**
  - `test_dstar` 2528/0 (ASan/UBSan);
  - laboratorio `Lab/dstar`: oráculo DVSI, contraste con MMDVMHost (2000/2000) y xlxd real (38 OK, AMBE idéntico byte a byte entre los tres protocolos);
  - XCTest `PhaseITests`.
- **Pendiente:** pruebas reales de RX/TX con reflectores públicos (las hace el operador). Ver `DSTAR-AUDIT.md`.

## native-0.8.1 — **estable** (2026-12-19, campaña del M5 `app-20261219-173839`)
Promovida por el operador a partir de los resultados confirmados el 19/12/2026:
- Campaña: 142 XCTest, de ellas 140 superadas y 2 omitidas por diseño, sin fallos.
- Verificación previa: 17/17. Avisos de compilación: 0. Memoria pico: 346 MB.
- Laboratorio: 3 campañas consecutivas sin fallos (YSF 113 901, NXDN 283 780, P25 5002 y FCS 53 comparaciones; pYSFReflector3 OK).
- Firma local persistente y DMG 0.8.1 verificados.
- Mediciones de arranque (Release):
  - `SMOKE-RADIOID`, 300 000 filas: carga de 584 a 124 ms, consulta por ID de 67 a 34 ns, memoria de 90,1 a 10,2 MB;
  - `SMOKE-CPU` del motor DMR: 24,3 ms.
- Directorio M17 en la app real:
  - 250 reflectores válidos (181 MREFD, 64 URFD y 5 VEX), sin descartados ni discrepancias entre fuentes activas;
  - JSON y TXT oficiales, Pi-Star y el espejo HP3ICC operativos;
  - refcheck y kn4oqw desactivadas por el operador.
- Pruebas reales del operador:
  - enlace con reflectores URF y VEX satisfactorio;
  - AllStarLink RX/TX con el Parrot 55553;
  - P25 y FCS operativos.
- Respaldo completo en «HP6ELA – Development TEMP/respaldo-0.8.1-estable-20261220-001943/»: árbol, DMG, registros de la campaña y paquete fuente, con `SHA256SUMS`.

## native-0.8.1 (candidata) — 2026-12-19 (revisión correctiva del directorio M17)
Origen: pruebas reales del operador del 19/12/2026 con 0.8.0. Fallos observados en Ajustes → Fuentes: M17 Project «69 líneas inválidas de 250», kn4oqw con datos del 01/12/2026, refcheck con HTTP 404, HP3ICC bloqueada por App Transport Security y 5 discrepancias entre fuentes (Pi-Star: 181 reflectores, correcta).

**Causas comprobadas (archivos reales descargados el 19/12/2026)**
- **M17 Project, 69 de 250:** la lista oficial (generada desde DVRef cada 4 h) combina tres familias: 181 mrefd `M17-XXX`, 64 reflectores URFD con M17 activado `URFxxx` y 5 instancias Vexillium `VEXxxx` (una de cinco caracteres: `VEXBE`). El analizador solo admitía `M17-XXX`, así que las 69 líneas URF/VEX eran «inválidas», superaban el límite del 10 % y la fuente oficial se descartaba entera. No había líneas mal formadas.
- **kn4oqw:** sirve una copia del archivo de Pi-Star generada el 2026-12-01 22:17:45 UTC y no actualizada desde entonces.
- **Las 5 discrepancias:** al descartarse la oficial, kn4oqw quedaba por delante de Pi-Star. Las cinco (M17-155, M17-777, M17-LEF, M17-MEX y M17-MKE) eran cambios posteriores al 01/12 que kn4oqw no tenía; la app usaba sus datos viejos. En M17-777 y M17-MKE el puerto era incorrecto.
- **refcheck:** responde 404 tanto en `M17Hosts.txt` como en `M17Hosts.json`. Según el repositorio M17-Project/hostfiles, el servicio cierra el 01/01/2027 y la lista oficial dejó de reflejarlo en noviembre de 2026.
- **HP3ICC (datafiles.2ham.link):** solo sirve HTTP en el puerto 8888. En HTTPS (443) presenta un certificado de otro nombre (`ERR_CERT_COMMON_NAME_INVALID`). La app no tenía ninguna configuración ATS, así que macOS bloqueaba toda descarga HTTP. Su `M17Hosts.txt` es copia de la lista oficial (misma fecha de generación).

**Correcciones (DVDirectory/M17Directory.swift)**
- Designadores `M17-XXX`, `URFxxx` y `VEXx…` (1–6 caracteres), con su familia. El destino de TX (`URF018 A`) cabe en el campo M17 de 9 caracteres.
- Dos analizadores independientes: TXT (G4KLX/DVRef/Pi-Star) y el JSON oficial (`_metadata` + `reflectors[]`). El formato sale de la extensión de la URL. El JSON aporta nombre DNS, IPv4 e IPv6 de cada reflector: con IP estática se usa la IP; si DVRef la resolvió desde un nombre, se usa el nombre y la IP queda como dirección equivalente.
- Nueva fuente oficial: `https://m17-project.github.io/hostfiles/M17Hosts.json`, por delante del TXT oficial.
- Validación estricta: IPv4 (cuatro octetos 0–255, sin ceros a la izquierda), IPv6 (`inet_pton`, sin zona; se admiten corchetes en entradas manuales), nombres DNS (RFC 1123; «1.2.3.999» no pasa por nombre) y puertos 1–65535. Los puertos distintos de 17000 se conservan tal cual.
- Cada registro descartado guarda la línea (o el número de registro en JSON) y la causa: faltan campos, designador no reconocido, dirección no válida, puerto no válido, sin dirección o registro mal formado. Los repetidos se cuentan aparte y no penalizan.
- Por fuente se muestran: formato, fecha de generación, fecha de descarga, antigüedad, válidos, descartados con su causa y ejemplos, y el último intento rechazado con su informe. Ese informe se guarda en disco (`*.attempt.json`) y sobrevive a un reinicio. Se sigue conservando la última copia válida de cada fuente.
- Fusión: dos fuentes coinciden si el puerto es el mismo y alguna dirección conocida coincide, así que la IP de DVRef y el nombre de Pi-Star ya no cuentan como diferencia. Una lista generada hace más de 7 días pasa detrás de las actuales, pero un espejo HTTP nunca va por delante de una fuente HTTPS. Un reflector que solo aparece en una lista desactualizada se marca.
- Discrepancias: lista revisable en Ajustes con lo que está en uso y lo que no se aplicó (puerto distinto, dirección distinta, nombre DNS frente a IP, destino verificado conservado, entrada manual conservada). Ninguna fuente, tampoco la oficial HTTPS, sustituye un destino verificado ni una entrada manual. El operador puede aceptar la dirección publicada con «Aceptar la dirección publicada» en el directorio.
- refcheck queda como fuente retirada y **desactivada por defecto**; si el operador la activa, la elección se guarda.
- Preferencias: no se borra nada. Se mantienen las fuentes desactivadas, los espejos propios, las entradas manuales, los destinos verificados y las cachés (la del TXT oficial conserva su nombre).

**App Transport Security (Resources/Info.plist)**
- Excepción limitada a `datafiles.2ham.link`: `NSExceptionAllowsInsecureHTTPLoads`, sin subdominios. Sin `NSAllowsArbitraryLoads`. El espejo HTTP sigue con la prioridad más baja y nunca sustituye direcciones HTTPS.
- `check_scripts.sh` y `build_app.sh` fallan si aparece `NSAllowsArbitraryLoads*` o si la excepción no es exactamente esa.
- Los errores de ATS y de certificado se explican con texto propio («bloqueada por App Transport Security…», «certificado TLS no válido…»), también en los directorios YSF/NXDN.
- Efecto en YSF/NXDN: el espejo HTTP de HP3ICC en datafiles.2ham.link también se puede descargar ahora. `datafiles.ddns.net` sigue bloqueado por ATS (no se pidió excepción para ese dominio).

**Medición con los datos reales del 19/12/2026** (misma lógica de fusión ejecutada en el navegador sobre los archivos originales)
- Antes: oficial descartada (69/250), 5 discrepancias, kn4oqw por delante de Pi-Star.
- Ahora: 251 reflectores (182 mrefd, 64 URFD, 5 VEX). JSON, TXT oficial y Pi-Star coinciden sin ninguna discrepancia. Quedan 4 diferencias, todas de kn4oqw (desactualizada): 3 a revisar (M17-777 y M17-MKE por puerto, M17-LEF por dirección) y una no comprobable (M17-MEX, nombre frente a IP). M17-155 ya no se cuenta. M17-MSK solo aparece en kn4oqw y se marca como tal.

**Pruebas**
- Nuevas: `M17DirectoryAuditTests` (12), 12/12 en el M5.
- Pasaron en el M5 las clases anteriores afectadas: `DirectoryTests` 3/3, `DirectorySourcesTests` 1/1 y `HostDirectoryTests` 3/3.
- Compilación de la app sin avisos («No Issues»).
- Las 5 pruebas anteriores del directorio M17 siguen sin cambios.
- No se tocaron motores de voz ni protocolos RX/TX.

**Pruebas reales registradas (operador, 19/12/2026, con 0.8.0)**
- P25, FCS y AllStarLink: RX y TX satisfactorias, incluido el Parrot ASL 55553.

## native-0.8.0 (candidata) — 2026-12-19 (fase H.1, con mejoras de referencia del MMDVMHost Dashboard 1.3.4 de HP3ICC)
Auditoría previa (0.7.3, campaña del M5 `app-20261216-212938`: 111 XCTest con 2 omitidas, 8 pruebas C sin fallos, arranque con memoria pico 320 MB).
- Ya existía y se conserva:
  - base RadioID en memoria con consulta O(1), carga en segundo plano y sustitución validada;
  - Gateway Activity en SQLite (una fila por comunicación, búsqueda, CSV, retención);
  - decodificadores DMR por ranura.
- Faltaba:
  - búsqueda por indicativo y una estructura compacta para RadioID;
  - estado de ranura en la app: había una sola «llamada en recepción», así que TS2 pisaba a TS1 y el fin de TS1 borraba TS2; el audio de dos ranuras se mezclaba;
  - origen de las comunicaciones, jitter, nivel, BER y RSSI;
  - nombre del operador en DMR;
  - filtros por protocolo, ranura y destino, y columnas ocultables;
  - y además el historial escribía en SQLite y consultaba 1000 filas **en el hilo principal** en cada inicio y fin de comunicación.

**Índice de identificaciones (DVDirectory/DigitalIDIndex)**
- Recorrido único del CSV en bytes. Un bloque de texto compartido, vectores ordenados por ID y por indicativo, búsqueda binaria.
- Estructura inmutable y `Sendable`: se sustituye entera bajo cerrojo, así que las consultas concurrentes ven el índice anterior o el nuevo.
- Mismas reglas de validez que antes, comprobadas registro a registro frente al analizador anterior. Con ID repetido vale el último, y se cuentan los repetidos y los descartados.
- Búsqueda rápida por ID o prefijo de indicativo en Ajustes. El nombre del operador DMR aparece en el historial y en las ranuras.
- Medición con 100 000 filas sintéticas (XCTest, compilación Debug del M5):
  - memoria: 43,4 MB antes y 4,1 MB después según la huella del proceso; índice exacto 5,9 MB;
  - consulta por ID: 140 ns frente a 169 ns (sin diferencia práctica);
  - carga: 519 ms frente a 1205 ms; el índice es más lento sin optimizar y la carga ocurre en segundo plano.
- La cifra Release con 300 000 filas la mide la prueba de arranque de la campaña (`SMOKE-RADIOID`).

**Ranuras DMR independientes (DVDMR/DMRSlotBoard, DMRSession)**
- RX TS1, TX TS1, RX TS2 y TX TS2 con estado propio: indicativo, nombre, ID, TG, duración, flujo, LC y métricas.
- Con las dos ranuras recibiendo a la vez suena la primera (o la preferida) y ambas se registran por separado. Antes el audio de las dos se intercalaba.
- Un flujo nuevo en la misma ranura sin terminador del anterior cierra el anterior. Antes su fila del historial quedaba «en curso».
- Se mantiene la política de TX: una sola transmisión, iniciada por el operador, y ninguna mientras alguna ranura recibe.
- Con perfil simplex ADN envía solo TS2; se indica en la vista.

**Origen y estadística (DVBackend/RXMetrics)**
- Origen: NET, LOCAL, RF (reservado al futuro módem) o N/D, con la vía (master, reflector o nodo). Nada recibido por internet se marca como RF.
- Métricas según lo que cada protocolo aporta:
  - jitter RFC 3550 sobre la llegada de los paquetes de voz frente al audio entregado;
  - nivel RMS y pico en dBFS;
  - pérdida, duplicados, fuera de secuencia, PLC y RTT;
  - BER solo en DMR, estimada con la FEC AMBE+2 (47 bits protegidos por trama, como MMDVMHost);
  - RSSI solo si el equipo de origen lo escribe en el DMRD (bytes 53–54).
- Lo no disponible se muestra «—». M17 no tiene jitter (búfer de reproducción); AllStarLink no tiene pérdida.
- **Corrección:** el porcentaje de pérdida mezclaba tramas y paquetes, lo que infravaloraba la pérdida de DMR (×3), YSF/FCS (×5) y NXDN (×4). Ahora se usan las tramas por paquete de cada protocolo.

**Last Heard (DVActivity/ActivityLog, ActivityStore)**
- En memoria (hasta 20 000 filas), con escritura agrupada en una cola de E/S propia. No hay SQLite en el hilo principal durante RX/TX.
- Identificadores asignados por la app. Las métricas en vivo no redibujan la tabla; la duración en el aire se actualiza cada segundo en la celda.
- Columnas nuevas: nombre, ID, TS, origen, jitter, nivel, RSSI y estado «en el aire». Las comunicaciones simultáneas quedan marcadas (⧉).
- Filtros por protocolo, ranura, destino y texto (indicativo, nombre o ID).
- Columnas ocultables con clic derecho en la cabecera; la elección se recuerda.
- Exportación CSV en segundo plano, con las columnas nuevas.
- Migración: ALTER TABLE de una base existente sin perder filas.
- Coste en el hilo principal por comunicación (100 comunicaciones con 5000 filas previas, Debug): 1,95 ms antes y 0,80 ms después. El disco ya no bloquea.

**Preparación para MMDVM dúplex (DVBackend/RadioModem)**
- Solo tipos (capacidades, medida RF, contrato), sin controlador: no hay hardware ni especificación verificada.

**Pruebas**
- 19 XCTest nuevas: índice frente al analizador anterior, búsqueda, validación, consultas concurrentes durante la sustitución, jitter, nivel, pérdida por protocolo, métricas N/D, TS1 y TS2 simultáneos por la sesión real, aislamiento, fin independiente, flujo interrumpido, política de TX, Last Heard, migración y rendimiento.
- Total: 130 XCTest (111 anteriores conservadas).
- La prueba de arranque mide el índice en Release y el CPU del motor DMR. El resumen de la campaña muestra las líneas `BENCH-` y `SMOKE-RADIOID`.

**Sin cambios:** motores de voz (Codec 2, AMBE 2400, AMBE+2 2450, IMBE 4400), núcleos C de protocolo, VPS, DVSwitch, Remote 0.4.0, F400, autenticación ADN, firma persistente, llavero, PTT, TOT y bloqueos de TX.

## native-0.7.3 — 2026-12-16 (corrección: desbordamiento de pila de test_iax2 con Apple Clang y ASan)
- **Fallo de 0.7.2 en la campaña del M5** (`app-20261216-211150`): las pruebas C de M17, Codec 2, vocoders, DMR, YSF, NXDN y P25 pasaron sin fallos. Después `test_iax2` abortó:
  - `AddressSanitizer: stack-overflow … in main test_iax2.c:768`, «Abort trap: 6», código 134.
- **Causa raíz** (medida con `-fstack-usage` y confirmada con el informe del M5):
  - Cada prueba declaraba en la pila una captura `cap` de ≈ 643 KB (400 datagramas de 1600 bytes).
  - Apple Clang a `-O1` integra todas las funciones de prueba en `main()`. Con AddressSanitizer los huecos de pila no se reutilizan y llevan zonas rojas.
  - Resultado: un marco de **9 177 208 bytes** en `main()`, por encima de los 8 MB de pila del hilo principal. El bp − sp del informe del M5 coincide (0x8C09D0).
  - Las 6 capturas nuevas de las pruebas del Parrot de 0.7.2 fueron las que superaron el límite.
  - GCC no integra esas funciones (marco máximo 3,9 MB), por eso pasó en Linux.
- **Solo afecta a las pruebas.** El código de producción no estaba implicado:
  - el estado de la llamada IAX2 se reserva con `calloc`;
  - el marco más grande del núcleo con ASan es de 296 bytes (`iax2_parse_ies`);
  - la app (Swift) no usa la captura de las pruebas.
- **Corrección:**
  - los datagramas capturados se reservan en el montículo (`cap_init`) y se liberan al terminar cada caso (`cap_done`; `cap_reset` al reutilizar);
  - `main()` necesita ahora ≈ 172 KB con ASan;
  - sin fugas con LeakSanitizer; pasa también con una pila de 1 MB.
- **Protección contra regresiones:** `test_iax2` se compila con `-Wframe-larger-than=262144`, que es error con `-Werror`. El archivo de 0.7.2 queda rechazado al compilar («stack frame size (9177208) exceeds limit»).
- **Informe de fallos:**
  - `Scripts/test.sh` conserva la salida de error de cada prueba C. Si hay un informe de un sanitizer, escribe «FALLO SANITIZER en <prueba>» con las líneas `ERROR: AddressSanitizer…`, `runtime error:` y `SUMMARY:`, y luego «FALLO C: <prueba> terminó con código N (señal S)».
  - Un `runtime error` de UBSan cuenta ahora como fallo, aunque UBSan continúe tras avisar.
  - `build_app.sh` muestra en el resumen una sección «sanitizers y señales» con esas líneas y los primeros marcos de la pila. Además incluye `test_iax2` en el resumen de pruebas, que antes faltaba. `validate.sh` también incluye `test_iax2`.
  - `C_SANITIZER_SELFTEST=1 Scripts/test.sh` comprueba el informe con un desbordamiento provocado. `check_scripts.sh` lo ejecuta en la verificación previa.
- **Ejecutado en el M5 antes de entregar** (Apple clang 21.0.0, ASan + UBSan, desde Xcode con `MacCSuiteTests`, opcional):
  - las 8 pruebas C, sin fallos: m17 517, m17_voice, dv_vocoder 2213, dmr 24 203, ysf 10 186, nxdn 30 059, p25 156, **iax2 273**;
  - el autodiagnóstico de sanitizers fue detectado;
  - informe en `Lab/results/mac-m5-20261216-c-sanitizers-073`.
- **Conservado:**
  - las 273 comprobaciones de IAX2 y las 110 XCTest;
  - nueva `MacCSuiteTests` (1, omitida salvo que exista `~/Downloads/HP6ELA – Development TEMP/pruebas-c-mac.habilitar`); total 111;
  - el número llamado `s` y el tratamiento del REJECT de 0.7.2, sin cambios.
- **Sin cambios** en el código de producción (C y Swift), en los demás protocolos, el VPS ni Remote 0.4.0.

## native-0.7.2 — 2026-12-16 (corrección de la conexión AllStarLink con el Parrot 2002)
- **Fallo de 0.7.1 en la prueba real del operador** (nodo 2002, App Authentication): CALLTOKEN 1, 8 retransmisiones, llamada remota 0, PING/PONG 0/0, sondeos/respuestas 11/0, fin «node timeout».
- **Causa raíz, con evidencia de paquetes** (sonda en vivo desde el M5 contra 13.216.50.205:4569; capturas en `Lab/results/asl-parrot-2002-20261217`):
  1. NEW con CALLTOKEN vacío → el nodo responde CALLTOKEN (32 caracteres, sin «?»; no es un Asterisk de serie).
  2. NEW con el token → el nodo responde **REJECT** a los ~80 ms, con llamada origen 0, destino 0, marca de tiempo 0 y la causa en texto en el IE 49: **«Called number missing»**.
  3. Cada retransmisión recibe el mismo REJECT.
  - **Defecto 1 (protocolo):** en App Authentication el NEW no llevaba CALLED NUMBER. ASL3 de serie lo trata como extensión `s`, pero el Parrot exige el elemento.
  - **Defecto 2 (núcleo):** el REJECT con destino 0 se descartaba en silencio, porque no nombraba nuestra llamada. Por eso el núcleo siguió retransmitiendo NEW y terminó en «sin respuesta del nodo».
  - **Descartado con evidencia:** credenciales y API ASL002 (la llamada nunca llegó a la autenticación; con un token inventado o sin token el rechazo es el mismo), DNS SRV (SRV 10 10 4569 → 13.216.50.205), puerto UDP de origen (estable en cada conexión), Network.framework frente a socket BSD y DSCP (mismo resultado), codificación del IE CALLTOKEN, números de llamada, secuencias y marcas de tiempo (el nodo aceptó todos).
- **Correcciones:**
  - App Authentication envía CALLED NUMBER `s`. Es la única extensión del contexto `[allstar-public]` de ASL3, y el laboratorio confirma que ASL3 de serie rechaza el número del nodo como extensión («No such context/extension»). `AllStarProfile.appAuthExtension` permite otra extensión o ninguna.
  - El núcleo IAX2 atiende un REJECT, HANGUP o INVAL «apático» (destino 0) mientras se establece la llamada: solo del par del socket conectado, solo para terminar el intento y sin acusarlo. Una llamada establecida no se ve afectada.
  - La causa se lee del IE 22 (CAUSE) y, si no existe, del texto del IE 49, como lo envía el Parrot.
- **Diagnóstico por etapas** (nunca se registran contraseñas ni tokens):
  - «API ASL002»: token obtenido o el error (contraseña, HTTP 429, transporte, llavero), sin tráfico IAX2.
  - «negociación IAX2»: hitos del núcleo (`NEW → CALLTOKEN → NEW con token → ACK del nodo → AUTHREQ → AUTHREP → ACCEPT → ANSWER`).
  - «rechazo del nodo»: con la causa del nodo.
  - «enlace perdido».
  - Contadores nuevos: tramas recibidas/enviadas y tramas ajenas descartadas.
- **Comprobado contra el Parrot real con 0.7.2** (la sesión de la app, sin credenciales, con un token ficticio y sin transmitir):
  - sin número llamado: «etapa rechazo del nodo: … Called number missing» en 0,3 s;
  - con `s`: el nodo pasa su comprobación y confirma la llamada (ACK), luego calla. Con un token ficticio no se puede ver más. La app lo explica como «probable token ASL002 descartado», marcado como no confirmado.
  - **Falta la prueba manual del operador con un token real:** solo ella muestra si el Parrot acepta la llamada.
- **Pruebas de regresión:**
  - C `test_iax2`: 273 comprobaciones (81 nuevas). Reproducen byte a byte el REJECT capturado, el CALLTOKEN de 32 caracteres, el ACK con silencio, el REJECT apático de chan_iax2, la inmunidad de una llamada establecida y la lectura del IE 49.
  - Contra el núcleo de 0.7.1, el mismo intercambio termina en «timeout» con 0 tramas recibidas y 7 retransmisiones; con 0.7.2, en «rejected: Called number missing», 2 tramas y 0 retransmisiones.
  - XCTest `AllStarParrotRegressionTests` (3) con el nodo en memoria en modo `parrot2002`. `AllStarSessionTests` exige ahora el número llamado `s`.
  - `LiveIAXProbeTests` (1): sonda en vivo, omitida salvo que exista `~/Downloads/HP6ELA – Development TEMP/iax-sonda-en-vivo.habilitar`.
  - Total: 110 XCTest (106 anteriores conservadas).
  - Laboratorio IAX2: 12/12 más los controles. Nuevos: el NEW de 0.7.1 sigue funcionando en ASL3 de serie, y el número del nodo como extensión es rechazado.
- **Sin cambios** en ASL002 (API), llavero, firma persistente, FCS, P25 ni los demás protocolos. VPS y Remote 0.4.0 intactos.

## native-0.7.1 — 2026-12-16 (corrección de compilación Swift de 0.7.0)
- **Fallo de 0.7.0 en el M5** (Xcode 27.3, Swift 6.4.4): `ReflectorController.swift:227` «failed to produce diagnostic for expression» en la llamada a `IAXSession(…)`.
- **Causa:** los proveedores de credenciales eran cierres literales dentro de un operador ternario (`auth == .appAuth ? { … } : nil`), en un método `@MainActor`.
  - El tipo esperado (`@Sendable () async throws -> String`, opcional) no llega con fiabilidad al cierre dentro del ternario.
  - El cierre se infería aislado al actor principal y no `Sendable`; el compilador no supo explicar esa incompatibilidad de aislamiento.
- **Corrección:**
  - `DVAllStar/AllStarCredentialProviders` construye los proveedores fuera de cualquier actor, con tipos `@Sendable` explícitos.
  - La lectura del llavero se inyecta como `SecretReader`; el controlador elige el proveedor con un `switch`, sin ternarios.
  - Un fallo del llavero se informa como `AppAuthError.keychain` (solo su descripción, nunca el secreto).
- **Dos errores reales más,** encontrados al compilar con Xcode 27.3 en el M5 una vez superado el primero:
  - `AppModel.reflectors` estaba duplicado (ya existía la lista de reflectores M17) y daba «Ambiguous use of 'reflectors'». La lista de controladores pasa a llamarse `reflectorControllers`.
  - `SRVRecord` no tenía inicializador público para las pruebas.
- **Prueba nueva:** `AllStarCredentialProviderTests` cubre el token, la contraseña ausente o vacía, el llavero bloqueado (sin solicitud a la API) y el secreto IAX. Total: 106 XCTest.
- **Sin cambios** en el núcleo C, ASL002, FCS, las correcciones P25 ni los demás protocolos.

## native-0.7.0 — 2026-12-16 (fase G: FCS y AllStarLink, nivel laboratorio)
- **Base preservada:** 0.6.2 (87/87 XCTest en el M5, Release ARM64, firma local persistente, 3 campañas de laboratorio). Las 87 XCTest y todas las pruebas C anteriores se conservan.
- **FCS (nivel L):**
  - red FCS de YSFGateway en `CDVYSF` (PING/INFO/DATA de 130 B/CLOSE, UDP 62500, servidor `fcsNNN.xreflector.net`);
  - mismos motores de voz YSF DN/VW, sin cambios; TX DN por defecto, VW seleccionable, RX DN/VW automática;
  - modo «FCS» en la app con directorio de salas (semilla FCSRooms.txt), favoritos, entradas manuales, conexión al abrir y diagnóstico.
- **AllStarLink (nivel L):**
  - núcleo IAX2 propio `CDVIAX` (RFC 5456): fiabilidad como chan_iax2, CALLTOKEN, MD5, µ-law, `RADIO_KEY`/`UNKEY`, texto;
  - sesión `DVAllStar` con App Authentication ASL002 (token de un solo uso, `client-id` UUIDv4 persistente, 1 solicitud/s) e IAX directo;
  - contraseña del portal y secretos IAX solo en el llavero; sin el método WebTransceiver retirado;
  - dirección por DNS SRV y directorio allmondb;
  - modo «ASL» con favoritos (Parrot 2002 sugerido), entradas manuales, controles de acceso y diagnóstico sin secretos ni tokens.
- **P25 (investigación de Chiriquí Link):**
  - defecto reproducible corregido: las tramas de anuncio de P25Gateway (ALGID 00 sin ESS) se silenciaban como cifradas, mientras MMDVMHost las reproduce; ahora se tratan como en claro;
  - el motor IMBE no cambia;
  - el diagnóstico de cada llamada muestra ALGID/KID, «ESS sin rellenar» y el pico decodificado, para distinguir silencio decodificado, llamada silenciada y problema de reproducción.
- **Pruebas:**
  - C: `test_iax2` (192), `test_ysf` con FCS (10 186), `test_p25` con ESS (156);
  - XCTest `PhaseGTests` (18 nuevas, 105 en total, pendientes de Xcode en el M5);
  - laboratorio: contraste con el `CFCSNetwork` real (53/0) y `Lab/iax` con Asterisk de serie y el dialplan ASL3 (10/10, más control negativo).
  - El laboratorio IAX2 encontró dos defectos del núcleo, corregidos con prueba de regresión: la subclase 0xFF de chan_iax2 y la tormenta de VNAK.
- **Sin cambios** en M17, DMR, YSF DN, NXDN, firma local, VPS ni Remote 0.4.0. Sin TX automática ni puentes. D-STAR sigue siendo la última fase.

## native-0.6.2 — 2026-12-15 (laboratorio fiable y criterios de aceptación; sin cambios en la app)
- **Causa de los resultados inconsistentes de 0.6.1** (`app-20261215-153804`): el Mac entró en reposo durante el laboratorio.
  - Las fechas de los archivos lo muestran: una TX de 22,6 s tardó 7,5 min, una prueba de reconexión de 9 s tardó 16 min, y la campaña duró 2 h 40 min en lugar de unos 12 min.
  - Los Parrot cerraron las llamadas a medias, y los clientes de laboratorio (reloj que cuenta el reposo) vieron saltos de tiempo y declararon el enlace perdido.
  - No es un fallo de la app. La app usa el reloj de actividad (`uptimeNanoseconds`), que se detiene en reposo, y reconecta al despertar.
- **La campaña anterior (`app-20261215-152435`) tampoco fue válida.** El laboratorio pYSF terminó con código 129 (SIGHUP) sin dejar evidencia; el resumen lo marcó como FALLO. La causa no pudo determinarse con los registros disponibles.
- **Laboratorio** (`Lab/lab_common.sh`, `run_protocol_lab.sh`, `run_pysf_lab.sh`):
  - mantiene el Mac despierto (`caffeinate`);
  - registra en cada ejecución el código de salida, la duración y si hubo reposo;
  - comprueba que los puertos UDP de los Parrot estén libres;
  - convierte las señales en fallos con la lista de procesos;
  - cierra la entrada estándar de los procesos en segundo plano;
  - reutiliza las copias locales verificadas de las referencias fijadas (MMDVMHost, YSFClients, P25Clients, pYSFReflector3…) sin descargarlas en cada ejecución.
  - Los clientes de laboratorio usan en macOS el mismo reloj que la app (`CLOCK_UPTIME_RAW`).
- **Criterios endurecidos:** validez de cada ejecución; degradación por número de tramas (antes una prueba de duplicados con 150/470 tramas pasaba); pYSF «omitido» cuenta como no superado.
- **Aceptación de la fase F:** `validate.sh` ejecuta 3 campañas de laboratorio consecutivas (`HP6ELA_LAB_RUNS`) y se detiene en el primer fallo.
- Sin cambios en el código de la app (Swift y C de producción) ni en las 87 XCTest.

## native-0.6.1 — 2026-12-15 (corrección: pruebas C con Apple Clang)
- **Fallo de 0.6.0 en la campaña del M5:** Apple Clang rechazó `Tests/CTests/test_p25.c` con `variable 'n2' set but not used` (`-Werror`). GCC no avisa de este caso y Xcode/XCTest no compila las pruebas C.
- **Corrección de la prueba, sin silenciar avisos:** `n2` suma el audio entregado en el escenario de pérdidas. Ahora se comprueba que vale 18 × 160 muestras: 15 tramas recibidas más 3 ocultadas, y el duplicado no aporta audio. Conserva todas las comprobaciones anteriores y añade una (p25: 150).
- **Auditoría con Clang:** las 24 fuentes C de las pruebas pasan `clang -Wall -Wextra -Werror` (incluidas las de P25 con `-Wstrict-prototypes -Wshorten-64-to-32`). Los clientes de laboratorio P25/YSF tampoco tienen avisos.
- **Validación previa a la entrega:**
  - `Scripts/test.sh` admite `C_SYNTAX_ONLY=1` (análisis del compilador de todas las fuentes C de las pruebas) y `C_ONLY=1`;
  - `Scripts/check_scripts.sh`, la primera etapa de `build_app.sh`, pasa ahora todas las pruebas C por el clang del sistema (Apple Clang en el Mac) con `-Werror`, con autoprueba del detector;
  - las pruebas C completas siguen en la etapa de pruebas.
- Sin cambios en la app, las fuentes C/Swift de producción ni las 87 XCTest.

## native-0.6.0 — 2026-12-15 (fase F: P25 autónomo y YSF VW)
- **Compatibilidad con pYSFReflector3 (HP3ICC):**
  - revisión del servidor (`INTEROP-PYSFREFLECTOR3.md`);
  - «Sala al conectar» opcional, enviada como opciones `YSFO` al estilo de YSFGateway `Options=`; nunca transmite voz;
  - aviso en el registro: en reflectores multisala, la primera TX con un DG-ID nuevo solo cambia de sala;
  - aviso en Ajustes si el TOT supera 180 s;
  - pruebas C, XCTest y laboratorio `Lab/pysf` con el reflector real en 127.0.0.1.
- **Carpeta temporal de entregas** «~/Downloads/HP6ELA – Development TEMP» (`HP6ELA_TEMP_DIR`):
  - `build_app.sh` deja ahí el paquete de diagnóstico y los respaldos del DMG;
  - `validate.sh` deja ahí sus registros;
  - nada va al Escritorio;
  - rutas con espacios y Unicode comprobadas en la verificación previa.
- **Voces de la campaña:** `Lab/voices/{sintesis,humana}.wav` (copias verificadas por SHA-256, no distribuidas). Si faltan, se usa `~/Downloads/hp6ela-voz`.
- **Correcciones de compilación detectadas en Xcode:**
  - macro compuesta `P25V_MAX_SAMPLES`;
  - prueba de la fase E que exigía P25 no operativo.

- **P25 fase 1 autónomo** (nivel L, laboratorio): núcleo C propio `Sources/CDVP25` (registros de red P25Gateway/P25Reflector 0x62–0x73 y 0x80, sondeo `0xF0` + indicativo ×3 al enlazar y cada 5 s, desenlace `0xF1` ×3, reconexión con retroceso) y sesión Swift `DVP25` sobre el mismo protocolo de sesión que YSF/NXDN. Vocoder **IMBE local** (mbelib-neo, sin servicios externos). Llamadas de grupo en claro al TG enlazado; las cifradas se silencian. ID de origen P25 = DMR ID del perfil activo, o uno propio.
- **Directorio P25** (Pi-Star P25_Hosts.txt, datos DVRef), favoritos, hosts manuales, conexión al abrir opcional y reconexión automática. Sin semilla incluida: el directorio se descarga o se añade el reflector a mano. Indicativos de origen desde la base local RadioID DMR (nunca inventados).
- **YSF VW** (voz FR, IMBE): la recepción detecta DN/VW por el FICH (DT=3) y lo muestra en la llamada; selector **DN / VW** para la TX (se aplica en el siguiente PTT; cambiarlo termina la TX en curso).
- **Diagnóstico independiente por protocolo:** el texto de diagnóstico de P25 incluye ID, TG, estado del núcleo, sondeos/respuestas y última TX/RX; el de YSF indica el modo de TX y la detección automática en RX.
- **PTT y TOT:** P25 usa el mismo PTT simplificado (ratón y teclado), «Solo recepción» voluntario, exclusión mutua de modos, TOT configurable con contador, aviso 10 s antes y obligación de soltar tras el corte (`TXSupervisor`).
- **Pruebas:** C `test_p25` (149) y 9 comprobaciones VW nuevas en `test_ysf`; XCTest `PhaseFTests` (9: sesión P25 con eco, sin respuesta nunca enlaza ni transmite, validación, registros como P25Gateway, VW con detección automática, DN sin cambios, directorio P25, enlazar YSF/NXDN/P25 nunca transmite solo). Laboratorio: contraste bit a bit con MMDVMHost (CP25Audio, AMBEFEC, YSFPayload) y plantillas de MMDVMHost/DroidStar; P25Parrot e YSFParrot oficiales (eco idéntico, degradación, reconexión).
- **Sin cambios** en M17, DMR, YSF DN, NXDN (salvo el selector DN/VW), firma local, VPS ni Remote 0.4.0. Sin TX automática ni puentes entre protocolos. D-STAR sigue siendo la última fase.

## native-0.5.3 — 2026-12-12 (PTT de M17; TOT supervisado)
- **Corrección M17:** el modo de conexión CONN/LSTN se deriva de «Solo recepción» (`M17LinkMode`). Se retira el interruptor «Solo escucha (LSTN)»; el campo `listenOnly` de los ajustes queda solo por compatibilidad de lectura. Cambiar «Solo recepción» con un enlace M17 activo lo restablece en el modo correcto, sin transmitir.
- **TOT (M17, DMR, YSF, NXDN):** `TXSupervisor` común con aviso sonoro 10 s antes del límite, una sola vez por transmisión, y obligación de soltar el PTT tras un corte por TOT («Corte por TOT: suelte el PTT…» en los bloqueos). Contador del tiempo restante compartido (`TOTCountdown`) en los paneles de los cuatro protocolos.
- **Pruebas:** `PTTSupervisionTests` (8). Comprobación previa nueva: ninguna vista ni modelo vuelve a usar `settings.listenOnly`.
- **Sin cambios** en los núcleos C, vocoders, protocolos de red, DMR (salvo el aviso de TOT y la regla de soltar), firma local, VPS ni Remote 0.4.0.

## Documentación — 2026-12-11 (resultados reales; el código sigue siendo native-0.5.2)
- TEST-RESULTS.md: compilación Release ARM64 de 0.5.2 en el M5 (resultado global OK; cifras tomadas de `Lab/results/app-20261210-051546/`) y QSO DMR de Native 0.4.4 con HP3ICC.
- Niveles actualizados en README, MATRIX-RX-TX, BENCHMARK-UNIFIED-RADIOS y ROADMAP: DMR Q, M17 R, YSF DN C, NXDN C.
- Corrección: BENCHMARK y ROADMAP del 2026-12-11 dejaban DMR en el nivel R con la TX al Parrot pendiente. El QSO real con HP3ICC ya lo había superado (Native 0.4.4).
- Corrección: MULTIPLATFORM-ARCHITECTURE y ROADMAP atribuían la ruta remota por SSH a «la 0.4.4». Esa ruta es de **HP6ELA Digital Voice Remote 0.4.0**, otra aplicación. Se distinguen Remote 0.4.0 y Native 0.4.x en README, ARCHITECTURE, ACCEPTANCE, BUILD, DMR-ADN-DESIGN, LEGAL-DEPENDENCIES, RESEARCH, SECURITY, SOURCES, THIRD-PARTY-NOTICES, USER-GUIDE, PROGRESS y TEST-RESULTS.
- Principios fundamentales del operador incorporados a ROADMAP.md y OPEN-SOURCE-STRATEGY.md.
- Observación registrada (no bloqueante): aviso de AppKit por operación reentrante en un delegado de `NSTableView` durante la prueba de arranque.
- Sin cambios en `Sources/`, `Tests/`, scripts ni VPS.
- Nota de lectura: en las entradas anteriores, «la 0.4.0» referida a SSH, VPS, DVCore, «remota» o a código copiado designa a **HP6ELA Digital Voice Remote 0.4.0**; «0.4.0» en las entradas native-0.4.x designa a **Native 0.4.0**.

## Planificación — 2026-12-11 (solo documentación; el código sigue siendo native-0.5.2)
- Comparativa de Unified Radios, DroidStar y HP6ELA, con niveles de estado I/L/C/R/Q: `BENCHMARK-UNIFIED-RADIOS.md`.
- Estrategia de código abierto, gobierno, reproducibilidad y distribución: `OPEN-SOURCE-STRATEGY.md`.
- Arquitectura por capas para macOS e iOS/iPadOS, vocoders modulares, modos autónomo/remoto/híbrido y Push to Talk con relé de aviso autohospedado: `MULTIPLATFORM-ARCHITECTURE.md`.
- Licencias y patentes por vocoder, opciones para AMBE+2 hasta 2028-05-20 y requisitos previos a cualquier publicación: `LICENSING-AND-PATENTS.md`.
- `ROADMAP.md` reorganizado: cierre de la fase E, F (P25, YSF VW), G (FCS, AllStarLink), H (paridad de uso), I (D-STAR, última fase de protocolos), J (híbrido), K (2.0.0) y líneas paralelas iOS, código abierto e investigación. El texto anterior se conserva como historial.
- Sin cambios en `Sources/`, `Tests/`, scripts, VPS ni en HP6ELA Digital Voice Remote 0.4.0.

## native-0.5.2 — 2026-12-10 (segunda corrección de compilación)
Resultado de 0.5.1 en el M5: los núcleos C pasaron sus 67 089 comprobaciones. Swift falló en `DMRController.swift:404:41`: «value of optional type 'AppModel?' must be unwrapped».

- **Causa:** en 0.5.1 corregí las líneas 105 y 318 con una sustitución global. Esa sustitución también cambió la 404, en `sendServiceCall`, donde `app` sí es la propiedad opcional porque no hay `guard let app` en esa función.
- **Corrección:** `sendServiceCall` desenvuelve `app` con `guard let app else { … }` (sin desenvolver a la fuerza). Las líneas 105 y 318 siguen como en 0.5.1.
- **Auditoría** de las 158 referencias a `app` en `DMRController` y `ReflectorController`, que es el controlador de YSF y NXDN:
  - se comprobó, función por función, si `app` está desenvuelto en ese ámbito;
  - 0 problemas;
  - el mismo detector reproduce exactamente los errores del compilador en 0.5.0 (105 y 318) y en 0.5.1 (404).
- **Comprobación previa nueva:** el detector (`Lab/compat/swift_optional_scope.py`) forma parte de `Scripts/check_scripts.sh`, con su autoprueba de muestras positivas y negativas. Se ejecuta antes de compilar Swift.
- **Usos de `totSeconds`:** revisados uno a uno: M17, DMR (conexión, PTT y llamada de servicio), YSF y NXDN (conexión, preparación y PTT), vistas y Ajustes.
- **`armed` en DMR:** es el indicador automático de «micrófono preparado». No hay armado manual en el PTT, el Parrot 9990, el TG 4000, las llamadas privadas ni el cambio de destino. Se corrigió un comentario obsoleto en `setTarget`.
- **Compilación en Xcode antes de entregar:** al compilar el paquete en Xcode 27.2 en el M5 aparecieron 9 errores más en `ReflectorViews.swift:298`. Eran `@State private var addID = "", addName = "", addHost = "", addPort = ""`: Swift no admite un envoltorio de propiedad sobre una declaración de varias variables, y por eso tampoco existían `$addID`, `$addName`, `$addHost` ni `$addPort`.
  - Corrección: cuatro declaraciones `@State` separadas, solo en esa línea.
  - Después de la corrección, Xcode (Debug, «My Mac») compiló la aplicación y las pruebas: **0 problemas y 68/68 XCTest superadas**.
  - Comprobación previa nueva: `Lab/compat/swift_wrapper_decl.py`, incluida en `Scripts/check_scripts.sh` con muestras positivas y negativas. Reproduce el error en el código anterior.

**Sin cambios:**
- núcleos C, vocoders y protocolos;
- PTT simplificado, TOT y protecciones automáticas;
- firma local, llavero, RadioID, directorios y favoritos;
- las 68 XCTest.


## native-0.5.1 — 2026-12-10 (corrección de compilación de 0.5.0)
Resultado de 0.5.0 en el M5 (Xcode 27.2, Swift 6.4.2, macOS 27.2.1):
- **Núcleos C:** todos superaron sus pruebas, 67 089 comprobaciones sin fallos:
  - M17: 517;
  - vocoders: 2213;
  - DMR: 24 203;
  - YSF: 10 097;
  - NXDN: 30 059.
- **Swift:** la compilación falló en `DMRController.swift:105` y `:318`. Se usaba `app?.settings` donde `app` ya era una constante no opcional (desenvuelta con `guard let app`).

**Correcciones:**
- `DMRController`: `app.settings.totSeconds` en la conexión y en el PTT. Es el único error que informó el compilador.
- **Revisión preventiva** de los módulos Swift nuevos. No se encontraron más usos de `?.` sobre valores no opcionales. Se simplificaron las vistas YSF/NXDN, Ajustes y directorio: los textos se componen en funciones (`HostText`) y no dentro de los cuerpos SwiftUI. Así se evitan expresiones de tipo ambiguo y el límite de tiempo de comprobación de tipos. El título del selector de reflector o TG es ahora un `String` explícito.
- **Llavero:** la clave opcional de RadioID solo se lee cuando hay que descargar y existe.
- **Micrófono:** cambiar de micrófono lo reinicia también en DMR, YSF y NXDN (antes solo en M17).

**Sin cambios:**
- núcleos C, vocoders y bibliotecas;
- PTT simplificado, TOT y protecciones automáticas;
- firma local y llavero;
- RadioID, directorios y favoritos;
- las 68 XCTest.

Sin funciones nuevas. El paquete Swift sigue en modo de lenguaje 5 (`swift-tools-version: 5.10`) con el compilador Swift 6.4.


## native-0.5.0 — 2026-12-10 (fase E: PTT simplificado, firma estable, YSF DN y NXDN autónomos)
**Punto de partida:** 0.4.4 validada en el M5. Hubo un QSO real en ADN con HP3ICC, que confirmó audio perfecto y cero pérdidas en ADN Systems. Es la referencia de interoperabilidad DMR bidireccional (no es todavía una campaña prolongada de estabilidad).

**PTT como un transceptor** (decisión del operador del 2026-12-10: se mantiene el modelo simplificado):
- **Retirado:**
  - AUTORIZO-TX;
  - el armado manual.
- **Disponible:**
  - El PTT funciona con una sesión válida y un destino.
  - Se puede cambiar de TG, TS, reflector o DG-ID sin volver a autorizar.
  - Opción general «Solo recepción».
  - TOT configurable de 30 a 600 s (180 por defecto).
- **Protecciones automáticas que se mantienen:**
  - **Núcleo:** la TX solo está habilitada en el núcleo C durante la transmisión y con enlace.
  - **Fin automático de la TX:** por pérdida de enlace, suspensión, cambio de modo, cambio de destino o DG-ID, y cierre.
  - **Sin TX automática:** la conexión, la reconexión, el arranque y la compilación nunca transmiten.
  - **Exclusión mutua:** un solo modo de red activo, así que nunca hay TX simultánea en dos protocolos.
  - **Barra espaciadora:** con un campo de texto activo, escribe y no transmite. Soltarla siempre termina un PTT mantenido.

**Credenciales y firma** (TN3127):
- **Causa de las peticiones del llavero:** la firma ad hoc cambia en cada compilación.
- **Firma:**
  - Identificador estable `net.hp6ela.digitalvoice.native`.
  - `build_app.sh` usa por orden: SIGN_ID > Developer ID > Apple Development > identidad local > ad hoc.
  - `--firma-local` crea una identidad autofirmada solo para firma de código (`Scripts/crear_firma_local.sh`).
- **Guardado de la contraseña:** borra y vuelve a crear el elemento, así que la lista de acceso queda con la firma actual.
- **Lectura:** el llavero se consulta una vez por ejecución.
- **Sin cambios:** compatibilidad con PASS (SelfService).
- **Nunca en texto plano:** ni en UserDefaults, ni en registros, ni en diagnósticos.

**YSF DN autónomo** (`Sources/CDVYSF`, `Sources/DVYSF`):
- **Tramas:** FICH, CSD, DCH y VCH de VD modo 2 (RX y TX) y VD modo 1 (RX).
- **Red y enlace:** red YSFD; enlace YSFP/YSFU con sondeo cada 5 s, pérdida a los 30 s y reconexión con espera creciente.
- **Voz:** AMBE+2 con el motor existente.
- **DG-ID:**
  - TX 00–99 en el FICH, guardado por reflector.
  - RX: silenciador local (00 = abierto).
  - Se muestra el DG-ID recibido.
- **Llamadas:** contador de 7 bits para pérdidas, duplicados y paquetes tardíos; ventana tras el fin contra llamadas fantasma.
- **Diferido:** VW y FCS no se decodifican (fases F y G).

**NXDN autónomo** (`Sources/CDVNXDN`, `Sources/DVNXDN`):
- **Red y enlace:** red NXDNP/NXDNU/NXDND como NXDNGateway, con cabecera y terminador idénticos bit a bit a los de NXDNGateway.
- **Tramas:**
  - LICH con paridad;
  - SACCH con CRC6 y superbloque VCALL;
  - FACCH1 con CRC12.
- **Voz:** AMBE+2 con los parámetros de 49 bits de mbelib-neo (sin FEC en red, verificado contra CNXDNAudio).
- **Llamadas:** solo grupo al TG enlazado; continuidad por la posición del superbloque.
- **Identificación:** NXDN ID 12345 por defecto.

**Directorios multiprotocolo** (`DVDirectory/HostDirectory.swift`):
- **Operativos:** YSF y NXDN.
- **Preparados:** P25, DCS y FCS, sin ofrecerlos.
- **Fuentes:**
  - Pi-Star HTTPS (datos DVRef);
  - API de DVRef opcional (requiere contacto; respeta el límite de una consulta cada 6 h);
  - HP3ICC por HTTP, marcado como tal, con descubrimiento del archivo en el índice. No respondió desde el entorno de desarrollo, así que no se fijaron nombres de archivo.
- **Validación HostGuard:** HTML, tamaño, campos, puertos, mínimos, líneas inválidas y caídas bruscas.
- **Actualización:**
  - atómica por fuente, con copia «last-known-good»;
  - automática (6, 12 o 24 h) o manual.
- **Conflictos:** sin sustituciones silenciosas; se muestran como conflicto.
- **Entradas manuales y favoritos:** se conservan en cada actualización.
- **Búsqueda:** por número, nombre, país o dirección, con orden Panamá > Latinoamérica > España.
- **Favoritos sugeridos:** YSF 24542, 09140 y 31113; NXDN 7144 y 9140. Datos verificados; nada se conecta solo.

**Identificación por ID** (`DVDirectory/RadioIDDirectory.swift`):
- **Fuente:** `user.csv` (DMR) y `nxdn.csv` (NXDN) de RadioID, según su política de uso personal, como mucho una descarga al día.
- **Datos:** caché local; clave personal opcional en el llavero.
- **Búsqueda:** sin bloquear el audio.
- **ID no registrado:** se muestra como número y nunca se inventa un indicativo.
- **Dónde aparece:** DMR y NXDN muestran el indicativo resuelto.

**Interfaz:**
- **Selector de modos:** M17, DMR, YSF DN y NXDN.
- **Cada modo tiene:**
  - su tarjeta de enlace, destino, favoritos y directorio;
  - RX/TX;
  - niveles de micrófono y de recepción;
  - contadores;
  - motivo exacto del bloqueo de TX;
  - diagnóstico copiable sin credenciales.
- **Encabezado:** muestra el modo activo con su destino.
- **Volumen y ganancia:** se recuerdan por modo.
- **Ajustes:** nueva pestaña «Directorios e IDs».
- **Protecciones de MenuBarExtra y SwiftUI:** sin cambios.

**Validación:**
- `Lab/protocols/run_protocol_lab.sh` forma parte del comando único:
  - contraste bit a bit contra MMDVMHost, YSF2DMR y NXDNGateway, con controles negativos;
  - YSFParrot y NXDNParrot oficiales en 127.0.0.1, con voz humana y sintética: eco idéntico bit a bit, degradación y reconexión.
- Pruebas en C nuevas, con ASan/UBSan: `test_ysf` y `test_nxdn`.
- XCTest nuevos: PhaseETests (sesiones, DG-ID, directorios y RadioID), solo con API pública.

**No modificado:**
- algoritmos DMR y M17;
- vocoders;
- bibliotecas ARM64 (no se recompilan);
- VPS y app remota.


## native-0.4.4 — 2026-12-09 (corrección de compilación de XCTest de 0.4.3)
**Resultado de 0.4.3 en el M5:**
- Verificación previa 9/9, simulación 15/15, M17 517/517, vocoders 2213/2213, DMR 24 203/24 203.
- La app y todos los módulos compilaron.
- Falló una sola línea de las pruebas: `PhaseDTests.swift:245`, «'DMRCall' initializer is inaccessible due to 'internal' protection level» (`ParrotEchoWatchTests`).

**Corrección:** `@testable import DVDMR` en `PhaseDTests.swift`, como ya hacen las pruebas de `DVBackend`, `DVLocalBackend` y `DVVocoder`. El inicializador de `DMRCall` sigue siendo interno: la API pública no cambia.

**Revisión del resto de pruebas nuevas:** todo lo que usan desde otros módulos es público:
- en `DVDMR`: `DMRTXStats`, `ParrotEchoWatch` (`init(timeout:)`, `state`, `txEnded`, `rxStarted`, `rxEnded`, `check`, `description`), `DMREvent.txProgress`, `DMRTXPolicy(allowLabHosts:)`, `DMRTalkgroup.parrot`;
- en `DVAppState`: `PTTKeyPolicy`, `PTTKeyContext` y `PTTKeyAction`.

No se elimina ninguna prueba (59 previstas). Sin cambios en el código de la app, los motores C ni los vocoders.

## native-0.4.3 — 2026-12-09 (PTT DMR, diagnóstico de TX y encabezado)
**Resultado de 0.4.2 en el M5:**
- Conexión y autenticación reales con ADN Systems Panamá 7141 (ESSID 05, SelfService).
- Recepción real registrada: ID 7140001 → TG 7144, TS2, 3,2 s, backend autónomo.
- Problema: no se oía el eco del Parrot 9990.

**Defectos encontrados en el código y corregidos:**
1. **Barra espaciadora sin efecto en DMR.** El monitor de teclado solo actuaba con la TX de **M17** armada (`model.armed`); el armado DMR es `model.dmr.armed`.
   - Ahora decide `DVAppState.PTTKeyPolicy` con el armado del modo activo.
   - Con la TX armada, la tecla de PTT funciona **aunque un campo de texto tenga el foco**: se consume y no escribe. Antes, tras escribir un TG en «TG o ID», la barra espaciadora escribía un espacio.
   - Sin armar, la tecla se comporta como siempre y, fuera de un campo de texto, se informa de que la TX no está armada.
   - Solo actúa en la ventana principal (no en Ajustes, donde se graba el atajo).
2. **PTT rechazado sin explicación.** El botón y `pttDown` volvían en silencio si la TX no estaba armada, no había sesión o existía algún bloqueo.
   - Ahora cada rechazo muestra y registra el motivo exacto (máximo un registro por motivo cada 5 s).
   - La autorización pública indica dónde activarla: Ajustes → Transmisión → AUTORIZO-TX.
3. **Errores de envío invisibles.** Se ignoraba el código de retorno de `dmrhb_send_dmrd` y las tramas de micrófono de tamaño incorrecto se descartaban sin dejar rastro. Ahora se cuentan, con el motivo.
4. **Encabezado:** mostraba siempre «M17» y el estado del enlace M17. Ahora sigue el modo activo: en DMR, indicativo y master del perfil DMR, y estado conectado, desconectado, reintento, rechazado o TX ACTIVA.
5. **Etiqueta del historial:** los eventos técnicos sin protocolo explícito se marcaban «M17». Ahora llevan el del modo activo.

**Indicadores y diagnóstico de TX DMR:**
- Franja de estado: TX desarmada, TX ARMADA o **TX ACTIVA** con destino, TS, ráfagas y DMRD enviados.
- Nivel de micrófono con valor en dBFS y aviso si no hay señal.
- Contadores de toda la cadena (`DMRTXStats`): tramas del micrófono → AMBE+2 → ráfagas de voz → DMRD enviados (cabecera, voz y terminador), más tramas descartadas y errores de envío. Se ven en vivo y al terminar.
- **Eco del Parrot** (`ParrotEchoWatch`, TG 9990–9999 en llamada de grupo): «esperando», «recibiendo» o «recibido» con tramas y duración. A los 15 s sin eco indica si el master no devolvió **ningún** paquete desde el fin de la TX o si solo llegaron otras llamadas, y si la cadena local funcionó o qué falló.
- Cada TX deja en Gateway Activity su resumen y, si los hay, los problemas locales.
- **Copiar diagnóstico DMR:** estado del núcleo (datagramas y DMRD de entrada y salida, NAK, pings), destino, armado, política, permiso y nivel del micrófono, bloqueos, última TX, eco y última RX. **No incluye contraseñas ni PASS.**

**Pruebas:**
- Nuevas: `PTTKeyPolicyTests` (5), `ParrotEchoWatchTests` (3) y `testTXStatsAndParrotEchoDetection`.
  - Contra el master en memoria: 30 tramas, 1 descartada, 10 ráfagas, 12 DMRD, 0 errores y eco detectado con origen 1234567.
- La prueba de arranque exige además 12 DMRD, 0 errores, cabecera y terminador.
- Total previsto: 59 XCTest.

**Protecciones de TX sin cambios:** bloqueo por defecto, AUTORIZO-TX, armado con confirmación de master, TG y TS, TOT de 180 s, desarme al cambiar de destino o al suspender, y reconexión sin TX. Sin cambios en los motores C ni en las bibliotecas.

## native-0.4.2 — 2026-12-09 (bloqueo en la prueba de arranque de 0.4.1)
Resultado de 0.4.1 en el M5: verificación previa 9/9, simulación de fallos 15/15, pruebas C OK, XCTest 44/44, 0 advertencias, compilación y paquete .app OK. La prueba de arranque no terminó en 25 s.

**Diagnóstico** (`hang-sample.txt`, `smoke.log`):
- **No era un interbloqueo.** El hilo principal estaba ocupado en las 827 muestras, siempre dentro de un observador de la run loop de SwiftUI (`NSRunLoop.flushObservers`), sin esperar a nada: un **bucle activo** (livelock).
- `smoke.log` vacío: la tarea de la prueba de arranque no llegó a ejecutarse (la cola principal nunca se vaciaba); la salida con búfer se perdió al terminar el proceso.
- **Ciclo:**
  1. `AppMenuBarExtrasController.updateMenuBarExtras` → `MenuBarExtraController.updateConfiguration` asigna `NSStatusItem.isVisible`.
  2. KVO → `MenuBarExtraController.observeValue` → setter del binding `isInserted` (App.swift:82) → `model.settings.menuBarExtra = $0`.
  3. Observation llama a `ObservationRegistrar.willSet(\.settings)` aunque el valor sea el mismo. Se invalidan todas las vistas que leen `settings`, incluida la escena: `GraphHost.flushTransactions` → `AppGraph.graphDidChange` → vuelta al paso 1.
- **Origen:** introducido en 0.4.0 con `MenuBarExtra(isInserted:)`; 0.3.0 no tenía barra de menús.
- **Descartados por la muestra** (no aparecen en ella): llavero, SMAppService, directorio multifuente, motor de audio y colas DMR. El cierre (`shutdown`) tiene esperas acotadas que ya existían en 0.3.0.

**Corrección:**
- Nuevo módulo `DVAppState` (solo Observation, sin interfaz) con `MenuBarInsertion`.
  - El binding de `MenuBarExtra` lee y escribe ese objeto, no `settings`.
  - Un eco de AppKit con el mismo valor solo se cuenta: no hay `willSet`, no se invalida nada y el ciclo termina en la primera vuelta.
  - Un cambio real (el usuario quita el icono) se aplica fuera de la actualización en curso y se guarda una sola vez en los ajustes.
  - El interruptor de Ajustes sigue funcionando en ambos sentidos.
  - La escena ya no lee `settings` entero.
- `DMRController.refreshPasswordState` y el diálogo de confirmación de TX ya no escriben valores idénticos.

**Diagnóstico de la prueba de arranque** (`MainThreadWatchdog` en `DVAppState`):
- La salida va línea a línea y arranca en `App.init`, antes que cualquier escena. Marcas `SMOKE-INICIO` y `SMOKE-ETAPA`.
- **Vigilante del hilo principal:** latido a la cola principal; si no vuelve en 5 s, `SMOKE-HILO-PRINCIPAL-SIN-RESPUESTA` con la etapa. No termina el proceso.
- `build_app.sh` distingue cuatro casos:
  - hilo principal sin respuesta (bloqueo o bucle);
  - prueba terminada pero proceso que no sale (tareas o servicios pendientes en el cierre);
  - app que no llegó a iniciar la prueba;
  - sin marca.
- Añade al informe las funciones propias más frecuentes de la muestra.
- Exige `SMOKE-HILO-PRINCIPAL-OK` (0 bloqueos, latidos recibidos, barra de menús sin cambios espurios) y `SMOKE-BARRA-MENUS`.
- **El límite de 25 s no cambia.**

**Pruebas de regresión** (`MenuBarLoopTests`, 6 nuevas; total previsto 50 XCTest):
- **Control negativo:** el patrón de 0.4.1 reproduce el bucle (1000 ciclos, el tope).
- `MenuBarInsertion` converge con 0 invalidaciones.
- 500 ecos sin notificaciones ni escrituras en los ajustes.
- Un cambio real se aplica una vez y converge.
- El vigilante detecta un bloqueo de 1 s una sola vez y no da falsos positivos.
- La clasificación de la etapa de arranque se comprobó con ejecutables simulados: bloqueo, cierre pendiente, sin inicio, correcto y vigilante con bloqueos.

Sin cambios en los motores C, en M17, DMR ni en los vocoders. Se reutilizan las bibliotecas ARM64. Las protecciones de TX quedan intactas.

## native-0.4.1 — 2026-12-09 (corrección de 0.4.0 en el M5)
Resultado de 0.4.0 en el M5: SHA-256, respaldo del DMG 0.3.0, bibliotecas ARM64, M17 517/517 y vocoders 2213/2213 OK. Fallaron la compilación de `test_dmr` y el informe de diagnóstico.

**Error 1: `sprintf` obsoleta en el SDK de macOS 27.2** (`Tests/CTests/test_dmr.c:19`, error con `-Werror`).
- `hex32` ahora convierte a hexadecimal con una tabla de dígitos, sin funciones de formato. Recibe la capacidad del búfer y exige 65 bytes.
- No se desactivó `-Werror` ni se suprimió ninguna advertencia.

**Error 2: `STAGE_NAME?: unbound variable` en `build_app.sh`.**
- **Causa:** en `«$STAGE_NAME»`, el carácter «»» empieza por el byte C2. Con el ctype de macOS ese byte cuenta como letra («Â»), así que Bash leyó el nombre `STAGE_NAMEÂ`. Con `set -u`, la propia trampa de salida abortó antes de comprimir el informe.
- **Reproducido en Linux** con un locale de un byte (ISO-8859-1): mismo mensaje.
- **Corrección:**
  - todas las variables junto a texto no ASCII van entre llaves;
  - la trampa desactiva `set -u` mientras escribe el informe;
  - comprueba que el `.tar.gz` se puede leer;
  - si el Escritorio no está disponible, deja el informe junto a los resultados;
  - en caso de fallo solo borra el DMG creado por esa misma ejecución. Antes borraba `dist/*.dmg` aunque fuera de una versión anterior.

**`build_app.sh` dividido en etapas (funciones) con inyección de fallos.**
- `HP6ELA_SIMULAR_FALLO=<etapa>[:variable]` provoca el fallo al empezar la etapa elegida, sin ejecutar las anteriores; tarda segundos y no compila nada.
- `HP6ELA_INFORME_DIR` y `HP6ELA_RESULTADOS_DIR` permiten elegir dónde dejar el informe y los resultados.
- El cuerpo de cada etapa es el de 0.4.0, sin cambios.

**Nuevo `Scripts/check_scripts.sh`, primera etapa de `build_app.sh`.**
- Sintaxis de todos los scripts con cada Bash disponible (`/bin/bash` 3.2 en macOS).
- Variables seguidas de texto no ASCII sin llaves.
- Construcciones de Bash 4 o posteriores, y herramientas solo GNU en los scripts que se ejecutan en el Mac.
- Funciones C obsoletas o retiradas en el SDK de macOS (`sprintf`, `vsprintf`, `tmpnam`, `tempnam`, `mktemp`, `syscall`, `valloc`, `vfork`, `gets`) en `Sources/`, `Tests/` y `Lab/`.
- El detector se prueba con muestras positivas y negativas.
- Simulación de fallos en las 12 etapas, más 3 fallos por variable no definida, con cada Bash: en todos los casos el `.tar.gz` debe existir, poder leerse y contener la línea RESULTADO de esa etapa.
- Aplicado al árbol 0.4.0, detecta los dos errores del M5. Una prueba de mutación (reintroducir el defecto) lo detecta también en tiempo de ejecución.

**Auditoría del código C** (`Lab/compat/macos-sdk-deprecations.h` emula fuera de macOS las declaraciones obsoletas del SDK):
- 34 compilaciones (gcc y clang) de todo el C propio con `-Werror`: sin hallazgos aparte del `sprintf` ya corregido;
- C++ del laboratorio: limpio.
- Las únicas advertencias de obsolescencia proceden del código de terceros de MMDVMHost (`Utils.cpp`, `sprintf`), que solo se compila en el laboratorio, ahora sin `-w`: las advertencias quedan visibles en el registro.

**Campaña:**
- con `set -e`, un fallo de `xcheck_dmr` cortaba la campaña sin registrar la fila; ahora se captura el código;
- se sustituyó `| head` por `sed -n` donde podía haber SIGPIPE con `pipefail`;
- `-DUSE_DMR=` evita la advertencia de macro redefinida.

Sin cambios en los algoritmos DMR, M17 ni en los vocoders. Se reutilizan las bibliotecas ARM64. TX pública bloqueada por defecto. El VPS y la 0.4.0 remota no se tocaron.

## native-0.4.0 — 2026-12-09 (fase D: DMR autónomo con ADN Systems)
Incluye las correcciones pedidas tras validar 0.3.0 en el M5 (lo que habría sido 0.3.1).

**Correcciones de 0.3.0**
- **Aviso «el ejecutable no contiene el motor de vocoders»: era un falso positivo de la auditoría.**
  - Causa: `nm -U | grep -q` bajo `set -o pipefail`. `grep -q` termina al primer resultado, `nm` recibe SIGPIPE (141) y pipefail da la tubería por fallida.
  - Comprobado en el ejecutable 0.3.0 del M5 analizando su Mach-O: 18 símbolos `_dvv_*`, 173 `_mbe_*` y 0 TETRA. Además, la prueba de arranque ejecutó los tres vocoders.
  - Ahora la tabla de símbolos se vuelca a un archivo y cada motor obligatorio (Codec 2, MBE común y DMR) se busca por nombre exacto. La ausencia de uno es un **fallo bloqueante**, igual que una tabla vacía o despojada.
  - `build_app.sh` exige además que la prueba de arranque *ejecute* los tres vocoders y el motor DMR.
- **Montaje del DMG:** se usa `diskutil image attach` (macOS 27 desaconseja `hdiutil attach`). En sistemas sin esa orden se recurre a `hdiutil`, así que sigue funcionando desde macOS 14.

**Fase D — DMR**
- **Núcleo C `CDVDMR`, portable a iOS:**
  - Golay (20,8), QR (16,7), Hamming (15,11), (13,9) y (16,11), BPTC (196,96) y RS (12,9) sobre GF(256).
  - LC completo de cabecera y terminador con máscaras, LC embebido con suma de 5 bits y EMB.
  - Sincronismos BS de voz y datos; tramas AMBE+2 colocadas en la ráfaga según las tablas A/B/C; DMRD de 55 bytes.
  - Flujo de TX (cabecera, supertramas A–F con LC embebido, terminador) y seguimiento de secuencia en RX.
  - Contraste bit a bit con MMDVMHost (`e7757d2b`): **2612/2612**.
- **Sesión Homebrew/MMDVM (`dmr_hb.c`):**
  - Secuencia RPTL → RPTACK(sal) → RPTK con SHA-256(sal‖contraseña), implementado aquí → RPTC (302 bytes) → RPTO → RUNNING.
  - RPTPING/MSTPONG con medida de ida y vuelta.
  - Ante MSTNAK: en el inicio de sesión, la contraseña o el indicativo quedan **rechazados, sin reintentos automáticos** (evita bucles y bloqueos); en RUNNING, se reconecta.
  - MSTCL, keepalive de 30 s, espera exponencial de 2 a 60 s con fluctuación de ±20 % y desconexión manual que suspende los reintentos.
  - La contraseña solo vive en memoria y se borra al destruir la sesión.
- **Opciones confirmadas por HP3ICC y por el código de ADN 2.7.1:**
  - SelfService envía `PASS=` y nada más; es la modalidad predeterminada del perfil ADN.
  - La gestión local envía la cadena de la calculadora y nunca contiene PASS; el núcleo rechaza cualquier combinación.
- **Puente de voz (`dmr_voice.c`):** DMRD ↔ PCM con el motor de producción de la fase C.
  - Ocultación de pérdidas; duplicados y tardíos descartados.
  - LC tomado de la cabecera, del LC embebido (entrada a mitad de llamada) o del terminador.
  - Fin de llamada por terminador o tras 360 ms sin red.
- **Swift:**
  - `DVDMR`: perfiles, opciones, calculadora, `DMRSession` y un master en memoria para pruebas. Sin AppKit.
  - `DVCredentials`: llavero de macOS, contraseña solo ahí; utilidad para ocultar secretos.
- **App:**
  - Modo DMR seleccionable en la tira de modos; un solo modo de red activo a la vez.
  - Tarjeta DMR: estado, master, indicativo, DMR ID, ESSID, TG, TS, CC, modalidad, latencia y reconexiones.
  - Recepción con ID origen y destino, duración, pérdidas y ocultación.
  - TX con armado y confirmación de master, TG y TS, PTT y TOT de 180 s.
  - Favoritos y búsqueda de TG, TG de Panamá, Parrot 9990 y TG 4000 solo como acción deliberada.
  - Editor de perfiles: ADN 7141 predeterminado; BrandMeister, TGIF, FreeDMR y otros preparados y sin declarar compatibles.
  - Calculadora de opciones con los campos de la web de ADN.
- **Inicio y barra de menús:**
  - Inicio con macOS mediante SMAppService, **desactivado por defecto**.
  - Icono en la barra de menús; opción de seguir recibiendo con la ventana cerrada.
  - Conexión automática opcional por modo. Ninguna reconexión arma la TX.
- **Gateway Activity:** llamadas DMR de RX y TX y eventos técnicos con protocolo «DMR». El contenido de RPTO nunca se registra.
- **Ajustes:** la decodificación tolerante conserva todos los ajustes de 0.3.x aunque se añadan campos.
- **Directorio M17 con varias fuentes:**
  - Fuente oficial M17 Project (`https://m17-project.github.io/hostfiles/M17Hosts.txt`, datos DVRef, CC BY 4.0).
  - kn4oqw, Pi-Star y refcheck; espejo HP3ICC `http://datafiles.2ham.link:8888/downloads/M17Hosts.txt`; espejos propios desde Ajustes.
  - Cada fuente se valida y conserva su última copia válida. La fusión no duplica reflectores.
  - Un espejo HTTP nunca sustituye una dirección HTTPS ni un destino verificado: la discrepancia se marca.
  - Se muestran el origen y la fecha (descarga y «Generated» del propio listado).
  - La caché única de 0.3.x pasa a la fuente oficial sin perder nada.
  - M17-HP3 (`m17-hp3.2ham.link`, 17000, módulos A y B) se añade a la semilla.
- **Script de compilación:** respaldo automático del último DMG en `../respaldo-dmg/`; pruebas C del núcleo DMR con ASan/UBSan; campaña con la fila `dmr_capa_frente_mmdvmhost`.
- **Laboratorio contra el servidor oficial ADN DMR Peer Server 2.7.1** (`156c9254`, aislado en 127.0.0.1, con MariaDB de laboratorio): **9/9 OK** (véase TEST-RESULTS).
- Sin cambios en el núcleo M17, Codec 2 ni el motor de vocoders validados. TX pública bloqueada por defecto.

## native-0.3.0 — 2026-12-09 (fase C: plataforma nativa de vocoders)
- **Motor común de vocoders MBE** (`Sources/CDVCodec/dv_vocoder.c`, C11, sobre la API pública de mbelib-neo 2.6.15):
  - AMBE 2400 (D-STAR), AMBE+2 2450 (DMR, YSF DN, NXDN) e IMBE 4400 (P25, YSF VW) con la misma interfaz;
  - un codificador y un decodificador **independientes por flujo**, sin estado global (prueba: dos flujos intercalados dan exactamente el mismo audio que decodificados por separado);
  - capas separadas: PCM (160 muestras) ↔ parámetros (49/88 bits) ↔ trama FEC (72/144 bits en orden de vectores de código); la trama de protocolo queda para cada fase;
  - **protección contra saturación**: salida en coma flotante de mbelib-neo → limitador propio con techo de −1 dBFS (ataque inmediato, liberación de 0,5 dB por trama) → int16. Ninguna muestra supera 29203 aunque la entrada esté saturada o la FEC falle; se cuentan las tramas limitadas y las muestras de entrada a fondo de escala;
  - **tramas irrecuperables**: repetición y silencio con ruido de confort a la manera de DVSI (lo hace mbelib-neo); el motor los cuenta (repeticiones, silencios, borrados, errores corregidos);
  - **pérdida de paquetes**: `dvv_conceal` repite los últimos parámetros y, superado el máximo de repeticiones, entrega ruido de confort (RMS ≈ 56 tras 20 tramas perdidas); el flujo continúa sin reiniciar;
  - D-STAR: conversión trama FEC ↔ 9 bytes DV de aire;
  - estadística por flujo (tramas, tiempo medio y máximo por trama) y banco de rendimiento.
- **`DVVocoder`** (Swift): `VocoderEncoder`, `VocoderDecoder`, `VocoderEngine.benchmark`, `ProcessMetrics` (CPU y memoria residente del proceso).
- **Campaña acústica**: nuevas filas sobre el **motor de producción** (no sobre mbelib-neo directo) con los mismos umbrales:
  - `produccion_ida_vuelta` (3 vocoders);
  - `produccion_dstar_dv_mmdvmhost`;
  - `produccion_fec_frente_blip25` (FEC idéntica bit a bit);
  - `cruce_*_blip25_fec_a_produccion` (tramas FEC codificadas íntegramente por blip25 → decodificador de producción).
  - Se conservan las filas anteriores, los cruces y los controles negativos.
- **Aviso de NSUserDefaults en el arranque** corregido: las preferencias abrían una «suite» con el mismo identificador del paquete; ahora se usa `UserDefaults.standard` (mismo dominio: no se pierden ajustes).
- **Versión única**: archivo `VERSION` (0.3.0) que leen `build_app.sh`, `validate.sh` y, vía Info.plist, la app. Desaparece el «native-0.1.1» fijo del resumen de `validate.sh`.
- **Avisos de los scripts**: `git init` sin pistas de rama (`init.defaultBranch=main`); la compilación de cargo sin ruido en el registro; con `--campaign` la campaña ya no ejecuta `swift package clean` ni crea un segundo paquete en el Escritorio.
- **Gateway Activity**: vistas «Comunicaciones» (voz recibida y transmisiones propias), «Eventos técnicos» y «Todo»; los eventos técnicos idénticos en 10 min se agrupan en una fila «×N · último hh:mm:ss».
- **Conexiones y desconexiones repetidas (M17-002)**: no llegó la captura; se corrigieron las dos causas plausibles en el código:
  - la reconexión por cambio de red respondía a cualquier rebote de `NWPathMonitor` (VPN, Tailscale, puentes de máquinas virtuales). Ahora exige una caída real de al menos 2 s, solo actúa si el enlace espera reintento y como mucho una vez cada 10 s (`PathReconnectGate`);
  - las caídas por keepalive se registraban sin contexto. Ahora cada «Conectando» indica el motivo (red que vuelve, reactivación del Mac) y, con 3 caídas en 5 min, se avisa de **enlace inestable** con el último motivo.
- **Interfaz**: tira de modos (M17 operativo; DMR, YSF, D-STAR, NXDN y P25 preparados con su vocoder y la TX bloqueada) y distribución en tres columnas (enlace y recepción · transmisión · Gateway Activity); en ventanas de menos de 1250 puntos la transmisión vuelve a la primera columna.
- **Diagnóstico**: rendimiento por vocoder (codificación y decodificación media y máxima, carga sobre tiempo real, flujos por núcleo), CPU y memoria del proceso, caídas del enlace.
- **Prueba de arranque**: ejecuta el banco de los tres vocoders dentro de la app (`SMOKE-VOCODER …`).
- **Auditoría ARM64**: comprueba que el motor MBE está enlazado y que no entra ningún símbolo TETRA de mbelib-neo.
- **DMR con ADN Systems**: documento de diseño `DMR-ADN-DESIGN.md` (Homebrew, credenciales en el llavero, ESSID propio distinto del 03 del VPS, TG y TS).
- Sin cambios en el núcleo C de M17, en Codec 2 ni en las barreras de TX (la TX pública sigue bloqueada por defecto). D-STAR **no** se declara interoperable: el vocoder sigue sin una referencia independiente.

## native-0.2.1 — 2026-12-09 (corrección de la primera compilación de la app)
- **Error de compilación en el M5:** «extra arguments at positions #11, #12, #13» en `MainView.swift:366`.
  - Causa: la tabla de Gateway Activity tenía 13 columnas y `TableColumnBuilder` admite 10 elementos directos.
  - Corrección: dos `Group` (TableColumnContent en macOS 14+) de 7 y 6 columnas. Se conservan las 13 columnas, su orden, la selección, la búsqueda, los filtros y el CSV.
  - Los formatos de celda pasan a funciones estáticas para aligerar el verificador de tipos.
- **Advertencia en `MicCapture.swift:69`** (ImplicitStrongCapture): el `installTap` con captura débil se mueve a un método propio, fuera del cierre de `control.async`.
  - No hay ciclo de retención (motor → tap → `[weak self]`).
  - El procesamiento en tiempo real no cambia.
- Auditoría de las vistas SwiftUI:
  - ningún otro constructor supera 10 elementos (el máximo es 8);
  - se simplificó una expresión de estilo condicional;
  - `ActivityEvent.Direction.none` pasa a `.unspecified` para evitar la ambigüedad con `Optional.none`.
- **`Scripts/build_app.sh`:**
  - sin trampa ERR, que en 0.2.0 cortaba el script aunque la etapa estuviera protegida con `set +e`;
  - cada etapa se evalúa explícitamente y una trampa EXIT siempre muestra los errores relevantes en la Terminal, escribe `resumen.txt` y deja el paquete de diagnóstico en el Escritorio;
  - el código de salida es el real;
  - sin pruebas superadas no hay DMG, y un DMG de una ejecución fallida se borra salvo que ya estuviera verificado.
  - Con `--campaign` no se repiten las pruebas ni la compilación (`CAMPAIGN_ONLY=1`).
- Sin cambios en el código C, en los vocoders ni en las protecciones de TX.

## native-0.2.0 — 2026-12-09 (fase B: primera aplicación gráfica)
- **HP6ELA Digital Voice Native.app** (SwiftUI, ARM64), con identificador `com.hp6ela.digitalvoice.native`: convive con la 0.4.0 sin compartir preferencias.
  - Tarjeta M17 autónoma:
    - reflector y módulo;
    - modo CONN o solo escucha (LSTN), con LSTN por defecto;
    - conexión al abrir;
    - estado del enlace con motivo de reintento o rechazo;
    - keepalive;
    - aviso de UDP sin cifrar.
  - Recepción en tiempo real:
    - el audio va del backend al reproductor sin pasar por SwiftUI;
    - nivel, volumen, silencio, dispositivo de salida y últimos indicativos.
  - TX de laboratorio:
    - armado explícito y PTT con botón o atajo (mantener), con antirrebote de 150 ms;
    - TOT de 180 s;
    - motivos de bloqueo visibles;
    - prueba de micrófono sin transmitir;
    - silencio de la recepción durante la TX;
    - selección y ganancia de micrófono.
  - **La TX pública sigue bloqueada por defecto.** Para habilitarla hay que escribir `AUTORIZO-TX`, y queda registrado. Hay tres barreras independientes: `TXGate` (interfaz), `M17TXPolicy` (backend) y el núcleo C.
  - Directorio M17 con las reglas de HostGuard:
    - tres fuentes HTTPS;
    - validación (HTTP 200, no HTML, mínimo de entradas, inválidas, caída brusca);
    - caché atómica con last-known-good y semilla incluida;
    - búsqueda, favoritos, recientes y entradas manuales.
  - Gateway Activity persistente en SQLite:
    - columnas de fecha, hora, RX/TX, protocolo, indicativo, destino, módulo, backend, duración, pérdida, BER («—» si no es calculable), tipo y estado;
    - búsqueda, filtros, exportación CSV (RFC 4180) y retención configurable.
  - Reconexión automática:
    - la del núcleo, con espera exponencial;
    - inmediata cuando vuelve la red (cambio de Wi-Fi o de IP);
    - tras reactivar el Mac.
  - Al suspender o cerrar, se termina la TX con trama final y se envía DISC.
- Módulos nuevos:
  - `DVAudioEngine`: TXAudioProcessor, PTT y TOT copiados de la 0.4.0 con su procedencia; MicCapture adaptado; AudioPlayer;
  - `DVDirectory`;
  - `DVActivity`;
  - `TXGate` en DVBackend.
- `M17LocalBackend`:
  - `audioSink` (audio RX directo) y `submitPCM` (micrófono sin espera);
  - `diagnostics()`;
  - se corrige la advertencia de captura débil que apareció en el M5.
- Campaña de vocoders:
  - alineación por envolvente en `acoustic.py`;
  - filas `control_negativo_*`;
  - `veredicto.py` con los umbrales fijos de ACCEPTANCE.md.
  - Véase ANALISIS-CAMPANA-M5.md.
- `Scripts/build_app.sh` es el procedimiento único: pruebas, compilación, .app, prueba de arranque, firma, auditoría ARM64, DMG verificado y registros. Con `--campaign` ejecuta además la campaña de vocoders.

## native-0.1.1 — 2026-12-09 (corrección de fase A)
- **Regresión en el Mac:** SwiftPM rechazó la disposición de cabeceras ("umbrella header found … but directories exist next to it").
  - Se eliminan `include/CDVProto.h` e `include/CDVCodec.h`.
  - Se añade `include/module.modulemap` explícito en ambos targets.
  - Ambos mapas se comprobaron aquí con módulos de Clang 18.
- `m17_session.h` incluye `"m17.h"` de forma relativa: sirve con o sin `-I include`. No cambia ningún algoritmo C.
- `Package.swift`:
  - `publicHeadersPath: "include"` explícito;
  - `cLanguageStandard: .c11` en lugar de `-std` por bandera;
  - se retira `defaultLocalization` (aún no hay recursos).
- Revisión preventiva de Swift:
  - `NWConnection.State` se compara con `if case`, porque no se usa como `Equatable`;
  - el flujo de eventos se crea con `AsyncStream.makeStream`;
  - **seguridad**: `M17TXPolicy.isLabHost` ya no trata como de laboratorio los nombres DNS que empiezan por «fc» o «fd». Solo admite literales IPv6 ULA o `::1`. Nueva prueba `testLabHostClassification`.
- Scripts:
  - `Scripts/validate.sh` consolida limpieza, XCTest, compilación, auditoría y campaña, con registros en `Lab/results/mac-<fecha>/`, y es compatible con bash 3.2;
  - `test.sh` deja la salida completa de `swift test`;
  - `prepare-deps.sh` es compatible con bash 3.2 cuando ninja no está instalado.
- Se reutilizan las bibliotecas ARM64 ya compiladas (`Vendor/build/arm64`). Los commits de las dependencias no cambian.

## native-0.1.0 — 2026-12-08 (fase A)
- Primera versión del paquete `HP6ELADigitalVoiceNative`. No sustituye ni modifica la 0.4.0.
- CDVProto:
  - direcciones M17 (base-40, `#`, `@ALL`);
  - CRC 0x5935;
  - TYPE en el diseño de la especificación y en el «V3» de mrefd;
  - análisis estricto de CONN/LSTN/ACKN/NACK/PING/PONG/DISC/`M17 `/`M17P`;
  - sesión de cliente con reintento, keepalive, TX con TOT y RX con pérdidas, duplicados y reordenación.
- CDVCodec: Codec 2 3200/1600 a 16 bytes por cada 40 ms.
- DVBackend: protocolo común, eventos y `HybridCoordinator`.
- DVLocalBackend: `M17LocalBackend` (Network.framework), `JitterBuffer` y `M17TXPolicy` (TX deshabilitada por defecto).
- DVRemoteBackend: correspondencia con TXMode de la 0.4.0.
- `dvnative-m17`: herramienta de laboratorio.
- Laboratorio: `m17lab` con mrefd; campaña de vocoders con oráculos blip25 y MMDVMHost.
- Umbral corregido durante el desarrollo: la prueba del envoltorio Codec 2 pasó de exigir ±6 dB con tonos puros a una comprobación de cordura (−20 a +6 dB).
  - Motivo: Codec 2 modela voz, no tonos (−6,8 y −8,3 dB medidos).
  - El criterio de nivel se aplica con voz en la campaña (ACCEPTANCE.md).

## Documentación — 2026-12-08 (sin cambios de código)
- Registradas las decisiones del operador: licencia GPL-3.0-or-later adoptada (sin distribución pública de binarios),
  incertidumbre de patentes AMBE+2 documentada, mbelib-neo priorizado, vía de contraste D-STAR con Analog_Bridge aislado,
  blip25 solo de laboratorio.

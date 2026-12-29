# Seguridad

## Modelo
- Los protocolos de reflectores de radioaficionado (M17, DMR Homebrew, YSF, NXDN, P25, D-STAR) usan **UDP sin cifrado**.
- En general carecen de autenticación criptográfica robusta. DMR usa SHA-256 sobre una sal y una contraseña en el registro, pero el tráfico posterior viaja en claro.
- La aplicación debe advertirlo y **no presentarlos como equivalentes al túnel SSH** del modo remoto.

## Medidas implementadas (native-0.1.0)

| Medida | Dónde | Prueba |
|---|---|---|
| Longitud exacta por tipo de paquete; datagramas de más de 1500 B descartados | `m17_parse`, `NWUDPTransport` | test_m17 (paquetes truncados, largos, campos no válidos) |
| CRC obligatorio en flujos; SID 0 rechazado | `m17_parse` | 384 volteos de bit (bytes 4–51) → todos CRC incorrecto |
| Origen validado: UDP «conectado» a un único host:puerto | `NWUDPTransport` | por diseño (Network.framework) |
| Analizador y sesión robustos ante entradas arbitrarias | CDVProto | 200 000 datagramas aleatorios y 300 000 entradas aleatorias o mutadas en una sesión enlazada, con ASan y UBSan |
| Secuencia: duplicados, tardías, ventana de reordenación de 32 | `m17s` | test_m17 |
| TX deshabilitada por defecto; laboratorio solo hacia redes locales o privadas; red pública solo con autorización expresa | `M17TXPolicy`, `dvnative-m17` | M17BackendTests (pendiente de ejecutar en el Mac) |
| TOT de 180 s en el núcleo, vigilado por el temporizador de la cola, independiente de la interfaz | `m17s_tick` | test_m17 y laboratorio (TOT de 2 s) |
| Fin de TX ante pérdida de enlace, DISC del reflector, desconexión y suspensión | `m17s`, `suspend()` | test_m17 |
| TX bloqueada en LSTN, sin enlace, con el canal ocupado o con un TX ya activo | `m17s_tx_begin` | test_m17 y laboratorio |
| Una TX en toda la aplicación; sin cambio de backend ni destino durante TX | `HybridCoordinator` | HybridCoordinatorTests |
| Identificador de flujo aleatorio (`SecRandomCopyBytes`) | M17LocalBackend | — |
| No se escucha en puertos locales: solo sockets cliente | todo el paquete | revisión |

## Aplicación 0.2.0
| Medida | Dónde |
|---|---|
| TX pública bloqueada por defecto; se habilita solo escribiendo `AUTORIZO-TX`, queda registrado en Gateway Activity y es revocable | `SettingsView`, `AppModel.authorizePublicTX` |
| Tres barreras independientes: decisión de interfaz, política del backend y bloqueos del núcleo C | `TXGate`, `M17TXPolicy`, `m17s_tx_begin` |
| LSTN (solo escucha) por defecto en la configuración inicial | `AppSettings.listenOnly` |
| Micrófono abierto solo con la TX armada o la prueba de micrófono; permiso TCC comprobado antes | `AppModel`, `MicCapture` |
| Recepción silenciada durante la TX propia (realimentación) | `AudioPlayer.duck` |
| PTT por teclado ignorado mientras se escribe en un campo de texto; autorrepetición ignorada; antirrebote de 150 ms | `PTTKeyCatcher`, `PTTDebouncer` |
| Al suspender o cerrar: trama final y DISC | `AppModel.onSleep`, `shutdown` |
| Directorio: nunca se sustituye por HTML, una respuesta vacía, una truncada o una caída brusca; se conserva una copia válida | `M17DirectoryParser.validate`, `M17DirectoryStore.accept` |
| Hardened runtime con un único entitlement (micrófono); sin puertos en escucha | `Resources/HP6ELADigitalVoiceNative.entitlements` |

## 0.3.0
| Medida | Dónde |
|---|---|
| El audio decodificado nunca supera −1 dBFS, aunque lleguen tramas corruptas o maliciosas: limitador tras la síntesis; NaN → 0 | `dv_vocoder.c` (`limit_out`), test_dv_vocoder |
| Entradas de tamaño fijo comprobadas en Swift antes de llamar a C (160 muestras, 7/9/11/18 bytes) | `DVVocoder` |
| Motor MBE probado con ASan/UBSan, incluida una ráfaga de 40 tramas con ~50 % de bits erróneos | `Scripts/test.sh` |
| Reconexión por cambio de red con antirrebote y límite de frecuencia (1 cada 10 s) | `PathReconnectGate` |
| Preferencias en `UserDefaults.standard` del propio dominio; siguen sin contener secretos | `AppSettings` |
| La auditoría rechaza el binario si entran símbolos TETRA de mbelib-neo | `Scripts/audit-arm64.sh` |
| Diseño DMR: contraseña solo en el llavero, ESSID distinto del VPS, contenido de `RPTO` nunca registrado | `DMR-ADN-DESIGN.md` §4–5 |

## Native 0.4.0 (DMR)
- **Contraseña del master solo en el llavero de macOS.**
  - Elemento genérico `com.hp6ela.digitalvoice.native.dmr`, cuenta `host#repeaterID`, accesible tras el primer desbloqueo y solo en este equipo.
  - No está en el código, los ajustes, `UserDefaults`, las pruebas ni los paquetes. El laboratorio genera una contraseña aleatoria por ejecución y la borra.
  - Se lee justo antes de conectar y se entrega al núcleo C, que la guarda en memoria propia y la **borra** al destruir la sesión.
- **SelfService:** `PASS=<contraseña>` se compone en memoria al enviar RPTO, se transmite y se borra. Nunca se registra.
  - Gateway Activity muestra «SelfService (PASS, contenido oculto)».
  - `Keychain.redact` sustituye `PASS=…` en cualquier texto exportado. El servidor ADN también lo oculta en sus registros.
- **Advertencia visible:** Homebrew/MMDVM usa UDP sin cifrar. RPTK es un hash con sal (la contraseña no viaja en claro), **pero `PASS=` sí viaja en claro**. La conexión no se presenta como cifrada ni equivalente a SSH.
- **Rechazo de autenticación:** cuando el master contesta MSTNAK en el inicio de sesión, la sesión queda «Rechazado» y **no reintenta** (evita bloqueos por intentos repetidos). Se reintenta solo con una acción del usuario.
- **TX:**
  - bloqueada por defecto; se arma explícitamente con un diálogo que confirma master, TG, TS y tipo de llamada;
  - TOT de 180 s;
  - cambiar el destino desarma; la suspensión del equipo desarma;
  - una caída de enlace termina la TX con un terminador seguro (si aún se puede) y no se reanuda;
  - la reconexión **nunca** arma ni transmite;
  - el TG 4000 solo como acción deliberada;
  - la prueba de micrófono no transmite.
- **Núcleo C:** 20 000 datagramas aleatorios con ASan/UBSan sin fallos; se rechazan datagramas de origen distinto al master.
- **Inicio con macOS:** SMAppService (`mainApp`), desactivado por defecto; se activa y desactiva desde Ajustes.

## Pendiente
- (Hecho en Native 0.4.0: llavero para DMR; búsqueda automática de la contraseña en los resultados del laboratorio.)
- Limitación de frecuencia de reconexión por red, para cumplir las políticas de cada operador (fase D). En M17 ya hay backoff de 2–60 s y reconexión por red limitada a una cada 10 s (0.3.0).
- Fuzzing guiado por cobertura (libFuzzer): Apple Clang no garantiza su inclusión, y aquí faltaba el runtime. Por ahora hay fuzzing aleatorio bajo sanitizadores.
- (Hecho en 0.2.0: Hardened Runtime con un único entitlement de micrófono.)
- Servicio USRP para el F400: queda fuera del cliente autónomo; si se añade, será una función separada y explícita, sin publicar 46001.

## 0.5.0 (fase E)

**Firma y llavero** (Apple TN3127):
- **Causa:** una firma ad hoc genera un «designated requirement» ligado a cada compilación (cdhash). Por eso el llavero y el permiso del micrófono volvían a preguntar tras cada actualización.
- **Identificador estable:** `net.hp6ela.digitalvoice.native`.
- **Elección de firma:** `build_app.sh` elige por orden: SIGN_ID > Developer ID Application > Apple Development > identidad local > ad hoc.
- **Identidad local** (`--firma-local`, `Scripts/crear_firma_local.sh`):
  - RSA 2048 autofirmada, solo para firma de código (EKU codeSigning), 10 años;
  - se importa en el llavero de inicio de sesión;
  - confianza solo para firma de código y en el dominio del usuario (macOS pide la contraseña una vez);
  - no se amplían los permisos del llavero a otras apps.
- **Elemento de la contraseña:** se borra y se vuelve a crear al guardar, así que la lista de acceso queda con la firma actual, y se lee una vez por ejecución.
- **Al cambiar de identidad:** macOS pedirá una vez «Permitir siempre» y el permiso del micrófono. La contraseña del master puede necesitar guardarse de nuevo.

**Transmisión:**
- **Modelo simplificado** (decisión del operador): sin AUTORIZO-TX ni armado. «Solo recepción» desactiva el PTT en todos los modos.
- **Protecciones automáticas:**
  - TX en el núcleo solo durante el PTT;
  - TOT;
  - fin por enlace perdido, suspensión, cambio de modo, cambio de destino o DG-ID, y cierre;
  - nunca TX al conectar, reconectar, arrancar ni compilar;
  - exclusión mutua de protocolos.

**YSF y NXDN:**
- **Transporte:** UDP sin cifrar, igual que en YSFGateway y NXDNGateway. No hay contraseñas.
- **Directorios:**
  - Las fuentes HTTP se marcan y nunca cambian un destino verificado (se anota el conflicto).
  - Los índices HTTP solo se siguen hacia archivos relativos del mismo directorio.
  - Todo listado se valida antes de sustituir la copia válida.

**RadioID:**
- La clave personal opcional se guarda en el llavero (`net.hp6ela.digitalvoice.native.radioid`) y viaja en la cabecera, nunca en la URL.
- Nunca se incluye una clave en el paquete.

**Diagnósticos copiables:** sin contraseñas ni claves.

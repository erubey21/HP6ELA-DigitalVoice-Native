# Guía de uso — HP6ELA Digital Voice Native 0.5.0

HP6ELA Digital Voice Remote 0.4.0 (modo remoto por el DVSwitch del VPS) es **otra aplicación**; sigue instalada y funcionando. HP6ELA Digital Voice Native es independiente: tiene otro nombre, otro identificador y otras preferencias.

## Instalar
1. Abra `HP6ELA-Digital-Voice-Native-0.3.0-arm64.dmg` (en `dist/` tras `Scripts/build_app.sh`).
2. Arrastre la app a Aplicaciones.
3. La firma es ad hoc (no notarizada). Si macOS la bloquea, use clic derecho → Abrir la primera vez.

## Primer uso
1. Ajustes → Identidad: escriba su indicativo (HP6ELA).
2. Pulse **Directorio** → «Actualizar ahora».
   - Se descarga la lista M17 de las tres fuentes y se valida antes de sustituir la copia.
   - Sin conexión, se usa la última copia válida o la semilla incluida (94 reflectores).
3. Elija reflector y módulo en la tarjeta M17.
   - Por defecto la conexión es **solo escucha (LSTN)**: el reflector no aceptará TX de ella.
4. Pulse **Conectar** (⌘K).
   - El estado muestra Enlazado, Reintento en N s (con motivo) o Rechazado (NACK o DISC).

## Recepción
- El audio suena en cuanto llega un flujo, con indicativo, destino y códec en pantalla.
- Puede ajustar volumen, silencio y salida de audio, y consultar los últimos indicativos escuchados.
- Los flujos cifrados se muestran pero no se reproducen.

## Transmisión de laboratorio
1. Ajustes → Transmisión → «Permitir TX hacia reflectores en red local o privada».
   - Solo afecta a direcciones 127/8, 10/8, 172.16/12, 192.168/16 o fc00::/7, por ejemplo un mrefd en Docker o en otra máquina de su red.
2. Añada ese reflector en Directorio → «Añadir reflector manual».
3. Desactive «Solo escucha» y conecte.
4. Active **Armar TX** y elija micrófono y ganancia.
   - «Prueba de micrófono» le deja oírse sin transmitir.
5. Mantenga pulsado **PTT** o el atajo (Espacio por defecto; cámbielo en Ajustes).
   - Debajo del botón se explica por qué la TX está bloqueada, si lo está.
   - TOT: 180 s.
   - «TX LOCAL ACTIVA» significa tramas enviadas: M17 no confirma la recepción.

**Reflectores públicos:** la TX está bloqueada por defecto. Solo se habilita escribiendo `AUTORIZO-TX` en Ajustes → Transmisión. Queda registrado en Gateway Activity y puede revocarse.

## Ventana principal (0.3.0)
- Arriba, la tira de modos: M17, DMR, YSF, NXDN y P25 se pueden activar (pulse la tarjeta); D-STAR aparece con su vocoder hasta su fase, la última.
- Con la ventana ancha (≥ 1250 puntos) hay tres columnas: enlace y recepción · transmisión · Gateway Activity. Más estrecha, la transmisión pasa bajo la recepción.

## Gateway Activity
- Tres vistas: **Comunicaciones** (voz recibida y transmisiones propias), **Eventos técnicos** (enlace, desenlace, errores, autorizaciones) y **Todo**.
- Los eventos técnicos idénticos en 10 minutos se agrupan en una fila: «Conectando a M17-002 A (×4 · último 10:42:13)».
- Si el enlace cae 3 veces en 5 minutos aparece el aviso «Enlace inestable» con el último motivo (por ejemplo, keepalive).
- Muestra duración y pérdida de tramas de red.
- El BER aparece como «—» porque M17 por IP no permite calcularlo.
- Tiene búsqueda, filtro por tipo y exportación CSV.
- La retención se configura en Ajustes → Historial.

## Reconexión
- Si el reflector deja de responder, se reintenta con espera creciente (2–60 s).
- Si la red se cae de verdad (al menos 2 s) y vuelve, se reconecta en cuanto vuelve, como mucho una vez cada 10 s. Los rebotes breves de VPN o interfaces virtuales ya no provocan reconexiones.
- Al suspender el Mac se cierra la TX y el enlace; al reactivarlo se vuelve a conectar.

## Diagnóstico (Ajustes → Diagnóstico)
- Cola y cortes de audio, estado del núcleo M17, datagramas inválidos y caídas del enlace.
- Memoria residente y CPU del proceso.
- «Medir rendimiento»: codifica y decodifica 10 s de voz sintética con AMBE 2400, AMBE+2 2450 e IMBE 4400 y muestra el tiempo medio y máximo por trama, la carga sobre tiempo real y los flujos por núcleo. No usa red ni transmite.

## Línea de órdenes (laboratorio)
`swift run -c release dvnative-m17 …` sigue disponible, como en 0.1.x.

## DMR con ADN Systems (Native 0.4.0; QSO real en Native 0.4.4)

### 1. Elegir el modo
Pulse **DMR** en la tira de modos. Solo hay un modo de red activo a la vez: al cambiar, se desconecta el otro.

### 2. Perfil
Tarjeta DMR → **Editar…**. El perfil «ADN Systems Panamá 7141» viene listo:

| Campo | Valor |
|---|---|
| Indicativo | HP6ELA |
| DMR ID | 1234567 |
| ESSID | 05 (ID de repetidor 123456705; el 03 es del VPS) |
| Master | 7141.adn.systems |
| Puerto UDP | 62031 (pendiente de confirmar con ADN en la primera conexión) |
| Color code | 1 |
| Ranura | TS2 |
| TG inicial | 714 |

Todo se puede cambiar sin recompilar. Hay plantillas para BrandMeister, TGIF y FreeDMR, preparadas pero **sin compatibilidad declarada**.

### 3. Contraseña
En el editor, escriba la contraseña del master y pulse **Guardar en el llavero**. Solo se guarda en el llavero de macOS. Para cambiarla, vuelva a guardarla; **Borrar** la elimina.

### 4. Opciones: elija una de las dos modalidades
- **SelfService (recomendada y predeterminada):**
  - se envía solo `PASS=` con la contraseña guardada;
  - los TG estáticos se gestionan en https://7141.adn.systems (botón **Abrir SelfService**);
  - la app no sobrescribe esos TG ni los muestra como confirmados.
- **Opciones locales:**
  - la calculadora genera la cadena: Simplex (solo TS2) o Dúplex (TS1 y TS2), listas de TG, VOICE, LANG (`es_ES`, `en_GB`, `en_US`), SINGLE y TIMER;
  - se puede copiar, guardar y aplicar;
  - **Importante:** al usar opciones locales, ADN borra la contraseña de SelfService de ese ID (comportamiento del servidor 2.7.1). Para volver a SelfService, hay que crearla de nuevo en la web.
- PASS y opciones locales no se combinan: la app lo impide.

**Aviso de seguridad.** El protocolo Homebrew usa UDP **sin cifrar**. La contraseña de acceso viaja como hash con sal, pero `PASS=` viaja en claro. No es una conexión cifrada ni equivalente a SSH.

### 5. Conectar y recibir
Pulse **Conectar**. Estados posibles:
- **Conectando**;
- **Conectado (autenticado)**;
- **Reintentando**: espera de 2 a 60 s;
- **Rechazado**: contraseña o indicativo no aceptados. No reintenta hasta que pulse Conectar de nuevo.

En el panel de RX aparecen el indicativo o ID de origen, el TG o destino privado, TS, duración, tramas, pérdidas y ocultación. No se muestran BER ni RSSI: Homebrew no los transporta.

### 6. TG
- Favoritos y búsqueda; TG de Panamá (714, 7144 y otros).
- **Parrot 9990.**
- **TG 4000** borra los TG dinámicos: solo con el botón explícito.

### 7. Transmitir (bloqueado por defecto)
1. **Armar TX** muestra un diálogo con el master, el TG y el TS efectivos.
2. Confirme. Después, PTT (botón o barra espaciadora).
3. Límites:
   - TOT de 180 s;
   - cambiar el destino desarma;
   - suspender el equipo desarma;
   - una caída de enlace termina la transmisión;
   - la reconexión nunca transmite.

La primera prueba en la red debe ir al **Parrot 9990** y solo con autorización.

### 8. Inicio, barra de menús y reconexión (Ajustes → General)
- **Iniciar con macOS:** desactivado por defecto.
- **Conectar al abrir:** usa el último perfil.
- **Icono en la barra de menús.**
- **Seguir recibiendo con la ventana cerrada.**
- La desconexión manual detiene los reintentos. Tras la reactivación del equipo o un cambio de red, se reconecta sin armar la TX.

### 9. Fuentes del directorio M17 (Ajustes → Fuentes)
- **Orden de prioridad:**
  1. entradas manuales y destinos ya verificados: ninguna lista los cambia;
  2. las fuentes oficiales de M17 Project (HTTPS, datos de DVRef): primero el JSON, después el TXT;
  3. los espejos HTTPS (Pi-Star, kn4oqw, propios);
  4. el espejo de HP3ICC (HTTP), que nunca va por delante de una fuente HTTPS.
- Una lista generada hace más de 7 días pasa detrás de las actuales y aparece en naranja como desactualizada.
- refcheck está retirada (404) y viene desactivada; si la activa, la elección se guarda.
- **Tipos de reflector:** `M17-XXX` (mrefd), `URFxxx` (URFD con M17) y `VEXxxx` (Vexillium). En los URF, el puerto 17000 es el que supone la lista oficial: DVRef no lo publica.
- Cada fuente muestra: formato (TXT o JSON), fecha de generación, fecha de descarga, antigüedad, registros válidos y descartados con su causa (con ejemplos de línea), y el último intento rechazado.
- Si una descarga falla o la lista no pasa la validación, se conserva la última copia válida.
- **Discrepancias:** el botón «Discrepancias» lista lo que está en uso y lo que publica otra fuente y no se aplicó. Si una lista cambia la dirección de un reflector con el que ya enlazó, se conserva la verificada. Para usar la nueva, selecciónelo en el directorio y pulse «Aceptar la dirección publicada».
- **Espejos propios:** acepta URL que terminen en `.json` (formato oficial) o en texto. Un espejo `http://` solo funciona en `datafiles.2ham.link`, el único dominio con excepción de App Transport Security; en los demás use HTTPS.

### Transmitir y comprobar con el Parrot (0.4.3)
1. **Preparación:**
   - Ajustes → Transmisión: escriba AUTORIZO-TX (TX pública).
   - Panel DMR: destino «Parrot (TG 9990)».
   - **Armar TX…** y confirme master, TG y TS. La franja de estado pasa a «TX ARMADA — mantenga el PTT».
2. **Transmisión:** mantenga pulsado el botón PTT, o la barra espaciadora (funciona aunque un campo de texto tenga el foco mientras la TX está armada). Hable 3–5 s y suelte. Durante la TX, la franja muestra «TX ACTIVA», los contadores de ráfagas y DMRD avanzan y el medidor de micrófono se mueve.
3. **Eco:** después aparece «Esperando el eco del Parrot…» y luego «Eco del Parrot recibido: N tramas», y se oye el audio. Si a los 15 s no llega, la app indica si el master no devolvió nada o si falló algo local.
4. **Bloqueos:** si el PTT no transmite, la línea roja dice el motivo exacto.
5. **Diagnóstico:** **Copiar diagnóstico DMR** genera un texto sin contraseñas para enviarlo.

## Novedades de 0.5.0

### Transmitir como en un transceptor
- **Cuándo funciona el PTT:** en cuanto hay enlace y destino. Mantenga el botón o la tecla configurada (barra espaciadora por defecto).
- **Sin autorización previa:** no hay que armar ni escribir AUTORIZO-TX.
- **Ajustes → Transmisión:**
  - **Solo recepción** bloquea el PTT en todos los modos.
  - **TOT** va de 30 a 600 s (180 por defecto).
- **Mientras escribe en un campo** (TG, NXDN ID…), la barra espaciadora escribe y no transmite. Pulse Intro o Esc para salir del campo.
- **Nada transmite solo:** ni conectar, ni reconectar, ni abrir la app.

### Firma estable (opcional, recomendada)
Ejecute `Scripts/build_app.sh --campaign --firma-local` una vez.
- macOS le pedirá su contraseña para confiar en la identidad local, solo para firma de código.
- Después, el llavero y el micrófono dejan de preguntar en cada actualización. Si macOS lo pide una vez, elija «Permitir siempre».
- Puede que tenga que guardar de nuevo la contraseña del master DMR.

### YSF (DN y VW)
1. **Elegir el modo:** pulse la tarjeta **YSF** en la tira de modos.
2. **Elegir el reflector:** en «Reflector» elija un favorito o abra **Directorio…** para buscar por número, nombre o país.
   - Los favoritos sugeridos son 24542 Chiriquí Link, 09140 ARCA y 31113 SOMOS LATINOS.
3. **DG-ID:**
   - **TX** (00–99): se guarda por reflector; cambiarlo termina la TX en curso.
   - **RX:** 00 = escuchar todo; otro valor = solo ese DG-ID (silenciador local).
4. **Conectar:** pulse **Conectar**. La recepción empieza al enlazar; para transmitir, mantenga el PTT.
   - Los reflectores públicos no son Parrot: haga la primera prueba coordinada con HP3ICC.
5. **DN y VW:** la recepción detecta sola si la llamada es DN o VW (voz FR) y lo indica en el panel. El selector **TX: DN / VW** elige el modo de la próxima transmisión; cambiarlo termina la TX en curso. Use VW solo en reflectores que lo acepten.
6. **FCS y datos FR:** todavía no se reproducen; aparecen como «no soportado».
7. **Reflectores multisala (pYSFReflector3, como los de HP3ICC):**
   - El servidor reparte las llamadas por DG-ID; deje el DG-ID RX en «abierto».
   - «Sala al conectar» (opcional) le pone en esa sala al enlazar, sin gastar un PTT.
   - La primera TX con un DG-ID nuevo solo cambia de sala y no se oye.
   - Algunos de estos reflectores bloquean el indicativo si una TX supera su límite (190–240 s): use un TOT de 180 s o menos.

### NXDN
1. **Elegir el modo:** pulse la tarjeta **NXDN**.
2. **Elegir el TG:** TG 7144 (Chiriquí Link) es el favorito sugerido.
3. **NXDN ID:** 12345 por defecto. Se cambia con la conexión cerrada.
4. **Conectar:** pulse **Conectar**. Solo se escuchan llamadas de grupo al TG enlazado.
5. **Indicativos:** el indicativo del corresponsal se resuelve con la base local de RadioID. Si el ID no está registrado, se muestra el número.

### P25
1. **Elegir el modo:** pulse la tarjeta **P25**.
2. **Elegir el reflector:** cada reflector P25 es un TG. No hay favoritos sugeridos: abra **Directorio…**, pulse **Actualizar ahora** (Pi-Star, datos DVRef) o añada el reflector a mano (TG, nombre, dirección y puerto, normalmente 41000). Marque con la estrella los que use.
3. **ID P25:** vacío = se usa el DMR ID del perfil DMR activo. Puede escribir otro ID (1–16777215) con la conexión cerrada.
4. **Conectar:** pulse **Conectar**. La recepción empieza al enlazar; para transmitir, mantenga el PTT (mismo PTT, TOT y «Solo recepción» que en los demás modos). La reconexión es automática si se pierde el enlace.
5. **Llamadas cifradas:** se cuentan pero no se reproducen. Los indicativos se resuelven con la base local RadioID DMR; un ID no registrado se muestra como número.
6. **Primera prueba:** haga la primera prueba pública solo en recepción; la primera transmisión la decide usted.

### Directorios e IDs (Ajustes → Directorios e IDs)
- **Directorios:**
  - Actualización automática cada 6, 12 o 24 h, o solo manual.
  - Fuente principal: Pi-Star por HTTPS (datos de DVRef).
  - DVRef directo: opcional; escriba un correo o una URL de contacto.
  - Servidores de HP3ICC: se usan por HTTP y se marcan como tales.
  - Cada lista muestra su origen y su fecha. Si dos fuentes discrepan, se muestra el conflicto y no se cambia la dirección.
- **Base de IDs:** RadioID, descargada como mucho una vez al día para uso personal. Puede guardar su clave personal en el llavero.

### Diagnóstico
Cada modo tiene «Copiar diagnóstico», sin contraseñas, con:
- enlace, contadores y bloqueos;
- última TX y última RX.

## D-STAR (0.9.0-rc1)

Pasos para usarlo:
1. Pulse la tarjeta **D-STAR** en la tira de modos.
2. Elija el protocolo:
   - **DExtra** para reflectores XRF y XLX;
   - **DPlus** para REF y XLX;
   - **DCS** para DCS y XLX.
3. Si el directorio está vacío, pulse **Actualizar**.
4. Elija el reflector y el **módulo** (A–Z).
5. **RPT1** es su módulo propio (B es lo habitual) y se aplica al conectar.
6. **Sufijo** (4 caracteres) y **mensaje** (20 caracteres) son opcionales. Se guardan con Intro o con **Aplicar**.

Para entrar en un REF con DPlus hace falta tener el indicativo registrado en el sistema D-STAR. La aplicación lo registra en auth.dstargateway.org antes de enlazar, igual que ircDDBGateway, y no envía ninguna contraseña.

Transmisión:
- La TX sigue las mismas reglas que los demás modos: «Solo recepción» desactivado, sin TX mientras recibe, y TOT.
- No transmita en reflectores públicos para probar. Use un servicio de eco o un módulo de pruebas autorizado.

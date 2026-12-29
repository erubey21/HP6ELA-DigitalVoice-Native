# Installing / Instalación

## Requirements

- A Mac with Apple Silicon (M1 or later). The app is built for arm64 only.
- macOS 14 Sonoma or later. That is the declared minimum: the code is compiled against it, and the compiler rejects any newer API that is not guarded. Until now the app has only run on macOS 27.3 (Apple M5), so older versions still need community testing.
- A microphone and speakers or headphones.
- An amateur radio licence, plus the IDs and network accounts that each mode requires.

## Download and verify

1. Download `HP6ELA-Digital-Voice-Native-<version>-arm64.dmg` and its `.sha256` file from the release page.
2. Check the file before opening it:
   ```
   shasum -a 256 -c HP6ELA-Digital-Voice-Native-<version>-arm64.dmg.sha256
   ```
   The result must be `OK`. If it is not, do not open the file; download it again.
3. Open the DMG and drag **HP6ELA Digital Voice Native** to **Applications**.

## Gatekeeper and signing (please read)

The beta is **not signed with an Apple Developer ID and not notarised by Apple**: the project does not have a paid Apple Developer account yet. The app inside the DMG is ad hoc signed. Because of that, macOS shows a warning the first time you open it.

- **Recommended:** build the app yourself from source (see [BUILD](BUILD.md)). An app you compile on your own Mac does not get the download warning.
- **To open the downloaded beta,** use Apple's own per-app exception:
  1. Open the app once and close the warning.
  2. Go to **System Settings → Privacy & Security** and click **Open Anyway** next to the message about HP6ELA Digital Voice Native.
  3. Confirm with your password or Touch ID.

  This allows this one app only. Gatekeeper stays on for everything else.

Do not disable Gatekeeper or System Integrity Protection, and do not run commands that strip security attributes from downloads. Only open the DMG if its SHA-256 matches the value published on the release page.

## First launch

- The app asks for your **callsign**. It also asks for your **DMR ID** (for DMR and P25) and your **NXDN ID** (for NXDN) if you use those modes. You can press «Más tarde» (later): the app then receives, but TX stays blocked until the data is entered.
- macOS asks for **microphone** access the first time the app needs it.
- **Network passwords** are requested in each network's own panel and stored in the macOS keychain.
- The app **never connects or transmits by itself**. «Solo recepción» (receive only, in Settings → Transmission) blocks TX completely.

## Uninstalling

1. Quit the app and move it to the Trash.
2. Its data is in `~/Library/Application Support/HP6ELA Digital Voice Native Public`, and its settings are in the `net.hp6ela.digitalvoice.native.public` defaults domain. Delete them if you want a clean slate.
3. Keychain items are named `net.hp6ela.digitalvoice.native.public.*`. You can remove them with **Keychain Access**.

---

## Instalación (español)

### Requisitos

- Un Mac con Apple Silicon (M1 o posterior). La app solo se compila para arm64.
- macOS 14 Sonoma o posterior. Es el mínimo declarado: el código se compila contra esa versión, y el compilador rechaza cualquier API más reciente que no esté protegida. Hasta ahora la app solo se ha ejecutado en macOS 27.3 (Apple M5), así que las versiones anteriores necesitan pruebas de la comunidad.
- Micrófono y altavoces o auriculares.
- Licencia de radioaficionado, más los ID y las cuentas que exija cada modo.

### Descarga y verificación

1. Descargue `HP6ELA-Digital-Voice-Native-<versión>-arm64.dmg` y su archivo `.sha256` de la página de la versión.
2. Compruebe el archivo antes de abrirlo:
   ```
   shasum -a 256 -c HP6ELA-Digital-Voice-Native-<versión>-arm64.dmg.sha256
   ```
   El resultado debe ser `OK`. Si no lo es, no abra el archivo y vuelva a descargarlo.
3. Abra el DMG y arrastre **HP6ELA Digital Voice Native** a **Aplicaciones**.

### Gatekeeper y firma

La beta **no está firmada con un Developer ID de Apple ni notarizada**: el proyecto todavía no tiene una cuenta de desarrollador de pago. La app del DMG lleva una firma ad hoc. Por eso macOS muestra un aviso la primera vez que se abre.

- **Recomendado:** compile la app usted mismo desde el código (véase [BUILD](BUILD.md)). Una app compilada en su propio Mac no recibe el aviso de descarga.
- **Para abrir la beta descargada,** use la excepción por aplicación de Apple:
  1. Abra la app una vez y cierre el aviso.
  2. Vaya a **Ajustes del Sistema → Privacidad y seguridad** y pulse **Abrir igualmente** junto al mensaje de HP6ELA Digital Voice Native.
  3. Confirme con su contraseña o Touch ID.

  Así solo se autoriza esta app. Gatekeeper sigue activo para todo lo demás.

No desactive Gatekeeper ni la Protección de Integridad del Sistema, y no ejecute órdenes que quiten los atributos de seguridad de las descargas. Abra el DMG solo si su SHA-256 coincide con el publicado en la página de la versión.

### Primer arranque

- La app pide su **indicativo**. También pide su **DMR ID** (para DMR y P25) y su **NXDN ID** (para NXDN) si usa esos modos. Puede pulsar «Más tarde»: la app recibe, pero la TX queda bloqueada hasta que indique esos datos.
- macOS pide acceso al **micrófono** la primera vez que la app lo necesita.
- Las **contraseñas de cada red** se piden en el panel de esa red y se guardan en el llavero de macOS.
- La app **nunca se conecta ni transmite sola**. «Solo recepción» (Ajustes → Transmisión) bloquea toda TX.

### Desinstalar

1. Cierre la app y muévala a la Papelera.
2. Sus datos están en `~/Library/Application Support/HP6ELA Digital Voice Native Public`, y sus ajustes en el dominio `net.hp6ela.digitalvoice.native.public`. Bórrelos si quiere empezar de cero.
3. Los elementos del llavero se llaman `net.hp6ela.digitalvoice.native.public.*`. Puede eliminarlos con **Acceso a Llaveros**.

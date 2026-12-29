# Privacy / Privacidad

## Summary

HP6ELA Digital Voice Native has **no telemetry, no analytics, no crash reporting service, no accounts and no advertising**. The author receives nothing from your Mac.

## What stays on your Mac

| Data | Where | Notes |
|---|---|---|
| Settings: callsign, DMR ID, NXDN ID, favourites, audio devices | macOS user defaults, domain `net.hp6ela.digitalvoice.native.public` | Empty on first launch. You enter them yourself. |
| Network passwords (DMR masters, AllStarLink) and access tokens | macOS keychain, items `net.hp6ela.digitalvoice.native.public.*` | Never written to settings, logs, history or diagnostics |
| Last Heard history (callsigns heard, times, destinations, metrics) | `~/Library/Application Support/HP6ELA Digital Voice Native Public/actividad.sqlite` | Kept for 90 days by default (configurable). Can be exported to CSV or deleted. |
| Directory and Radio ID caches | same folder | Public data downloaded from the sources below |

## What goes over the network, and only when you ask for it

The app contacts these services:

- **Reflectors and masters you connect to.** They receive your callsign and the IDs the protocol requires (DMR ID, NXDN ID, P25 ID, D-STAR MYCALL and slow-data text). They also receive your voice while you transmit. That is how these networks work; their operators may log it.
- **D-STAR DPlus to a REF reflector.** If registration is on, your callsign is sent to `auth.dstargateway.org`, as ircDDBGateway does. No password is sent.
- **AllStarLink.** In ASL3 mode, the username and password you enter are sent over HTTPS to AllStarLink's registration service to obtain a token. In direct IAX mode, the node secret is used only in the IAX2 exchange.
- **Directory downloads.** These cover reflector lists (DVRef via Pi-Star, the M17 Project, the HP3ICC mirror, xreflector.net), AllStarLink allmondb and RadioID. Those servers see an ordinary request from your IP address. Updates run in the background only when the corresponding option is on.
- **Donations.** «Apoyar el proyecto» only opens the PayPal page in your browser. The app does not handle payments.

The app never connects or transmits automatically on first launch.

## Diagnostics

The «Copiar diagnóstico» buttons copy technical text to the clipboard: link state, counters, versions and errors. They are built without passwords or tokens: the keychain values are never read into them, and automated tests check that AllStarLink tokens cannot reach them. Review the text before you share it: it can contain your callsign, IDs and the reflectors you used.

## Removing your data

Delete the folder and the defaults domain listed above, and the keychain items (see [INSTALL](INSTALL.md#uninstalling)).

---

## Privacidad (español)

HP6ELA Digital Voice Native **no tiene telemetría, analíticas, informes de fallos a un servicio, cuentas ni publicidad**. El autor no recibe nada de su Mac.

**Lo que queda en su Mac:**
- Los ajustes (indicativo, DMR ID, NXDN ID, favoritos, dispositivos de audio), vacíos en el primer arranque.
- Las contraseñas y tokens de cada red, solo en el llavero de macOS.
- El historial Last Heard (90 días por defecto; puede exportarlo o borrarlo).
- Las cachés de directorios y de RadioID.

**Lo que sale a la red, y solo cuando usted lo pide:**
- **Reflectores y masters a los que se conecta.** Reciben su indicativo, los ID que exige cada protocolo y su voz mientras transmite. Sus operadores pueden registrarlo.
- **DPlus hacia un REF.** Su indicativo se envía a `auth.dstargateway.org`, sin contraseña.
- **AllStarLink.** En modo ASL3, su usuario y contraseña viajan por HTTPS al servicio de registro de AllStarLink para obtener un token.
- **Descargas de directorios.** Esos servidores ven una petición normal desde su IP.
- **Donaciones.** «Apoyar el proyecto» solo abre PayPal en el navegador.

La app nunca se conecta ni transmite sola en el primer arranque.

**Diagnósticos:** se generan sin contraseñas ni tokens (los valores del llavero nunca se leen para ellos; las pruebas automáticas lo comprueban para los tokens de AllStarLink). Revise el texto antes de compartirlo, porque puede incluir su indicativo, sus ID y los reflectores que usó.

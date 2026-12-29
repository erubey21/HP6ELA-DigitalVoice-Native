# Changelog / Cambios

The detailed development history (in Spanish) is in `Documentation/CHANGELOG.md`.

## 0.9.0 — Public Beta (candidate rc5, 2026-12-29)

First public beta. It is a pre-release, not a stable version.

- **Eight modes in one native app:** M17, DMR, YSF DN/VW, FCS, D-STAR (DExtra, DPlus with registration, DCS; XLX over all three), NXDN, P25 and AllStarLink.
- **No intermediaries:** protocols and vocoders (Codec 2, AMBE 2400, AMBE+2, IMBE) run on the Mac, with no DVSwitch, VPS or AMBE hardware.
- **Real D-STAR tests by the author (2026-12-28):**
  - RX, TX and echo OK on REF035 E (DPlus), XRF499 E (DExtra) and DCS499 E (DCS);
  - reception of real stations and Last Heard on REF035 E;
  - two open cases, not confirmed as app defects: DCS001 Z linked without returning echo, and XRF070 E did not link.
- **Public edition (rc4):**
  - no operator identity by default, and a first-launch window that asks only for the data each mode needs;
  - TX blocked while that data is missing;
  - Chiriquí-Link destinations as editable favourites;
  - About window and Help menu with the voluntary PayPal donation link;
  - privacy audit in every build;
  - `--distribucion` signing mode, which never uses personal identities.
- **Separate storage (rc5):** the public edition uses its own identifier, `net.hp6ela.digitalvoice.native.public`, plus its own Application Support folder and keychain services. It imports no settings from any other edition, so it never reuses the data of another installation on the same Mac.
- **Fixes since rc1:**
  - a test still asserted the 0.8.x phase gate for DCS (rc2);
  - the D-STAR card could not be selected because the list of modes allowed to switch had no "D-STAR" (rc3).

## 0.8.1 — 2026-12-19

M17 directory rebuilt with several independent sources: 250 valid reflectors (MREFD, URFD, VEX), 0 discrepancies.

---

## 0.9.0 — Beta pública (candidata rc5, 29/12/2026)

Primera beta pública. Es un pre-lanzamiento, no una versión estable.

- **Ocho modos en una sola app nativa:** M17, DMR, YSF DN/VW, FCS, D-STAR (DExtra, DPlus con registro, DCS; XLX con los tres), NXDN, P25 y AllStarLink.
- **Sin intermediarios:** los protocolos y los vocoders funcionan en el Mac, sin DVSwitch, VPS ni hardware AMBE.
- **Pruebas reales D-STAR del autor (28/12/2026):**
  - RX, TX y eco correctos en REF035 E, XRF499 E y DCS499 E;
  - recepción de estaciones reales y Last Heard en REF035 E;
  - dos casos abiertos sin confirmar como defectos: DCS001 Z enlazó sin eco y XRF070 E no enlazó.
- **Edición pública (rc4):**
  - sin identidad de operador predeterminada, y una ventana de primer arranque que pide solo los datos de cada modo;
  - TX bloqueada sin esos datos;
  - Chiriquí-Link como favoritos editables;
  - donación voluntaria con PayPal desde «Acerca de» y el menú Ayuda;
  - auditoría de privacidad en cada compilación;
  - modo de firma `--distribucion`.
- **Almacenamiento propio (rc5):** identificador `net.hp6ela.digitalvoice.native.public`, con su propia carpeta y sus propios servicios del llavero. No importa ajustes de otras ediciones.

# HP6ELA Digital Voice Native 0.9.0-rc5 — Public Beta

> **Pre-release.** This is a beta for testing by the amateur radio community. It is not a stable release or version 1.0.0.

## English

HP6ELA Digital Voice Native is a free, open-source (GPL-3.0-or-later), native multimode digital voice application for macOS on Apple Silicon. It brings M17, DMR, YSF DN/VW, FCS, D-STAR, NXDN, P25 and AllStarLink into one app. Protocols and vocoders run locally: no DVSwitch, VPS or AMBE hardware is needed.

### What is tested

- The automated campaign on the author's Mac (Apple M5, macOS 27.3):
  - 169 XCTest (167 passed, 2 skipped by design, 0 failures);
  - C test suites with AddressSanitizer and UndefinedBehaviorSanitizer;
  - labs against reference implementations (MMDVMHost, mrefd, pYSFReflector3 and others; D-STAR interoperability with xlxd was skipped on this system);
  - a start-up test and the DMG verification.
- The author's real on-air tests in Panama, summarised in the README.
- D-STAR on 28 December 2026:
  - RX, TX and echo OK on REF035 E (DPlus), XRF499 E (DExtra) and DCS499 E (DCS);
  - real stations received on REF035 E, and shown in Last Heard.

### Known limitations

- **Signing.** The app is ad hoc signed and **not notarised** (no Apple Developer ID yet). Check the SHA-256 and follow [INSTALL](INSTALL.md); building from source avoids the download warning.
- **Testing coverage.** It has only been tested on macOS 27.3 with an Apple M5. macOS 14 or later is required; older versions and other Macs need community testing.
- **Open D-STAR cases.** DCS001 Z linked but returned no echo, and XRF070 E did not link. Neither is confirmed as an app defect: the reflectors' state and rules were not checked.
- **Patents.** AMBE and AMBE+2 are decoded and encoded in software (mbelib-neo). AMBE+2 may implicate a US patent of Digital Voice Systems, Inc., listed as active with estimated expiry around May 2028; read [THIRD-PARTY-NOTICES](THIRD-PARTY-NOTICES.md) before use or redistribution.
- **Language.** The interface is in Spanish.

### Candidate assets (subject to clearance)

The candidate DMG and external dependency archive are held pending verification of redistribution rights. No asset should be represented as available until actually attached.

- `HP6ELA-Digital-Voice-Native-0.9.0-arm64.dmg` and `.sha256`
- `HP6ELA-DigitalVoice-Native-0.9.0-rc5-src.tar.gz` and `.sha256`: this source tree
- `HP6ELA-DigitalVoice-Native-deps-src-0.9.0.tar.gz` and `.sha256`: the exact Codec 2, mbelib-neo and pffft-neo sources used for the binary

Please send test reports with the issue templates.

Support the development of HP6ELA Digital Voice Native: your voluntary contribution helps fund development, testing, hardware and software distribution. [Donate with PayPal](https://www.paypal.com/donate/?business=77EZUFTVSVHPN&no_recurring=0&item_name=Support+HP6ELA+Digital+Voice+Native%2C+a+free%2C+open-source+macOS+application+for+the+worldwide+amateur+radio+community.&currency_code=USD).

## Español

HP6ELA Digital Voice Native es una aplicación nativa multimodo de voz digital para macOS en Apple Silicon, gratuita y de código abierto (GPL-3.0-or-later). Reúne en una sola app M17, DMR, YSF DN/VW, FCS, D-STAR, NXDN, P25 y AllStarLink, sin DVSwitch, VPS ni hardware AMBE.

### Qué está probado

- La campaña automatizada en el Mac del autor (Apple M5, macOS 27.3):
  - 169 XCTest (167 superadas, 2 omitidas a propósito, 0 fallos);
  - pruebas C con sanitizers;
  - laboratorios contra implementaciones de referencia (la interoperabilidad D-STAR con xlxd se omitió en este sistema);
  - prueba de arranque y verificación del DMG.
- Las pruebas reales del autor en Panamá.
- D-STAR el 28/12/2026:
  - RX, TX y eco correctos en REF035 E, XRF499 E y DCS499 E;
  - estaciones reales en REF035 E, con Last Heard.

### Limitaciones conocidas

- **Firma:** firma ad hoc, **sin notarizar** (todavía no hay Developer ID). Compruebe el SHA-256 y siga [INSTALL](INSTALL.md).
- **Cobertura:** solo se probó en macOS 27.3 con un Apple M5. Requiere macOS 14 o posterior.
- **D-STAR:** DCS001 Z enlazó sin eco y XRF070 E no enlazó. No se han confirmado como defectos de la app.
- **Patentes:** AMBE+2 podría estar comprendido en una patente estadounidense de DVSI que figura como activa, con vencimiento estimado hacia mayo de 2028. Lea [THIRD-PARTY-NOTICES](THIRD-PARTY-NOTICES.md).
- **Idioma:** la interfaz está en español.

Envíe sus informes con las plantillas de issues.

Apoye el desarrollo: [donar con PayPal](https://www.paypal.com/donate/?business=77EZUFTVSVHPN&no_recurring=0&item_name=Support+HP6ELA+Digital+Voice+Native%2C+a+free%2C+open-source+macOS+application+for+the+worldwide+amateur+radio+community.&currency_code=USD).

73 de HP6ELA.

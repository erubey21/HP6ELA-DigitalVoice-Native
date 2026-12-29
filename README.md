# HP6ELA Digital Voice Native

**Native multimode digital voice application for macOS, designed for the amateur radio community.**

[Español](README.es.md) · Public beta candidate **0.9.0-rc5** (pre-release) · macOS 14 or later on Apple Silicon · GPL-3.0-or-later

HP6ELA Digital Voice Native lets a licensed radio amateur listen and talk on digital voice reflectors straight from a Mac, using the Mac's microphone and speakers. The protocols and vocoders run inside the app. It needs no hotspot, no DVSwitch or MMDVM_Bridge server, no VPS, no Docker, no Rosetta and no AMBE dongle.

> **Beta software.** The project needs operators around the world to test it on their own Macs and networks and to report what works and what does not. See [Contributing](CONTRIBUTING.md).

## Supported modes

| Mode | Network protocol | Vocoder | Author's real tests (Panama) |
|---|---|---|---|
| **M17** | mrefd reflectors (M17, URF, VEX) | Codec 2 3200/1600 | RX/TX on public reflectors |
| **DMR** | Homebrew/MMDVM (ADN Systems, BrandMeister, FreeDMR and similar masters) | AMBE+2 (software) | QSO on ADN Systems |
| **YSF DN / VW** | YSF reflectors and pYSFReflector3, DG-ID | AMBE+2 / IMBE | RX/TX (DN) |
| **FCS** | FCS rooms (xreflector.net) | AMBE+2 / IMBE | RX/TX |
| **D-STAR** | DExtra (XRF), DPlus (REF, with registration), DCS; XLX over all three | AMBE 2400 (software) | RX/TX and echo on REF035, XRF499 and DCS499 |
| **NXDN** | NXDNReflector | AMBE+2 | RX/TX |
| **P25** | P25Reflector | IMBE | RX/TX with Parrot |
| **AllStarLink** | IAX2 (ASL3 registration or direct IAX) | μ-law | RX/TX with Parrot 2002/55553 |

"Author's real tests" are the tests the author ran himself. Other networks, Macs and macOS versions have **not** been verified yet. Your reports are what will move each line forward (see [ROADMAP](ROADMAP.md)).

Two cases from the 28 December 2026 D-STAR session are still open: DCS001 Z linked but returned no echo, and XRF070 E did not link. Neither is a confirmed defect of the app, because the reflector side was not checked.

## How it differs from server-based setups

Many Mac and PC setups send audio to a DVSwitch or MMDVM_Bridge server, or to a hotspot that runs the protocol and the AMBE vocoder. This app does that work locally:

- **Fewer moving parts.** There is no intermediate server to keep running and no second set of credentials on a VPS.
- **One trade-off.** AMBE and AMBE+2 voice is encoded and decoded by software (mbelib-neo), not by a DVSI chip. See *Patents and vocoders* below.
- **What it does not do.** It does not bridge protocols. It never connects or transmits on its own: you choose when to link and when to press PTT.

## Getting started

1. Check the release page for available assets and their SHA-256 (see [INSTALL](INSTALL.md)). If an installer is not available, see [BUILD](BUILD.md) for the source-build procedure.
2. On first launch, enter your callsign. The app also asks for your DMR ID (for DMR and P25) and your NXDN ID (for NXDN) if you use those modes. TX stays blocked while the data a mode needs is missing.
3. Network passwords (a DMR master, AllStarLink) are entered in the panel of that network and stored in the macOS keychain.
4. Pick a mode, choose a reflector from the directory or a favourite, connect, and press PTT with the button or the space bar.
   - «Solo recepción» (receive only) blocks every transmission.
   - A configurable TOT limits each transmission.

The app ships with the public **Chiriquí-Link** (Panama) destinations as editable favourites, together with the international directories. You can add your own.

## Privacy

The app has no telemetry, account or analytics. Settings, history and caches stay on your Mac, and passwords go to the macOS keychain. See [PRIVACY](PRIVACY.md).

## Patents and vocoders

Software AMBE+2 (DMR, NXDN, YSF DN, FCS) may implicate a United States patent held by Digital Voice Systems, Inc. According to Google Patents it expires around 20 May 2028; that estimate is not a legal conclusion. This app uses a software implementation (mbelib-neo) that holds no DVSI licence.

A copyright licence is not patent clearance. No conclusion is made about the lawfulness of using or distributing the implementation in any jurisdiction. The project makes no claim that any vocoder is free of patents. Details are in [THIRD-PARTY-NOTICES](THIRD-PARTY-NOTICES.md) and `Documentation/LICENSING-AND-PATENTS.md`.

## Support the project

HP6ELA Digital Voice Native is free: no subscriptions, no ads, no premium features.

**Support the development of HP6ELA Digital Voice Native.** Your voluntary contribution helps fund development, testing, hardware and software distribution.

[Donate with PayPal](https://www.paypal.com/donate/?business=77EZUFTVSVHPN&no_recurring=0&item_name=Support+HP6ELA+Digital+Voice+Native%2C+a+free%2C+open-source+macOS+application+for+the+worldwide+amateur+radio+community.&currency_code=USD)

Donations unlock nothing in the app. Bug reports and test results are just as valuable.

## Acknowledgements

Special thanks to **HP3ICC** for technical guidance and collaboration, as the technical lead of Chiriquí-Link, Sysop of ADN Systems Panamá 7141 and one of the Sysops of ADN Systems Global; and to **HP3BSM**, owner and driving force behind Chiriquí-Link Panamá. Thanks also to the open-source communities and projects on whose technologies this application builds. These acknowledgements do not imply authorship of this application or institutional endorsement.

## Project

- Author and creator: **Erubey L. Agudo Arenas, HP6ELA** (Panama) — erubey21@hotmail.com
- Licence: [GPL-3.0-or-later](LICENSE). Third-party components keep their own licences: [THIRD-PARTY-NOTICES](THIRD-PARTY-NOTICES.md).
- [RX/TX compatibility matrix](Documentation/MATRIX-RX-TX.md) · [Changelog](CHANGELOG.md) · [Roadmap](ROADMAP.md) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md)

This is an independent amateur project. It is not affiliated with, endorsed or sponsored by Apple, Digital Voice Systems, Inc. (DVSI), DVSwitch, ADN Systems, BrandMeister, AllStarLink, Inc., the M17 Project, Pi-Star, DVRef or any other organisation mentioned. All trademarks belong to their owners.

73 de HP6ELA.

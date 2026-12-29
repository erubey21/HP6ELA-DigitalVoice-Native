# Third-party notices / Avisos de terceros

HP6ELA Digital Voice Native is licensed under GPL-3.0-or-later (`LICENSE`). Full texts of the third-party licences are in `LICENSES/`. The DMG ships the same files in `Contents/Resources/LICENSES/`.

*Español: la aplicación se distribuye bajo GPL-3.0-or-later. Los textos completos de las licencias de terceros están en `LICENSES/` y dentro del DMG.*

## Libraries linked into the app

| Component | Version / pinned commit | Licence | Use |
|---|---|---|---|
| **Codec 2** — David Rowe and contributors | 1.2.0, `06d4c11e699b0351765f10398abb4f663a984f36` | LGPL-2.1 (`LICENSES/LGPL-2.1.txt`) | M17 voice. Statically linked. `Scripts/prepare-deps.sh` rebuilds it from that source, so you can relink it. |
| **mbelib-neo** | 2.6.15, `ee5c8c3434079a4d8c892751b6ac18758df09eb5` | mbelib-neo contributions: GPL-2.0-or-later (`LICENSES/GPL-2.0.txt`). Original mbelib parts: ISC, "Copyright (C) 2010 mbelib Author" (`LICENSES/ISC.txt`). | AMBE 2400 (D-STAR), AMBE+2 2450 (DMR, NXDN, YSF DN, FCS) and IMBE 4400 (P25, YSF VW) software vocoders |
| **pffft-neo** | commit pinned in mbelib-neo's `tools/ci-dependency-pins.env` | GPL-2.0-or-later, with the inherited PFFFT notice (`LICENSES/LicenseRef-PFFFT.txt`) | FFT used by mbelib-neo |
| SQLite | macOS system library | Public domain | Local Last Heard history |

**TETRA tables.** mbelib-neo contains TETRA tables whose licence is unresolved. They are not built into the app: `Scripts/audit-arm64.sh` checks every build for 0 TETRA symbols. They are also left out of the dependency source bundle published with the release.

**Corresponding source.** This repository holds the full corresponding source of the app, together with the scripts that fetch and build the dependencies at their pinned commits. A release also attaches `HP6ELA-DigitalVoice-Native-deps-src-<version>.tar.gz`, which contains the exact dependency sources used for the binary.

## Patents (read this before redistributing binaries)

- **AMBE+2 3600x2450** (DMR, NXDN, YSF DN, FCS): US 8,359,197 B2 belongs to Digital Voice Systems, Inc. Google Patents lists it as active, with an adjusted expiry of 20 May 2028; that status is Google's estimate, not a legal conclusion. The European family members (EP1465158B1, EP1748425B1) are reported as lapsed, but this still has to be checked in the European Patent Register.
- **AMBE 3600x2400** (D-STAR) and **IMBE** (P25 phase 1, YSF VW): secondary sources report the relevant patents as expired.
- mbelib-neo states that it has not obtained patent licences from third parties.

The project makes no claim that any vocoder is free of patents or lawful in a given country. Users and redistributors must assess their own situation. The complete analysis, with sources, is in `Documentation/LICENSING-AND-PATENTS.md` and `Documentation/LEGAL-DEPENDENCIES.md`.

## Protocol references (consulted, not copied)

Formats and behaviour were implemented from public specifications and by reading these projects at identified commits, without copying their code:

| Project | Commit | Licence |
|---|---|---|
| ircDDBGateway (G4KLX) | `f5ab9f7` | GPL-2.0-or-later |
| xlxd (LX3JL) | `5428e412f15df6c4a3d6504069d94526f66ccd42` | GPL-3.0-or-later |
| MMDVMHost (G4KLX) | `e7757d2bc825287318c8ca51f6039ba92f21fc08` | GPL-2.0-or-later |
| YSFClients, NXDNClients, P25Clients (G4KLX) | see `Documentation/SOURCES.md` | GPL-2.0-or-later |
| DroidStar | per file, see `Documentation/SOURCES.md` | GPL-3.0-or-later where declared |
| mrefd, M17 specification | see `Documentation/SOURCES.md` | GPL-3.0 / CC BY 4.0 |

GPL-2.0-only files (for example `MMDVMHost/YSFPayload.cpp`) are used only as test oracles in `Lab/`. They are downloaded at run time to `Lab/.deps` and are never part of the app or of this repository.

## Data

| Data | Source and terms | How the app uses it |
|---|---|---|
| Reflector lists (YSF, NXDN, P25, M17, D-STAR) | DVRef, https://dvref.com/ (CC BY 4.0, https://dvref.com/aup/), via Pi-Star (https://www.pistar.uk/) and the M17 Project hostfiles | Downloaded by the app. Small seeds in `Resources/` are used only until the first download. |
| FCS rooms | xreflector.net FCS_Hosts.txt; the seed comes from G4KLX YSFClients `FCSRooms.txt` (header kept) | Seed and download |
| AllStarLink nodes | allmondb, https://allmondb.allstarlink.org/ | Downloaded on the user's Mac |
| Radio IDs | RadioID, https://radioid.net/ (personal use; no mirroring or redistribution) | Each user's Mac downloads it. **Never bundled.** |
| HP3ICC mirror (Chiriquí-Link) | http://datafiles.2ham.link:8888/, with the operator's permission | Secondary source, never preferred over HTTPS |
| `Lab/dstar/data/*.ambe` | ircDDBGateway (G4KLX, GPL-2.0-or-later), commit `f5ab9f7`, AMBE announcement frames produced by a DVSI chip | Used only by the lab vocoder test. Not included in the app. |

## Trademarks

IMBE, AMBE and AMBE+2 are trademarks of Digital Voice Systems, Inc. NXDN is a trademark of Icom Incorporated and JVC KENWOOD Corporation. D-STAR is associated with JARL. AllStarLink is a trademark of AllStarLink, Inc. Apple, Mac and macOS are trademarks of Apple Inc.

This project is not affiliated with, endorsed or sponsored by any of them, nor by DVSwitch, ADN Systems, BrandMeister, the M17 Project, Pi-Star or DVRef.

## Icon and artwork

The app icon is generated by `Scripts/make_icon.py`, which is part of this project and covered by GPL-3.0-or-later. No third-party artwork is included.

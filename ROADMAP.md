# Roadmap / Hoja de ruta

## Now: 0.9.x public beta (pre-release)

All eight modes are included: M17, DMR, YSF DN/VW, FCS, D-STAR, NXDN, P25 and AllStarLink. Automated tests, labs against reference implementations, and the author's real tests in Panama are recorded in `Documentation/TEST-RESULTS.md` and `Documentation/MATRIX-RX-TX.md`.

## Criteria for 1.0.0

The community helps validate each of these items. Each one is closed when there are independent reports, from at least a few different operators, that confirm it.

| Area | What needs confirming |
|---|---|
| Hardware | Different Apple Silicon generations (M1, M2, M3, M4, M5; base, Pro, Max) |
| macOS | Each supported version from macOS 14 Sonoma up to the current release |
| Interoperability | Reflectors, masters and talkgroups in several countries for every mode, including D-STAR REF/XRF/DCS/XLX and DMR networks other than ADN Systems |
| Audio | RX and TX quality judged by other stations: levels, clipping, intelligibility |
| Stability | Long sessions (24 h or more of reception) with no memory growth or freezes |
| Reconnection | Recovery after Wi-Fi drops, sleep and wake, and network changes, with no TX side effects |
| Directories | Updates, favourites, manual entries and source discrepancies |
| Resources | CPU and memory use on different Macs |
| Credentials | Keychain storage, changing and removing passwords, ASL3 registration |
| Mode switching | Switching between protocols without leftover sessions or audio |

Release requirements that do **not** depend on the community, and are checked before every published build:

- the automated test campaign;
- the privacy audit;
- the licence notices and SBOM;
- the SHA-256 of every artefact.

## Later

- Developer ID signing and Apple notarisation, once the project has an Apple Developer account.
- Translations of the interface (English first).
- Optional DVSI AMBE hardware support (ThumbDV, DVstick) as an alternative to the software vocoder.
- iOS and iPadOS, investigated in `Documentation/IOS-PORTING.md`.

---

## Hoja de ruta (español)

**Ahora:** beta pública 0.9.x con los ocho modos incluidos.

**Para llegar a 1.0.0,** la comunidad valida:
- distintas generaciones de Apple Silicon y versiones de macOS;
- interoperabilidad internacional;
- calidad de audio RX/TX;
- estabilidad en sesiones largas;
- reconexión tras interrupciones;
- directorios y favoritos;
- consumo de CPU y memoria;
- gestión de credenciales;
- cambios entre protocolos.

Antes de cada publicación se exigen siempre:
- la campaña automatizada;
- la auditoría de privacidad;
- los avisos de licencias y el SBOM;
- el SHA-256 de cada archivo.

**Después:** firma Developer ID y notarización, traducciones, hardware AMBE opcional e iOS.

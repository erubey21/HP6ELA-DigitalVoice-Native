# Building from source / Compilar desde el código

## Requirements

- Apple Silicon Mac, macOS 14 or later.
- Xcode (the author builds with Xcode 27.3 and Swift 6.4) with its command-line tools, and `xcode-select -p` pointing at Xcode.
- `git`, `cmake` ≥ 3.16 and, optionally, `ninja`, to build the two C dependencies once. Homebrew may provide `cmake`. The finished app does not depend on Homebrew: everything is statically linked, and `Scripts/audit-arm64.sh` checks this with `otool`.
- `python3` (included with the Xcode command-line tools) for the privacy audit and some lab checks.

## Single command

From an empty folder:

```
git clone https://github.com/erubey21/HP6ELA-DigitalVoice-Native.git && cd HP6ELA-DigitalVoice-Native \
  && Scripts/prepare-deps.sh --with-mbelib \
  && caffeinate -dimsu Scripts/build_app.sh --campaign --distribucion \
  && open "dist/HP6ELA Digital Voice Native.app"
```

- **`Scripts/prepare-deps.sh --with-mbelib`** fetches Codec 2 1.2.0 and mbelib-neo 2.6.15 (with pffft-neo) at their pinned commits and builds them as static arm64 libraries in `Vendor/build/arm64`. It checks the commit hash of each one and runs mbelib-neo's own tests. You only need it the first time.
- **`Scripts/build_app.sh`** runs these stages in order:
  1. verification of scripts and sources, including the privacy audit (`Scripts/privacy_audit.py`); distribution builds additionally strip debug symbols and reject embedded personal development paths before signing;
  2. the C tests with AddressSanitizer and UndefinedBehaviorSanitizer, then XCTest;
  3. the Release arm64 build;
  4. the `.app` bundle and a headless start-up test (DMR engine, vocoders, ID index, memory);
  5. signing, the arm64 audit, and the DMG with its SHA-256.

  The report goes to `Lab/results/app-<date>/`, and a compressed copy goes to `~/Downloads/HP6ELA – Development TEMP`. Set `HP6ELA_TEMP_DIR` to choose another folder.
- **`--campaign`** also runs the laboratories: vocoders, the YSF, NXDN and P25 protocols, pYSFReflector3, and D-STAR against a real xlxd. Some labs download their reference projects at pinned commits into `Lab/.deps`.
- **`--distribucion`** (public build): the app is signed with a *Developer ID Application* identity if one exists in your keychain, and ad hoc otherwise. It never uses an *Apple Development* certificate or the project's local self-signed identity, because those are personal and not meant for other Macs.
- **`SIGN_ID=… NOTARIZE_PROFILE=…`** notarises the DMG with `notarytool`. This needs a paid Apple Developer account and a stored notary profile.

Without `--distribucion`, the build prefers a persistent identity (Developer ID, then Apple Development, then a local identity created by `--firma-local`). That way the keychain and the microphone permission do not ask again after every rebuild on the developer's own Mac.

## Opening in Xcode

Open `Package.swift` in Xcode. The `HP6ELADigitalVoiceNative-Package` scheme builds every target. The tests live in `Tests/DVNativeTests` (XCTest) and `Tests/CTests` (C; `C_ONLY=1 Scripts/test.sh`).

## Reproducibility

- `VERSION` is the single source of the version. The build number is the build date.
- `SHA256SUMS` lists every file of the source tree. Check it with `shasum -a 256 -c SHA256SUMS`.
- `Documentation/SBOM.spdx.json` lists the components and their licences.

---

## Compilar (español)

### Requisitos

- Mac con Apple Silicon y macOS 14 o posterior.
- Xcode (el autor usa Xcode 27.3 y Swift 6.4) con sus herramientas de línea de órdenes, y `xcode-select -p` apuntando a Xcode.
- `git`, `cmake` ≥ 3.16 y, opcionalmente, `ninja`, para compilar una vez las dos dependencias en C. Homebrew puede aportar `cmake`. La app final no depende de Homebrew: todo se enlaza de forma estática, y `Scripts/audit-arm64.sh` lo comprueba con `otool`.
- `python3` (incluido con las herramientas de línea de órdenes de Xcode) para la auditoría de privacidad y algunas comprobaciones de laboratorio.

### Orden única

Desde una carpeta vacía:

```
git clone https://github.com/<propietario>/HP6ELA-DigitalVoice-Native.git && cd HP6ELA-DigitalVoice-Native \
  && Scripts/prepare-deps.sh --with-mbelib \
  && caffeinate -dimsu Scripts/build_app.sh --campaign --distribucion \
  && open "dist/HP6ELA Digital Voice Native.app"
```

- **`Scripts/prepare-deps.sh --with-mbelib`** descarga Codec 2 1.2.0 y mbelib-neo 2.6.15 (con pffft-neo) en sus commits fijados y los compila como bibliotecas estáticas arm64 en `Vendor/build/arm64`. Comprueba el hash de cada commit y ejecuta las pruebas propias de mbelib-neo. Solo hace falta la primera vez.
- **`Scripts/build_app.sh`** ejecuta estas etapas por orden:
  1. verificación de scripts y fuentes, incluida la auditoría de privacidad (`Scripts/privacy_audit.py`); las compilaciones de distribución eliminan además los símbolos de depuración y rechazan rutas personales incrustadas antes de firmar;
  2. las pruebas C con AddressSanitizer y UndefinedBehaviorSanitizer, y después XCTest;
  3. la compilación Release arm64;
  4. el paquete `.app` y una prueba de arranque sin interfaz (motor DMR, vocoders, índice de ID, memoria);
  5. la firma, la auditoría arm64 y el DMG con su SHA-256.

  El informe queda en `Lab/results/app-<fecha>/`, con una copia comprimida en `~/Downloads/HP6ELA – Development TEMP`. `HP6ELA_TEMP_DIR` elige otra carpeta.
- **`--campaign`** ejecuta además los laboratorios: vocoders, protocolos YSF, NXDN y P25, pYSFReflector3, y D-STAR contra un xlxd real. Algunos laboratorios descargan sus proyectos de referencia en commits fijados dentro de `Lab/.deps`.
- **`--distribucion`** (compilación pública): la app se firma con una identidad *Developer ID Application* si hay una en su llavero, y ad hoc si no. Nunca usa un certificado *Apple Development* ni la identidad local autofirmada del proyecto, porque son personales y no sirven para otros Mac.
- **`SIGN_ID=… NOTARIZE_PROFILE=…`** notariza el DMG con `notarytool`. Requiere una cuenta de Apple Developer de pago y un perfil de notarización guardado.

Sin `--distribucion`, la compilación prefiere una identidad persistente (Developer ID, después Apple Development, después la identidad local que crea `--firma-local`). Así el llavero y el permiso de micrófono no vuelven a preguntar tras cada compilación en el Mac del propio desarrollador.

### Abrir en Xcode

Abra `Package.swift` en Xcode. El esquema `HP6ELADigitalVoiceNative-Package` compila todos los objetivos. Las pruebas están en `Tests/DVNativeTests` (XCTest) y `Tests/CTests` (C; `C_ONLY=1 Scripts/test.sh`).

### Reproducibilidad

- `VERSION` es la única fuente de la versión. El número de compilación es la fecha de compilación.
- `SHA256SUMS` lista todos los archivos del árbol. Compruébelo con `shasum -a 256 -c SHA256SUMS`.
- `Documentation/SBOM.spdx.json` lista los componentes y sus licencias.

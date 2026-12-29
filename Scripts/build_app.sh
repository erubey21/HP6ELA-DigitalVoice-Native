#!/usr/bin/env bash
# HP6ELA Digital Voice Native — procedimiento único: pruebas, compilación arm64, .app, prueba de arranque, firma,
# auditoría ARM64 y DMG verificado. Reutiliza Vendor/build/arm64 (Codec 2 y mbelib-neo ya compilados).
# Adaptado de scripts/build_app.sh de la 0.4.0 remota (SHA-256 0475549c…cdd92); la 0.4.0 remota no se modifica.
#   Scripts/build_app.sh               verificación de scripts + pruebas + app + DMG (firma ad hoc)
#   Scripts/build_app.sh --campaign    además, la campaña de vocoders (Scripts/validate.sh)
#   SIGN_ID="Developer ID Application: …" [NOTARIZE_PROFILE=perfil] Scripts/build_app.sh
#   Scripts/build_app.sh --campaign --distribucion   edición pública: Developer ID si existe; si no, ad hoc (nunca una
#                                                    identidad personal ni la firma local)
#
# La versión sale del archivo VERSION (única fuente; también la usan validate.sh y el Info.plist).
# Informe: una trampa EXIT SIEMPRE muestra los errores relevantes, escribe resumen.txt y comprime
# Lab/results/app-<fecha>/ en la carpeta temporal de entregas «~/Downloads/HP6ELA – Development TEMP» (o junto a los
# resultados si no se puede), con el código de salida real.
#
# 0.4.1 — causa del fallo de 0.4.0 y corrección:
#   «$STAGE_NAME» seguido de «»» (bytes C2 BB): con el ctype de macOS el byte C2 («Â») cuenta como letra, Bash lo tomó
#   como parte del nombre (STAGE_NAMEÂ) y, con set -u, la propia trampa de salida abortó antes de comprimir el informe.
#   Ahora: toda variable junto a texto no ASCII va entre llaves (Scripts/check_scripts.sh lo comprueba), la trampa
#   desactiva set -u mientras escribe el informe y comprueba que el .tar.gz se puede leer.
#   Las etapas son funciones. Inyección de fallos para verificar el informe sin compilar nada:
#     HP6ELA_SIMULAR_FALLO=<etapa>[:variable]   falla al empezar <etapa> (nombre o número); las anteriores NO se
#                                               ejecutan. «:variable» falla por variable no definida (set -u).
#     HP6ELA_INFORME_DIR=<dir>                  dónde dejar el .tar.gz (por defecto la carpeta temporal de entregas)
#     HP6ELA_TEMP_DIR=<dir>                     carpeta temporal de entregas (por defecto ~/Downloads/HP6ELA – Development TEMP)
#     HP6ELA_RESULTADOS_DIR=<dir>               dónde crear app-<fecha>/ (por defecto Lab/results)
#   En caso de fallo solo se borra el DMG creado por esta ejecución (antes se borraba dist/*.dmg aunque fuese anterior).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
RESULTS_PARENT="${HP6ELA_RESULTADOS_DIR:-$ROOT/Lab/results}"
R="${RESULTS_PARENT}/app-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$R" || { echo "ERROR: no se pudo crear ${R}"; exit 2; }
STAGE_NAME="inicio"; STAGE_ID="inicio"; STAGE_N=0
DMG_OK=0; DMG_THIS_RUN=""
SIM="${HP6ELA_SIMULAR_FALLO:-}"; SIM_STAGE="${SIM%%:*}"; SIM_KIND=""
[[ "$SIM" == *:* ]] && SIM_KIND="${SIM#*:}"
# 0.6.0: temporary deliverables (diagnostic archives, DMG backups) go to one folder; the name has spaces and an en dash,
# so it is always quoted and braced.
TEMP_DIR="${HP6ELA_TEMP_DIR:-${HOME}/Downloads/HP6ELA – Development TEMP}"
if [[ -z "${HP6ELA_INFORME_DIR:-}" ]]; then mkdir -p "${TEMP_DIR}" 2>/dev/null || true; fi
REPORT_DIR="${HP6ELA_INFORME_DIR:-${TEMP_DIR}}"

note() { echo "$*"; echo "$*" >> "${R}/resumen.txt"; }

# Errores relevantes de un registro (sin códigos de color), para la Terminal y el resumen.
show_errors() {
  local log="$1"
  [[ -f "$log" ]] || return 0
  local errs
  # 0.7.3: sanitizer reports (AddressSanitizer, UBSan "runtime error", SUMMARY line, first stack frames) and signals
  # ("Abort trap") are listed first and in order, so the summary names the real error, not just the exit code.
  local san
  san="$(sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E "FALLO SANITIZER|SANITIZER: |ERROR: [A-Za-z]+Sanitizer|^SUMMARY: [A-Za-z]+Sanitizer|runtime error:|^    #[0-3] |FALLO C: |Abort trap|Segmentation fault|Illegal instruction" | sed -n '1,30p' || true)"
  if [[ -n "$san" ]]; then
    echo "---- sanitizers y señales ($(basename "$log")) ----" | tee -a "${R}/resumen.txt"
    echo "$san" | tee -a "${R}/resumen.txt"
  fi
  errs="$(sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E "(error|fatal error):|FALLO|failed|Test Case .* failed|XCTAssert|\*\*\* " | grep -vE "^OK  " | sort -u | sed -n '1,60p' || true)"
  if [[ -n "$errs" ]]; then
    echo "---- errores relevantes ($(basename "$log")) ----" | tee -a "${R}/resumen.txt"
    echo "$errs" | tee -a "${R}/resumen.txt"
    echo "----" | tee -a "${R}/resumen.txt"
  fi
}

finish() {
  local rc=$?
  trap - EXIT
  set +u   # el informe se escribe aunque falte alguna variable
  if [[ $rc -ne 0 ]]; then
    note ""
    note "RESULTADO: FALLO en la etapa «${STAGE_NAME}» (${STAGE_ID}, código ${rc}). No se ha generado un DMG válido."
    local l
    for l in deps test build smoke audit dmg validate preflight; do show_errors "${R}/${l}.log"; done
    if [[ ${DMG_OK} -ne 1 && -n "${DMG_THIS_RUN}" ]]; then rm -f "${DMG_THIS_RUN}" 2>/dev/null || true
    elif [[ ${DMG_OK} -eq 1 ]]; then note "(El DMG se generó y verificó antes del fallo; se conserva.)"; fi
  else
    note ""
    note "RESULTADO: OK"
  fi
  local dest="${REPORT_DIR}"
  if [[ ! -d "$dest" || ! -w "$dest" ]]; then dest="$(dirname "$R")"; fi
  local tgz="${dest}/$(basename "$R").tar.gz"
  if ( cd "$(dirname "$R")" && tar -czf "$tgz" --exclude wav --exclude bin --exclude cargo "$(basename "$R")" ) 2>/dev/null \
     && tar -tzf "$tgz" >/dev/null 2>&1; then
    echo "Registros: ${R}"
    echo "Paquete de diagnóstico para enviar: ${tgz}"
  else
    echo "Registros: ${R} (no se pudo escribir el paquete comprimido en ${dest})"
  fi
  exit $rc
}
trap finish EXIT

fail() { note "ERROR: $1"; exit "${2:-2}"; }

# Ejecuta una etapa con su registro; devuelve el código real sin abortar (el llamador decide).
run_logged() { local log="$1"; shift; "$@" > "$log" 2>&1; }

# stage <id> <nombre>: marca la etapa en curso. En modo simulación devuelve 1 (la etapa no se ejecuta) salvo en la
# etapa elegida, donde provoca el fallo pedido.
stage() {
  STAGE_ID="$1"; STAGE_NAME="$2"; STAGE_N=$((STAGE_N + 1))
  [[ -z "$SIM" ]] && return 0
  if [[ "$SIM_STAGE" == "$STAGE_ID" || "$SIM_STAGE" == "$STAGE_N" ]]; then
    note "== ${STAGE_N}. ${STAGE_NAME}: FALLO SIMULADO (HP6ELA_SIMULAR_FALLO=${SIM})"
    if [[ "$SIM_KIND" == variable ]]; then
      echo "variable no definida a propósito: ${HP6ELA_VARIABLE_INEXISTENTE_PARA_PRUEBA}"   # set -u aborta aquí
    fi
    fail "fallo simulado en la etapa «${STAGE_NAME}»" 97
  fi
  return 1
}

VERSION="${VERSION:-$(cat "$ROOT/VERSION" 2>/dev/null || echo desconocida)}"; BUILD="${BUILD:-$(date +%Y%m%d%H%M)}"
APPNAME="HP6ELA Digital Voice Native"; EXE="HP6ELADigitalVoiceNative"
V="$ROOT/Vendor/build/arm64"
CAMPAIGN=0; FIRMA_LOCAL=0; DISTRIBUCION=0
for a in "$@"; do
  case "$a" in
    --campaign) CAMPAIGN=1 ;;
    --firma-local) FIRMA_LOCAL=1 ;;   # 0.5.0: crear (una vez) una identidad local persistente si no hay otra
    --distribucion) DISTRIBUCION=1 ;; # 0.9.0-rc4: public build: Developer ID (SIGN_ID) or ad hoc, never a personal identity
  esac
done
LOCAL_SIGN_NAME="HP6ELA Digital Voice Firma Local"
SIGN_DESC=""; SIGN_HASH="-"

# 0.5.0: identidad de firma persistente (TN3127). Con firma ad hoc el requisito designado es el hash de esa compilación:
# el llavero y el permiso de micrófono vuelven a preguntar tras cada compilación. Orden de preferencia:
#   SIGN_ID explícito > Developer ID Application > Apple Development > identidad local del proyecto > ad hoc.
choose_identity() {   # fija SIGN_HASH y SIGN_DESC en el propio shell (sin subproceso)
  SIGN_HASH="-"; SIGN_DESC="ad hoc"
  if [[ -n "${SIGN_ID:-}" ]]; then SIGN_HASH="$SIGN_ID"; SIGN_DESC="${SIGN_ID} (SIGN_ID)"; return; fi
  local list pat line pats
  list="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  # Public build: only a Developer ID identity is valid for distribution. «Apple Development» certificates and the
  # local self-signed identity are personal and not meant for other Macs, so without Developer ID the app is ad hoc.
  if [[ $DISTRIBUCION -eq 1 ]]; then pats=("Developer ID Application:"); else pats=("Developer ID Application:" "Apple Development:" "${LOCAL_SIGN_NAME}"); fi
  for pat in "${pats[@]}"; do
    line="$(printf '%s\n' "$list" | grep -F "\"${pat}" | sed -n '1p' || true)"
    if [[ -n "$line" ]]; then
      SIGN_DESC="$(printf '%s\n' "$line" | sed -E 's/^[^"]*"([^"]*)".*$/\1/')"
      SIGN_HASH="$(printf '%s\n' "$line" | sed -E 's/^ *[0-9]+\) ([0-9A-F]{40}) .*$/\1/')"
      return
    fi
  done
}

s_preflight() {
  stage preflight "verificación de scripts y fuentes" || return 0
  note "== Verificación previa: sintaxis Bash 3.2, variables junto a texto no ASCII, funciones obsoletas del SDK y"
  note "   simulación de fallos en todas las etapas (el informe comprimido debe generarse siempre) → preflight.log"
  if run_logged "${R}/preflight.log" Scripts/check_scripts.sh; then
    { grep -E "^(OK|FALLO|RESUMEN)" "${R}/preflight.log" || true; } | tail -4 | tee -a "${R}/resumen.txt"
  else
    { grep -E "FALLO|RESUMEN" "${R}/preflight.log" || true; } | sed -n '1,30p' | tee -a "${R}/resumen.txt"
    fail "la verificación previa de scripts y fuentes falló (ver preflight.log)"
  fi
}

s_entorno() {
  stage entorno "entorno" || return 0
  [[ "$(uname -s)" == Darwin ]] || fail "este script se ejecuta en macOS"
  [[ "$(uname -m)" == arm64 ]] || note "AVISO: no es Apple Silicon"
  DEV="$(xcode-select -p 2>/dev/null || true)"
  if [[ "$DEV" == *CommandLineTools* && -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    note "   se usa Xcode para esta compilación (las Command Line Tools no incluyen XCTest)"
  fi
  { sw_vers; xcrun xcodebuild -version 2>/dev/null | sed -n '1,2p'; xcrun swift --version 2>&1 | sed -n '1p'; } > "$R/entorno-mac.txt" 2>&1 || true

}

s_respaldo() {
  stage respaldo "respaldo del DMG" || return 0
  note "== 0. Respaldo del último DMG funcional (antes de tocar dist/)"
  BK="${TEMP_DIR}/respaldo-dmg"
  mkdir -p "${BK}" 2>/dev/null && [[ -w "${BK}" ]] || { BK="$(cd "$ROOT/.." && pwd)/respaldo-dmg"; mkdir -p "${BK}"; }
  note "   carpeta de respaldo: ${BK}"
  for d in "$ROOT"/dist/*.dmg; do
    [ -f "$d" ] || continue
    b="$BK/$(basename "$d" .dmg)-$(date -r "$d" +%Y%m%d-%H%M%S).dmg"
    if [ -f "$b" ]; then note "   ya respaldado: $(basename "$b")"; else cp -p "$d" "$b" && note "   respaldado: $(basename "$b") ($(shasum -a 256 "$b" | cut -c1-16)…)"; fi
  done
}

s_dependencias() {
  stage dependencias "dependencias" || return 0
  note "== 1. Dependencias ya compiladas (no se recompilan)"
  if [[ ! -f "$V/lib/libcodec2.a" || ! -f "$V/lib/libmbe-neo.a" ]]; then
    note "   faltan bibliotecas en Vendor/build/arm64: se compilan UNA vez desde los commits fijados (prepare-deps.sh --with-mbelib)"
    run_logged "$R/deps.log" Scripts/prepare-deps.sh --with-mbelib || fail "prepare-deps.sh falló (ver deps.log)"
  fi
  for l in "$V"/lib/*.a; do
    a="$(lipo -archs "$l" 2>/dev/null || echo desconocida)"; note "   $(basename "$l"): $a"
    [[ "$a" == arm64 ]] || fail "$l no es arm64"
  done
  # Restos de versiones anteriores que SwiftPM rechaza si quedaron al extraer encima.
  rm -f Sources/CDVProto/include/CDVProto.h Sources/CDVCodec/include/CDVCodec.h

}

s_pruebas() {
  stage pruebas "pruebas (C + XCTest)" || return 0
  local rc nw
  note "== 2. Pruebas: C con ASan/UBSan + XCTest → test.log"
  if run_logged "$R/test.log" Scripts/test.sh; then rc=0; else rc=$?; fi
  { sed 's/\x1b\[[0-9;]*m//g' "$R/test.log" | grep -E "test_m17: |test_m17_voice: |test_dv_vocoder: |test_dmr: |test_ysf: |test_nxdn: |test_p25: |test_iax2: |test_dstar: |rendimiento |Executed [0-9]+ tests|FALLO SANITIZER|SANITIZER: |FALLO C: " || true; } | tail -20 | tee -a "$R/resumen.txt"
  # 0.8.0: mediciones de rendimiento de las pruebas (antes/después), siempre visibles en el resumen.
  { sed 's/\x1b\[[0-9;]*m//g' "$R/test.log" | grep -E "BENCH-" | sed 's/^[^B]*BENCH-/BENCH-/' | sort -u || true; } | tee -a "$R/resumen.txt"
  nw=$(sed 's/\x1b\[[0-9;]*m//g' "$R/test.log" | grep -E ": warning:" | sort -u | wc -l | tr -d ' ')
  note "   advertencias de compilación (únicas): $nw"
  [[ "$nw" == 0 ]] || sed 's/\x1b\[[0-9;]*m//g' "$R/test.log" | grep -E ": warning:" | sort -u | sed 's|^.*/Sources/|   Sources/|' | sed -n '1,20p' | tee -a "$R/resumen.txt"
  [[ $rc -eq 0 ]] || fail "las pruebas fallaron (código $rc): no se genera la app" $rc

}

s_compilacion() {
  stage compilacion "compilación release" || return 0
  local rc
  note "== 3. Compilación release arm64 → build.log"
  if run_logged "$R/build.log" swift build -c release --arch arm64 --product "$EXE"; then rc=0; else rc=$?; fi
  [[ $rc -eq 0 ]] || fail "la compilación release falló (código $rc)" $rc
  BIN="$(swift build -c release --arch arm64 --show-bin-path)/$EXE"
  note "   ejecutable: $(lipo -archs "$BIN")"

}

s_app() {
  stage app "paquete .app" || return 0
  note "== 4. Paquete .app"
  DIST="$ROOT/dist"; APP="$DIST/$APPNAME.app"
  rm -rf "$DIST"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/LICENSES" || fail "no se pudo crear $APP"
  cp "$BIN" "$APP/Contents/MacOS/$EXE" || fail "no se pudo copiar el ejecutable"
  sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
  plutil -lint "$APP/Contents/Info.plist" >> "$R/resumen.txt" 2>&1 || fail "Info.plist no válido"
  ! grep -q NSAllowsArbitraryLoads "$APP/Contents/Info.plist" || fail "Info.plist: NSAllowsArbitraryLoads no está permitido"
  ats_http=$(/usr/libexec/PlistBuddy -c 'Print :NSAppTransportSecurity:NSExceptionDomains:datafiles.2ham.link:NSExceptionAllowsInsecureHTTPLoads' "$APP/Contents/Info.plist" 2>/dev/null || echo falta)
  [ "$ats_http" = "true" ] || fail "Info.plist: falta la excepción ATS de datafiles.2ham.link"
  note "   ATS: HTTP sin cifrar solo para datafiles.2ham.link (sin NSAllowsArbitraryLoads)"
  iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns" || fail "iconutil falló"
  cp Resources/M17Hosts.seed.txt Resources/YSFHosts.seed.txt Resources/NXDNHosts.seed.txt Resources/FCSHosts.seed.txt "$APP/Contents/Resources/" \
    || fail "falta una semilla de directorio (M17/YSF/NXDN/FCS)"
  cp LICENSE "$APP/Contents/Resources/LICENSES/GPL-3.0.txt" && cp LICENSES/*.txt "$APP/Contents/Resources/LICENSES/" \
    && cp THIRD-PARTY-NOTICES.md "$APP/Contents/Resources/" || fail "no se pudieron copiar las licencias"
  printf 'APPL????' > "$APP/Contents/PkgInfo"

}

s_arranque() {
  stage arranque "prueba de arranque" || return 0
  local nv
  note "== 5. Prueba de arranque (sin red; la app debe cerrarse sola) → smoke.log"
  "$APP/Contents/MacOS/$EXE" --smoke-test > "$R/smoke.log" 2>&1 &
  PID=$!; PEAK=0; ALIVE=1
  for _ in $(seq 1 50); do
    sleep 0.5
    if ! kill -0 "$PID" 2>/dev/null; then ALIVE=0; break; fi
    RSS=$(ps -o rss= -p "$PID" 2>/dev/null | tr -d ' ' || true)
    if [[ "$RSS" =~ ^[0-9]+$ ]] && (( RSS > PEAK )); then PEAK=$RSS; fi
  done
  if [[ $ALIVE -eq 1 ]]; then
    sample "$PID" 2 -file "$R/hang-sample.txt" >/dev/null 2>&1 || true
    kill -9 "$PID" 2>/dev/null || true
    # 0.4.2: se distingue la causa con las marcas de la app (salida línea a línea y vigilante del hilo principal).
    { grep -E "^SMOKE-(INICIO|ETAPA|HILO)" "$R/smoke.log" || true; } | tail -6 | tee -a "${R}/resumen.txt"
    if [[ -s "$R/hang-sample.txt" ]]; then
      note "   funciones propias más frecuentes en la muestra (hang-sample.txt):"
      { grep -E "\(in ${EXE}\)" "$R/hang-sample.txt" | sed -E 's/^[ +!:|0-9]*//' | sort | uniq -c | sort -rn | sed -n '1,5p' || true; } | tee -a "${R}/resumen.txt"
    fi
    if grep -q "^SMOKE-HILO-PRINCIPAL-SIN-RESPUESTA" "$R/smoke.log"; then
      fail "hilo principal sin respuesta ($(grep -m1 '^SMOKE-HILO-PRINCIPAL-SIN-RESPUESTA' "$R/smoke.log" | cut -d' ' -f2-)): bloqueo o bucle activo; la app se terminó a los 25 s (muestra en hang-sample.txt)"
    elif grep -q "^SMOKE-OK" "$R/smoke.log"; then
      fail "la prueba terminó (SMOKE-OK) pero el proceso no salió en 25 s: tareas o servicios pendientes en el cierre (muestra en hang-sample.txt)"
    elif ! grep -q "^SMOKE-INICIO" "$R/smoke.log"; then
      fail "la app no llegó a iniciar la prueba de arranque en 25 s (muestra en hang-sample.txt)"
    else
      fail "la app no se cerró en 25 s y el vigilante no registró bloqueo del hilo principal (muestra en hang-sample.txt)"
    fi
  fi
  wait "$PID" 2>/dev/null || true
  grep -q SMOKE-OK "$R/smoke.log" || fail "la prueba de arranque no completó su secuencia (ver smoke.log)"
  # El ejecutable de producción debe USAR los motores, no solo contenerlos: la prueba de arranque los ejecuta dentro de la app.
  nv=$(grep -c "^SMOKE-VOCODER " "$R/smoke.log" || true)
  [ "${nv:-0}" -eq 3 ] || fail "la prueba de arranque no ejecutó los 3 vocoders MBE (encontradas: ${nv:-0})"
  grep -q "^SMOKE-DMR-OK" "$R/smoke.log" || fail "la prueba de arranque no ejecutó el motor DMR (ráfagas, LC y Homebrew)"
  # 0.8.0: el índice de identificaciones debe dar exactamente los mismos registros que la estructura anterior.
  grep -q "^SMOKE-RADIOID " "$R/smoke.log" || fail "la prueba de arranque no midió el índice de identificaciones (RadioID)"
  if grep -q "^SMOKE-RADIOID-FALLO" "$R/smoke.log"; then fail "índice de identificaciones: resultados distintos de la estructura anterior"; fi
  grep -q "^SMOKE-HILO-PRINCIPAL-OK" "$R/smoke.log" \
    || fail "el vigilante del hilo principal registró bloqueos o la barra de menús cambió sola ($(grep -m1 '^SMOKE-HILO-PRINCIPAL' "$R/smoke.log" || echo 'sin marca'))"
  { grep -E "SMOKE-" "$R/smoke.log" || true; } | tee -a "$R/resumen.txt"
  note "   memoria pico (RSS): $((PEAK / 1024)) MB"
  (( PEAK / 1024 < 500 )) || fail "memoria pico excesiva: $((PEAK / 1024)) MB"

}

s_firma() {
  stage firma "firma y auditoría" || return 0
  local ident
  choose_identity; ident="$SIGN_HASH"
  if [[ "$ident" == "-" && $FIRMA_LOCAL -eq 1 && $DISTRIBUCION -eq 0 ]]; then
    note "   No hay identidad persistente: se crea la identidad local «${LOCAL_SIGN_NAME}» (una sola vez) → firma-local.log"
    if run_logged "$R/firma-local.log" Scripts/crear_firma_local.sh; then choose_identity; ident="$SIGN_HASH"
    else note "   AVISO: no se pudo crear la identidad local (ver firma-local.log); se firma ad hoc."; fi
  fi
  # Distribution builds must not expose compiler debug paths or personal tokens.
  # -S removes debugging symbols, not the executable code; sign only after stripping.
  if [[ $DISTRIBUCION -eq 1 ]]; then
    note "   Distribución: eliminar símbolos de depuración y comprobar privacidad del ejecutable"
    /usr/bin/strip -S "$APP/Contents/MacOS/$EXE" >> "$R/resumen.txt" 2>&1 || fail "strip de distribución falló"
    python3 Scripts/privacy_audit.py --binary "$APP/Contents/MacOS/$EXE" >> "$R/resumen.txt" 2>&1 \
      || fail "auditoría de privacidad del ejecutable falló"
  fi
  note "== 6. Firma (${SIGN_DESC}) y auditoría ARM64"
  if ! codesign --force --timestamp=none --options runtime --entitlements Resources/HP6ELADigitalVoiceNative.entitlements \
       -s "$ident" "$APP" >> "$R/resumen.txt" 2>&1; then
    if [[ "$ident" != "-" ]]; then
      note "   AVISO: la firma con «${SIGN_DESC}» falló; se firma ad hoc para no bloquear la compilación."
      SIGN_DESC="ad hoc"; ident="-"
      codesign --force --timestamp=none --options runtime --entitlements Resources/HP6ELADigitalVoiceNative.entitlements \
        -s - "$APP" >> "$R/resumen.txt" 2>&1 || fail "codesign falló"
    else
      fail "codesign falló"
    fi
  fi
  codesign --verify --strict --verbose=2 "$APP" >> "$R/resumen.txt" 2>&1 || fail "la firma no se verifica"
  note "   identificador: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist" 2>/dev/null || echo '?')"
  note "   requisito designado: $(codesign -d -r- "$APP" 2>&1 | grep -E '^designated' | sed 's/^designated => //' | cut -c1-200)"
  if [[ "$ident" == "-" ]]; then
    note "   AVISO: firma ad hoc. El requisito designado cambia en cada compilación: el llavero y el micrófono volverán a"
    note "   pedir permiso tras cada actualización. Solución: Scripts/build_app.sh --firma-local (o una cuenta Apple en Xcode)."
  else
    note "   firma persistente: el llavero y el micrófono reconocen la app en las siguientes compilaciones."
  fi
  if run_logged "$R/audit.log" Scripts/audit-arm64.sh "$APP"; then :; else cat "$R/audit.log"; fail "la auditoría ARM64 falló"; fi
  { grep -E "arquitecturas|auditoría|motores|símbolos|TETRA|FALLO" "$R/audit.log" || true; } | tee -a "$R/resumen.txt"

}

s_dmg() {
  stage dmg "DMG" || return 0
  local ok v
  note "== 7. DMG"
  DMG="$DIST/HP6ELA-Digital-Voice-Native-$VERSION-arm64.dmg"
  STAGE=$(mktemp -d); cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
  rm -f "$DMG"; DMG_THIS_RUN="$DMG"
  if diskutil image create from "$STAGE" "$DMG" --volumeName "$APPNAME $VERSION" --format ULFO > "$R/dmg.log" 2>&1 && [[ -s "$DMG" ]]; then
    note "   DMG creado con diskutil image"
  else
    rm -f "$DMG"
    hdiutil create -volname "$APPNAME $VERSION" -srcfolder "$STAGE" -fs APFS -format ULFO "$DMG" >> "$R/dmg.log" 2>&1 \
      || { rm -rf "$STAGE"; fail "no se pudo crear el DMG"; }
    note "   DMG creado con hdiutil"
  fi
  rm -rf "$STAGE"
  MNT=$(mktemp -d /tmp/hp6native-dmg.XXXXXX)
  # macOS 27 desaconseja «hdiutil attach»: primero diskutil image attach; hdiutil solo como respaldo en sistemas anteriores.
  diskutil image attach --readOnly --mountOptions nobrowse --mountPoint "$MNT" "$DMG" >> "$R/dmg.log" 2>&1 \
    || hdiutil attach "$DMG" -readonly -nobrowse -noverify -mountpoint "$MNT" >> "$R/dmg.log" 2>&1 \
    || fail "no se pudo montar el DMG"
  ok=1; MAPP="$MNT/$APPNAME.app"
  [[ -d "$MAPP" ]] || { note "   FALLO: el DMG no contiene la app"; ok=0; }
  if [[ $ok -eq 1 ]]; then
    codesign --verify --strict "$MAPP" >> "$R/dmg.log" 2>&1 || { note "   FALLO: firma no válida dentro del DMG"; ok=0; }
    v=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$MAPP/Contents/Info.plist" 2>/dev/null || true)
    [[ "$v" == "$VERSION" ]] || { note "   FALLO: versión '$v' dentro del DMG"; ok=0; }
    cmp -s "$MAPP/Contents/MacOS/$EXE" "$APP/Contents/MacOS/$EXE" || { note "   FALLO: el ejecutable del DMG no es el compilado"; ok=0; }
    [[ -f "$MAPP/Contents/Resources/M17Hosts.seed.txt" ]] || { note "   FALLO: falta la semilla del directorio"; ok=0; }
    [[ -f "$MAPP/Contents/Resources/FCSHosts.seed.txt" ]] || { note "   FALLO: falta la semilla de salas FCS"; ok=0; }
  fi
  hdiutil detach "$MNT" -quiet >/dev/null 2>&1 || hdiutil detach "$MNT" -force -quiet >/dev/null 2>&1 || true
  rmdir "$MNT" 2>/dev/null || true
  [[ $ok -eq 1 ]] || fail "el contenido del DMG no supera la verificación"
  DMG_OK=1
  note "   DMG verificado: app presente, firma válida, versión $VERSION, ejecutable idéntico, semilla incluida"
}

s_notarizacion() {
  stage notarizacion "notarización y SHA-256" || return 0
  if [[ -n "${NOTARIZE_PROFILE:-}" && "${SIGN_DESC}" == Developer\ ID\ Application:* ]]; then
    codesign -s "$SIGN_HASH" --timestamp "$DMG" && xcrun notarytool submit "$DMG" --keychain-profile "$NOTARIZE_PROFILE" --wait \
      && xcrun stapler staple "$DMG" || fail "la notarización falló"
    note "   notarizado y grapado"
  else
    note "== 8. Notarización: OMITIDA (firma: ${SIGN_DESC:-ad hoc}). La app funciona en este Mac; no está notarizada."
  fi
  (cd "$DIST" && shasum -a 256 "$(basename "$DMG")" > SHA256SUMS) || fail "no se pudo calcular el SHA-256"
  tee -a "$R/resumen.txt" < "$DIST/SHA256SUMS"; cp "$DIST/SHA256SUMS" "$R/"
}

s_campana() {
  [[ $CAMPAIGN -eq 1 ]] || return 0
  stage campana "campaña de vocoders, laboratorio YSF/NXDN/P25, pYSFReflector3 y D-STAR" || return 0
  local rc
  note "== 9. Campaña de vocoders y laboratorio de protocolos YSF DN/VW, NXDN y P25 (Scripts/validate.sh) → validate.log"
  if run_logged "$R/validate.log" env CAMPAIGN_ONLY=1 VERSION="$VERSION" RESULTS_DIR="$R/campana" Scripts/validate.sh; then note "   campaña OK"; else rc=$?
    { sed 's/\x1b\[[0-9;]*m//g' "$R/validate.log" | grep -E "FALLO|RESULTADO GLOBAL|laboratorio:|REPOSO|señal" || true; } | tee -a "$R/resumen.txt"
    fail "la campaña (vocoders, protocolos YSF/NXDN/P25 o pYSFReflector3; ${HP6ELA_LAB_RUNS:-3} campañas de laboratorio consecutivas) no superó sus criterios (código $rc); la app y el DMG sí están verificados" $rc
  fi
  { sed 's/\x1b\[[0-9;]*m//g' "$R/validate.log" | grep -E "RESULTADO GLOBAL|pruebas:|compilacion:|campana:|campaña:|protocolos|pysf|dstar|laboratorio:" || true; } | tee -a "$R/resumen.txt"
}

note "== HP6ELA Digital Voice Native ${VERSION} (${BUILD}) — $(date)"
[[ -n "$SIM" ]] && note "   MODO SIMULACIÓN: HP6ELA_SIMULAR_FALLO=${SIM} (no se compila ni se modifica nada)"
s_preflight
s_entorno
s_respaldo
s_dependencias
s_pruebas
s_compilacion
s_app
s_arranque
s_firma
s_dmg
s_notarizacion
s_campana
[[ -z "$SIM" ]] || fail "HP6ELA_SIMULAR_FALLO=${SIM}: etapa desconocida (preflight entorno respaldo dependencias pruebas compilacion app arranque firma dmg notarizacion campana)" 98

note "Listo: ${APP}"
note "DMG:   ${DMG}"
exit 0

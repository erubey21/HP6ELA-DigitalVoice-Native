#!/usr/bin/env bash
# Procedimiento consolidado (versión en el archivo VERSION): limpieza de archivos obsoletos, XCTest, compilación con
# auditoría ARM64 y campaña de vocoders. Reutiliza Vendor/build/arm64 (no vuelve a compilar Codec 2 ni mbelib-neo).
# Todo queda registrado en Lab/results/mac-<fecha>/. Ninguna etapa usa red pública salvo los clones fijados del
# laboratorio (MMDVMHost, blip25-vocoder) la primera vez. No toca el VPS ni la 0.4.0.
#   Scripts/validate.sh [voz1.wav voz2.wav ...]   (por defecto Lab/voices/{sintesis,humana}.wav; si faltan,
#                                                 ~/Downloads/hp6ela-voz/{sintesis,humana}.wav)
# El paquete de registros va a la carpeta temporal de entregas (HP6ELA_TEMP_DIR, por defecto
# «~/Downloads/HP6ELA – Development TEMP»).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
VERSION="${VERSION:-$(cat "$ROOT/VERSION" 2>/dev/null || echo desconocida)}"
R="${RESULTS_DIR:-$ROOT/Lab/results/mac-$(date +%Y%m%d-%H%M%S)}"; mkdir -p "$R"
V="$ROOT/Vendor/build/arm64"
PY="${PYTHON:-}"; [ -z "$PY" ] && { [ -x "$HOME/Lab/.venv/bin/python3" ] && PY="$HOME/Lab/.venv/bin/python3" || PY=python3; }
if [ $# -gt 0 ]; then VOCES=("$@")
elif [ -f "$ROOT/Lab/voices/sintesis.wav" ] && [ -f "$ROOT/Lab/voices/humana.wav" ]; then VOCES=("$ROOT/Lab/voices/sintesis.wav" "$ROOT/Lab/voices/humana.wav")
else VOCES=("${HOME}/Downloads/hp6ela-voz/sintesis.wav" "${HOME}/Downloads/hp6ela-voz/humana.wav"); fi
TEMP_DIR="${HP6ELA_TEMP_DIR:-${HOME}/Downloads/HP6ELA – Development TEMP}"
RC_TEST=9; RC_BUILD=9; RC_CAMPAIGN=9; RC_PROTO=9; RC_PYSF=9; RC_DSTAR=9   # bash 3.2 de macOS: sin arreglos asociativos
# 0.6.2: phase F is accepted only after LAB_RUNS consecutive successful laboratory campaigns (protocols + pYSF),
# with the machine kept awake (caffeinate) and every run checked for sleep, duration, signals and exit codes.
LAB_RUNS="${HP6ELA_LAB_RUNS:-3}"
case "$LAB_RUNS" in ''|*[!0-9]*) LAB_RUNS=3 ;; esac
[ "$LAB_RUNS" -ge 1 ] || LAB_RUNS=1
LAB_OK=0
. "$ROOT/Lab/lab_common.sh"
lab_keep_awake

echo "== 0. Entorno y dependencias ya compiladas"
{
  echo "fecha: $(date -u +%Y-%m-%dT%H:%M:%SZ)"; sw_vers 2>/dev/null; echo "arquitectura: $(uname -m)"
  xcodebuild -version 2>/dev/null | sed -n '1,2p'; swift --version 2>&1 | sed -n '1,2p'; cmake --version 2>/dev/null | sed -n '1p'
  "$PY" -c "import sys, numpy; print('python', sys.version.split()[0], 'numpy', numpy.__version__)" 2>&1
  command -v cargo >/dev/null && cargo --version
  echo "--- Vendor/build/arm64/MANIFEST.txt"; cat "$V/MANIFEST.txt" 2>/dev/null || echo "FALTA MANIFEST"
  for l in "$V"/lib/*.a; do echo "$(basename "$l"): $(lipo -archs "$l")"; done
} > "$R/entorno-mac.txt" 2>&1
cat "$R/entorno-mac.txt"
if [ ! -f "$V/lib/libcodec2.a" ] || [ ! -f "$V/lib/libmbe-neo.a" ]; then
  echo "Faltan bibliotecas en $V: ejecute una vez Scripts/prepare-deps.sh --with-mbelib"; exit 2
fi

echo "== 1. Limpieza de archivos obsoletos de versiones anteriores"
for f in Sources/CDVProto/include/CDVProto.h Sources/CDVCodec/include/CDVCodec.h; do
  [ -f "$f" ] && { rm -f "$f"; echo "eliminado $f (sustituido por module.modulemap)"; }
done
[ "${CAMPAIGN_ONLY:-0}" = 1 ] || swift package clean >/dev/null 2>&1 || true

if [ "${CAMPAIGN_ONLY:-0}" = 1 ]; then
  echo "== 2-3. Pruebas y compilación: ya ejecutadas por build_app.sh (CAMPAIGN_ONLY=1)"; RC_TEST=0; RC_BUILD=0
else
  echo "== 2. Pruebas (C con ASan/UBSan + XCTest) → test.log"
  Scripts/test.sh > "$R/test.log" 2>&1; RC_TEST=$?
  tail -15 "$R/test.log"
  echo "== 3. Compilación release arm64 + auditoría → build.log"
  Scripts/build.sh > "$R/build.log" 2>&1; RC_BUILD=$?
  tail -15 "$R/build.log"
fi

echo "== 4. Campaña de vocoders → campaign.log"
FALTAN=0; for v in "${VOCES[@]}"; do [ -f "$v" ] || { echo "no existe: $v"; FALTAN=1; }; done
if [ $FALTAN -eq 0 ]; then
  OUT="$R/vocoders" PYTHON="$PY" Lab/vocoders/run_vocoder_campaign.sh "${VOCES[@]}" > "$R/campaign.log" 2>&1; RC_CAMPAIGN=$?
  cp "$R/vocoders/resultados.jsonl" "$R/vocoders/entorno.txt" "$R/" 2>/dev/null
  tail -5 "$R/campaign.log"
else
  RC_CAMPAIGN=2
fi

echo "== 5–6. Laboratorio: protocolos YSF DN/VW, NXDN y P25 (Parrot oficiales) y pYSFReflector3, ${LAB_RUNS} campañas consecutivas"
# Run i keeps its own folder (laboratorio-i); protocolos/ and pysf/ (and their logs) are those of the last run made.
i=1
while [ "$i" -le "$LAB_RUNS" ]; do
  L="$R/laboratorio-$i"; mkdir -p "$L"
  echo "-- campaña de laboratorio $i/$LAB_RUNS (protocolos.log, pysf.log en laboratorio-$i)"
  if [ $FALTAN -eq 0 ]; then
    OUT="$L/protocolos" PYTHON="$PY" Lab/protocols/run_protocol_lab.sh "${VOCES[@]}" > "$L/protocolos.log" 2>&1; RC_PROTO=$?
  else
    RC_PROTO=2
  fi
  grep -E "FALLO|RESULTADO GLOBAL" "$L/protocolos.log" | tail -12
  OUT="$L/pysf" PYTHON="$PY" Lab/pysf/run_pysf_lab.sh "${VOCES[1]:-}" > "$L/pysf.log" 2>&1; RC_PYSF=$?
  grep -E "FALLO|OMITIDO|RESULTADO GLOBAL" "$L/pysf.log" | tail -6
  [ "$RC_PYSF" = 3 ] && echo "   pYSF omitido (sin copia local verificada ni descarga posible): la campaña no cuenta como superada"
  rm -rf "$R/protocolos" "$R/pysf"
  cp -R "$L/protocolos" "$R/protocolos" 2>/dev/null; cp -R "$L/pysf" "$R/pysf" 2>/dev/null
  cp "$L/protocolos.log" "$R/protocolos.log" 2>/dev/null; cp "$L/pysf.log" "$R/pysf.log" 2>/dev/null
  if [ "$RC_PROTO" = 0 ] && [ "$RC_PYSF" = 0 ]; then LAB_OK=$((LAB_OK + 1)); echo "   campaña $i: OK ($LAB_OK consecutivas)"
  else echo "   campaña $i: FALLO (protocolos código $RC_PROTO, pysf código $RC_PYSF); se detiene la serie"; break; fi
  i=$((i + 1))
done

echo "== 7. Laboratorio D-STAR (fase I): oráculo AMBE con tramas DVSI, contraste con MMDVMHost e interoperabilidad con xlxd → dstar.log"
OUT="$R/dstar" Lab/dstar/run_xlxd_lab.sh > "$R/dstar.log" 2>&1; RC_DSTAR=$?
grep -E "FALLO|OMITIDO|RESULTADO GLOBAL|LABORATORIO D-STAR" "$R/dstar.log" | tail -8
[ "$RC_DSTAR" = 3 ] && echo "   D-STAR: interoperabilidad con xlxd omitida en este sistema (validada en Linux); oráculo y contraste con MMDVMHost superados"

{
  echo "native-$VERSION — resumen de validación $(date)"
  for p in "pruebas $RC_TEST" "compilacion $RC_BUILD" "campana $RC_CAMPAIGN" "protocolos $RC_PROTO" "pysf $RC_PYSF" "dstar $RC_DSTAR"; do
    set -- $p; echo "$1: código $2 ($([ "$2" = 0 ] && echo OK || { [ "$1" = pysf ] && [ "$2" = 3 ] && echo "OMITIDO, cuenta como fallo"; } || { [ "$1" = dstar ] && [ "$2" = 3 ] && echo "interoperabilidad xlxd OMITIDA en este sistema; oráculo y MMDVMHost OK"; } || echo FALLO))"; done
  echo "laboratorio: ${LAB_OK}/${LAB_RUNS} campañas consecutivas superadas$([ "$LAB_OK" = "$LAB_RUNS" ] && echo " — criterio de la fase F cumplido" || echo " — criterio de la fase F NO cumplido")"
  [ -f "$R/test.log" ] && echo "XCTest: $(grep -E 'Executed [0-9]+ tests' "$R/test.log" | tail -1)"
  grep -E "test_m17: |test_m17_voice: |test_dv_vocoder: |test_dmr: |test_ysf: |test_nxdn: |test_p25: |test_iax2: |test_dstar: |FALLO SANITIZER|SANITIZER: |FALLO C: " "$R/test.log" 2>/dev/null
  grep -E "^auditoría" "$R/build.log" 2>/dev/null
  [ -f "$R/vocoders/veredicto.txt" ] && grep -E "RESULTADO GLOBAL" "$R/vocoders/veredicto.txt"
  [ -f "$R/resultados.jsonl" ] && echo "campaña: $(wc -l < "$R/resultados.jsonl") filas en resultados.jsonl"
  [ -f "$R/protocolos/veredicto.txt" ] && sed 's/^/protocolos: /' "$R/protocolos/veredicto.txt" | grep -E "_capa|control_negativo|RESULTADO GLOBAL"
  grep -E "^pysf_|RESULTADO GLOBAL" "$R/pysf.log" 2>/dev/null | sed 's/^/pysf: /'
  grep -E "VEREDICTO|CODIFICADOR|comprobaciones|RESULTADO GLOBAL|LABORATORIO D-STAR" "$R/dstar.log" 2>/dev/null | sed 's/^/dstar: /'
} > "$R/resumen.txt"
echo; cat "$R/resumen.txt"
if [ -z "${RESULTS_DIR:-}" ]; then
  DEST="${TEMP_DIR}"; mkdir -p "${DEST}" 2>/dev/null; [ -d "${DEST}" ] && [ -w "${DEST}" ] || DEST="$(dirname "$R")"
  ( cd "$(dirname "$R")" && tar -czf "${DEST}/$(basename "$R").tar.gz" --exclude 'wav' --exclude 'bin' --exclude 'cargo' --exclude '*.s16' --exclude 'mmdvm-*' --exclude 'YSFParrot' --exclude 'NXDNParrot' "$(basename "$R")" ) \
    && echo "Registros: $R" && echo "Paquete para enviar: ${DEST}/$(basename "$R").tar.gz"
fi
[ "$RC_TEST" = 0 ] && [ "$RC_BUILD" = 0 ] && [ "$RC_CAMPAIGN" = 0 ] && [ "$LAB_OK" = "$LAB_RUNS" ] && { [ "$RC_DSTAR" = 0 ] || [ "$RC_DSTAR" = 3 ]; }

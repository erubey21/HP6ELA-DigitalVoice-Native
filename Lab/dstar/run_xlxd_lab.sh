#!/usr/bin/env bash
# Phase I lab (D-STAR). Three parts, every packet on 127.0.0.1 (no public network):
#   1. AMBE oracle: frames produced by a DVSI chip (ircDDBGateway announcement files) through this project's decoder
#      and encoder, with a negative control (Lab/dstar/ambe_oracle.c).
#   2. MMDVMHost cross-check of the header CRC and the slow data, both directions (Lab/dstar/xcheck_mmdvm.cpp).
#   3. Interoperability with a real xlxd (LX3JL/xlxd, pinned commit) over DExtra, DCS and DPlus (Lab/dstar/xlxd_lab.c).
# Usage: [OUT=dir] Lab/dstar/run_xlxd_lab.sh [quick]      quick: without the 65 s keepalive check
# Exit: 0 all passed · 1 a check failed · 3 parts 1–2 passed but xlxd could not be built here (part 3 not run).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT"
XLXD_COMMIT=5428e412f15df6c4a3d6504069d94526f66ccd42
MMDVM_COMMIT=e7757d2bc825287318c8ca51f6039ba92f21fc08
V="$ROOT/Vendor/build/arm64"
OUT="${OUT:-$ROOT/Lab/results/dstar-$(uname -s | tr A-Z a-z)-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUT" "$ROOT/Lab/.deps"; W="$(mktemp -d)"; XPID=""
cleanup() { [ -n "$XPID" ] && kill "$XPID" 2>/dev/null; rm -rf "$W"; }
trap cleanup EXIT
pin() {  # pin <dir> <url> <commit>
  local d="$ROOT/Lab/.deps/$1"
  [ -d "$d/.git" ] || [ -L "$d" ] || git clone -q "$2" "$d" || return 1
  [ -L "$d" ] || git -C "$d" checkout -q "$3" 2>/dev/null || { git -C "$d" fetch -q origin && git -C "$d" checkout -q "$3"; } || return 1
}
CC=${CC:-cc}; CXX=${CXX:-c++}
rc=0
{ uname -a; $CC --version 2>&1 | sed -n '1p'; } > "$OUT/entorno.txt"

echo "== 1. Oráculo AMBE D-STAR (tramas de un chip DVSI, archivos de ircDDBGateway)"
$CC -std=c11 -O2 -Wall -Wextra -Werror -ISources/CDVCodec/include -I"$V/include" \
    Lab/dstar/ambe_oracle.c Sources/CDVCodec/dv_vocoder.c "$V/lib/libmbe-neo.a" -lm -o "$W/ambe_oracle" || exit 1
{
  for f in en_US en_GB; do "$W/ambe_oracle" Lab/dstar/data/$f.ambe Lab/dstar/data/$f.indx "$OUT/$f-decodificado.wav" || rc=1; done
  "$W/ambe_oracle" Lab/dstar/data/en_US.ambe Lab/dstar/data/en_US.indx "$W/neg.wav" --negative || rc=1
} > "$OUT/oraculo-ambe.txt" 2>&1
grep -E "^ARCHIVO|CONTROL_NEGATIVO|ERRORES_FEC_TOTALES|CONTRASTE|CODIFICADOR|VEREDICTO" "$OUT/oraculo-ambe.txt"

echo "== 2. Contraste con MMDVMHost (CRC de cabecera y datos lentos)"
if pin MMDVMHost https://github.com/g4klx/MMDVMHost "$MMDVM_COMMIT"; then
  M="$ROOT/Lab/.deps/MMDVMHost"; MD="$W/mmdvm"; mkdir -p "$MD"
  for f in CRC DStarSlowData DStarHeader Utils; do cp "$M/$f.cpp" "$MD/"; done; cp "$M"/*.h "$MD/"; cp Lab/dmr/shim/Log.h "$MD/Log.h"
  $CC -std=c11 -O2 -c -ISources/CDVDSTAR/include Sources/CDVDSTAR/dstar.c -o "$W/ds.o" \
    && $CXX -std=c++17 -O1 -DUSE_DSTAR= -I"$MD" -ISources/CDVDSTAR/include Lab/dstar/xcheck_mmdvm.cpp "$MD"/*.cpp "$W/ds.o" -o "$W/xcheck" \
    && "$W/xcheck" | tee "$OUT/xcheck-mmdvm.txt" || rc=1
else
  echo "MMDVMHost no disponible (sin copia local ni descarga): FALLO"; rc=1
fi

echo "== 3. Interoperabilidad con xlxd (DExtra, DCS, DPlus)"
XRC=0
if pin xlxd https://github.com/LX3JL/xlxd.git "$XLXD_COMMIT" && { [ -x "$ROOT/Lab/.deps/xlxd/src/xlxd" ] || make -C "$ROOT/Lab/.deps/xlxd/src" -j2 > "$OUT/xlxd-build.log" 2>&1; }; then
  DEP="$ROOT/Lab/.deps/xlxd"
  echo "xlxd $(git -C "$DEP" rev-parse HEAD 2>/dev/null || echo "$XLXD_COMMIT")" > "$OUT/versiones.txt"
  cp "$DEP/config/xlxd.ini" "$W/xlxd.ini"
  sed -i.bak -e 's/^LISTEN_IP=.*/LISTEN_IP=127.0.0.1/' -e 's/^CALLSIGN=.*/CALLSIGN=XLX999/' -e 's/^DSCP_MARKING_ENABLE=.*/DSCP_MARKING_ENABLE=0/' "$W/xlxd.ini"
  printf 'XX9ZZ\n' > "$W/xlxd.blacklist"; : > "$W/xlxd.whitelist"; : > "$W/xlxd.interlink"; : > "$W/xlxd.terminal"
  printf '[Files]\nWHITELIST_PATH=%s\nBLACKLIST_PATH=%s\nINTERLINK_PATH=%s\nTERMINAL_PATH=%s\nPID_PATH=%s\nXML_PATH=%s\n' \
    "$W/xlxd.whitelist" "$W/xlxd.blacklist" "$W/xlxd.interlink" "$W/xlxd.terminal" "$W/xlxd.pid" "$W/xlxd.xml" >> "$W/xlxd.ini"
  $CC -std=gnu11 -O2 -Wall -Wextra -Werror -ISources/CDVDSTAR/include -ISources/CDVCodec/include -I"$V/include" \
      Lab/dstar/xlxd_lab.c Sources/CDVDSTAR/dstar.c Sources/CDVDSTAR/dstar_voice.c Sources/CDVCodec/dv_vocoder.c "$V/lib/libmbe-neo.a" -lm -o "$W/xlxd_lab" || exit 1
  (cd "$W" && exec "$DEP/src/xlxd" "$W/xlxd.ini") > "$OUT/xlxd.log" 2>&1 & XPID=$!
  sleep 3
  "$W/xlxd_lab" Lab/dstar/data/en_US.ambe ${1:-} > "$OUT/xlxd-lab.txt" 2>&1 || rc=1
  grep -E "FALLO|RESULTADO GLOBAL" "$OUT/xlxd-lab.txt"; grep -c "^OK" "$OUT/xlxd-lab.txt" | sed 's/^/comprobaciones OK: /'
else
  XRC=3
  echo "OMITIDO: xlxd no se pudo obtener o compilar en este sistema (ver xlxd-build.log); la interoperabilidad no se ejecutó aquí"
fi
echo "resultados en $OUT"
if [ $rc -ne 0 ]; then echo "LABORATORIO D-STAR: FALLO"; exit 1; fi
if [ $XRC -eq 3 ]; then echo "LABORATORIO D-STAR: partes 1–2 OK, interoperabilidad xlxd OMITIDA"; exit 3; fi
echo "LABORATORIO D-STAR: OK"

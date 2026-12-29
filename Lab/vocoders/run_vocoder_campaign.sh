#!/usr/bin/env bash
# Campaña consolidada de vocoders (fase C). Una ejecución, un informe. Solo laboratorio: no usa red ni VPS.
#   Lab/vocoders/run_vocoder_campaign.sh voz1.wav [voz2.wav ...]
# Requisitos: Scripts/prepare-deps.sh --with-mbelib; Python 3 con numpy (y scipy si no hay afconvert);
#             git; c++; opcional: cargo (oráculo independiente blip25-vocoder). Sin cargo, esas filas quedan "no_ejecutado".
# Fuentes de oráculos (fijadas): MMDVMHost e7757d2b… (GPL-2.0-or-later, AMBEFEC), blip25-vocoder 6180d62f… (MIT).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
V="$ROOT/Vendor/build/arm64"; DEPS="$ROOT/Lab/.deps"; OUT="${OUT:-$ROOT/Lab/results/vocoders-$(date +%Y%m%d-%H%M%S)}"
PY="${PYTHON:-python3}"; CC=${CC:-cc}; CXX=${CXX:-c++}
[ $# -ge 1 ] || { echo "uso: $0 voz.wav [...]"; exit 2; }
[ -f "$V/lib/libmbe-neo.a" ] && [ -f "$V/lib/libcodec2.a" ] || { echo "Ejecute antes: Scripts/prepare-deps.sh --with-mbelib"; exit 2; }
"$PY" -c "import numpy" 2>/dev/null || { echo "Falta numpy (laboratorio): $PY -m venv Lab/.venv && Lab/.venv/bin/pip install numpy"; exit 2; }
mkdir -p "$OUT/bin" "$OUT/wav" "$DEPS"

pin() {  # pin <dir> <url> <commit>
  local d="$DEPS/$1"
  if [ ! -d "$d/.git" ]; then git -c init.defaultBranch=main init -q "$d"; git -C "$d" remote add origin "$2"; fi
  git -C "$d" fetch -q --depth 1 origin "$3"; git -C "$d" checkout -q --detach FETCH_HEAD
  [ "$(git -C "$d" rev-parse HEAD)" = "$3" ] || { echo "commit inesperado en $1"; exit 1; }
}
pin MMDVMHost https://github.com/g4klx/MMDVMHost e7757d2bc825287318c8ca51f6039ba92f21fc08

echo "== compilando herramientas"
$CC -O2 -I"$V/include" "$HERE/mbe_roundtrip.c" "$V/lib/libmbe-neo.a" -lm -o "$OUT/bin/mbe_roundtrip"
$CC -O2 -I"$V/include" "$HERE/neo_x.c" "$V/lib/libmbe-neo.a" -lm -o "$OUT/bin/neo_x"
$CC -O2 -I"$V/include" -I"$ROOT/Sources/CDVCodec/include" "$HERE/dvv_x.c" "$ROOT/Sources/CDVCodec/dv_vocoder.c" "$V/lib/libmbe-neo.a" -lm -o "$OUT/bin/dvv_x"
$CC -O2 -I"$V/include" "$HERE/c2rt.c" "$V/lib/libcodec2.a" -lm -o "$OUT/bin/c2rt"
M="$DEPS/MMDVMHost"; $CXX -O2 -I"$M" "$HERE/mmdvm_fec.cpp" "$M/AMBEFEC.cpp" "$M/Golay24128.cpp" "$M/Hamming.cpp" -o "$OUT/bin/mmdvm_fec"
# Capa DMR propia (Sources/CDVDMR) frente a MMDVMHost: fuentes copiadas aparte con un Log.h mínimo (sin json ni MQTT).
MD="$OUT/mmdvm-dmr"; rm -rf "$MD"; mkdir -p "$MD"
for f in DMRFullLC DMREmbeddedData DMRSlotType DMREMB DMRLC Sync AMBEFEC RS129 Golay2087 QR1676 BPTC19696 Hamming CRC Utils Golay24128; do cp "$M/$f.cpp" "$MD/"; done
cp "$M"/*.h "$MD/"; cp "$ROOT/Lab/dmr/shim/Log.h" "$MD/Log.h"
$CC -std=c11 -O2 -c -I"$ROOT/Sources/CDVDMR/include" "$ROOT/Sources/CDVDMR/dmr.c" -o "$OUT/bin/dmr.o"
$CC -std=c11 -O2 -c -I"$ROOT/Sources/CDVCodec/include" -I"$V/include" "$ROOT/Sources/CDVCodec/dv_vocoder.c" -o "$OUT/bin/dvv.o"
$CXX -std=c++17 -O1 -DUSE_DMR= -I"$MD" -I"$ROOT/Sources/CDVDMR/include" -I"$ROOT/Sources/CDVCodec/include" "$ROOT/Lab/dmr/xcheck_mmdvm.cpp" \
  "$MD"/*.cpp "$OUT/bin/dmr.o" "$OUT/bin/dvv.o" "$V/lib/libmbe-neo.a" -lm -o "$OUT/bin/xcheck_dmr"
B25=""
if command -v cargo >/dev/null; then
  pin blip25-vocoder https://github.com/OpenBLIP25/blip25-vocoder 6180d62f2ce4822dd946fba7220ff9d1d9bf23e6
  (cd "$HERE/b25tool" && { CARGO_TARGET_DIR="$OUT/cargo" cargo build --release --offline -q >/dev/null 2>&1 || CARGO_TARGET_DIR="$OUT/cargo" cargo build --release -q 2>"$OUT/cargo-build.log"; })
  B25="$OUT/cargo/release/b25tool"
fi
{
  echo "# Herramientas y fuentes"; uname -a; { "$CC" --version 2>&1 || true; } | sed -n '1p'   # sed lee todo: sin SIGPIPE bajo pipefail
  sed -n '1,4p' "$V/MANIFEST.txt"; echo "MMDVMHost $(git -C "$M" rev-parse HEAD)"
  [ -n "$B25" ] && echo "blip25-vocoder $(git -C "$DEPS/blip25-vocoder" rev-parse HEAD)" || echo "blip25-vocoder no_ejecutado (sin cargo)"
} > "$OUT/entorno.txt"

R="$OUT/resultados.jsonl"; : > "$R"
row() { echo "$1" >> "$R"; echo "$1"; }
ac() { "$PY" "$HERE/acoustic.py" "$1" "$2"; }

for wav in "$@"; do
  name="$(basename "${wav%.*}")"; S="$OUT/$name.s16"
  row "$("$PY" "$HERE/wavtool.py" tos16 "$wav" "$S" | sed 's/^{/{"prueba":"entrada",/')"
  cp "$wav" "$OUT/wav/$name.original.wav"
  # 1. Ida y vuelta mbelib-neo (parámetros -> FEC -> decodificador) en canal limpio y con BER
  for mode in dstar ambe2450 imbe; do
    for ber in 0 0.01 0.03 0.05; do
      o="$OUT/$name.$mode.ber$ber.s16"
      st="$("$OUT/bin/mbe_roundtrip" $mode $ber 7 < "$S" 2>&1 >"$o")"
      row "{\"prueba\":\"neo_ida_vuelta\",\"voz\":\"$name\",\"modo\":\"$mode\",\"ber\":$ber,\"estadistica\":$st,\"acustica\":$(ac "$S" "$o")}"
      [ "$ber" = 0 ] && "$PY" "$HERE/wavtool.py" towav "$o" "$OUT/wav/$name.neo-$mode.wav"
    done
  done
  # 2. Codec 2 (M17)
  for m in 3200 1600; do
    o="$OUT/$name.c2_$m.s16"; "$OUT/bin/c2rt" $m < "$S" > "$o" 2>/dev/null
    row "{\"prueba\":\"codec2\",\"voz\":\"$name\",\"modo\":$m,\"acustica\":$(ac "$S" "$o")}"
    "$PY" "$HERE/wavtool.py" towav "$o" "$OUT/wav/$name.codec2-$m.wav"
  done
  # 3. Capa FEC D-STAR frente a MMDVMHost (oráculo independiente del formato DV de 9 bytes)
  "$OUT/bin/neo_x" encdv < "$S" > "$OUT/$name.dv" 2>/dev/null
  for f in 0 1 2; do row "{\"prueba\":\"dstar_fec_mmdvmhost\",\"voz\":\"$name\",\"resultado\":$("$OUT/bin/mmdvm_fec" $f < "$OUT/$name.dv")}"; done
  # 3b. Motor de producción (dv_vocoder: limitador −1 dBFS, contextos por flujo) — mismos criterios de aceptación
  for mode in dstar ambe2450 imbe; do
    o="$OUT/$name.prod-$mode.s16"
    "$OUT/bin/dvv_x" enc $mode < "$S" | "$OUT/bin/dvv_x" dec $mode > "$o" 2>"$OUT/st"
    row "{\"prueba\":\"produccion_ida_vuelta\",\"voz\":\"$name\",\"modo\":\"$mode\",\"estadistica\":$(cat "$OUT/st"),\"acustica\":$(ac "$S" "$o")}"
    "$PY" "$HERE/wavtool.py" towav "$o" "$OUT/wav/$name.produccion-$mode.wav"
  done
  "$OUT/bin/dvv_x" dv < "$S" > "$OUT/$name.pdv"
  row "{\"prueba\":\"produccion_dstar_dv_mmdvmhost\",\"voz\":\"$name\",\"resultado\":$("$OUT/bin/mmdvm_fec" 0 < "$OUT/$name.pdv")}"
  # 4. Oráculo independiente blip25-vocoder (AMBE+2 e IMBE): vocoder cruzado en ambos sentidos y FEC
  if [ -n "$B25" ]; then
    for o in 0 1; do   # o=1 es el CONTROL NEGATIVO (orden de bits erróneo a propósito): DEBE fallar
      if [ $o = 0 ]; then P=cruce; else P=control_negativo; fi
      "$OUT/bin/neo_x" enc49 $o < "$S" > "$OUT/x49" 2>/dev/null; "$B25" dec half2450 < "$OUT/x49" > "$OUT/a.s16" 2>/dev/null
      row "{\"prueba\":\"${P}_ambe2450_neo_a_blip25\",\"voz\":\"$name\",\"orden\":$o,\"acustica\":$(ac "$S" "$OUT/a.s16")}"
      "$B25" enc half2450 < "$S" > "$OUT/y49" 2>/dev/null; "$OUT/bin/neo_x" dec49 $o < "$OUT/y49" > "$OUT/b.s16" 2>/dev/null
      row "{\"prueba\":\"${P}_ambe2450_blip25_a_neo\",\"voz\":\"$name\",\"orden\":$o,\"acustica\":$(ac "$S" "$OUT/b.s16")}"
      "$OUT/bin/neo_x" enc88 $o < "$S" > "$OUT/x88" 2>/dev/null; "$B25" dec full4400 < "$OUT/x88" > "$OUT/c.s16" 2>/dev/null
      row "{\"prueba\":\"${P}_imbe_neo_a_blip25\",\"voz\":\"$name\",\"orden\":$o,\"acustica\":$(ac "$S" "$OUT/c.s16")}"
      "$B25" enc full4400 < "$S" > "$OUT/y88" 2>/dev/null; "$OUT/bin/neo_x" dec88 $o < "$OUT/y88" > "$OUT/d.s16" 2>/dev/null
      row "{\"prueba\":\"${P}_imbe_blip25_a_neo\",\"voz\":\"$name\",\"orden\":$o,\"acustica\":$(ac "$S" "$OUT/d.s16")}"
    done
    "$B25" dec half2450 < "$OUT/y49" > "$OUT/e.s16" 2>/dev/null; row "{\"prueba\":\"referencia_blip25_ambe2450\",\"voz\":\"$name\",\"acustica\":$(ac "$S" "$OUT/e.s16")}"
    "$B25" dec full4400 < "$OUT/y88" > "$OUT/f.s16" 2>/dev/null; row "{\"prueba\":\"referencia_blip25_imbe\",\"voz\":\"$name\",\"acustica\":$(ac "$S" "$OUT/f.s16")}"
    "$OUT/bin/neo_x" enc49 0 < "$S" > "$OUT/x49" 2>/dev/null; "$B25" cv < "$OUT/x49" > "$OUT/cv"
    "$OUT/bin/neo_x" encfr2450 < "$S" > "$OUT/fr" 2>/dev/null
    "$OUT/bin/neo_x" enc88 0 < "$S" > "$OUT/x88" 2>/dev/null; "$B25" cvfull < "$OUT/x88" > "$OUT/cvf"
    "$OUT/bin/neo_x" encfr7200 < "$S" > "$OUT/fr7" 2>/dev/null
    # Motor de producción frente a blip25: FEC idéntica a los vectores de código de blip25 a partir de los mismos
    # parámetros, y decodificación de tramas FEC codificadas íntegramente por blip25 (vocoder + Golay/Hamming).
    for mode in ambe2450 imbe; do
      if [ $mode = ambe2450 ]; then CV=cv; RATE=half2450; else CV=cvfull; RATE=full4400; fi
      "$OUT/bin/dvv_x" encp $mode < "$S" > "$OUT/pp"; "$B25" $CV < "$OUT/pp" > "$OUT/pcv"
      "$OUT/bin/dvv_x" enc $mode < "$S" | "$OUT/bin/dvv_x" bits > "$OUT/pfb"
      row "{\"prueba\":\"produccion_fec_frente_blip25\",\"voz\":\"$name\",\"modo\":\"$mode\",\"identica\":$(cmp -s "$OUT/pcv" "$OUT/pfb" && echo true || echo false),\"bytes\":$(wc -c < "$OUT/pfb" | tr -d ' ')}"
      "$B25" enc $RATE < "$S" 2>/dev/null | "$B25" $CV | "$OUT/bin/dvv_x" pack | "$OUT/bin/dvv_x" dec $mode > "$OUT/g.s16" 2>/dev/null
      row "{\"prueba\":\"cruce_${mode}_blip25_fec_a_produccion\",\"voz\":\"$name\",\"acustica\":$(ac "$S" "$OUT/g.s16")}"
    done
    row "$("$PY" - "$OUT" "$name" <<'PYEOF'
import sys, json
o, name = sys.argv[1], sys.argv[2]
def cmp(cv, fr, lens, plane, w):
    b = open(cv, 'rb').read(); n = open(fr, 'rb').read(); F = len(b) // w; ok = 0
    for f in range(F):
        c = b[f*w:(f+1)*w]; p = n[f*plane*len(lens):(f+1)*plane*len(lens)]; off = 0; eq = True
        for r, L in enumerate(lens):
            eq &= p[r*plane:r*plane+L][::-1] == c[off:off+L]; off += L
        ok += eq
    return dict(tramas=F, iguales=ok)
print(json.dumps(dict(prueba="fec_codigo_frente_blip25", voz=name,
    ambe2450=cmp(f"{o}/cv", f"{o}/fr", [24, 23, 11, 14], 24, 72),
    imbe=cmp(f"{o}/cvf", f"{o}/fr7", [23, 23, 23, 23, 15, 15, 15, 7], 23, 144)), ensure_ascii=False))
PYEOF
)"
  else
    row "{\"prueba\":\"oraculo_blip25\",\"voz\":\"$name\",\"estado\":\"no_ejecutado\",\"motivo\":\"cargo no disponible\"}"
  fi
done
rm -f "$OUT"/*.pdv "$OUT"/pp "$OUT"/pcv "$OUT"/pfb "$OUT"/st "$OUT"/*.s16 "$OUT"/x49 "$OUT"/y49 "$OUT"/x88 "$OUT"/y88 "$OUT"/cv* "$OUT"/fr* "$OUT"/*.dv
# DMR (fase D): capa de ráfagas, LC, EMB, LC embebido y AMBE+2 en ráfaga, bit a bit frente a MMDVMHost
# (0.4.1) Con set -e, un fallo de xcheck_dmr cortaba la campaña sin registrar la fila: ahora se captura el código.
if "$OUT/bin/xcheck_dmr" > "$OUT/xcheck_dmr.txt" 2>&1; then xr=0; else xr=$?; fi
xl=$(tail -1 "$OUT/xcheck_dmr.txt"); xn=$(echo "$xl" | sed -E 's/.*: ([0-9]+) comprobaciones, ([0-9]+) fallos.*/\1/'); xf=$(echo "$xl" | sed -E 's/.*: ([0-9]+) comprobaciones, ([0-9]+) fallos.*/\2/')
row "{\"prueba\":\"dmr_capa_frente_mmdvmhost\",\"comprobaciones\":${xn:-0},\"fallos\":${xf:-1},\"codigo\":$xr}"
"$PY" "$HERE/veredicto.py" "$R" | tee "$OUT/veredicto.txt"
echo "Informe: $R   Veredicto: $OUT/veredicto.txt   Audio para escucha: $OUT/wav"

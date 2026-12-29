#!/usr/bin/env bash
# Laboratorio de protocolos YSF DN/VW, NXDN y P25 (fases E y F). Una ejecución, un informe. Solo bucle local (127.0.0.1): nunca
# transmite a reflectores públicos, no usa el VPS ni la app remota.
#   Lab/protocols/run_protocol_lab.sh voz1.wav [voz2.wav ...]
# 1. Contraste bit a bit del núcleo (Sources/CDVYSF, Sources/CDVNXDN) con referencias independientes compiladas aparte:
#    MMDVMHost (YSFFICH, YSFPayload, YSFConvolution, Golay, CRC, AMBEFEC; NXDNCRC, NXDNLICH, NXDNAudio),
#    MMDVM_CM/YSF2DMR (conversión AMBE+2 ↔ VCH) y NXDNClients/NXDNGateway (Voice, NXDNNetwork), más controles negativos
#    que deben fallar.
# 2. Interoperabilidad con los Parrot OFICIALES (YSFClients/YSFParrot y NXDNClients/NXDNParrot) usando el núcleo de
#    producción: enlace, TX bloqueada sin habilitar, eco con voz humana y sintética (bit a bit frente a la referencia
#    local), pérdidas, duplicados, reordenamiento y reconexión tras una caída del reflector.
# Requisitos: git, cc, c++, python3 con numpy (lo mismo que la campaña de vocoders). Bash 3.2.
# Fuentes fijadas (GPL-2.0-or-later): MMDVMHost e7757d2b…, YSFClients b709e418…, NXDNClients 4286c0a8…, MMDVM_CM 7328c9e9….
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
V="$ROOT/Vendor/build/arm64"; DEPS="$ROOT/Lab/.deps"
OUT="${OUT:-$ROOT/Lab/results/protocolos-$(date +%Y%m%d-%H%M%S)}"
PY="${PYTHON:-python3}"; CC=${CC:-cc}; CXX=${CXX:-c++}
[ $# -ge 1 ] || { echo "uso: $0 voz.wav [...]"; exit 2; }
[ -f "$V/lib/libmbe-neo.a" ] || { echo "Ejecute antes: Scripts/prepare-deps.sh --with-mbelib"; exit 2; }
mkdir -p "$OUT/bin" "$OUT/runs" "$DEPS"
R="$OUT/resultados.jsonl"; : > "$R"
row() { echo "$1" >> "$R"; echo "$1"; }
PIDS=""
. "$ROOT/Lab/lab_common.sh"
cleanup() { for p in $PIDS; do kill -CONT "$p" 2>/dev/null; kill "$p" 2>/dev/null; done; }
trap cleanup EXIT
on_signal() {   # 0.6.2: a signal is a failure with evidence, never a silent exit
  lab_snapshot "$OUT/procesos-senal-$1.txt"
  row "{\"prueba\":\"laboratorio_senal\",\"senal\":\"$1\",\"procesos\":\"procesos-senal-$1.txt\"}"
  cleanup; echo "RESULTADO GLOBAL: FALLO (señal $1)"; exit 1
}
trap 'on_signal HUP' HUP; trap 'on_signal INT' INT; trap 'on_signal TERM' TERM
lab_keep_awake
WAKE0="$(lab_wake_mark)"; T_LAB0=$(lab_now)
# crun <log> <command…>: client run with stdin closed; sets CRUN_RC, CRUN_DUR (s) and CRUN_SLEPT (macOS slept meanwhile)
crun() {
  local f="$1" w0 t0; shift; w0="$(lab_wake_mark)"; t0=$(lab_now)
  "$@" < /dev/null > "$f" 2>&1; CRUN_RC=$?
  CRUN_DUR=$(( $(lab_now) - t0 )); if [ "$(lab_wake_mark)" = "$w0" ]; then CRUN_SLEPT=false; else CRUN_SLEPT=true; fi
}
meta() { echo "\"rc\":$CRUN_RC,\"duracion_s\":$CRUN_DUR,\"reposo\":$CRUN_SLEPT"; }
# port_free <udp port>: nothing (e.g. a Parrot left by an interrupted campaign) may already answer on it
port_free() { "$PY" -c 'import socket,sys; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.bind(("127.0.0.1",int(sys.argv[1])))' "$1" 2>/dev/null; }

pin() {  # pin <dir> <url> <commit>
  local d="$DEPS/$1"
  # 0.6.2: reuse the verified local copy (exact commit, clean tree); download only when it is missing
  if [ -d "$d/.git" ] && [ "$(git -C "$d" rev-parse HEAD 2>/dev/null)" = "$3" ] && [ -z "$(git -C "$d" status --porcelain 2>/dev/null)" ]; then return 0; fi
  if [ ! -d "$d/.git" ]; then git -c init.defaultBranch=main init -q "$d" && git -C "$d" remote add origin "$2"; fi
  git -C "$d" fetch -q --depth 1 origin "$3" && git -C "$d" checkout -q --detach FETCH_HEAD || return 1
  [ "$(git -C "$d" rev-parse HEAD)" = "$3" ]
}
MMDVM_C=e7757d2bc825287318c8ca51f6039ba92f21fc08
YSFC_C=b709e418f21000ebbad0b9599ff0158a7b216137
NXDNC_C=4286c0a89d2665b4256eab3507ae38d30fa642fc
CM_C=7328c9e9532d29cf4d9d7d24541d57f825207be4
P25C_C=9893f49d3597863e6143216bb573e9f773e051f7
DS_C=647c148d786a767a66a80aaf60cd529f197edf2f
echo "== fuentes de referencia fijadas"
PIN_OK=1
pin MMDVMHost https://github.com/g4klx/MMDVMHost "$MMDVM_C" || { PIN_OK=0; row "{\"prueba\":\"fuente\",\"nombre\":\"MMDVMHost\",\"estado\":\"no_disponible\"}"; }
pin YSFClients https://github.com/g4klx/YSFClients "$YSFC_C" || { PIN_OK=0; row "{\"prueba\":\"fuente\",\"nombre\":\"YSFClients\",\"estado\":\"no_disponible\"}"; }
pin NXDNClients https://github.com/g4klx/NXDNClients "$NXDNC_C" || { PIN_OK=0; row "{\"prueba\":\"fuente\",\"nombre\":\"NXDNClients\",\"estado\":\"no_disponible\"}"; }
pin MMDVM_CM https://github.com/juribeparada/MMDVM_CM "$CM_C" || { PIN_OK=0; row "{\"prueba\":\"fuente\",\"nombre\":\"MMDVM_CM\",\"estado\":\"no_disponible\"}"; }
pin P25Clients https://github.com/g4klx/P25Clients "$P25C_C" || { PIN_OK=0; row "{\"prueba\":\"fuente\",\"nombre\":\"P25Clients\",\"estado\":\"no_disponible\"}"; }
pin DroidStar https://github.com/nostar/DroidStar "$DS_C" || { PIN_OK=0; row "{\"prueba\":\"fuente\",\"nombre\":\"DroidStar\",\"estado\":\"no_disponible\"}"; }
{
  echo "# Fuentes y herramientas"; uname -a; { "$CC" --version 2>&1 || true; } | sed -n '1p'
  for d in MMDVMHost YSFClients NXDNClients MMDVM_CM P25Clients DroidStar; do echo "$d $(git -C "$DEPS/$d" rev-parse HEAD 2>/dev/null || echo no_disponible)"; done
} > "$OUT/entorno.txt"
M="$DEPS/MMDVMHost"

# xcheck <nombre> <binario>: ejecución normal y control negativo
xcheck_rows() {
  local name="$1" bin="$2" rc nl n f
  if [ ! -x "$bin" ]; then row "{\"prueba\":\"${name}_capa\",\"comprobaciones\":0,\"fallos\":1,\"codigo\":127,\"motivo\":\"no compilado\"}"; return; fi
  if "$bin" > "$OUT/$name.txt" 2>&1; then rc=0; else rc=$?; fi
  nl=$(tail -1 "$OUT/$name.txt")
  n=$(echo "$nl" | sed -E 's/.*: ([0-9]+) compar[a-z]+, ([0-9]+) fallos.*/\1/'); f=$(echo "$nl" | sed -E 's/.*: ([0-9]+) compar[a-z]+, ([0-9]+) fallos.*/\2/')
  case "$n" in ''|*[!0-9]*) n=0;; esac; case "$f" in ''|*[!0-9]*) f=1;; esac
  row "{\"prueba\":\"${name}_capa\",\"comprobaciones\":$n,\"fallos\":$f,\"codigo\":$rc}"
  if XCHECK_NEGATIVO=1 "$bin" > "$OUT/$name-negativo.txt" 2>&1; then rc=0; else rc=$?; fi
  nl=$(tail -1 "$OUT/$name-negativo.txt"); f=$(echo "$nl" | sed -E 's/.*: ([0-9]+) compar[a-z]+, ([0-9]+) fallos.*/\2/')
  case "$f" in ''|*[!0-9]*) f=0;; esac
  row "{\"prueba\":\"${name}_control_negativo\",\"fallos\":$f,\"codigo\":$rc}"
}

echo "== 1. contraste bit a bit"
if [ $PIN_OK -eq 1 ]; then
  # YSF: MMDVMHost + YSF2DMR
  MY="$OUT/mmdvm-ysf"; rm -rf "$MY"; mkdir -p "$MY"
  for f in CRC Golay24128 YSFConvolution YSFFICH YSFPayload AMBEFEC Hamming Utils; do cp "$M/$f.cpp" "$MY/"; done
  cp "$M"/*.h "$MY/"; cp "$ROOT/Lab/dmr/shim/Log.h" "$MY/Log.h"
  "$PY" "$ROOT/Lab/ysf/extract_ysf2dmr_ref.py" "$DEPS/MMDVM_CM/YSF2DMR" "$MY/ysf2dmr_ref.inc" > "$OUT/extraccion-ysf.txt" 2>&1
  # ysf.c uses the IMBE air interleave of dv_vocoder (VW, phase F): build the engine first and link it.
  $CC -std=c11 -O2 -c -I"$ROOT/Sources/CDVCodec/include" -I"$V/include" "$ROOT/Sources/CDVCodec/dv_vocoder.c" -o "$OUT/bin/dvv.o"
  { $CC -std=c11 -O2 -c -I"$ROOT/Sources/CDVYSF/include" -I"$ROOT/Sources/CDVCodec/include" "$ROOT/Sources/CDVYSF/ysf.c" -o "$OUT/bin/ysf.o" \
    && $CXX -std=c++17 -O2 -DUSE_YSF= -DUSE_DMR= -I"$MY" -I"$ROOT/Sources/CDVYSF/include" "$ROOT/Lab/ysf/xcheck_ysf.cpp" \
         "$MY"/*.cpp "$OUT/bin/ysf.o" "$OUT/bin/dvv.o" "$V/lib/libmbe-neo.a" -lm -o "$OUT/bin/xcheck_ysf"; } > "$OUT/compilacion-xcheck-ysf.txt" 2>&1
  xcheck_rows ysf "$OUT/bin/xcheck_ysf"
  # NXDN: MMDVMHost + NXDNGateway
  MN="$OUT/mmdvm-nxdn"; rm -rf "$MN"; mkdir -p "$MN"
  for f in NXDNAudio NXDNCRC NXDNLICH Golay24128 Utils; do cp "$M/$f.cpp" "$MN/"; done
  cp "$M"/*.h "$MN/"; cp "$ROOT/Lab/dmr/shim/Log.h" "$MN/Log.h"
  "$PY" "$ROOT/Lab/nxdn/extract_nxdngw_ref.py" "$DEPS/NXDNClients" "$MN/nxdngw_ref.h" "$M" > "$OUT/extraccion-nxdn.txt" 2>&1
  for c in nxdn nxdn_voice; do $CC -std=c11 -O2 -c -I"$ROOT/Sources/CDVNXDN/include" -I"$ROOT/Sources/CDVCodec/include" "$ROOT/Sources/CDVNXDN/$c.c" -o "$OUT/bin/$c.o"; done
  $CXX -std=c++17 -O2 -DUSE_NXDN= -I"$MN" -I"$ROOT/Sources/CDVNXDN/include" -I"$ROOT/Sources/CDVCodec/include" "$ROOT/Lab/nxdn/xcheck_nxdn.cpp" \
    "$MN"/*.cpp "$OUT/bin/nxdn.o" "$OUT/bin/nxdn_voice.o" "$OUT/bin/dvv.o" "$V/lib/libmbe-neo.a" -lm -o "$OUT/bin/xcheck_nxdn" > "$OUT/compilacion-xcheck-nxdn.txt" 2>&1
  xcheck_rows nxdn "$OUT/bin/xcheck_nxdn"
  # P25 + IMBE air layer + YSF VW: MMDVMHost (CP25Audio, CAMBEFEC, CYSFPayload) and MMDVMHost/DroidStar record templates
  MP="$OUT/mmdvm-p25"; rm -rf "$MP"; mkdir -p "$MP"
  for f in P25Audio P25Utils AMBEFEC Golay24128 Hamming Utils YSFPayload YSFConvolution CRC; do cp "$M/$f.cpp" "$MP/"; done
  cp "$M"/*.h "$MP/"; cp "$ROOT/Lab/dmr/shim/Log.h" "$MP/Log.h"
  "$PY" "$ROOT/Lab/p25/extract_p25_templates.py" "$M/P25Network.cpp" "$DEPS/DroidStar/p25.cpp" "$MP/p25_templates.inc" > "$OUT/extraccion-p25.txt" 2>&1
  for c in CDVP25/p25 CDVYSF/ysf_voice; do $CC -std=c11 -O2 -c -I"$ROOT/Sources/CDVP25/include" -I"$ROOT/Sources/CDVYSF/include" -I"$ROOT/Sources/CDVCodec/include" "$ROOT/Sources/$c.c" -o "$OUT/bin/$(basename $c)-x.o"; done
  $CC -std=c11 -O2 -c -I"$ROOT/Sources/CDVYSF/include" -I"$ROOT/Sources/CDVCodec/include" "$ROOT/Sources/CDVYSF/ysf.c" -o "$OUT/bin/ysf-x.o"
  $CXX -std=c++17 -O2 -DUSE_P25= -DUSE_YSF= -I"$MP" -I"$ROOT/Sources/CDVP25/include" -I"$ROOT/Sources/CDVYSF/include" -I"$ROOT/Sources/CDVCodec/include" \
    "$ROOT/Lab/p25/xcheck_p25.cpp" "$MP"/*.cpp "$OUT/bin/p25-x.o" "$OUT/bin/ysf-x.o" "$OUT/bin/ysf_voice-x.o" "$OUT/bin/dvv.o" "$V/lib/libmbe-neo.a" -lm \
    -o "$OUT/bin/xcheck_p25" > "$OUT/compilacion-xcheck-p25.txt" 2>&1
  xcheck_rows p25 "$OUT/bin/xcheck_p25"
  # FCS (phase G): the real CFCSNetwork of YSFGateway over loopback UDP (PING, INFO, DATA both ways, CLOSE; DN and VW)
  YG="$DEPS/YSFClients/YSFGateway"
  $CXX -std=c++17 -O1 -I"$ROOT/Lab/fcs/shim" -I"$YG" -I"$ROOT/Sources/CDVYSF/include" -I"$ROOT/Sources/CDVCodec/include" \
    "$ROOT/Lab/fcs/xcheck_fcs.cpp" "$YG/FCSNetwork.cpp" "$YG/UDPSocket.cpp" "$YG/Timer.cpp" "$OUT/bin/ysf-x.o" "$OUT/bin/ysf_voice-x.o" "$OUT/bin/dvv.o" \
    "$V/lib/libmbe-neo.a" -lm -o "$OUT/bin/xcheck_fcs" > "$OUT/compilacion-xcheck-fcs.txt" 2>&1
  xcheck_rows fcs "$OUT/bin/xcheck_fcs"
fi

echo "== 2. Parrot oficiales y clientes de laboratorio"
build_parrot() {  # build_parrot <repo> <dir> <commit> <salida>
  local src="$DEPS/$1/$2" dst="$OUT/$2"
  rm -rf "$dst"; mkdir -p "$dst"
  cp "$src"/*.cpp "$src"/*.h "$dst/" 2>/dev/null || return 1
  echo "const char *gitversion = \"$3\";" > "$dst/GitVersion.h"
  ( cd "$dst" && $CXX -std=c++17 -O2 -pthread *.cpp -o "$4" ) > "$OUT/compilacion-$2.txt" 2>&1
}
[ $PIN_OK -eq 1 ] && build_parrot YSFClients YSFParrot "$YSFC_C" "$OUT/bin/YSFParrot"
[ $PIN_OK -eq 1 ] && build_parrot NXDNClients NXDNParrot "$NXDNC_C" "$OUT/bin/NXDNParrot"
[ $PIN_OK -eq 1 ] && build_parrot P25Clients P25Parrot "$P25C_C" "$OUT/bin/P25Parrot"
$CC -std=c11 -O2 -I"$ROOT/Sources/CDVYSF/include" -I"$ROOT/Sources/CDVCodec/include" -I"$V/include" "$ROOT/Lab/ysf/ysf_client.c" \
  "$ROOT/Sources/CDVYSF/ysf.c" "$ROOT/Sources/CDVYSF/ysf_voice.c" "$ROOT/Sources/CDVCodec/dv_vocoder.c" "$V/lib/libmbe-neo.a" -lm -o "$OUT/bin/ysf_client" \
  > "$OUT/compilacion-ysf_client.txt" 2>&1
$CC -std=c11 -O2 -I"$ROOT/Sources/CDVNXDN/include" -I"$ROOT/Sources/CDVCodec/include" -I"$V/include" "$ROOT/Lab/nxdn/nxdn_client.c" \
  "$ROOT/Sources/CDVNXDN/nxdn.c" "$ROOT/Sources/CDVNXDN/nxdn_voice.c" "$ROOT/Sources/CDVCodec/dv_vocoder.c" "$V/lib/libmbe-neo.a" -lm -o "$OUT/bin/nxdn_client" \
  > "$OUT/compilacion-nxdn_client.txt" 2>&1
$CC -std=c11 -O2 -I"$ROOT/Sources/CDVP25/include" -I"$ROOT/Sources/CDVCodec/include" -I"$V/include" "$ROOT/Lab/p25/p25_client.c" \
  "$ROOT/Sources/CDVP25/p25.c" "$ROOT/Sources/CDVP25/p25_voice.c" "$ROOT/Sources/CDVCodec/dv_vocoder.c" "$V/lib/libmbe-neo.a" -lm -o "$OUT/bin/p25_client" \
  > "$OUT/compilacion-p25_client.txt" 2>&1

# Voces → PCM 8 kHz
VOICES=""
for w in "$@"; do
  name="$(basename "$w" .wav)"
  if "$PY" "$ROOT/Lab/vocoders/wavtool.py" tos16 "$w" "$OUT/$name.s16" > "$OUT/$name.wavtool.json" 2>&1; then VOICES="$VOICES $name"; else
    row "{\"prueba\":\"entrada\",\"voz\":\"$name\",\"estado\":\"no_convertida\"}"; fi
done
first_voice="$(echo $VOICES | awk '{print $1}')"
# La primera voz sintética (o la primera) se usa para las pruebas de degradación (más corta).
for n in $VOICES; do case "$n" in *sint*) first_voice="$n";; esac; done

ac() { "$PY" "$ROOT/Lab/vocoders/acoustic.py" "$1" "$2" 2>/dev/null || echo '{}'; }

run_proto() {  # run_proto <nombre> <binario parrot> <puerto> [cliente] [argumentos extra del cliente]
  local p="$1" parrot="$2" port="$3" client="${4:-$OUT/bin/${1}_client}" pid f n
  shift 4 2>/dev/null || shift $#
  local extra="$*"
  if [ ! -x "$parrot" ] || [ ! -x "$client" ]; then row "{\"prueba\":\"${p}_parrot\",\"estado\":\"no_ejecutado\",\"motivo\":\"no compilado\"}"; return; fi
  if ! port_free "$port"; then lab_snapshot "$OUT/procesos-$p-puerto.txt"; row "{\"prueba\":\"${p}_parrot\",\"estado\":\"puerto_ocupado\",\"motivo\":\"UDP $port ya en uso (ver procesos-$p-puerto.txt)\"}"; return; fi
  "$parrot" "$port" < /dev/null > "$OUT/runs/$p-parrot.log" 2>&1 &
  pid=$!; PIDS="$PIDS $pid"; sleep 1
  if ! kill -0 "$pid" 2>/dev/null; then row "{\"prueba\":\"${p}_parrot\",\"estado\":\"no_arranco\"}"; return; fi
  # TX sin habilitar: el núcleo no debe enviar nada (y no debe volver eco)
  f="$OUT/runs/$p-bloqueada.jsonl"
  crun "$f" "$client" --port "$port" $extra --try-tx-blocked
  row "{\"prueba\":\"${p}_tx_bloqueada\",\"archivo\":\"runs/$p-bloqueada.jsonl\",$(meta)}"
  for n in $VOICES; do
    f="$OUT/runs/$p-eco-$n.jsonl"
    crun "$f" "$client" --port "$port" $extra --tx "$OUT/$n.s16" --ref "$OUT/runs/$p-$n.ref.s16" --rx "$OUT/runs/$p-$n.rx.s16"
    local m; m="$(meta)"
    local same=false; cmp -s "$OUT/runs/$p-$n.ref.s16" "$OUT/runs/$p-$n.rx.s16" && same=true
    row "{\"prueba\":\"${p}_eco_parrot\",\"voz\":\"$n\",\"archivo\":\"runs/$p-eco-$n.jsonl\",\"identico_a_referencia\":$same,$m,\"acustica\":$(ac "$OUT/$n.s16" "$OUT/runs/$p-$n.rx.s16")}"
  done
  if [ -n "$first_voice" ]; then
    for imp in "--rx-drop 5" "--rx-dup 5" "--rx-swap 5" "--rx-drop 3 --rx-dup 3 --rx-swap 3"; do
      case "$p" in nxdn|p25) case "$imp" in *swap*) continue;; esac;; esac
      local tag; tag="$(echo "$imp" | sed -e 's/--rx-//g' -e 's/ /-/g')"
      f="$OUT/runs/$p-deg-$tag.jsonl"
      crun "$f" "$client" --port "$port" $extra --tx "$OUT/$first_voice.s16" --rx "$OUT/runs/$p-deg-$tag.rx.s16" $imp
      row "{\"prueba\":\"${p}_degradacion\",\"tipo\":\"$tag\",\"voz\":\"$first_voice\",\"archivo\":\"runs/$p-deg-$tag.jsonl\",$(meta)}"
    done
  fi
  # Caída del reflector (proceso detenido 5 s) y reconexión automática sin transmitir
  f="$OUT/runs/$p-reconexion.jsonl"
  local w0 t0; w0="$(lab_wake_mark)"; t0=$(lab_now)
  "$client" --port "$port" $extra --lost-ms 3000 --hold-s 20 --until-relinked < /dev/null > "$f" 2>&1 &
  local cpid=$!
  sleep 4; kill -STOP "$pid" 2>/dev/null; sleep 5; kill -CONT "$pid" 2>/dev/null
  wait "$cpid"; CRUN_RC=$?
  CRUN_DUR=$(( $(lab_now) - t0 )); if [ "$(lab_wake_mark)" = "$w0" ]; then CRUN_SLEPT=false; else CRUN_SLEPT=true; fi
  row "{\"prueba\":\"${p}_reconexion\",\"archivo\":\"runs/$p-reconexion.jsonl\",$(meta)}"
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
}
echo "== 3. YSF DN frente a YSFParrot"
run_proto ysf "$OUT/bin/YSFParrot" 42097
echo "== 4. NXDN frente a NXDNParrot"
run_proto nxdn "$OUT/bin/NXDNParrot" 41497
echo "== 5. YSF VW (IMBE) frente a YSFParrot"
run_proto ysfvw "$OUT/bin/YSFParrot" 42098 "$OUT/bin/ysf_client" --vw
echo "== 6. P25 frente a P25Parrot"
run_proto p25 "$OUT/bin/P25Parrot" 42011

if [ "$(lab_wake_mark)" = "$WAKE0" ]; then slept=false; else slept=true; fi
row "{\"prueba\":\"laboratorio_entorno\",\"duracion_s\":$(( $(lab_now) - T_LAB0 )),\"reposo\":$slept,\"so\":\"$(uname -s)\"}"
"$PY" "$HERE/veredicto_protocolos.py" "$OUT" | tee "$OUT/veredicto.txt"
echo "Informe: $R   Veredicto: $OUT/veredicto.txt"
grep -q "RESULTADO GLOBAL: OK" "$OUT/veredicto.txt"

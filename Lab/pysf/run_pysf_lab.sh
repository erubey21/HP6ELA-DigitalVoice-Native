#!/usr/bin/env bash
# Phase F: interoperability lab against pYSFReflector3 (HP3ICC fork of IU5JAE's multi-room YSF reflector), run as an
# isolated server on 127.0.0.1 only. Never contacts public reflectors, the VPS or the remote app. Server-side reference
# only: nothing of it is linked into, or required by, the application.
#   Lab/pysf/run_pysf_lab.sh [voice.wav]
# Requirements: git, cc, python3 (venv + pip for tinydb, aprslib, threaded). 0.6.2: the pinned commit is kept in
# Lab/.deps/pYSFReflector3 and reused when it is verified (HEAD = pinned commit, clean tree): no download per run. Only
# when no verified copy exists and it cannot be fetched does the lab report OMITIDO (exit 3).
# Scenarios (production core via Lab/ysf/ysf_client): link and "YSFPREFLECTOR " reply; DN and VW relayed to a client in
# the same room, bit-identical to the sender's local reference; YSFO start room (Options=nn); room change by the TX
# DG-ID (first stream only switches room and is not relayed, as in the server source); the reflector's local DG-ID is
# never relayed; a client in another room hears nothing.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
V="$ROOT/Vendor/build/arm64"; DEPS="$ROOT/Lab/.deps"
OUT="${OUT:-$ROOT/Lab/results/pysf-$(date +%Y%m%d-%H%M%S)}"
PY="${PYTHON:-python3}"; CC=${CC:-cc}
PYSF_URL="https://github.com/hp3icc/pYSFReflector3.git"
PYSF_C=dab2d6f5916cda08396901bc1af65576f58e6219      # 2026-12-13 «Log the gateway address (IP:port) of each stream»
PORT=${PYSF_PORT:-42300}
mkdir -p "$OUT/bin" "$OUT/runs" "$DEPS"
R="$OUT/resultados.jsonl"; : > "$R"
row() { echo "$1" >> "$R"; echo "$1"; }
SRV=""; CPIDS=""
. "$ROOT/Lab/lab_common.sh"
cleanup() { for p in $CPIDS; do kill "$p" 2>/dev/null; done; [ -n "$SRV" ] && kill "$SRV" 2>/dev/null; }
trap cleanup EXIT
on_signal() {   # 0.6.2 (0.6.1 ended with code 129 = SIGHUP without evidence): record and fail explicitly
  lab_snapshot "$OUT/procesos-senal-$1.txt"
  row "{\"prueba\":\"pysf_senal\",\"senal\":\"$1\",\"procesos\":\"procesos-senal-$1.txt\"}"
  cleanup; echo "RESULTADO GLOBAL: FALLO (señal $1)"; exit 1
}
trap 'on_signal HUP' HUP; trap 'on_signal INT' INT; trap 'on_signal TERM' TERM
lab_keep_awake
WAKE0="$(lab_wake_mark)"
omit() { row "{\"prueba\":\"pysf_entorno\",\"omitido\":true,\"motivo\":\"$1\"}"; echo "RESULTADO GLOBAL: OMITIDO ($1)"; exit 3; }

[ -f "$V/lib/libmbe-neo.a" ] || omit "falta libmbe-neo.a (Scripts/prepare-deps.sh --with-mbelib)"
D="$DEPS/pYSFReflector3"
verified() { [ -d "$D/.git" ] && [ "$(git -C "$D" rev-parse HEAD 2>/dev/null)" = "$PYSF_C" ] && [ -z "$(git -C "$D" status --porcelain --untracked-files=no 2>/dev/null)" ] && git -C "$D" cat-file -e "$PYSF_C^{tree}" 2>/dev/null; }
if verified; then echo "   pYSFReflector3 $PYSF_C: copia local verificada (sin descarga)"
else
  [ -d "$D/.git" ] || { git -c init.defaultBranch=main init -q "$D" && git -C "$D" remote add origin "$PYSF_URL"; }
  if git -C "$D" cat-file -e "$PYSF_C^{commit}" 2>/dev/null; then
    git -C "$D" checkout -q --force --detach "$PYSF_C" 2>/dev/null; how="restaurado desde los objetos locales"
  else git -C "$D" fetch -q --depth 1 origin "$PYSF_C" 2>/dev/null && git -C "$D" checkout -q --force --detach FETCH_HEAD 2>/dev/null; how="descargado"; fi
  verified || omit "no hay copia local verificada de pYSFReflector3 $PYSF_C y no se pudo descargar"
  echo "   pYSFReflector3 $PYSF_C: ${how} y verificado; las siguientes ejecuciones usan la copia local"
fi
VENV="$DEPS/pysf-venv"
if [ ! -x "$VENV/bin/python" ]; then "$PY" -m venv "$VENV" > "$OUT/venv.txt" 2>&1 || omit "python3 -m venv no disponible"; fi
"$VENV/bin/python" -c "import tinydb, aprslib" 2>/dev/null || "$VENV/bin/pip" install -q tinydb aprslib threaded > "$OUT/pip.txt" 2>&1 || omit "pip no pudo instalar tinydb/aprslib"

echo "== cliente de laboratorio (núcleo de producción)"
$CC -std=c11 -O2 -I"$ROOT/Sources/CDVYSF/include" -I"$ROOT/Sources/CDVCodec/include" -I"$V/include" "$ROOT/Lab/ysf/ysf_client.c" \
  "$ROOT/Sources/CDVYSF/ysf.c" "$ROOT/Sources/CDVYSF/ysf_voice.c" "$ROOT/Sources/CDVCodec/dv_vocoder.c" "$V/lib/libmbe-neo.a" -lm \
  -o "$OUT/bin/ysf_client" > "$OUT/compilacion.txt" 2>&1 || { row '{"prueba":"pysf_compilacion","ok":false}'; echo "RESULTADO GLOBAL: FALLO"; exit 1; }
C="$OUT/bin/ysf_client"

echo "== voz"
if [ $# -ge 1 ] && [ -f "$1" ]; then
  "$PY" "$ROOT/Lab/vocoders/wavtool.py" tos16 "$1" "$OUT/voz.s16" > "$OUT/wavtool.json" 2>&1 || omit "no se pudo convertir $1"
  "$PY" - "$OUT/voz.s16" <<'EOF'
import sys
p = sys.argv[1]; d = open(p, 'rb').read()[:2 * 160 * 150]   # 3 s
open(p, 'wb').write(d)
EOF
else
  "$PY" - "$OUT/voz.s16" <<'EOF'
import math, struct, sys
n = 160 * 150
open(sys.argv[1], 'wb').write(b''.join(struct.pack('<h', int(7000 * math.sin(i * 0.05) * (0.6 + 0.4 * math.sin(i * 0.001)))) for i in range(n)))
EOF
fi

start_server() {   # fresh state per run: room memory (dgid.json) is per gateway callsign
  local W="$OUT/srv"; rm -rf "$W"; mkdir -p "$W/log"
  : > "$W/deny.db"; : > "$W/home.db"
  cat > "$W/pysf.ini" <<EOF
[General]
Daemon=0
[Info]
Id=0
Name=HP6ELA-LAB
Description=laboratorio
Contact=
Web=
[Log]
DisplayLevel=1
FileLevel=1
FilePath=$W/log/
FileRoot=YSFReflector
FileRotate=0
[Network]
IP=127.0.0.1
Port=$PORT
Json_IP=127.0.0.1
Json_Port=$((PORT + 1))
Debug=0
[Block List]
File=$W/deny.db
Time=0.5
CheckRE=1
[Protections]
Timeout = 190
WildPTTTime = 5
WildPTTCount = 4
Treactivate = 900
[APRS]
enable = 0
server = 127.0.0.1
port = 14580
ssid = -10
[DGID]
list = 1,9,31,50
default = 50
local = 1
database = $W/dgid.json
home = $W/home.db
aux_port =
prefix = 1
bth_time = 900.0
[REFL_ALIAS]
refl_01 =
EOF
  ( cd "$D" && PYTHONDONTWRITEBYTECODE=1 exec "$VENV/bin/python" -u ./YSFReflector "$W/pysf.ini" ) < /dev/null > "$W/stdout.txt" 2>&1 &
  SRV=$!
  sleep 2
  kill -0 "$SRV" 2>/dev/null || { row '{"prueba":"pysf_arranque","ok":false}'; cat "$W/stdout.txt"; echo "RESULTADO GLOBAL: FALLO"; exit 1; }
}
stop_server() { [ -n "$SRV" ] && kill "$SRV" 2>/dev/null; wait "$SRV" 2>/dev/null; SRV=""; }

# rx <name> <callsign> <hold_s> [client args]  (background) ; tx <name> <callsign> [client args]
RXPID=""; BAD=""
rx() { local n=$1 cs=$2 h=$3; shift 3; "$C" --port "$PORT" --callsign "$cs" --hold-s "$h" --rx "$OUT/runs/$n.rx.s16" "$@" < /dev/null > "$OUT/runs/$n.jsonl" 2>&1 & RXPID=$!; CPIDS="$CPIDS $RXPID"; }
tx() { local n=$1 cs=$2; shift 2; "$C" --port "$PORT" --callsign "$cs" --tx "$OUT/voz.s16" --ref "$OUT/runs/$n.ref.s16" --no-echo-wait "$@" < /dev/null > "$OUT/runs/$n.jsonl" 2>&1 || BAD="$BAD $n:rc$?"; grep -q '"ev":"summary"' "$OUT/runs/$n.jsonl" || BAD="$BAD $n:sin_resumen"; }
# waitrx <name> <pid>: every receiver must end by itself (code 0, summary written)
waitrx() { wait "$2" || BAD="$BAD $1:rc$?"; grep -q '"ev":"summary"' "$OUT/runs/$1.jsonl" || BAD="$BAD $1:sin_resumen"; }
ends() { grep -c '"ev":"rx_end"' "$OUT/runs/$1.jsonl" 2>/dev/null || true; }
linked_as() { grep -o '"ev":"linked","reflector":"[^"]*"' "$OUT/runs/$1.jsonl" | head -1 | sed 's/.*reflector":"//; s/"$//'; }

echo "== 1. DN y VW en la misma sala (sala por omisión 50)"
for mode in dn vw; do
  start_server
  extra=""; [ "$mode" = vw ] && extra="--vw"
  rx "same-$mode-b" HP3ICC 10; b=$RXPID; sleep 1
  tx "same-$mode-a" HP6ELA $extra; waitrx "same-$mode-b" "$b"
  same=false; cmp -s "$OUT/runs/same-$mode-a.ref.s16" "$OUT/runs/same-$mode-b.rx.s16" && same=true
  line=$(grep '"ev":"rx_end"' "$OUT/runs/same-$mode-b.jsonl" | head -1)
  row "{\"prueba\":\"pysf_misma_sala_$mode\",\"reflector\":\"$(linked_as same-$mode-b)\",\"identico_a_referencia\":$same,\"rx_end\":${line:-null}}"
  stop_server
done

echo "== 2. Sala inicial por opciones YSFO y cambio de sala por DG-ID de TX"
start_server
rx room-b HP3ICC 22; b=$RXPID; rx room-c HP1AA 22 --options 09; c=$RXPID; sleep 1
tx room-a1 HP6ELA --dgid 9; sleep 2      # first stream on a new DG-ID: room change only (not relayed)
tx room-a2 HP6ELA --dgid 9               # now in room 9: relayed to C (room 9 by YSFO), not to B (room 50)
waitrx room-b "$b"; waitrx room-c "$c"
same=false; cmp -s "$OUT/runs/room-a2.ref.s16" "$OUT/runs/room-c.rx.s16" && same=true
row "{\"prueba\":\"pysf_salas\",\"rx_sala50_B\":$(ends room-b),\"rx_sala9_C\":$(ends room-c),\"C_identico_segunda_tx\":$same}"
grep -q "via Options for HP1AA" "$OUT/srv/stdout.txt" "$OUT/srv/log/"* 2>/dev/null && opt=true || opt=false
grep -q "Changed DG-ID for HP6ELA from 50 to 9" "$OUT/srv/stdout.txt" "$OUT/srv/log/"* 2>/dev/null && chg=true || chg=false
row "{\"prueba\":\"pysf_registro_servidor\",\"ysfo_aplicado\":$opt,\"cambio_de_sala\":$chg}"
stop_server

echo "== 3. DG-ID local (1): nunca se retransmite"
start_server
rx local-b HP3ICC 16 --options 01; b=$RXPID; sleep 1
tx local-a1 HP6ELA --dgid 1; sleep 2; tx local-a2 HP6ELA --dgid 1
waitrx local-b "$b"
row "{\"prueba\":\"pysf_dgid_local\",\"rx_B\":$(ends local-b)}"
stop_server

if [ "$(lab_wake_mark)" = "$WAKE0" ]; then slept=false; else slept=true; fi
row "{\"prueba\":\"pysf_ejecucion\",\"reposo\":$slept,\"clientes_con_problemas\":\"$(echo $BAD)\"}"
echo "== veredicto"
"$PY" - "$R" <<'EOF'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
ok = True
def v(name, cond, detail):
    global ok
    ok &= bool(cond)
    print(f"{name:34s} {detail:62s} {'OK' if cond else 'FALLO'}")
for r in rows:
    p = r["prueba"]
    if p.startswith("pysf_misma_sala_"):
        e = r.get("rx_end") or {}
        mode = p[-2:]
        dt_ok = e.get("dt") == (3 if mode == "vw" else 2)
        v(p, r["reflector"] == "REFLECTOR" and r["identico_a_referencia"] and e.get("src") == "HP6ELA" and dt_ok and e.get("terminated") == 1,
          f"enlace {r['reflector']} · idéntico {r['identico_a_referencia']} · src {e.get('src')} · dt {e.get('dt')}")
    elif p == "pysf_salas":
        v(p, r["rx_sala50_B"] == 0 and r["rx_sala9_C"] == 1 and r["C_identico_segunda_tx"],
          f"B(sala 50) {r['rx_sala50_B']} · C(sala 9) {r['rx_sala9_C']} · idéntico {r['C_identico_segunda_tx']}")
    elif p == "pysf_registro_servidor":
        v(p, r["ysfo_aplicado"] and r["cambio_de_sala"], f"YSFO aplicado {r['ysfo_aplicado']} · cambio de sala {r['cambio_de_sala']}")
    elif p == "pysf_dgid_local":
        v(p, r["rx_B"] == 0, f"llamadas recibidas en la sala local: {r['rx_B']}")
    elif p == "pysf_ejecucion":
        v(p, not r["reposo"] and not r["clientes_con_problemas"],
          f"reposo {'SÍ (no válida)' if r['reposo'] else 'no'} · clientes con problemas: {r['clientes_con_problemas'] or 'ninguno'}")
    elif p == "pysf_senal":
        v(p, False, f"señal {r['senal']} recibida (ver {r['procesos']})")
need = {"pysf_misma_sala_dn", "pysf_misma_sala_vw", "pysf_salas", "pysf_registro_servidor", "pysf_dgid_local", "pysf_ejecucion"}
missing = need - {r["prueba"] for r in rows}
if missing: v("pysf_completo", False, "faltan: " + ", ".join(sorted(missing)))
print("RESULTADO GLOBAL:", "OK" if ok else "FALLO")
sys.exit(0 if ok else 1)
EOF

#!/usr/bin/env bash
# Laboratorio DMR aislado contra el servidor OFICIAL ADN DMR Peer Server 2.7.1 (tag v2.7.1, commit 156c9254…).
# Todo en 127.0.0.1: servidor, MariaDB local de laboratorio y clientes. Nada sale a Internet; nada toca ADN real.
# Contraseña de laboratorio aleatoria en cada ejecución (no es la del master real). TX solo a 127.0.0.1.
# Receptor independiente: tools/hotspot_probe.py del propio servidor ADN (cliente Homebrew en Python, solo escucha).
#
# Requisitos (Linux de laboratorio): python3 con venv, MariaDB (mariadbd), git, cc. En el Mac no se ejecuta: el
# resultado se guarda en Lab/results/dmr-adn-lab-*/ y forma parte del paquete.
# SPDX-License-Identifier: GPL-3.0-or-later
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
OUT="${OUT:-$ROOT/Lab/results/dmr-adn-lab-$(uname -s | tr A-Z a-z)-$(date +%Y%m%d)}"; mkdir -p "$OUT"
DEPS="${DEPS:-$ROOT/Lab/.deps}"; mkdir -p "$DEPS"
V="${VENDOR:-$ROOT/Vendor/build/arm64}"
VOICE="${1:-}"
R="$OUT/resultados.jsonl"; : > "$R"
row() { echo "$1" >> "$R"; echo "$1"; }
ADN="$DEPS/adn"; ADN_COMMIT=156c9254653d02a140aebda936aaa920d035b5fc
if [ ! -d "$ADN/.git" ]; then git -c init.defaultBranch=main init -q "$ADN"; git -C "$ADN" remote add origin https://github.com/Amateur-Digital-Network/ADN-DMR-Peer-Server; fi
git -C "$ADN" fetch -q --depth 1 origin tag v2.7.1 && git -C "$ADN" checkout -q "$ADN_COMMIT" || { echo "no se pudo fijar ADN v2.7.1"; exit 2; }
PYV="$OUT/venv"; [ -x "$PYV/bin/python" ] || python3 -m venv "$PYV"
"$PYV/bin/pip" install -q "Twisted>=22" pyyaml "bitarray>=2" "cryptography>=41" mysqlclient >/dev/null 2>&1 || { echo "dependencias de Python no disponibles"; exit 2; }

# MariaDB de laboratorio (persistencia de TG dinámicos y tabla Clients del autoservicio)
DB="$OUT/mariadb"; mkdir -p "$DB" "$OUT/run"
SQLSOCK=""
SQL() { if [ -n "$SQLSOCK" ]; then mariadb -uroot --socket="$SQLSOCK" "$@"; else mariadb -uroot "$@"; fi; }
if ! SQL -e "select 1" >/dev/null 2>&1; then SQLSOCK="$OUT/run/m.sock"
  [ -d "$DB/mysql" ] || mariadb-install-db --user="$(id -un)" --datadir="$DB" >/dev/null 2>&1
  (mariadbd --user="$(id -un)" --datadir="$DB" --socket="$OUT/run/m.sock" --port=3306 --bind-address=127.0.0.1 > "$OUT/mariadb.log" 2>&1 &)
  for _ in $(seq 30); do SQL -e "select 1" >/dev/null 2>&1 && break; sleep 1; done
fi
SQL -e "DROP DATABASE IF EXISTS adnlab; CREATE DATABASE adnlab; CREATE USER IF NOT EXISTS 'adnlab'@'127.0.0.1' IDENTIFIED BY 'adnlab'; CREATE USER IF NOT EXISTS 'adnlab'@'localhost' IDENTIFIED BY 'adnlab'; GRANT ALL ON adnlab.* TO 'adnlab'@'127.0.0.1'; GRANT ALL ON adnlab.* TO 'adnlab'@'localhost'; FLUSH PRIVILEGES;
USE adnlab; CREATE TABLE Clients (int_id BIGINT, dmr_id VARBINARY(4) PRIMARY KEY, callsign VARCHAR(16), host VARCHAR(64), mode VARCHAR(4), logged_in TINYINT DEFAULT 0, last_seen BIGINT, psswd VARCHAR(256) NULL, options TEXT NULL, opt_rcvd TINYINT DEFAULT 0, modified TINYINT DEFAULT 0);" \
  || { echo "MariaDB no disponible"; exit 2; }

PW="$(head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 14)"; umask 077; echo "$PW" > "$OUT/run/pw"
PORT=62131
sed -e "s#@PW@#$PW#" -e "s#@OUT@#$OUT#g" -e "s#@PORT@#$PORT#" "$HERE/adn-lab.yaml.in" > "$OUT/run/adn-lab.yaml"
start_server() { (cd "$ADN" && "$PYV/bin/python" adn-server.py -c "$OUT/run/adn-lab.yaml" >> "$OUT/servidor-stdout.log" 2>&1 & echo $! > "$OUT/run/srv.pid"); sleep 6; }
stop_server() { kill "$(cat "$OUT/run/srv.pid")" 2>/dev/null; sleep 1; pkill -f "adn-server.py -c $OUT/run/adn-lab.yaml" 2>/dev/null; sleep 1; }
: > "$OUT/servidor.log"; start_server

# Herramientas sobre el núcleo de producción
BIN="$OUT/bin"; mkdir -p "$BIN"
INC="-I$ROOT/Sources/CDVDMR/include -I$ROOT/Sources/CDVCodec/include -I$V/include"
SRC="$ROOT/Sources/CDVDMR/dmr.c $ROOT/Sources/CDVDMR/dmr_hb.c $ROOT/Sources/CDVCodec/dv_vocoder.c $V/lib/libmbe-neo.a -lm"
cc -std=c11 -O2 $INC "$HERE/dmr_client.c" $SRC -o "$BIN/dmr_client" || exit 2
cc -std=c11 -O2 -I"$ROOT/Sources/CDVCodec/include" -I"$V/include" "$ROOT/Lab/vocoders/dvv_x.c" "$ROOT/Sources/CDVCodec/dv_vocoder.c" "$V/lib/libmbe-neo.a" -lm -o "$BIN/dvv_x" || exit 2
C="$BIN/dmr_client --port $PORT --pwfile $OUT/run/pw"

# Voz de entrada (6 s)
if [ -n "$VOICE" ]; then python3 "$ROOT/Lab/vocoders/wavtool.py" tos16 "$VOICE" "$OUT/run/full.s16" >/dev/null; else
  python3 - "$OUT/run/full.s16" <<'PY'
import math,struct,sys
o=open(sys.argv[1],'wb'); ph=0
for n in range(8000*8):
    t=n/8000; ph+=2*math.pi*(110+50*math.sin(2*math.pi*0.6*t))/8000
    s=sum(math.sin(h*ph)/h for h in range(1,14))*(0.55+0.45*math.sin(2*math.pi*2.5*t))
    o.write(struct.pack('<h',int(6000*s)))
PY
fi
head -c 96000 "$OUT/run/full.s16" > "$OUT/run/voz.s16"; head -c 16320 "$OUT/run/full.s16" > "$OUT/run/corta.s16"
"$BIN/dvv_x" enc ambe2450 < "$OUT/run/voz.s16" | "$BIN/dvv_x" dec ambe2450 > "$OUT/run/referencia.s16" 2>/dev/null
LOG="$OUT/servidor.log"
lastj() { grep "\"ev\":\"$2\"" "$1" | tail -1; }

# 1. Autenticación correcta con SelfService (PASS sola)
$C --id 123456705 --mode self --seconds 4 > "$OUT/s1.jsonl"
SQL adnlab -N -e "SELECT CONCAT('{\"filas\":',COUNT(*),',\"hash_pbkdf2\":',IFNULL(MAX(LENGTH(psswd)),0),',\"modo_rptc\":\"',IFNULL(MAX(mode),''),'\"}') FROM Clients WHERE int_id=123456705" > "$OUT/s1.db"
row "{\"prueba\":\"autenticacion_selfservice\",\"estado\":$(grep -c '"estado":"conectado"' "$OUT/s1.jsonl"),\"pass_redactado_en_servidor\":$(grep -c 'PASS=\*\*\*\*\*\*\*' "$LOG"),\"contrasena_en_registros\":$(grep -c "$PW" "$LOG" "$OUT"/*.jsonl | awk -F: '{s+=$2} END {print s+0}'),\"bd\":$(cat "$OUT/s1.db")}"

# 2. Contraseña errónea: rechazo y ningún reintento
$C --id 123456709 --mode self --seconds 6 --wrong-password > "$OUT/s2.jsonl"
row "{\"prueba\":\"autenticacion_erronea\",\"rechazo\":$(grep -c 'contraseña rechazada' "$OUT/s2.jsonl"),\"inicios_sesion\":$(lastj "$OUT/s2.jsonl" resumen | sed -E 's/.*"inicios_sesion":([0-9]+).*/\1/'),\"fallo_en_servidor\":$(grep -c '123456709 has FAILED the login' "$LOG")}"

# 3. Gestión local: TG estático aplicado por el servidor; borra la contraseña de autoservicio de ese ID
$C --id 123456705 --mode local --options "TS2=91;" --seconds 4 > "$OUT/s3.jsonl"
row "{\"prueba\":\"opciones_locales\",\"conectado\":$(grep -c '"estado":"conectado"' "$OUT/s3.jsonl"),\"estaticos_aplicados\":$(grep -c 'static TGs applied: TS1=- TS2=91' "$LOG"),\"hash_tras_opciones_locales\":$(SQL adnlab -N -e "SELECT IFNULL(LENGTH(psswd),0) FROM Clients WHERE int_id=123456705")}"

# 4. Llamada de grupo TS2: A (SelfService) → TG 91 → B (local TS2=91, núcleo propio) y sonda ADN independiente
PROBE_PW="$PW" ; export ADN_PROBE_PASSWORD="$PROBE_PW"
(cd "$ADN" && timeout 16 "$PYV/bin/python" tools/hotspot_probe.py --callsign LABPRB 127.0.0.1 $PORT 714099908 "TS2=91;" "$OUT/sonda.csv" > "$OUT/sonda.log" 2>&1 &)
$C --id 714099906 --call LABRX --mode local --options "TS2=91;" --seconds 15 --rx "$OUT/run/rx-b.s16" > "$OUT/s4b.jsonl" &
sleep 2
$C --id 123456705 --mode self --seconds 12 --tx "$OUT/run/voz.s16" --tg 91 --tx-at 2 > "$OUT/s4a.jsonl"
wait; sleep 2
python3 "$ROOT/Lab/vocoders/acoustic.py" "$OUT/run/voz.s16" "$OUT/run/rx-b.s16" > "$OUT/s4.ac" 2>/dev/null || echo '{}' > "$OUT/s4.ac"
idem=$(cmp -s "$OUT/run/rx-b.s16" "$OUT/run/referencia.s16" && echo true || echo false)
probe=$(python3 - "$OUT/sonda.csv" <<'PY'
import csv,json,sys
try:
    rows=list(csv.DictReader(open(sys.argv[1])))
except Exception: rows=[]
r=[x for x in rows if any(v.strip()=='91' for v in x.values())]
print(json.dumps({"flujos":len(rows),"flujos_tg91":len(r),"fila":r[-1] if r else None}, ensure_ascii=False))
PY
)
row "{\"prueba\":\"voz_grupo_ts2\",\"tx\":$(lastj "$OUT/s4a.jsonl" tx_fin),\"rx_resumen\":$(lastj "$OUT/s4b.jsonl" resumen),\"lc_cabecera\":$(grep '"tipo":1' "$OUT/s4b.jsonl" | tail -1 || echo null),\"lc_embebido\":$(lastj "$OUT/s4b.jsonl" lc_embebido || echo null),\"audio_identico_a_referencia\":$idem,\"acustica\":$(cat "$OUT/s4.ac"),\"sonda_adn\":$probe}"

# 5. Llamada privada: B se anuncia (grupo TG 92) y después A llama en privado a 7140999
$C --id 714099906 --call LABRX --mode local --options "TS2=91;" --seconds 14 --tx "$OUT/run/corta.s16" --tg 92 --tx-at 1 > "$OUT/s5b.jsonl" &
sleep 5
$C --id 123456705 --mode self --seconds 8 --tx "$OUT/run/corta.s16" --tg 7140999 --private --tx-at 1.5 > "$OUT/s5a.jsonl"
wait
row "{\"prueba\":\"voz_privada\",\"tx\":$(lastj "$OUT/s5a.jsonl" tx_fin),\"lc_privada_recibida\":$(grep '"privada":1' "$OUT/s5b.jsonl" | grep '"tipo":1' | tail -1 || echo null),\"rx_resumen\":$(lastj "$OUT/s5b.jsonl" resumen)}"

# 6. TG dinámico y TG 4000 (desvinculación deliberada)
$C --id 714099907 --call LABDYN --mode self --seconds 13 --tx "$OUT/run/corta.s16" --tg 93 --tx-at 1 > "$OUT/s6c.jsonl" &
sleep 5; $C --id 123456705 --mode self --seconds 6 --tx "$OUT/run/corta.s16" --tg 93 --tx-at 1 > "$OUT/s6a.jsonl"; wait
# Un abonado que entra a mitad de llamada recibe LC embebido y terminador, no necesariamente la cabecera.
dyn_rx=$(grep -E '"ev":"(lc|lc_embebido)"' "$OUT/s6c.jsonl" | grep -c '"dst":93')
$C --id 714099907 --call LABDYN --mode self --seconds 13 --tx "$OUT/run/corta.s16" --tg 4000 --tx-at 1 > "$OUT/s6d.jsonl" &
sleep 5; $C --id 123456705 --mode self --seconds 6 --tx "$OUT/run/corta.s16" --tg 93 --tx-at 1 > "$OUT/s6e.jsonl"; wait
after=$(grep -E '"ev":"(lc|lc_embebido)"' "$OUT/s6d.jsonl" | grep -c '"dst":93')
row "{\"prueba\":\"tg_dinamico_y_tg4000\",\"recibido_en_tg93_tras_activar\":$dyn_rx,\"recibido_en_tg93_tras_tg4000\":$after,\"persistencia_bd\":$(SQL adnlab -N -e 'SELECT COUNT(*) FROM peer_dynamic_tgs' 2>/dev/null || echo -1)}"

# 7. Reinicio del servidor con un cliente conectado
$C --id 123456705 --mode self --seconds 40 > "$OUT/s7.jsonl" &
sleep 5; stop_server; t_down=$(date +%s%3N); sleep 4; start_server; wait
python3 - "$OUT/s7.jsonl" "$t_down" > "$OUT/s7.res" <<'PY'
import json,sys
ev=[json.loads(l) for l in open(sys.argv[1]) if l.startswith('{')]
st=[e for e in ev if e.get('ev')=='estado']
cons=[e for e in st if e['estado']=='conectado']
lost=[e for e in st if e['estado']=='espera de reintento']
print(json.dumps({"conexiones":len(cons),"caidas_detectadas":len(lost),"motivos":sorted({e['motivo'] for e in lost}),
  "reconectado":len(cons)>=2,"estado_final":[e for e in ev if e.get('ev')=='resumen'][-1]['estado']}, ensure_ascii=False))
PY
row "{\"prueba\":\"reinicio_servidor\",\"resultado\":$(cat "$OUT/s7.res")}"

# 8. Pérdidas, duplicados y desorden en recepción (impuestos en el cliente B)
$C --id 714099906 --call LABRX --mode local --options "TS2=91;" --seconds 15 --rx "$OUT/run/rx-imp.s16" --drop 5 --dup 3 --swap 3 > "$OUT/s8b.jsonl" &
sleep 2; $C --id 123456705 --mode self --seconds 12 --tx "$OUT/run/voz.s16" --tg 91 --tx-at 2 > "$OUT/s8a.jsonl"; wait
python3 "$ROOT/Lab/vocoders/acoustic.py" "$OUT/run/voz.s16" "$OUT/run/rx-imp.s16" > "$OUT/s8.ac" 2>/dev/null || echo '{}' > "$OUT/s8.ac"
row "{\"prueba\":\"perdidas_duplicados_desorden\",\"rx_resumen\":$(lastj "$OUT/s8b.jsonl" resumen),\"acustica\":$(cat "$OUT/s8.ac")}"

stop_server
cp "$OUT/run/adn-lab.yaml" "$OUT/adn-lab.yaml.usado"; sed -i "s#$PW#<contraseña de laboratorio aleatoria>#" "$OUT/adn-lab.yaml.usado"
# La contraseña de laboratorio no debe quedar en ningún resultado
rm -rf "$OUT/run" "$OUT/bin" "$OUT/venv" "$OUT/keys.json" "$OUT/sub_map.pkl"
leakf=$(grep -rl -- "$PW" "$OUT" --exclude-dir=venv --exclude-dir=mariadb 2>/dev/null | sed "s#$OUT/##" | tr '\n' ' ')
leaks=$(echo $leakf | wc -w | tr -d ' ')
row "{\"prueba\":\"credenciales_en_resultados\",\"archivos_con_la_contrasena\":$leaks,\"archivos\":\"$leakf\"}"
{ echo "ADN DMR Peer Server v2.7.1 ($ADN_COMMIT)"; uname -a; date; } > "$OUT/entorno.txt"
python3 "$HERE/veredicto_dmr.py" "$R" | tee "$OUT/veredicto.txt"

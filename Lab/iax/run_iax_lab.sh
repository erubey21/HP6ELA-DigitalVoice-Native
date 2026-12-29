#!/usr/bin/env bash
# IAX2 / AllStarLink laboratory (phase G). Loopback only (127.0.0.1): never calls public nodes, never uses
# api.allstarlink.org, the VPS or the remote app. Requires a stock Asterisk with chan_iax2, func_curl, app_echo
# and app_sendtext (Debian/Ubuntu: apt install asterisk). Without Asterisk it reports «omitido» (REQUIRE_IAX_LAB=1
# turns that into a failure). app_rpt needs DAHDI and is not run here: Rpt() is replaced by Answer + SendText + Echo
# in an otherwise verbatim ASL3 [allstar-public] dialplan (see conf/extensions.conf).
#   Lab/iax/run_iax_lab.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
OUT="${OUT:-$ROOT/Lab/results/iax-$(date +%Y%m%d-%H%M%S)}"; CC=${CC:-cc}; PY="${PYTHON:-python3}"
AST="$(command -v asterisk || true)"
[ -n "$AST" ] || [ -x /usr/sbin/asterisk ] && AST="${AST:-/usr/sbin/asterisk}"
if [ -z "$AST" ] || [ ! -x "$AST" ]; then
  echo "laboratorio IAX2: omitido (sin Asterisk en este equipo)"
  [ "${REQUIRE_IAX_LAB:-0}" = 1 ] && exit 1 || exit 0
fi
MODDIR="${AST_MODDIR:-}"
if [ -z "$MODDIR" ]; then
  for d in /usr/lib/x86_64-linux-gnu/asterisk/modules /usr/lib/aarch64-linux-gnu/asterisk/modules /usr/lib/asterisk/modules \
           /usr/local/lib/asterisk/modules /opt/homebrew/lib/asterisk/modules; do [ -f "$d/chan_iax2.so" ] && MODDIR="$d" && break; done
fi
[ -n "$MODDIR" ] || { echo "laboratorio IAX2: FALLO (sin chan_iax2.so)"; exit 1; }
DATADIR="${AST_DATADIR:-}"   # XML documentation is needed by the stasis core at start-up
if [ -z "$DATADIR" ]; then
  for d in /usr/share/asterisk /usr/local/share/asterisk /var/lib/asterisk /opt/homebrew/share/asterisk; do
    [ -d "$d/documentation" ] && DATADIR="$d" && break; done
fi
[ -n "$DATADIR" ] || { echo "laboratorio IAX2: FALLO (sin documentación de Asterisk)"; exit 1; }
mkdir -p "$OUT"; W="$(mktemp -d)"; R="$OUT/resultados.jsonl"; : > "$R"
PIDS=""
cleanup() { for p in $PIDS; do kill "$p" 2>/dev/null; done; sleep 0.3; for p in $PIDS; do kill -9 "$p" 2>/dev/null; done; rm -rf "$W"; }
trap cleanup EXIT
row() { echo "$1" >> "$R"; echo "$1"; }
free_port() { "$PY" -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])'; }

MOCKPORT=$(free_port)
mkdir -p "$W/etc" "$W/lib" "$W/run" "$W/log" "$W/spool" "$W/db"
cat > "$W/etc/asterisk.conf" <<CONF
[directories]
astetcdir => $W/etc
astmoddir => $MODDIR
astvarlibdir => $W/lib
astdbdir => $W/db
astkeydir => $W/lib
astdatadir => $DATADIR
astagidir => $W/lib
astspooldir => $W/spool
astrundir => $W/run
astlogdir => $W/log
[options]
nofork = yes
CONF
cp "$HERE/conf/modules.conf" "$HERE/conf/iax.conf" "$W/etc/"
{ printf '[globals]\nMOCKPORT=%s\n\n' "$MOCKPORT"; cat "$HERE/conf/extensions.conf"; } > "$W/etc/extensions.conf"
printf '[logfiles]\nmessages => notice,warning,error,verbose\n' > "$W/etc/logger.conf"
printf '[general]\n' > "$W/etc/cdr.conf"

$CC -std=c11 -O2 -Wall -Wextra -Werror -I"$ROOT/Sources/CDVIAX/include" "$HERE/iax_lab_client.c" "$ROOT/Sources/CDVIAX/iax2.c" \
    -lm -o "$W/client" || { echo "laboratorio IAX2: FALLO (compilación)"; exit 1; }

export HP6ELA_LAB_PORTAL_PW="lab-portal-pass-$$"
"$PY" "$HERE/mock_asl_api.py" "$MOCKPORT" HP6ELA HP6ELA_LAB_PORTAL_PW "$OUT/mock-api.log" & PIDS="$PIDS $!"
"$AST" -C "$W/etc/asterisk.conf" -f -vvv > "$OUT/asterisk.log" 2>&1 & PIDS="$PIDS $!"
ok=0; for _ in $(seq 1 50); do
  if "$AST" -C "$W/etc/asterisk.conf" -rx "iax2 show users" 2>/dev/null | grep -q allstar-public; then ok=1; break; fi; sleep 0.2
done
[ $ok = 1 ] || { echo "laboratorio IAX2: FALLO (Asterisk no arrancó)"; tail -20 "$OUT/asterisk.log"; exit 1; }
"$AST" -C "$W/etc/asterisk.conf" -rx "core show version" > "$OUT/asterisk-version.txt" 2>&1

token() {  # ASL002 token request against the local mock (curl -sS; never the public API)
  local cid; cid="$("$PY" -c 'import uuid;print(uuid.uuid4())')"
  sleep 1.1   # 1 request/s per client-id is respected even though each call uses a fresh client-id
  curl -sS -X POST -H 'Content-Type: application/json' \
       --data "{\"username\":\"$1\",\"password\":\"$HP6ELA_LAB_PORTAL_PW\",\"client-id\":\"$cid\",\"request-id\":\"lab\"}" \
       "http://127.0.0.1:$MOCKPORT/v1/appauth/request" | "$PY" -c 'import json,sys;d=json.load(sys.stdin);print(d["auth-token"] if d["status"] else "")'
}
get() { sed -n "s/.*\b$2=\([^ ]*\).*/\1/p" "$1" | head -1; }
FAILS=0
check() {  # check <name> <log> <condition description> <python boolean on fields>
  local name="$1" log="$2" desc="$3" expr="$4" res
  res="$("$PY" - "$log" "$expr" <<'PY'
import re,sys
f={}
for line in open(sys.argv[1]):
    for k,v in re.findall(r'(\w+)=(\S*)', line): f.setdefault(k,v)
def n(k):
    try: return float(f.get(k,'nan'))
    except ValueError: return float('nan')
print("ok" if eval(sys.argv[2], {"f":f,"n":n}) else "fallo")
PY
)"
  [ "$res" = ok ] || FAILS=$((FAILS + 1))
  row "{\"prueba\":\"$name\",\"criterio\":\"$desc\",\"resultado\":\"$res\",\"estados\":\"$(get "$log" states)\",\"motivo\":\"$(get "$log" reason)\",\"tx\":$(get "$log" tx_frames),\"rx\":$(get "$log" rx_frames),\"pico\":$(get "$log" rx_peak),\"retrans\":$(get "$log" retransmits),\"calltokens\":$(get "$log" calltokens),\"registro\":\"$(basename "$log")\"}"
}
export LAB_SECRET_PUBLIC="allstar" LAB_SECRET_DIRECT="lab-direct-secret" LAB_SECRET_TOKEN="lab-token-secret" LAB_SECRET_BAD="wrong-secret"
ECHO_OK='f["states"]=="calling>authenticating>accepted>up>ended" and f["reason"]=="user" and n("refused_rc")==-2 and n("key_rc")==0 and n("rx_before_tx")==0 and n("rx_frames")>=0.95*n("tx_frames") and n("tx_frames")>=95 and n("rx_peak")>0.3 and n("frames_out")<=n("tx_frames")+40'

T1="$(token HP6ELA)"; [ -n "$T1" ] || { echo "laboratorio IAX2: FALLO (simulador ASL002 sin token)"; exit 1; }
"$W/client" --port 4569 --user allstar-public --secret-env LAB_SECRET_PUBLIC --called s --cnum 2002 --cname "$T1/HP6ELA" > "$OUT/app-auth-ok.txt" 2>&1
check app_auth_eco "$OUT/app-auth-ok.txt" "ASL002 token válido: establece, TX bloqueada hasta habilitar, eco µ-law, !NEWKEY!" \
      "$ECHO_OK and f['last_text']=='!NEWKEY!'"
"$W/client" --port 4569 --user allstar-public --secret-env LAB_SECRET_PUBLIC --called s --cnum 2002 --cname "$T1/HP6ELA" --tx-ms 200 > "$OUT/app-auth-reuse.txt" 2>&1
check app_auth_token_reusado "$OUT/app-auth-reuse.txt" "token ya consumido: el nodo cuelga sin conectar" \
      'f["ended"]=="1" and f["reason"]=="hangup" and f.get("last_text","")!="!NEWKEY!"'
T2="$(token HP6ELA)"
"$W/client" --port 4569 --user allstar-public --secret-env LAB_SECRET_PUBLIC --called s --cnum 2002 --cname "$T2/HP3XYZ" --tx-ms 200 > "$OUT/app-auth-call.txt" 2>&1
check app_auth_indicativo_ajeno "$OUT/app-auth-call.txt" "token de otro indicativo: colgado" \
      'f["ended"]=="1" and f["reason"]=="hangup" and f.get("last_text","")!="!NEWKEY!"'
"$W/client" --port 4569 --user allstar-public --secret-env LAB_SECRET_BAD --called s --cnum 2002 --cname "x/HP6ELA" > "$OUT/app-auth-secret.txt" 2>&1
check iax_secreto_erroneo "$OUT/app-auth-secret.txt" "secreto IAX erróneo: REJECT" 'f["reason"]=="rejected" and "up" not in f["states"]'
# 0.7.2: App Authentication names CALLED NUMBER "s" (above). Two controls on stock ASL3: the 0.7.1 NEW without CALLED
# NUMBER still works here (Asterisk defaults the extension to "s"; only the real Parrot 2002 requires the element), and
# the node number as CALLED NUMBER is refused by stock [allstar-public] (no such extension) — why 0.7.2 sends "s".
T3="$(token HP6ELA)"
"$W/client" --port 4569 --user allstar-public --secret-env LAB_SECRET_PUBLIC --cnum 2002 --cname "$T3/HP6ELA" --tx-ms 200 > "$OUT/app-auth-071.txt" 2>&1
check app_auth_sin_numero_llamado_071 "$OUT/app-auth-071.txt" "NEW de 0.7.1 sin número llamado: ASL3 estándar lo acepta (extensión s por omisión)" \
      'f["states"].endswith("up>ended") and f["reason"]=="user" and f.get("last_text","")=="!NEWKEY!"'
T4="$(token HP6ELA)"
"$W/client" --port 4569 --user allstar-public --secret-env LAB_SECRET_PUBLIC --called 2002 --cnum 2002 --cname "$T4/HP6ELA" --tx-ms 200 > "$OUT/app-auth-called-node.txt" 2>&1
check app_auth_numero_llamado_nodo "$OUT/app-auth-called-node.txt" "número del nodo como número llamado: ASL3 estándar lo rechaza (sin esa extensión)" \
      '"up" not in f["states"] and f["ended"]=="1" and f["reason"]=="rejected"'
"$W/client" --port 4569 --user hp6ela-direct --secret-env LAB_SECRET_DIRECT --called 1999 --cnum 0 --cname HP6ELA > "$OUT/direct-ok.txt" 2>&1
check iax_directo_eco "$OUT/direct-ok.txt" "IAX directo (plantilla iaxrpt): establece y eco; el servidor reta con CALLTOKEN porque el NEW lo anuncia" "$ECHO_OK and n('calltokens')==1"
"$W/client" --port 4569 --user hp6ela-token --secret-env LAB_SECRET_TOKEN --called 1999 --cnum 0 --cname HP6ELA > "$OUT/direct-token.txt" 2>&1
check iax_directo_calltoken "$OUT/direct-token.txt" "requirecalltoken=yes: intercambio CALLTOKEN y eco" "$ECHO_OK and n('calltokens')==1"
"$W/client" --port 4569 --user hp6ela-direct --secret-env LAB_SECRET_DIRECT --called 2000 --cnum 0 --cname HP6ELA --tx-ms 200 > "$OUT/direct-nonode.txt" 2>&1
check iax_nodo_inexistente "$OUT/direct-nonode.txt" "nodo inexistente: colgado sin contestar" '"up" not in f["states"] and f["ended"]=="1" and f["reason"] in ("hangup","rejected")'
"$W/client" --port 4569 --user hp6ela-direct --secret-env LAB_SECRET_DIRECT --called 1999 --cnum 0 --cname HP6ELA --tx-ms 3000 \
    --drop-out 8 --drop-in 8 --seed 7 > "$OUT/direct-loss.txt" 2>&1
check iax_perdidas_8pc "$OUT/direct-loss.txt" "8 % de pérdidas en cada sentido: establece, retransmite y mantiene el eco" \
      'f["states"].endswith("up>ended") and f["reason"]=="user" and n("retransmits")>0 and n("rx_frames")>=0.75*n("tx_frames") and n("rx_peak")>0.3 and n("frames_out")<=n("tx_frames")+80'
# negative control: the echo criterion must reject a call that never came up (wrong secret)
NEG="$("$PY" - "$OUT/app-auth-secret.txt" "$ECHO_OK" <<'PY'
import re,sys
f={}
for line in open(sys.argv[1]):
    for k,v in re.findall(r'(\w+)=(\S*)', line): f.setdefault(k,v)
def n(k):
    try: return float(f.get(k,'nan'))
    except ValueError: return float('nan')
print("detectado" if not eval(sys.argv[2], {"f":f,"n":n}) else "no_detectado")
PY
)"
if [ "$NEG" = detectado ]; then row '{"prueba":"control_negativo","criterio":"el criterio de eco rechaza una llamada fallida","resultado":"ok"}'
else FAILS=$((FAILS + 1)); row '{"prueba":"control_negativo","resultado":"fallo"}'; fi
"$AST" -C "$W/etc/asterisk.conf" -rx "iax2 show channels" > "$OUT/canales-final.txt" 2>&1
if grep -qE "^[0-9]+ active IAX channel" "$OUT/canales-final.txt" && ! grep -q "^0 active" "$OUT/canales-final.txt"; then
  FAILS=$((FAILS + 1)); row '{"prueba":"iax_canales_colgados","resultado":"fallo"}'
else
  row '{"prueba":"iax_canales_colgados","criterio":"ningún canal queda abierto en Asterisk","resultado":"ok"}'
fi
if grep -q "$HP6ELA_LAB_PORTAL_PW\|lab-direct-secret\|lab-token-secret" "$OUT"/*.txt "$OUT"/*.log 2>/dev/null; then
  FAILS=$((FAILS + 1)); row '{"prueba":"secretos_en_registros","resultado":"fallo"}'
else
  row '{"prueba":"secretos_en_registros","criterio":"ningún secreto aparece en los registros","resultado":"ok"}'
fi
echo "Resultados: $OUT"
if [ $FAILS = 0 ]; then echo "RESULTADO GLOBAL IAX2: OK"; exit 0; else echo "RESULTADO GLOBAL IAX2: FALLO ($FAILS)"; exit 1; fi

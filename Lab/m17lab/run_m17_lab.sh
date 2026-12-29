#!/usr/bin/env bash
# Laboratorio M17 local: mrefd independiente en 127.0.0.1 + clientes HP6ELA. No toca redes públicas.
# Requisitos: mrefd compilado (MREFD=/ruta/mrefd), m17lab compilado (M17LAB=/ruta/m17lab), voz 8 kHz s16 (VOZ=...).
set -euo pipefail
MREFD=${MREFD:?ruta a mrefd}; M17LAB=${M17LAB:?ruta a m17lab}; VOZ=${VOZ:?voz .s16 8 kHz}
OUT=${OUT:-$(mktemp -d /tmp/m17lab.XXXXXX)}; PORT=${PORT:-17917}
mkdir -p "$OUT/ref"; : > "$OUT/ref/wl"; : > "$OUT/ref/bl"; : > "$OUT/ref/il"
echo '*' > "$OUT/ref/wl"
cat > "$OUT/ref/mrefd.cfg" <<CFG
Callsign = M17-HPL
Modules = ABC
IPv4BindAddr = 127.0.0.1
IPv6BindAddr = none
Port = $PORT
PidPath = $OUT/ref/mrefd.pid
JsonPath = $OUT/ref/mrefd.json
WhitelistPath = $OUT/ref/wl
BlacklistPath = $OUT/ref/bl
InterlinkPath = $OUT/ref/il
CFG
"$MREFD" "$OUT/ref/mrefd.cfg" > "$OUT/ref/mrefd.log" 2>&1 & RPID=$!
trap 'kill $RPID 2>/dev/null || true; wait $RPID 2>/dev/null || true' EXIT
sleep 2
kill -0 $RPID || { echo "mrefd no arrancó"; cat "$OUT/ref/mrefd.log"; exit 3; }
set +e; "$M17LAB" "$PORT" "$VOZ" "$OUT" | tee "$OUT/resultados.jsonl"; RC=${PIPESTATUS[0]}; set -e
echo "salida: $OUT (código $RC)"
exit $RC

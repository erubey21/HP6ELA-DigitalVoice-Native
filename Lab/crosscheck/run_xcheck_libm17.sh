#!/usr/bin/env bash
# Cruce de direcciones y CRC M17 con libm17 fijado por commit (solo laboratorio; libm17 no se enlaza en la app).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; D="$ROOT/Lab/.deps/libm17"; C=6da6f3dfdda7f38d4b7f31f4ceca11f38ca1817b
if [ ! -d "$D/.git" ]; then git init -q "$D"; git -C "$D" remote add origin https://github.com/M17-Project/libm17; fi
git -C "$D" fetch -q --depth 1 origin $C && git -C "$D" checkout -q --detach FETCH_HEAD
[ "$(git -C "$D" rev-parse HEAD)" = "$C" ] || { echo "commit inesperado"; exit 1; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
${CC:-cc} -std=c11 -O1 -fsanitize=address,undefined -I"$ROOT/Sources/CDVProto/include" -I"$D" \
  "$ROOT/Lab/crosscheck/xcheck_libm17.c" "$ROOT/Sources/CDVProto/m17.c" "$D/payload/call.c" "$D/payload/crc.c" -lm -o "$T/x"
"$T/x"

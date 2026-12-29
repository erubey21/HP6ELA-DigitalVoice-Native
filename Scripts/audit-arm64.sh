#!/usr/bin/env bash
# Auditoría de un ejecutable o .app: solo arm64, sin bibliotecas de Homebrew ni rutas ajenas, firma válida.
set -euo pipefail
target="$1"; fail=0
if [ -d "$target" ]; then bin="$target/Contents/MacOS/$(defaults read "$target/Contents/Info" CFBundleExecutable)"; else bin="$target"; fi
archs="$(lipo -archs "$bin")"; echo "arquitecturas: $archs"
[ "$archs" = "arm64" ] || { echo "FALLO: se esperaba solo arm64"; fail=1; }
echo "dependencias dinámicas:"; otool -L "$bin" | tail -n +2
if otool -L "$bin" | grep -E "/opt/homebrew|/usr/local/(lib|opt|Cellar)" ; then echo "FALLO: depende de Homebrew"; fail=1; fi
if otool -L "$bin" | tail -n +2 | grep -v -E "^\s*(/usr/lib/|/System/Library/|@rpath/|@executable_path/)"; then echo "FALLO: ruta de biblioteca no esperada"; fail=1; fi
otool -l "$bin" | grep -A2 LC_RPATH | grep path || true
# Motores obligatorios (0.3.1). En 0.3.0 la comprobación era «nm | grep -q» bajo «set -o pipefail»: grep -q sale al
# primer resultado, nm recibe SIGPIPE (141), pipefail convierte la tubería en fallo y la auditoría informaba de un motor
# ausente que sí estaba (falso positivo; en el binario 0.3.0 se comprobó la presencia de _dvv_* y _mbe_*). Ahora la
# tabla de símbolos se vuelca a un archivo y la ausencia de un motor obligatorio es un FALLO bloqueante.
syms="$(mktemp -t hp6audit)"
nm -U "$bin" > "$syms" 2>/dev/null || true
nsym=$(wc -l < "$syms" | tr -d ' ')
echo "símbolos definidos en el ejecutable: $nsym"
if [ "$nsym" -lt 100 ]; then echo "FALLO: tabla de símbolos vacía o despojada; no se puede verificar el contenido"; fail=1; fi
REQUIRED_SYMBOLS="${REQUIRED_SYMBOLS:-_m17v_encode _m17v_decode _dvv_encode _dvv_decode_fec _dvv_decode_params _dvv_conceal _mbe_processAmbe3600x2450Framef _mbe_processImbe7200x4400Framef _mbe_encodeAmbe2450ParmsShort _dmr_burst_build_voice _dmr_burst_parse_voice _dmr_lc_encode_full _dmr_lc_decode_full _dmr_emb_lc_encode _dmrhb_create _dmrhb_handle_datagram}"
miss=""
for s in $REQUIRED_SYMBOLS; do grep -Eq "[[:space:]]${s}\$" "$syms" || miss="$miss $s"; done
if [ -n "$miss" ]; then echo "FALLO: faltan motores obligatorios:$miss"; fail=1
else echo "motores obligatorios presentes: Codec 2 (M17), MBE común (mbelib-neo), DMR (ráfagas, LC, Homebrew) — $(echo $REQUIRED_SYMBOLS | wc -w | tr -d ' ') símbolos"; fi
nt=$(grep -ci tetra "$syms" || true)
if [ "${nt:-0}" -gt 0 ]; then echo "FALLO: el ejecutable contiene $nt símbolos TETRA"; fail=1; else echo "símbolos TETRA: 0"; fi
rm -f "$syms"
codesign --verify --strict --verbose=2 "$target" 2>&1 | tail -2 || { echo "AVISO: firma no válida o ausente (las compilaciones de SwiftPM llevan firma ad hoc del enlazador)"; }
codesign -dv "$target" 2>&1 | grep -E "Signature|TeamIdentifier|flags" || true
[ $fail -eq 0 ] && echo "auditoría: OK" || { echo "auditoría: FALLO"; exit 1; }

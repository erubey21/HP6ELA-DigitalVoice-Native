#!/usr/bin/env bash
# Pruebas automatizadas: C (con AddressSanitizer/UBSan) + XCTest. Requiere Scripts/prepare-deps.sh previo.
#   C_SYNTAX_ONLY=1 Scripts/test.sh   solo análisis del compilador (-fsyntax-only, -Wall -Wextra -Werror) de cada fuente
#                                     C de las pruebas, sin enlazar ni ejecutar ni XCTest. Lo usa la verificación previa
#                                     con el clang del sistema (Apple Clang en el Mac) para detectar avisos que otro
#                                     compilador no da (0.6.1: «variable set but not used» en test_p25).
#   C_ONLY=1 Scripts/test.sh          pruebas C completas sin XCTest.
#   C_SANITIZER_SELFTEST=1 Scripts/test.sh   comprueba el informe de sanitizers: compila con ASan un programa con un
#                                     desbordamiento de memoria a propósito y debe terminar con «FALLO SANITIZER».
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
V="$ROOT/Vendor/build/arm64"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
CC=${CC:-cc}; SAN="-fsanitize=address,undefined -fno-omit-frame-pointer"
NSYN=0
# ctest <binary> <std> <title> <compile args: -I…, sources, libraries>
ctest() {
  local name="$1" std="$2" title="$3"; shift 3
  echo "== C: ${title}"
  if [ "${C_SYNTAX_ONLY:-0}" = 1 ]; then
    local incs=() a
    for a in "$@"; do case "$a" in -I*) incs+=("$a") ;; esac; done
    for a in "$@"; do
      case "$a" in *.c) $CC -std="$std" -fsyntax-only -Wall -Wextra -Werror ${incs[@]+"${incs[@]}"} "$a"; NSYN=$((NSYN + 1)) ;; esac
    done
  else
    $CC -std="$std" -g -O1 -Wall -Wextra -Werror $SAN "$@" -o "$T/$name"
    run_ctest "$name"
  fi
}
# run_ctest <name>: runs $T/<name>. 0.7.3: the sanitizer report (stderr) is kept and summarised, so that the build
# summary names it explicitly (0.7.2 on the M5 showed only "Abort trap: 6" / code 134). A UBSan "runtime error" is a
# failure too, even though UBSan itself continues after reporting.
run_ctest() {
    local name="$1" rc=0
    "$T/$name" 2> "$T/$name.stderr" || rc=$?
    cat "$T/$name.stderr" >&2
    local san
    san="$(grep -E "ERROR: (Address|Leak|Thread|Memory)Sanitizer|runtime error:|^SUMMARY: [A-Za-z]+Sanitizer" "$T/$name.stderr" | sed -n '1,6p' || true)"
    if [ -n "$san" ]; then
      echo "FALLO SANITIZER en ${name} (código ${rc}):"
      echo "$san" | sed 's/^/  SANITIZER: /'
      [ "$rc" -ne 0 ] || rc=1
    fi
    if [ "$rc" -ne 0 ]; then
      if [ "$rc" -gt 128 ]; then echo "FALLO C: ${name} terminó con código ${rc} (señal $((rc - 128)))"; else echo "FALLO C: ${name} terminó con código ${rc}"; fi
      exit "$rc"
    fi
}
if [ "${C_SANITIZER_SELFTEST:-0}" = 1 ]; then
  printf '#include <stdlib.h>\nint main(void) { volatile char* p = malloc(8); p[8] = 1; free((void*)p); return 0; }\n' > "$T/san.c"
  $CC -std=c11 -g -O1 $SAN "$T/san.c" -o "$T/san_selftest"
  run_ctest san_selftest
  echo "sin informe del sanitizer: el autodiagnóstico falló"; exit 3
fi
ctest test_m17 c11 "núcleo M17" -ISources/CDVProto/include \
    Sources/CDVProto/m17.c Sources/CDVProto/m17_session.c Tests/CTests/test_m17.c
ctest test_m17_voice gnu11 "envoltorio Codec 2" -ISources/CDVCodec/include -I"$V/include" \
    Tests/CTests/test_m17_voice.c Sources/CDVCodec/m17_voice.c "$V/lib/libcodec2.a" -lm
ctest test_dv_vocoder c11 "motor común de vocoders (mbelib-neo: AMBE 2400, AMBE+2 2450, IMBE 4400)" -ISources/CDVCodec/include -I"$V/include" \
    Tests/CTests/test_dv_vocoder.c Sources/CDVCodec/dv_vocoder.c "$V/lib/libmbe-neo.a" -lm
ctest test_dmr c11 "núcleo DMR (ráfagas, LC, EMB, DMRD, sesión Homebrew con master simulado y datagramas aleatorios)" \
    -ISources/CDVDMR/include -ISources/CDVCodec/include -I"$V/include" \
    Tests/CTests/test_dmr.c Sources/CDVDMR/dmr.c Sources/CDVDMR/dmr_hb.c Sources/CDVDMR/dmr_voice.c Sources/CDVCodec/dv_vocoder.c \
    "$V/lib/libmbe-neo.a" -lm
ctest test_ysf c11 "núcleo YSF DN/VW (FICH, CSD, DCH, VCH, red YSFD/YSFO, voz, enlace con reflector simulado y datagramas aleatorios)" \
    -ISources/CDVYSF/include -ISources/CDVCodec/include -I"$V/include" \
    Tests/CTests/test_ysf.c Sources/CDVYSF/ysf.c Sources/CDVYSF/ysf_voice.c Sources/CDVCodec/dv_vocoder.c \
    "$V/lib/libmbe-neo.a" -lm
ctest test_nxdn c11 "núcleo NXDN (LICH, SACCH, FACCH1, red NXDND, voz, enlace con reflector simulado y datagramas aleatorios)" \
    -ISources/CDVNXDN/include -ISources/CDVCodec/include -I"$V/include" \
    Tests/CTests/test_nxdn.c Sources/CDVNXDN/nxdn.c Sources/CDVNXDN/nxdn_voice.c Sources/CDVCodec/dv_vocoder.c \
    "$V/lib/libmbe-neo.a" -lm
ctest test_p25 c11 "núcleo P25 (fase F)" -ISources/CDVCodec/include -ISources/CDVP25/include -I"$V/include" \
    Tests/CTests/test_p25.c Sources/CDVP25/p25.c Sources/CDVP25/p25_voice.c Sources/CDVCodec/dv_vocoder.c \
    "$V/lib/libmbe-neo.a" -lm
ctest test_dstar c11 "núcleo D-STAR (fase I: cabecera y CRC, datos lentos, DExtra/DPlus/DCS, flujos de voz, enlaces con reflector simulado y datagramas aleatorios)" \
    -Wframe-larger-than=262144 -ISources/CDVDSTAR/include -ISources/CDVCodec/include -I"$V/include" \
    Tests/CTests/test_dstar.c Sources/CDVDSTAR/dstar.c Sources/CDVDSTAR/dstar_voice.c Sources/CDVCodec/dv_vocoder.c \
    "$V/lib/libmbe-neo.a" -lm
# -Wframe-larger-than (an error with -Werror): guard against the 0.7.2 regression, where test captures on the stack gave
# main() a 9 MB frame under ASan (Apple Clang inlines the tests). With the captures on the heap main() needs ~170 KB.
ctest test_iax2 c11 "núcleo IAX2 para AllStarLink (fase G: tramas, IE, MD5, µ-law, llamada con par chan_iax2 simulado, pérdidas y datagramas aleatorios)" \
    -Wframe-larger-than=262144 -ISources/CDVIAX/include Tests/CTests/test_iax2.c Sources/CDVIAX/iax2.c
if [ "${C_SYNTAX_ONLY:-0}" = 1 ]; then echo "análisis C sin avisos: ${NSYN} fuentes con $($CC --version 2>/dev/null | sed -n '1p')"; exit 0; fi
[ "${C_ONLY:-0}" = 1 ] && exit 0
echo "== XCTest"
swift test

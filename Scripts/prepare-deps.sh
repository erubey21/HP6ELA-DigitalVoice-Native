#!/usr/bin/env bash
# Prepara dependencias C fijadas por commit y las compila como bibliotecas estáticas ARM64.
# Herramientas de compilación: git, cmake (>= 3.16), ninja o make, Xcode CLT. Homebrew puede aportar cmake
# durante el desarrollo; la aplicación final no depende de Homebrew (enlace estático, verificado con otool).
# Uso: Scripts/prepare-deps.sh [--with-mbelib]     (mbelib-neo se usa a partir de la fase C)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Vendor/src"; OUT="$ROOT/Vendor/build/arm64"; WORK="$ROOT/Vendor/work"
mkdir -p "$SRC" "$OUT/include" "$OUT/lib" "$WORK"
ARCH_FLAGS=(-DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DBUILD_SHARED_LIBS=OFF)
GEN=(); command -v ninja >/dev/null && GEN=(-G Ninja)

fetch() {   # fetch <dir> <url> <commit>
  local d="$SRC/$1" url="$2" commit="$3"
  if [ ! -d "$d/.git" ]; then git init -q "$d"; git -C "$d" remote add origin "$url"; fi
  git -C "$d" fetch -q --depth 1 origin "$commit"
  git -C "$d" checkout -q --detach FETCH_HEAD
  local got; got="$(git -C "$d" rev-parse HEAD)"
  [ "$got" = "$commit" ] || { echo "ERROR: $1 en $got, se esperaba $commit"; exit 1; }
  echo "$1 $commit"
}

# Codec 2 1.2.0 (LGPL-2.1). Etiqueta 1.2.0 = 06d4c11e699b0351765f10398abb4f663a984f36 (2023-07-20).
fetch codec2 https://github.com/drowe67/codec2 06d4c11e699b0351765f10398abb4f663a984f36
cmake -S "$SRC/codec2" -B "$WORK/codec2" ${GEN[@]+"${GEN[@]}"} "${ARCH_FLAGS[@]}" -DUNITTEST=OFF >/dev/null
cmake --build "$WORK/codec2" --target codec2 >/dev/null
mkdir -p "$OUT/include/codec2"
cp "$WORK/codec2/src/libcodec2.a" "$OUT/lib/"
cp "$SRC/codec2/src/codec2.h" "$WORK/codec2/codec2/version.h" "$OUT/include/codec2/"

if [ "${1:-}" = "--with-mbelib" ]; then
  # mbelib-neo v2.6.15 (GPL-2.0-or-later) = ee5c8c3434079a4d8c892751b6ac18758df09eb5 (2026-12-03); pffft-neo fijado por su propio archivo de pines.
  fetch mbelib-neo https://github.com/arancormonk/mbelib-neo ee5c8c3434079a4d8c892751b6ac18758df09eb5 || {
    echo "Compruebe el commit completo de v2.6.15 con: git ls-remote https://github.com/arancormonk/mbelib-neo refs/tags/v2.6.15"; exit 1; }
  PFFFT_SHA="$(grep '^PFFFT_SHA=' "$SRC/mbelib-neo/tools/ci-dependency-pins.env" | cut -d= -f2)"
  fetch pffft-neo https://github.com/arancormonk/pffft-neo "$PFFFT_SHA"
  cmake -S "$SRC/mbelib-neo" -B "$WORK/mbelib-neo" ${GEN[@]+"${GEN[@]}"} "${ARCH_FLAGS[@]}" \
        -DFETCHCONTENT_SOURCE_DIR_MBELIB_PFFFT="$SRC/pffft-neo" -DMBELIB_BUILD_TESTS=ON >/dev/null
  cmake --build "$WORK/mbelib-neo" >/dev/null
  (cd "$WORK/mbelib-neo" && ctest --output-on-failure) | tail -3
  cp "$WORK/mbelib-neo/libmbe-neo.a" "$OUT/lib/"
  mkdir -p "$OUT/include/mbelib-neo"
  cp "$SRC/mbelib-neo/include/mbelib-neo/mbelib.h" "$WORK/mbelib-neo/include/mbelib-neo/version.h" "$OUT/include/mbelib-neo/"
fi

# Manifiesto reproducible y verificación de arquitectura.
{
  echo "# Vendor/build/arm64 — generado por prepare-deps.sh $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  for d in "$SRC"/*/; do echo "$(basename "$d") $(git -C "$d" rev-parse HEAD)"; done
  (cd "$OUT" && find lib include -type f | sort | xargs shasum -a 256)
} > "$OUT/MANIFEST.txt"
for l in "$OUT"/lib/*.a; do
  archs="$(lipo -archs "$l" 2>/dev/null || echo desconocida)"
  echo "$(basename "$l"): $archs"
  [ "$archs" = "arm64" ] || { echo "ERROR: $l no es solo arm64"; exit 1; }
done
echo "Listo: $OUT"

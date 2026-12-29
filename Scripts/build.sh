#!/usr/bin/env bash
# Compilación de los productos de la fase A (bibliotecas y herramienta de laboratorio) y auditoría ARM64.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
[ -f Vendor/build/arm64/lib/libcodec2.a ] || Scripts/prepare-deps.sh
swift build -c release --arch arm64 2>&1 | tail -15
BIN="$(swift build -c release --arch arm64 --show-bin-path)/dvnative-m17"
Scripts/audit-arm64.sh "$BIN"

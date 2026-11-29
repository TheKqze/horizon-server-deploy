#!/bin/bash
# Packages the prepared Minecraft 26.3 game files (resources/) into dist/horizon-resources-26.3.tar.gz
set -euo pipefail

SRC_DIR="${1:-$HOME/.local/share/horizon-launcher/server-runtime/game-files/horizon-client/26.3}"
OUT_DIR="$(cd "$(dirname "$0")" && pwd)/dist"

if [ ! -f "$SRC_DIR/registries.json" ] || [ ! -f "$SRC_DIR/horizon-data.bin" ]; then
  echo "Error: Prepared 26.3 game files not found in $SRC_DIR" >&2
  echo "Usage: $0 [/path/to/prepared/26.3]" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
echo "==> Packaging $SRC_DIR into $OUT_DIR/horizon-resources-26.3.tar.gz..."
tar -czf "$OUT_DIR/horizon-resources-26.3.tar.gz" -C "$SRC_DIR" .
sha256sum "$OUT_DIR/horizon-resources-26.3.tar.gz" | tee "$OUT_DIR/horizon-resources-26.3.tar.gz.sha256"
echo "==> Done!"

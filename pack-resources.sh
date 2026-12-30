#!/bin/bash
# Packages the prepared Minecraft game files (resources/) into dist/horizon-resources-<MC_VERSION>.tar.gz
set -euo pipefail

MC_VERSION="${HORIZON_MC_VERSION:-26.4.1}"
SRC_DIR="${1:-$HOME/.local/share/horizon-launcher/server-runtime/game-files/horizon-client/$MC_VERSION}"
OUT_DIR="$(cd "$(dirname "$0")" && pwd)/dist"

if [ ! -f "$SRC_DIR/registries.json" ] || [ ! -f "$SRC_DIR/horizon-data.bin" ]; then
  echo "Error: Prepared $MC_VERSION game files not found in $SRC_DIR" >&2
  echo "Usage: $0 [/path/to/prepared/$MC_VERSION]" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
echo "==> Packaging $SRC_DIR into $OUT_DIR/horizon-resources-${MC_VERSION}.tar.gz..."
tar -czf "$OUT_DIR/horizon-resources-${MC_VERSION}.tar.gz" -C "$SRC_DIR" .
sha256sum "$OUT_DIR/horizon-resources-${MC_VERSION}.tar.gz" | tee "$OUT_DIR/horizon-resources-${MC_VERSION}.tar.gz.sha256"
echo "==> Done!"

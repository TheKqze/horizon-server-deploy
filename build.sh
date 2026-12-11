#!/bin/bash
# Compiles horizon-server and horizon-engine (headless server build of horizon-client)
# from https://github.com/horizon-rust/horizon inside a temporary rust:bookworm container
# and produces dist/horizon-server-linux-x86_64.tar.gz ready for GitHub Releases / Pterodactyl.
set -euo pipefail

REPO_URL="${HORIZON_SOURCE_REPO:-https://github.com/horizon-rust/horizon.git}"
BUILD_DIR="${BUILD_DIR:-/tmp/horizon-build}"
OUT_DIR="$(cd "$(dirname "$0")" && pwd)/dist"

mkdir -p "$OUT_DIR"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

echo "==> [1/3] Cloning $REPO_URL into $BUILD_DIR..."
git clone --depth 1 "$REPO_URL" "$BUILD_DIR"

echo "==> [2/3] Building horizon-engine (headless) and horizon-server inside rust:bookworm..."
docker run --rm -v "$BUILD_DIR":/build -w /build rust:bookworm bash -c \
  'cargo build --release --locked -p horizon-game --no-default-features --bin horizon-client && \
   cargo build --release --locked -p horizon-server --bin horizon-server'

echo "==> [3/3] Packaging horizon-server-linux-x86_64.tar.gz..."
PKG_STAGE=$(mktemp -d)
trap 'rm -rf "$PKG_STAGE"' EXIT

mkdir -p "$PKG_STAGE/horizon-server-linux-x86_64"
cp "$BUILD_DIR/target/release/horizon-server" "$PKG_STAGE/horizon-server-linux-x86_64/horizon-server"
cp "$BUILD_DIR/target/release/horizon-client" "$PKG_STAGE/horizon-server-linux-x86_64/horizon-engine"
ln -s horizon-engine "$PKG_STAGE/horizon-server-linux-x86_64/horizon-client"
chmod +x "$PKG_STAGE/horizon-server-linux-x86_64/horizon-server" "$PKG_STAGE/horizon-server-linux-x86_64/horizon-engine"

tar -czf "$OUT_DIR/horizon-server-linux-x86_64.tar.gz" -C "$PKG_STAGE" horizon-server-linux-x86_64
sha256sum "$OUT_DIR/horizon-server-linux-x86_64.tar.gz" | tee "$OUT_DIR/horizon-server-linux-x86_64.tar.gz.sha256"
echo "==> Done! Package saved to $OUT_DIR/horizon-server-linux-x86_64.tar.gz"

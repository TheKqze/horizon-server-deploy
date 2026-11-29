#!/bin/bash
# Horizon server automated installer for Pterodactyl / Calagopus / standalone Linux x86_64.
# Downloads precompiled horizon-server + horizon-engine and prepared Minecraft 26.3 resources/
# from TheKqze/horizon-server-deploy GitHub Releases, then generates horizon-start.sh.
set -eu

DIR="${HORIZON_INSTALL_DIR:-/mnt/server}"
REPO="${HORIZON_DEPLOY_REPO:-TheKqze/horizon-server-deploy}"
TAG="${HORIZON_VERSION:-nightly}"
[ -n "$TAG" ] || TAG=nightly

BIN_ASSET="horizon-server-linux-x86_64.tar.gz"
RES_ASSET="horizon-resources-26.3.tar.gz"

die() { echo "horizon install: $*" >&2; exit 1; }

command -v curl >/dev/null || die "curl is needed"
command -v tar >/dev/null || die "tar is needed"

mkdir -p "$DIR"
cd "$DIR"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

BASE_URL="https://github.com/$REPO/releases/download/$TAG"

echo "==> [1/3] Downloading Horizon server binaries ($TAG) from $REPO..."
curl -fL --progress-bar -o "$TMP/$BIN_ASSET" "$BASE_URL/$BIN_ASSET"

mkdir -p "$TMP/x"
tar -xzf "$TMP/$BIN_ASSET" -C "$TMP/x" --strip-components=1
[ -x "$TMP/x/horizon-server" ] || die "$BIN_ASSET holds no horizon-server"

rm -rf "$DIR/horizon"
mv "$TMP/x" "$DIR/horizon"
chmod +x "$DIR/horizon/horizon-server" "$DIR/horizon/horizon-engine" 2>/dev/null || true

mkdir -p "$DIR/resources"
if [ ! -f "$DIR/resources/registries.json" ] || [ ! -f "$DIR/resources/horizon-data.bin" ]; then
  echo "==> [2/3] Downloading prepared Minecraft 26.3 resources ($RES_ASSET)..."
  if curl -fL --progress-bar -o "$TMP/$RES_ASSET" "$BASE_URL/$RES_ASSET"; then
    tar -xzf "$TMP/$RES_ASSET" -C "$DIR/resources"
  else
    echo "Warning: Could not download $RES_ASSET automatically. Upload prepared 26.3 files to resources/ manually." >&2
  fi
else
  echo "==> [2/3] Prepared Minecraft 26.3 resources already present in $DIR/resources, skipping download."
fi

echo "==> [3/3] Writing horizon-start.sh..."
cat > "$DIR/horizon-start.sh" <<'START'
#!/bin/sh
# Starts horizon-server in the server folder of a hosting panel (Pterodactyl / Calagopus).
# The program sits in ./horizon/, the prepared game files in ./resources/.
# The first start writes server.toml from the panel's HORIZON_* variables
# (horizon-server init: HORIZON_EULA, WORLD, SEED, WHITELIST, PLAYERS, OP, ONLINE);
# the port always follows the panel's allocation (SERVER_PORT).
cd "$(dirname "$0")" || exit 1
if [ ! -f server.toml ]; then
  ./horizon/horizon-server init --yes --port "${SERVER_PORT:-25565}" || exit 1
fi
sed -i "s/^port = .*/port = ${SERVER_PORT:-25565}/" server.toml
exec ./horizon/horizon-server run
START
chmod +x "$DIR/horizon-start.sh"

echo "==> Installed Horizon ($TAG) successfully!"

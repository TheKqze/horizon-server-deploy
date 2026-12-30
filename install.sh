#!/bin/bash
# Horizon server automated installer for Pterodactyl / Calagopus / standalone Linux x86_64.
# Downloads official signed Horizon binaries (Ed25519 + SHA-256 via dl.playhorizon.dev /
# horizon-rust/horizon) and prepared Minecraft 26.3 resources/ from TheKqze/horizon-server-deploy
# GitHub Releases, then generates horizon-start.sh.
set -eu

DIR="${HORIZON_INSTALL_DIR:-/mnt/server}"
REPO="${HORIZON_DEPLOY_REPO:-TheKqze/horizon-server-deploy}"
TAG="${HORIZON_VERSION:-nightly}"
[ -n "$TAG" ] || TAG=nightly
BINARY_SOURCE="${HORIZON_BINARY_SOURCE:-official}"
RES_TAG="${HORIZON_RESOURCES_TAG:-nightly}"
MC_VERSION="${HORIZON_MC_VERSION:-26.4.1}"

INSTALLERS="https://dl.playhorizon.dev/install/install.sh https://raw.githubusercontent.com/horizon-rust/horizon/main/packaging/server/install.sh"
BIN_ASSET="horizon-server-linux-x86_64.tar.gz"
RES_ASSET="horizon-resources-${MC_VERSION}.tar.gz"

die() { echo "horizon install: $*" >&2; exit 1; }

# Validate HORIZON_VERSION before using it in URLs or paths (matches upstream egg).
case "$TAG" in
  ""|[!A-Za-z0-9]*|*[!A-Za-z0-9._-]*) die "HORIZON_VERSION must be a release tag (letters, digits, '.', '_' and '-'), not '$TAG'" ;;
esac
[ "${#TAG}" -le 64 ] || die "HORIZON_VERSION is longer than a release tag can be"

command -v curl >/dev/null || die "curl is needed"
command -v tar >/dev/null || die "tar is needed"

mkdir -p "$DIR"
cd "$DIR"

# Use $DIR instead of /tmp because installer containers often have a tiny /tmp tmpfs.
TMP="$DIR/.horizon-install-tmp"
rm -rf "$TMP"
mkdir -p "$TMP/x"
export TMPDIR="$TMP"
trap 'rm -rf "$TMP"' EXIT

if [ "$BINARY_SOURCE" = "official" ]; then
  echo "==> [1/3] Installing official signed Horizon binaries ($TAG) via horizon-rust/horizon..."
  # Upstream install.sh verifies the Ed25519 signature with OpenSSL 3.
  command -v openssl >/dev/null || { command -v apt-get >/dev/null && apt-get update -qq && apt-get install -y -qq openssl >/dev/null; } || die "OpenSSL 3 is needed to verify Horizon's signature"

  GOT=
  for INSTALLER in $INSTALLERS; do
    curl -fsSL --proto =https -o "$TMP/upstream-install.sh" "$INSTALLER" && { GOT=1; break; }
  done
  [ -n "$GOT" ] || die "could not download the official installer from $INSTALLERS"

  # Force upstream-install.sh to extract inside $TMP ($DIR) instead of container /tmp (tiny tmpfs).
  sed -i "s|TMP=\$(mktemp -d)|TMP=\"$TMP/up\"; mkdir -p \"\$TMP\"|" "$TMP/upstream-install.sh"
  sh "$TMP/upstream-install.sh" --version "$TAG" --dir "$TMP/inst" --bin "$TMP/bin"
  RELEASE=$(cd -P "$TMP/inst/current" && pwd)
  RESOLVED_TAG=$(basename "$RELEASE")
  [ -x "$RELEASE/horizon-server" ] || die "official release holds no horizon-server"

  # Replace only the program binaries; keep server.toml, worlds, mods and resources/.
  rm -rf "$RELEASE/.local" "$DIR/horizon"
  mv "$RELEASE" "$DIR/horizon"
  printf '%s\n' "$RESOLVED_TAG" > "$DIR/horizon/.horizon-version"
  chmod +x "$DIR/horizon/horizon-server" "$DIR/horizon/horizon-engine" "$DIR/horizon/horizon-client" 2>/dev/null || true
else
  echo "==> [1/3] Downloading Horizon server binaries ($TAG) from $REPO..."
  BASE_URL="https://github.com/$REPO/releases/download/$TAG"
  curl -fL --progress-bar "$BASE_URL/$BIN_ASSET" | tar -xz -C "$TMP/x" --strip-components=1
  [ -x "$TMP/x/horizon-server" ] || die "$BIN_ASSET holds no horizon-server"

  rm -rf "$DIR/horizon"
  mv "$TMP/x" "$DIR/horizon"
  printf '%s\n' "$TAG" > "$DIR/horizon/.horizon-version"
  chmod +x "$DIR/horizon/horizon-server" "$DIR/horizon/horizon-engine" 2>/dev/null || true
fi

RES_BASE_URL="https://github.com/$REPO/releases/download/$RES_TAG"
mkdir -p "$DIR/resources"
CUR_MC_VERSION=""
[ -f "$DIR/resources/.horizon-mc-version" ] && CUR_MC_VERSION=$(cat "$DIR/resources/.horizon-mc-version" 2>/dev/null || true)
if [ ! -f "$DIR/resources/registries.json" ] || [ ! -f "$DIR/resources/horizon-data.bin" ] || [ "$CUR_MC_VERSION" != "$MC_VERSION" ]; then
  echo "==> [2/3] Downloading prepared Minecraft $MC_VERSION resources ($RES_ASSET from $REPO@$RES_TAG)..."
  if curl -fL --progress-bar "$RES_BASE_URL/$RES_ASSET" | tar -xz -C "$DIR/resources"; then
    printf '%s\n' "$MC_VERSION" > "$DIR/resources/.horizon-mc-version"
  else
    echo "Warning: Could not download $RES_ASSET automatically. Upload prepared $MC_VERSION files to resources/ manually." >&2
  fi
else
  echo "==> [2/3] Prepared Minecraft $MC_VERSION resources already present in $DIR/resources, skipping download."
fi

echo "==> [3/3] Writing horizon-start.sh and preparing horizon-mods/..."
mkdir -p "$DIR/horizon-mods"
[ -f "$DIR/horizon-mods.txt" ] || printf '# Horizon mods (mod.<id>:true/false)\n' > "$DIR/horizon-mods.txt"

cat > "$DIR/horizon-start.sh" <<'START'
#!/bin/sh
# Starts horizon-server in the server folder of a hosting panel (Pterodactyl / Calagopus).
# The program sits in ./horizon/, the prepared game files in ./resources/.
# The first start writes server.toml from the panel's HORIZON_* variables
# (horizon-server init: HORIZON_EULA, WORLD, SEED, LEVEL_TYPE, GENERATOR_SETTINGS,
# WHITELIST, PLAYERS, OP, ONLINE); the port always follows the panel's allocation (SERVER_PORT).
cd "$(dirname "$0")" || exit 1

export HORIZON_NO_AUDIO="${HORIZON_NO_AUDIO:-1}"

# Optional: auto-update Horizon server binaries on startup when HORIZON_AUTO_UPDATE=true
if [ "${HORIZON_AUTO_UPDATE:-true}" = "true" ] && [ "${HORIZON_BINARY_SOURCE:-official}" = "official" ]; then
  want_ver="${HORIZON_VERSION:-nightly}"
  if [ "$want_ver" = "nightly" ] || [ "$want_ver" = "latest" ]; then
    if [ -L "./horizon" ] && [ ! -w "$(readlink -f ./horizon 2>/dev/null || echo ./horizon)" ]; then
      : # Read-only image binaries (Docker); update by rebuilding/pulling the image
    elif command -v curl >/dev/null 2>&1 && command -v openssl >/dev/null 2>&1; then
      cur_ver=""
      [ -f "./horizon/.horizon-version" ] && cur_ver=$(cat "./horizon/.horizon-version" 2>/dev/null || true)
      latest_tag=$(curl -fsSL --max-time 10 "https://dl.playhorizon.dev/dist/releases.json" 2>/dev/null \
        | sed -n 's/^  "payload": "\([A-Za-z0-9+/=]*\)",*$/\1/p' \
        | openssl base64 -d -A 2>/dev/null \
        | awk '
            function val(l) { sub(/^[^:]*: "/, "", l); sub(/".*/, "", l); return l }
            /^  "/ { top = $0; sub(/^  "/, "", top); sub(/".*/, "", top) }
            top != "tags" { next }
            /^    [{]/ { tag = ""; has_srv = 0 }
            /^      "tag": "/ { tag = val($0) }
            /"name": "horizon-server-linux-x86_64\.tar\.gz"/ { has_srv = 1 }
            /^    [}]/ {
              if (has_srv && tag ~ /^nightly-[0-9-]+-[0-9a-f]+$/ && substr(tag, 9, 10) >= best) {
                best = substr(tag, 9, 10); best_tag = tag
              }
            }
            END { print best_tag }
          ' 2>/dev/null || true)
      if [ -n "$latest_tag" ] && [ "$latest_tag" != "$cur_ver" ]; then
        echo "==> New Horizon Nightly detected ($latest_tag, current: ${cur_ver:-unknown}). Updating..."
        REPO="${HORIZON_DEPLOY_REPO:-TheKqze/horizon-server-deploy}"
        if HORIZON_INSTALL_DIR="$(pwd)" HORIZON_VERSION="$latest_tag" \
          curl -fsSL "https://raw.githubusercontent.com/$REPO/main/install.sh?t=$(date +%s)" | bash; then
          echo "==> Updated Horizon to $latest_tag!"
        else
          echo "Warning: Auto-update failed; continuing with existing binaries." >&2
        fi
      fi
    fi
  fi
fi

# Ensure prepared Minecraft resources match HORIZON_MC_VERSION
MC_VERSION="${HORIZON_MC_VERSION:-26.4.1}"
CUR_MC_VERSION=""
[ -f "./resources/.horizon-mc-version" ] && CUR_MC_VERSION=$(cat "./resources/.horizon-mc-version" 2>/dev/null || true)
if [ ! -f "./resources/registries.json" ] || [ ! -f "./resources/horizon-data.bin" ] || [ "$CUR_MC_VERSION" != "$MC_VERSION" ]; then
  if [ "${HORIZON_AUTO_DOWNLOAD_RESOURCES:-true}" = "true" ] && command -v curl >/dev/null 2>&1; then
    REPO="${HORIZON_DEPLOY_REPO:-TheKqze/horizon-server-deploy}"
    RES_TAG="${HORIZON_RESOURCES_TAG:-nightly}"
    RES_ASSET="horizon-resources-${MC_VERSION}.tar.gz"
    echo "==> Downloading prepared Minecraft $MC_VERSION resources ($RES_ASSET from $REPO@$RES_TAG)..."
    mkdir -p ./resources
    if curl -fL --progress-bar "https://github.com/$REPO/releases/download/$RES_TAG/$RES_ASSET" | tar -xz -C ./resources; then
      printf '%s\n' "$MC_VERSION" > ./resources/.horizon-mc-version
    else
      echo "Warning: Could not download $RES_ASSET automatically." >&2
    fi
  fi
fi

# Performance tuning env vars (normalize Pterodactyl true/false to Horizon's expected values)
case "${HORIZON_LOW_MEMORY:-false}" in
  true|1) export MIMALLOC_ALLOW_THP="${MIMALLOC_ALLOW_THP:-0}" ;;
esac

case "${HORIZON_PARALLEL_TICK:-}" in
  true|1) export HORIZON_PARALLEL_TICK=1 ;;
  false|0|"") unset HORIZON_PARALLEL_TICK ;;
esac

case "${HORIZON_DAB:-}" in
  true|1) export HORIZON_DAB=1 ;;
  false|0|"") unset HORIZON_DAB ;;
esac

# Unset empty optional variables so Horizon falls back to its built-in defaults
[ -n "${HORIZON_DAB_START_DISTANCE:-}" ] || unset HORIZON_DAB_START_DISTANCE
[ -n "${HORIZON_DAB_MAX_TICK_FREQ:-}" ] || unset HORIZON_DAB_MAX_TICK_FREQ
[ -n "${HORIZON_DAB_ACTIVATION_DIST_MOD:-}" ] || unset HORIZON_DAB_ACTIVATION_DIST_MOD
[ -n "${HORIZON_LEVEL_TYPE:-}" ] || unset HORIZON_LEVEL_TYPE
[ -n "${HORIZON_GENERATOR_SETTINGS:-}" ] || unset HORIZON_GENERATOR_SETTINGS

mkdir -p horizon-mods
[ -f horizon-mods.txt ] || printf '# Horizon mods (mod.<id>:true/false)\n' > horizon-mods.txt

# Optional: install mods by ID from the official horizon-rust/horizon-mods catalog
# (comma or space separated, e.g. "clumps,server_flags" or "clumps@26.3.2")
if [ -n "${HORIZON_CATALOG_MODS:-}" ] && command -v curl >/dev/null 2>&1; then
  CATALOG_REPO="${HORIZON_CATALOG_REPO:-horizon-rust/horizon-mods}"
  for spec in $(printf '%s' "$HORIZON_CATALOG_MODS" | tr ',' ' '); do
    [ -n "$spec" ] || continue
    mod_id="${spec%%@*}"
    want_ver=""
    case "$spec" in
      *@*) want_ver="${spec#*@}" ;;
    esac
    case "$mod_id" in
      ""|*[!a-z0-9_]*) echo "Warning: Skipping invalid catalog mod id '$mod_id'" >&2; continue ;;
    esac
    toml=$(curl -fsSL "https://raw.githubusercontent.com/$CATALOG_REPO/main/mods/${mod_id}.toml" 2>/dev/null || true)
    if [ -z "$toml" ]; then
      echo "Warning: Mod '$mod_id' not found in $CATALOG_REPO" >&2
      continue
    fi
    mod_kind=$(printf '%s\n' "$toml" | sed -n 's/^[[:space:]]*kind[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
    if [ "$mod_kind" = "native-mod" ]; then
      echo "Warning: Catalog mod '$mod_id' is a native-mod (requires 'horizon-launcher native-build'), skipping drop-in download." >&2
      continue
    fi
    meta=$(printf '%s\n' "$toml" | awk -v want="$want_ver" '
      /^\[\[versions\]\]/ { if (in_ver && (want == "" || ver == want)) { print ver, file, sha; exit } in_ver=1; ver=""; file=""; sha=""; next }
      !in_ver { next }
      /^[[:space:]]*version[[:space:]]*=/ { sub(/^[^"]*"/, ""); sub(/".*/, ""); ver=$0 }
      /^[[:space:]]*file[[:space:]]*=/ { sub(/^[^"]*"/, ""); sub(/".*/, ""); file=$0 }
      /^[[:space:]]*sha256[[:space:]]*=/ { sub(/^[^"]*"/, ""); sub(/".*/, ""); sha=$0 }
      END { if (in_ver && (want == "" || ver == want)) print ver, file, sha }
    ')
    ver=$(printf '%s' "$meta" | awk '{print $1}')
    fname=$(printf '%s' "$meta" | awk '{print $2}')
    sha=$(printf '%s' "$meta" | awk '{print $3}')
    if [ -z "$ver" ] || [ -z "$fname" ]; then
      echo "Warning: Could not resolve version for catalog mod '$spec'" >&2
      continue
    fi
    dest="horizon-mods/$fname"
    if [ -f "$dest" ] && [ -n "$sha" ] && command -v sha256sum >/dev/null 2>&1; then
      cur_sha=$(sha256sum "$dest" | awk '{print $1}')
      if [ "$cur_sha" = "$sha" ]; then
        continue
      fi
    elif [ -f "$dest" ]; then
      continue
    fi
    dl_url="https://github.com/$CATALOG_REPO/releases/download/${mod_id}-${ver}/${fname}"
    echo "==> Downloading catalog mod ${mod_id}@${ver} ($fname)..."
    if curl -fsSL -o "${dest}.tmp" "$dl_url"; then
      if [ -n "$sha" ] && command -v sha256sum >/dev/null 2>&1; then
        got_sha=$(sha256sum "${dest}.tmp" | awk '{print $1}')
        if [ "$got_sha" != "$sha" ]; then
          echo "Warning: SHA-256 mismatch for $fname (expected $sha, got $got_sha); discarding." >&2
          rm -f "${dest}.tmp"
          continue
        fi
      fi
      mv "${dest}.tmp" "$dest"
    else
      echo "Warning: Failed to download $dl_url" >&2
      rm -f "${dest}.tmp"
    fi
  done
fi

# Optional: download .hmod files listed in HORIZON_MOD_URLS (comma or space separated)
if [ -n "${HORIZON_MOD_URLS:-}" ] && command -v curl >/dev/null 2>&1; then
  for url in $(printf '%s' "$HORIZON_MOD_URLS" | tr ',' ' '); do
    [ -n "$url" ] || continue
    fname=$(basename "${url%%\?*}")
    case "$fname" in
      *.hmod) ;;
      *) fname="${fname}.hmod" ;;
    esac
    if [ ! -f "horizon-mods/$fname" ]; then
      echo "==> Downloading mod $fname..."
      curl -fsSL -o "horizon-mods/$fname" "$url" || echo "Warning: Failed to download $url" >&2
    elif [ "${HORIZON_AUTO_UPDATE:-true}" = "true" ]; then
      curl -fsSL -z "horizon-mods/$fname" -o "horizon-mods/$fname.tmp" "$url" 2>/dev/null || true
      if [ -s "horizon-mods/$fname.tmp" ]; then
        mv "horizon-mods/$fname.tmp" "horizon-mods/$fname"
        echo "==> Updated mod $fname"
      else
        rm -f "horizon-mods/$fname.tmp"
      fi
    fi
  done
fi

# Auto-enable mods placed in horizon-mods/ unless explicitly set in horizon-mods.txt
extract_mod_id() {
  manifest=""
  if [ -d "$1" ] && [ -f "$1/horizon-mod.toml" ]; then
    manifest=$(cat "$1/horizon-mod.toml" 2>/dev/null || true)
  elif [ -f "$1" ]; then
    if command -v unzip >/dev/null 2>&1; then
      manifest=$(unzip -p "$1" horizon-mod.toml 2>/dev/null || true)
    elif command -v python3 >/dev/null 2>&1; then
      manifest=$(python3 -c 'import sys,zipfile; z=zipfile.ZipFile(sys.argv[1]); print(z.read("horizon-mod.toml").decode())' "$1" 2>/dev/null || true)
    fi
  fi
  [ -n "$manifest" ] || return 1
  printf '%s\n' "$manifest" | sed -n 's/^[[:space:]]*id[[:space:]]*=[[:space:]]*["'\'']\([a-z0-9_]*\)["'\''].*/\1/p' | head -n 1
}

if [ "${HORIZON_AUTO_ENABLE_MODS:-true}" = "true" ]; then
  for entry in horizon-mods/*; do
    [ -e "$entry" ] || continue
    case "$entry" in
      *.hmod) ;;
      *) [ -d "$entry" ] && [ -f "$entry/horizon-mod.toml" ] || continue ;;
    esac
    mod_id=$(extract_mod_id "$entry" || true)
    if [ -n "$mod_id" ] && ! grep -qE "^mod\.${mod_id}:(true|false)[[:space:]]*$" horizon-mods.txt; then
      echo "==> Enabling Horizon mod: $mod_id"
      printf 'mod.%s:true\n' "$mod_id" >> horizon-mods.txt
    fi
  done
fi

if [ ! -f server.toml ]; then
  ./horizon/horizon-server init --yes --port "${SERVER_PORT:-25565}" || exit 1
fi
sed -i "s/^port = .*/port = ${SERVER_PORT:-25565}/" server.toml
if grep -qE '^mod\.chunk_bots:true[[:space:]]*$' horizon-mods.txt 2>/dev/null; then
  if [ -f server.properties ]; then
    if grep -q '^pause-when-empty-seconds=' server.properties; then
      sed -i 's/^pause-when-empty-seconds=.*/pause-when-empty-seconds=0/' server.properties
    else
      printf '\npause-when-empty-seconds=0\n' >> server.properties
    fi
  else
    printf 'pause-when-empty-seconds=0\n' > server.properties
  fi
fi
exec ./horizon/horizon-server run
START
chmod +x "$DIR/horizon-start.sh"

echo "==> Installed Horizon ($TAG) successfully!"

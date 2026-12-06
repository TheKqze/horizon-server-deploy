#!/bin/sh
# Starts horizon-server in the server folder of a hosting panel (Pterodactyl / Calagopus).
# The program sits in ./horizon/, the prepared game files in ./resources/.
# The first start writes server.toml from the panel's HORIZON_* variables
# (horizon-server init: HORIZON_EULA, WORLD, SEED, WHITELIST, PLAYERS, OP, ONLINE);
# the port always follows the panel's allocation (SERVER_PORT).
cd "$(dirname "$0")" || exit 1

mkdir -p horizon-mods
[ -f horizon-mods.txt ] || printf '# Horizon mods (mod.<id>:true/false)\n' > horizon-mods.txt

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
exec ./horizon/horizon-server run

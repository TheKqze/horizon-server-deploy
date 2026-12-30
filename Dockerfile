# Horizon Server container image (official signed binaries from horizon-rust/horizon
# + automated resources download, performance env vars, and .hmod management).
#
# Build:
#   docker build -t horizon-server .
#   docker build --build-arg HORIZON_VERSION=nightly -t horizon-server .
#
# Run (or use docker compose up -d):
#   docker run -d --name horizon -p 25565:25565 --stop-timeout 180 \
#     -v horizon-data:/data \
#     -e HORIZON_EULA=true \
#     horizon-server
FROM debian:bookworm-slim

ARG HORIZON_VERSION=nightly

RUN apt-get update -qq \
    && apt-get install -y --no-install-recommends ca-certificates curl openssl tar gzip unzip \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --system --home-dir /data --shell /usr/sbin/nologin horizon \
    && mkdir -p /data /opt/horizon \
    && chown horizon:horizon /data

# Install official signed Horizon server binaries (Ed25519 + SHA-256 verified)
RUN set -eu; \
    TMP=$(mktemp -d); \
    trap 'rm -rf "$TMP"' EXIT; \
    INSTALLERS="https://dl.playhorizon.dev/install/install.sh https://raw.githubusercontent.com/horizon-rust/horizon/main/packaging/server/install.sh"; \
    GOT=; \
    for INSTALLER in $INSTALLERS; do \
      curl -fsSL --proto =https -o "$TMP/install.sh" "$INSTALLER" && { GOT=1; break; }; \
    done; \
    [ -n "$GOT" ] || { echo "Failed to download official Horizon installer" >&2; exit 1; }; \
    sh "$TMP/install.sh" --version "$HORIZON_VERSION" --dir "$TMP/inst" --bin "$TMP/bin"; \
    RELEASE=$(cd -P "$TMP/inst/current" && pwd); \
    rm -rf "$RELEASE/.local"; \
    cp -a "$RELEASE/." /opt/horizon/; \
    chmod +x /opt/horizon/horizon-server /opt/horizon/horizon-engine /opt/horizon/horizon-client 2>/dev/null || true

COPY horizon-start.sh /opt/horizon/horizon-start.sh
RUN chmod +x /opt/horizon/horizon-start.sh

RUN cat > /opt/horizon/docker-entrypoint.sh <<'EOF'
#!/bin/sh
set -eu

cd /data

# Link preinstalled binaries so horizon-start.sh finds ./horizon/horizon-server
ln -sfn /opt/horizon /data/horizon

# Optionally download prepared Minecraft resources if not mounted/present
mkdir -p /data/resources
if [ "${HORIZON_AUTO_DOWNLOAD_RESOURCES:-true}" = "true" ]; then
  if [ ! -f /data/resources/registries.json ] || [ ! -f /data/resources/horizon-data.bin ]; then
    REPO="${HORIZON_DEPLOY_REPO:-TheKqze/horizon-server-deploy}"
    RES_TAG="${HORIZON_RESOURCES_TAG:-nightly}"
    MC_VERSION="${HORIZON_MC_VERSION:-26.4.1}"
    RES_URL="https://github.com/$REPO/releases/download/$RES_TAG/horizon-resources-${MC_VERSION}.tar.gz"
    echo "==> Downloading prepared Minecraft $MC_VERSION resources from $REPO@$RES_TAG..."
    if ! curl -fL --progress-bar "$RES_URL" | tar -xz -C /data/resources; then
      echo "Warning: Could not download resources automatically. Mount prepared $MC_VERSION files to /data/resources." >&2
    fi
  fi
fi

# Refresh horizon-start.sh inside /data so `dirname "$0"` resolves to /data
cp /opt/horizon/horizon-start.sh /data/horizon-start.sh
chmod +x /data/horizon-start.sh
exec /data/horizon-start.sh
EOF
RUN chmod +x /opt/horizon/docker-entrypoint.sh

ENV PATH=/opt/horizon:$PATH \
    HORIZON_NO_AUDIO=1 \
    SERVER_PORT=25565

WORKDIR /data
VOLUME /data
EXPOSE 25565
USER horizon
STOPSIGNAL SIGTERM

CMD ["/opt/horizon/docker-entrypoint.sh"]

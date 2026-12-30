# Horizon Server Deploy (`Minecraft 26.3` in Rust)

Repositorio todo-en-uno para desplegar y administrar servidores de **[Horizon](https://github.com/horizon-rust/horizon)** (motor nativo de Minecraft Java Edition `26.3` en Rust) tanto en **Pterodactyl / Calagopus Wings** como en cualquier servidor Linux `x86_64`.

## ¿Por qué existe este repositorio?

El Egg oficial de [`horizon-rust/horizon`](https://github.com/horizon-rust/horizon/blob/main/packaging/server/pterodactyl-egg.json) instala los binarios oficiales firmados, pero requiere subir manualmente ~210 MB de archivos preparados de Minecraft `26.3` (`resources/`), no automatiza la activación/descarga de mods `.hmod` y no expone las variables de ajuste de rendimiento en el panel.

Este repositorio combina lo mejor de ambos mundos:
1. **Binarios oficiales firmados (`horizon-rust/horizon`):** [`install.sh`](./install.sh) usa por defecto el instalador oficial (`dl.playhorizon.dev/install/install.sh`) que verifica la lista de releases con firma **Ed25519 (OpenSSL 3) + SHA-256** e instala `horizon-server` + `horizon-engine` (sin ALSA ni `udev`).
   *(Opcionalmente, si defines `HORIZON_BINARY_SOURCE=deploy`, puede descargar binarios propios desde los Releases de este repositorio.)*
2. **Recursos preparados (`horizon-resources-26.3.tar.gz`):** Descargados automáticamente desde **GitHub Releases (`tag: nightly`)** de este repositorio y extraídos en `./resources/` si aún no existen (`registries.json`, `commands.json`, `horizon-data.bin`, `worldgen/`, etc.).
3. **Automatización de mods y rendimiento (`horizon-start.sh` + Egg):** Descarga y activa mods `.hmod` automáticamente al arrancar, y expone las nuevas opciones de rendimiento (`low_memory`, `parallel_tick`, `DAB`) y generación de mundo (`HORIZON_LEVEL_TYPE`, `HORIZON_GENERATOR_SETTINGS`).

---

## 1. Instalación en 1 comando (Pterodactyl / Calagopus / Linux standalone)

Para instalar o actualizar un servidor en cualquier carpeta (por defecto `/mnt/server`, o definiendo `HORIZON_INSTALL_DIR`):

```bash
HORIZON_INSTALL_DIR=/ruta/al/servidor \
  curl -fsSL https://raw.githubusercontent.com/TheKqze/horizon-server-deploy/main/install.sh | bash
```

Luego inicia el servidor:

```bash
cd /ruta/al/servidor
HORIZON_EULA=true SERVER_PORT=25565 sh ./horizon-start.sh
```

---

## 2. Uso en Pterodactyl / Calagopus Panel

1. Importa [`pterodactyl-egg.json`](./pterodactyl-egg.json) en **Nests -> Import Egg** (o actualiza el script de instalación del Egg existente con el contenido de [`install.sh`](./install.sh)).
2. Imagen Docker: `ghcr.io/ptero-eggs/yolks:debian`
3. Startup Command: `sh ./horizon-start.sh`
4. Al crear o reinstalar cualquier servidor con este Egg:
   - Valida `HORIZON_VERSION` e instala los binarios oficiales firmados de `horizon-rust/horizon` en `./horizon/` (instalando `openssl` si falta en el contenedor instalador).
   - Descarga automáticamente `horizon-resources-${HORIZON_MC_VERSION}.tar.gz` (por defecto `26.3`) en `./resources/` (si aún no existen).
   - Genera `./horizon-start.sh` y configura `server.toml` en el primer arranque.
   - Si `HORIZON_AUTO_UPDATE=true` (activado por defecto cuando `HORIZON_VERSION=nightly`), en cada reinicio comprueba `dl.playhorizon.dev` y actualiza `./horizon/` automáticamente cuando sale una nueva Nightly firmada.

---

## 3. Uso con Docker / Docker Compose

Si prefieres correr Horizon fuera de Pterodactyl/Calagopus, usa [`Dockerfile`](./Dockerfile) y [`docker-compose.yml`](./docker-compose.yml):

```bash
docker compose up -d --build
```

- Construye una imagen ligera `debian:bookworm-slim` con usuario no-root (`horizon`), `HORIZON_NO_AUDIO=1` y binarios oficiales firmados de `horizon-rust/horizon`.
- Al arrancar, descarga automáticamente `resources/` (o puedes montar tu propia carpeta `26.3` en `/data/resources:ro`), aplica las variables de rendimiento y descarga/activa mods automáticamente.
- Incluye `stop_grace_period: 180s` (`SIGTERM`) para que `horizon-server` guarde el mundo limpiamente al detener el contenedor.
- Administración: `docker exec horizon-server horizon-server status|logs|backup|cmd ...`.

---

## 4. Opciones de rendimiento y servidor (`server.toml` / Panel)

Las siguientes opciones de `horizon-rust/horizon` ya están expuestas como variables en [`pterodactyl-egg.json`](./pterodactyl-egg.json) y soportadas por [`horizon-start.sh`](./horizon-start.sh):

| Variable (Panel / Env) | Equivalente en `server.toml` | Descripción |
|---|---|---|
| `HORIZON_AUTO_UPDATE` | `horizon-start.sh` | Si es `true` (por defecto) y `HORIZON_VERSION=nightly`, verifica `dl.playhorizon.dev` en cada arranque y actualiza `./horizon/` automáticamente. |
| `HORIZON_MC_VERSION` | `install.sh` / `pack-resources.sh` | Versión de los recursos preparados de Minecraft (`26.3` por defecto, o `26.4.1` cuando uses recursos de `26.4.1`). |
| `HORIZON_LOW_MEMORY=true` | `[engine] low_memory = true` | Activa `MIMALLOC_ALLOW_THP=0` para desactivar *transparent huge pages* y ahorrar ~60–190 MB de RAM en contenedores/VPS pequeños. |
| `HORIZON_PARALLEL_TICK=true` | `[engine] parallel_tick = true` | Paraleliza fases del tick (incluido *natural mob spawning*) hasta en 8 hilos auxiliares. |
| `HORIZON_DAB=true` | `[entities] dab = true` | Activa **Dynamic Activation of Brain** (estilo Pufferfish) para reducir la frecuencia de IA en mobs lejanos. Ajustable con `HORIZON_DAB_START_DISTANCE` (12), `HORIZON_DAB_MAX_TICK_FREQ` (20) y `HORIZON_DAB_ACTIVATION_DIST_MOD` (8). |
| `HORIZON_LEVEL_TYPE` | `level-type` | Tipo de mundo en el primer arranque (ej. `minecraft:normal`, `minecraft:flat`, `minecraft:large_biomes`). |
| `HORIZON_GENERATOR_SETTINGS` | `generator-settings` | JSON de configuración del generador de mundo en el primer arranque. |

Otras capacidades nativas de `horizon-server` configurables en `server.toml` (ver [docs/hosting.md](https://github.com/horizon-rust/horizon/blob/main/docs/hosting.md)):
- **`accept_older_clients` / `max_view_distance`:** soporte de clientes anteriores y distancias de visión extendidas.
- **Panel web, RCON, Query y protocolo de gestión:** administración integrada desde `horizon-server`.
- **Proxy Velocity y traspasos (`[transfer]`):** usa `online_mode = false` junto con `forwarding.secret` para proxies Velocity y transferencia sin cortes entre servidores.
- **Combate 1.8 (`[combat]`) y poda de chunks (`[prune_chunks]`):** disponibles directamente en `server.toml`.

---

## 5. Cómo instalar mods, plugins y datapacks

> **Nota importante:** Horizon está escrito desde cero en Rust (sin Java), por lo que **no soporta plugins `.jar` de Spigot/Paper/Bukkit ni mods de Fabric/NeoForge**. En su lugar utiliza su propio sistema de mods (`.hmod`) y datapacks vanilla.

### Content mods y mods WebAssembly (`.hmod`)
El servidor automatiza la activación y descarga de mods al iniciar (`horizon-start.sh`):

- **Opción A (Por ID del catálogo oficial `horizon-rust/horizon-mods`):**
  - Define la variable `HORIZON_CATALOG_MODS` (en Pterodactyl/Calagopus, Docker o terminal) con uno o varios IDs separados por comas o espacios, por ejemplo `HORIZON_CATALOG_MODS=clumps,server_flags` (o fijando versión: `clumps@26.3.2`).
  - Al iniciar, `horizon-start.sh` consulta el catálogo oficial, descarga el `.hmod`, verifica su **SHA-256** y lo activa automáticamente en `horizon-mods.txt`.
- **Opción B (Arrastrar y soltar):**
  1. Sube el archivo `.hmod` (o la carpeta con `horizon-mod.toml`) a la carpeta `horizon-mods/` en la raíz del servidor.
  2. Reinicia el servidor. `horizon-start.sh` leerá el `id` desde `horizon-mod.toml` y lo activará automáticamente en `horizon-mods.txt` (`mod.<id>:true`).
  *(Si quieres desactivar un mod sin borrarlo, cambia su línea a `mod.<id>:false` en `horizon-mods.txt` o define `HORIZON_AUTO_ENABLE_MODS=false`.)*
- **Opción C (Descarga automática por URL / Panel):**
  - Define la variable `HORIZON_MOD_URLS` con una o varias URLs directas a archivos `.hmod` separadas por comas o espacios. Al arrancar, el servidor los descargará en `horizon-mods/` y los activará automáticamente.

### Mods nativos en Rust
Los mods nativos requieren compilar un `horizon-engine` personalizado para Linux `x86_64` mediante `horizon-launcher native-build`:
```bash
horizon-launcher native-build /ruta/a/mods --server-output /ruta/export --version <TAG> --trust-native-code
```
Después apunta `engine.path` en `server.toml` (o con `horizon-server config set engine.path=/ruta/export/horizon-engine`) al binario exportado y reinicia.

### Datapacks vanilla
Funcionan igual que en un servidor estándar de Minecraft: colócalos dentro de `<nombre_del_mundo>/datapacks/` y reinicia o ejecuta `/reload`.

### ¿Dónde conseguir mods compatibles y documentación oficial?
- **Catálogo oficial de mods:** [playhorizon.dev/mods](https://playhorizon.dev/mods) y [horizon-rust/horizon-mods](https://github.com/horizon-rust/horizon-mods) (o desde el **Horizon Launcher**).
- **Plantilla oficial de mods:** [horizon-rust/horizon-mod-template](https://github.com/horizon-rust/horizon-mod-template).
- **Documentación oficial:** [Host a server (`docs/hosting.md`)](https://github.com/horizon-rust/horizon/blob/main/docs/hosting.md), [Horizon Server](https://github.com/horizon-rust/horizon-server), [Installing and using mods](https://github.com/horizon-rust/horizon/blob/main/docs/modding/src/start/installing.md) y [Standalone server export](https://github.com/horizon-rust/horizon/blob/main/docs/modding/src/how-to/native-mods/12-standalone-server-export.md).

---

## 6. Cómo recompilar o actualizar los paquetes manualmente

### Auto-actualización en GitHub (SDK y `skin_restorer.hmod`)
El workflow [`.github/workflows/auto-update-horizon.yml`](./.github/workflows/auto-update-horizon.yml) se ejecuta cada 6 horas (y manualmente con `workflow_dispatch`):
1. Consulta el último Nightly firmado en `dl.playhorizon.dev/dist/releases.json`.
2. Si el commit cambió, actualiza automáticamente `mods/skin-restorer/Cargo.toml`, recompila `skin_restorer.hmod`, hace commit/push a `main` y lo sube al Release `nightly`.

### Compilar binarios desde el código fuente (`horizon-rust/horizon`)
Solo necesario si deseas construir un binario personalizado o usar `HORIZON_BINARY_SOURCE=deploy`. Usa un contenedor temporal `rust:bookworm` para no ensuciar el sistema host:

```bash
chmod +x build.sh
./build.sh
```
Genera `dist/horizon-server-linux-x86_64.tar.gz`.

### Empaquetar los recursos de Minecraft `26.3`
Empaqueta los archivos generados por `horizon-prepare` / Horizon Launcher (`~/.local/share/horizon-launcher/server-runtime/game-files/horizon-client/26.3`):

```bash
chmod +x pack-resources.sh
./pack-resources.sh
```
Genera `dist/horizon-resources-26.3.tar.gz`.

---

## Estructura del repositorio

| Archivo | Descripción |
|---|---|
| [`install.sh`](./install.sh) | Script de instalación automática: descarga binarios oficiales firmados de `horizon-rust/horizon`, recursos `26.3` y genera `horizon-start.sh`. |
| [`horizon-start.sh`](./horizon-start.sh) | Script de inicio: aplica variables de rendimiento/audio, descarga y activa mods `.hmod`, inicializa `server.toml`, sincroniza `SERVER_PORT` y ejecuta `horizon-server run`. |
| [`pterodactyl-egg.json`](./pterodactyl-egg.json) | Egg listo para importar en Pterodactyl / Calagopus Panel con todas las variables de configuración, rendimiento y mods. |
| [`Dockerfile`](./Dockerfile) / [`docker-compose.yml`](./docker-compose.yml) | Contenedor `debian:bookworm-slim` no-root con binarios oficiales firmados, descarga opcional de `resources/` y auto-mods. |
| [`build.sh`](./build.sh) | Script opcional que clona `horizon-rust/horizon` y compila `horizon-server` + `horizon-engine` en Docker (`rust:bookworm`). |
| [`pack-resources.sh`](./pack-resources.sh) | Script para empaquetar la carpeta `26.3` preparada en `horizon-resources-26.3.tar.gz`. |

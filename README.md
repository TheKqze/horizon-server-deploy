# Horizon Server Deploy (`Minecraft 26.3` in Rust)

Repositorio todo-en-uno para compilar, empaquetar y desplegar servidores de **Horizon** (motor nativo de Minecraft Java Edition `26.3` en Rust) tanto en **Pterodactyl / Calagopus Wings** como en cualquier servidor Linux `x86_64`.

## ¿Por qué existe este repositorio?

El Egg original de `rdbtCVS/horizon` intenta descargar un release precompilado `nightly` desde GitHub que devuelve `404 Not Found` (ya que el repositorio upstream solo publica el código fuente) y además requiere subir manualmente ~210 MB de archivos preparados de Minecraft 26.3 (`resources/`).

Este repositorio soluciona ambos problemas publicando en **GitHub Releases (`tag: nightly`)**:
1. **`horizon-server-linux-x86_64.tar.gz`**: Binarios precompilados en Debian Bookworm (`rust:bookworm`):
   - `horizon-server`: Supervisor CLI, panel web, backups y configuración (`server.toml`).
   - `horizon-engine` (con symlink `horizon-client -> horizon-engine`): Motor dedicado compilado con `--no-default-features` para correr en contenedores sin requerir librerías de audio (ALSA) ni `udev`.
2. **`horizon-resources-26.3.tar.gz`**: Los archivos preparados de Minecraft Java Edition `26.3` (`registries.json`, `commands.json`, `horizon-data.bin`, `worldgen/`, etc.) listos para extraerse en `./resources/`.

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
   - Descarga automáticamente `horizon-server-linux-x86_64.tar.gz` en `./horizon/`.
   - Descarga automáticamente `horizon-resources-26.3.tar.gz` en `./resources/` (si aún no existen).
   - Genera `./horizon-start.sh` y configura `server.toml` en el primer arranque.

---

## 3. Cómo instalar mods, plugins y datapacks

> **Nota importante:** Horizon está escrito desde cero en Rust (sin Java), por lo que **no soporta plugins `.jar` de Spigot/Paper/Bukkit ni mods de Fabric/NeoForge**. En su lugar utiliza su propio sistema de mods (`.hmod`) y datapacks vanilla.

### Content mods y mods WebAssembly (`.hmod`)
Ahora el servidor automatiza la activación y descarga de mods al iniciar (`horizon-start.sh`):

- **Opción A (Arrastrar y soltar):**
  1. Sube el archivo `.hmod` (o la carpeta con `horizon-mod.toml`) a la carpeta `horizon-mods/` en la raíz del servidor.
  2. Reinicia el servidor. `horizon-start.sh` leerá el `id` desde `horizon-mod.toml` y lo activará automáticamente en `horizon-mods.txt` (`mod.<id>:true`).
  *(Si quieres desactivar un mod sin borrarlo, cambia su línea a `mod.<id>:false` en `horizon-mods.txt` o define `HORIZON_AUTO_ENABLE_MODS=false`.)*
- **Opción B (Descarga automática por URL / Panel):**
  - Define la variable `HORIZON_MOD_URLS` (en Pterodactyl/Calagopus o en tu terminal) con una o varias URLs directas a archivos `.hmod` separadas por comas o espacios. Al arrancar, el servidor los descargará en `horizon-mods/` y los activará automáticamente.

### Mods nativos en Rust
Los mods nativos no se pueden arrastrar y soltar en el contenedor precompilado; requieren compilar un `horizon-engine` personalizado para Linux `x86_64` mediante `horizon-launcher native-build`:
```bash
horizon-launcher native-build /ruta/a/mods --server-output /ruta/export --version <TAG> --trust-native-code
```
Después apunta `engine.path` en `server.toml` (o con `horizon-server config set engine.path=/ruta/export/horizon-engine`) al binario exportado y reinicia.

### Datapacks vanilla
Funcionan igual que en un servidor estándar de Minecraft: colócalos dentro de `<nombre_del_mundo>/datapacks/` y reinicia o ejecuta `/reload`.

### ¿Dónde conseguir mods compatibles?
- **Catálogo oficial de Horizon:** [playhorizon.dev/mods](https://playhorizon.dev/mods) o desde el **Horizon Launcher** (pestaña *Mods*).
- **Documentación oficial:** [Installing and using mods](https://github.com/rdbtCVS/horizon/blob/main/docs/modding/src/start/installing.md) y [Standalone server export](https://github.com/rdbtCVS/horizon/blob/main/docs/modding/src/how-to/native-mods/12-standalone-server-export.md).
- **Proxy Velocity (opcional):** Si necesitas plugins tipo lobby, autenticación o chat global en Java, puedes colocar un proxy **Velocity** delante de Horizon usando `online_mode = false` en `server.toml` y `forwarding.secret`.

---

## 4. Cómo recompilar o actualizar los paquetes

### Compilar binarios desde el código fuente (`rdbtCVS/horizon`)
Usa un contenedor temporal `rust:bookworm` para no ensuciar el sistema host:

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
| [`install.sh`](./install.sh) | Script de instalación automática (usado por el Egg de Pterodactyl/Calagopus o en terminal). |
| [`horizon-start.sh`](./horizon-start.sh) | Script de inicio que inicializa `server.toml`, sincroniza `SERVER_PORT` y ejecuta `horizon-server run`. |
| [`pterodactyl-egg.json`](./pterodactyl-egg.json) | Egg listo para importar en Pterodactyl / Calagopus Panel. |
| [`build.sh`](./build.sh) | Script que clona `rdbtCVS/horizon` y compila `horizon-server` + `horizon-engine` en Docker (`rust:bookworm`). |
| [`pack-resources.sh`](./pack-resources.sh) | Script para empaquetar la carpeta `26.3` preparada en `horizon-resources-26.3.tar.gz`. |

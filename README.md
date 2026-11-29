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

## 3. Cómo recompilar o actualizar los paquetes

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

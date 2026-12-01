#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PKG_ID="com.dbulia.yandexmusic"
TARGET_DIR="${HOME}/.local/share/plasma/plasmoids/${PKG_ID}"

if [ -L "${TARGET_DIR}" ]; then
    echo "Symlink detected at ${TARGET_DIR} -> $(readlink -f "${TARGET_DIR}"). Skipping kpackagetool6 to protect source files."
elif [ -d "${TARGET_DIR}" ]; then
    kpackagetool6 --type Plasma/Applet --upgrade "${ROOT_DIR}"
else
    ln -s "${ROOT_DIR}" "${TARGET_DIR}"
    echo "Linked ${TARGET_DIR} -> ${ROOT_DIR}"
fi

if command -v qdbus6 >/dev/null 2>&1; then
    qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.reloadConfig || true
elif command -v qdbus >/dev/null 2>&1; then
    qdbus org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.reloadConfig || true
fi

echo "Done."

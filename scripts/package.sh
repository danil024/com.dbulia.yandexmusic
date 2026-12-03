#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PKG_ID="com.dbulia.yandexmusic"
VERSION="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["KPlugin"]["Version"])' "${ROOT_DIR}/metadata.json")"
OUT_DIR="${ROOT_DIR}/dist"
OUT_FILE="${OUT_DIR}/${PKG_ID}-${VERSION}.plasmoid"

mkdir -p "${OUT_DIR}"
rm -f "${OUT_FILE}"
cd "${ROOT_DIR}"
zip -qr "${OUT_FILE}" metadata.json contents \
    -x '*__pycache__*' \
    -x '*.pyc' \
    -x '*.pyo'

echo "${OUT_FILE}"

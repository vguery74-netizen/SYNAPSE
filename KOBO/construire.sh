#!/bin/sh
# Produit « synapse-kobo » : Kobo Manager et son Python en un seul fichier, pour n'avoir rien à installer.
# Les outils de fabrication sont figés par leur empreinte (outils.txt).
set -eu
cd "$(dirname "$0")"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
python3 -m venv "$TMP/venv"
"$TMP/venv/bin/pip" install -q --disable-pip-version-check --require-hashes --only-binary :all: -r outils.txt
"$TMP/venv/bin/pyinstaller" --onefile --console --noconfirm --log-level WARN --name synapse-kobo \
  --add-data "$PWD/web:web" --distpath "$TMP/dist" --workpath "$TMP/work" --specpath "$TMP" service.py
mkdir -p ../SYNAPSE/src-tauri/binaries
cp "$TMP/dist/synapse-kobo" "../SYNAPSE/src-tauri/binaries/synapse-kobo-${1:-aarch64-apple-darwin}"

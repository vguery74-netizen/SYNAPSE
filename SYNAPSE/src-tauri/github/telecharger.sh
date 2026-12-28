#!/bin/sh
# Récupère l'outil officiel de GitHub (licence MIT), livré dans SYNAPSE pour les mises à jour.
# Il n'est accepté que s'il a l'empreinte attendue et porte la signature de GitHub.
set -eu
VERSION=2.95.0
EMPREINTE=3677f9c27965825f9c7d50395473c134edaea4b484373ef6b25de653570a0489
cd "$(dirname "$0")/../binaries" 2>/dev/null || { mkdir -p "$(dirname "$0")/../binaries"; cd "$(dirname "$0")/../binaries"; }
[ "$(cat gh.version 2>/dev/null || true)" = "$VERSION" ] && exit 0
NOM="gh_${VERSION}_macOS_arm64"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
curl -fsSL --retry 3 "https://github.com/cli/cli/releases/download/v${VERSION}/${NOM}.zip" -o "$TMP/gh.zip"
echo "$EMPREINTE  $TMP/gh.zip" | shasum -a 256 -c -
ditto -x -k "$TMP/gh.zip" "$TMP"
codesign -dv "$TMP/$NOM/bin/gh" 2>&1 | grep TeamIdentifier
codesign --verify --strict -R='anchor apple generic and certificate leaf[subject.OU] = "VEKTX9H2N7"' "$TMP/$NOM/bin/gh"
cp "$TMP/$NOM/bin/gh" gh-aarch64-apple-darwin
cp "$TMP/$NOM/LICENSE" gh-LICENSE.txt
echo "$VERSION" > gh.version

#!/bin/bash
# Signe une app : signer.sh App.app [droits.plist]
# Avec le certificat personnel (SIGNATURE_P12 et SIGNATURE_MDP, secrets du dépôt) : macOS reconnaît l'app d'une version à l'autre.
# Sans certificat : signature locale, comme avant.
set -euo pipefail
APP="$1"; shift
OPTIONS=(--force --deep)
[ $# -gt 0 ] && OPTIONS=(--force --options runtime --entitlements "$1")
if [ -z "${SIGNATURE_P12:-}" ]; then codesign "${OPTIONS[@]}" --sign - "$APP"; echo "Signature locale"; exit 0; fi
D="$(mktemp -d)"; T="$D/signature.keychain-db"; MDP="$(openssl rand -hex 16)"
avant="$(security list-keychains -d user | tr -d '"')"
fin() { security list-keychains -d user -s $avant; security delete-keychain "$T" 2>/dev/null || true; rm -f "$D/c.p12"; }
trap fin EXIT
(umask 077; printf %s "$SIGNATURE_P12" | openssl base64 -d -A > "$D/c.p12")
security create-keychain -p "$MDP" "$T"; security unlock-keychain -p "$MDP" "$T"
security import "$D/c.p12" -k "$T" -f pkcs12 -P "${SIGNATURE_MDP:-}" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$MDP" "$T" >/dev/null
security list-keychains -d user -s "$T" $avant
ID="$(security find-identity "$T" | grep -oE '[0-9A-F]{40}' | head -1)"
codesign "${OPTIONS[@]}" --sign "$ID" --keychain "$T" "$APP"
codesign -d -r- "$APP" 2>&1 | grep -q "certificate leaf"
echo "Signature avec le certificat personnel"

#!/bin/bash
# Ouvre PRISM sur un Mac de test avec des données fictives, puis une version suivante : les données doivent être retrouvées.
# Ne pas lancer sur un Mac qui contient de vraies données : le script s'arrête s'il en trouve.
set -u
APP="$1"
ICI="$(cd "$(dirname "$0")" && pwd)"
D="$HOME/Library/Containers/MyFrBudget.PRISM/Data/Library/Application Support/PRISM"
[ -e "$D/prism.json" ] && { echo "Des données existent déjà : arrêt."; exit 1; }
vue() { screencapture -x "/tmp/$1.png" || true; sips -s format jpeg -s formatOptions 45 -Z 1000 "/tmp/$1.png" --out "/tmp/$1.jpg" >/dev/null || true
        base64 -i "/tmp/$1.jpg" | tr -d '\n' | fold -w 900 | sed "s/^/$2 /" || true; }
ferme() { pkill -x PRISM; sleep 3; pkill -9 -x PRISM; sleep 1; }

echo "1. Premier démarrage"
open "$APP"; sleep 10
pgrep -x PRISM >/dev/null || { echo "PRISM ne démarre pas"; exit 1; }
[ -d "$D" ] || { echo "Le dossier de données n'est pas à l'endroit habituel"; exit 1; }
ferme
cp "$ICI/donnees-fictives.json" "$D/donnees.json"

echo "2. Lecture des données fictives"
open "$APP"; sleep 12
vue prism1 VUEUN
[ -s "$D/prism.json" ] || { echo "PRISM n'a pas lu les données"; exit 1; }
ferme
SOMME="$(shasum "$D/prism.json")"

echo "3. Version suivante, autre signature"
rm -rf "$D/Sauvegardes"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion 99999" "$APP/Contents/Info.plist"
codesign -d --entitlements /tmp/droits.plist --xml "$APP" 2>/dev/null
codesign --force --sign - --options runtime --entitlements /tmp/droits.plist "$APP"
open "$APP"; sleep 15
vue prism2 VUEDEUX
ls "$D/Sauvegardes" 2>/dev/null && echo "SUITE : données relues sans question" || echo "SUITE : macOS attend un accord, ou données non relues"
ferme
[ "$(shasum "$D/prism.json")" = "$SOMME" ] && echo "SUITE : fichier intact" || { echo "SUITE : fichier modifié"; exit 1; }

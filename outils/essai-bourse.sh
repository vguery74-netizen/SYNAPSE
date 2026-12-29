#!/bin/bash
# Ouvre PRISM Bourse sur un Mac de test avec des données fictives, puis chaque rubrique : l'app doit rester ouverte partout.
# Ne pas lancer sur un Mac qui contient de vraies données : le script s'arrête s'il en trouve.
set -u
APP="$1"
ICI="$(cd "$(dirname "$0")" && pwd)"
D="$HOME/Library/Containers/MyFrBudget.BOURSE/Data/Library/Application Support/PRISM Bourse"
[ -e "$D/prism.json" ] && { echo "Des données existent déjà : arrêt."; exit 1; }
vue() { screencapture -x "/tmp/$1.png" || true; sips -s format jpeg -s formatOptions 40 -Z 1100 "/tmp/$1.png" --out "/tmp/$1.jpg" >/dev/null || true
        base64 -i "/tmp/$1.jpg" | tr -d '\n' | fold -w 900 | sed "s/^/VUE-$1 /" || true; }
ferme() { pkill -x "PRISM Bourse"; sleep 2; pkill -9 -x "PRISM Bourse"; sleep 1; }
vit() { pgrep -x "PRISM Bourse" >/dev/null || { echo "PRISM Bourse s'est fermée : $1"; ls -t ~/Library/Logs/DiagnosticReports 2>/dev/null | head -3
        head -c 6000 "$(ls -t ~/Library/Logs/DiagnosticReports/*.ips 2>/dev/null | head -1)" 2>/dev/null; exit 1; }; }

# Fait défiler la page au centre de l'écran.
cat > /tmp/defile.swift <<'FIN'
import CoreGraphics
import Foundation
let taille = CGDisplayBounds(CGMainDisplayID())
let centre = CGPoint(x: taille.width * 0.62, y: taille.height * 0.5)
CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: centre, mouseButton: .left)?.post(tap: .cghidEventTap)
usleep(300_000)
for _ in 0..<12 { CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -90, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap); usleep(40_000) }
FIN
swiftc -o /tmp/defile /tmp/defile.swift 2>/dev/null
defile() { /tmp/defile || true; }

echo "1. Premier démarrage, sans données"
open "$APP"; sleep 10; vit "premier démarrage"
[ -d "$D" ] || { echo "Le dossier de données n'est pas à l'endroit habituel"; exit 1; }
vue accueil; ferme
cp "$ICI/bourse-fictive.json" "$D/donnees.json"

echo "2. Lecture des données fictives et relevé réel des cours"
open "$APP" --args -bourse.section summary; sleep 75; vit "relevé des cours"
[ -s "$D/prism.json" ] || { echo "Données non lues"; exit 1; }
/usr/bin/python3 -I - "$D/prism.json" <<'FIN'
import json, sys
s = json.load(open(sys.argv[1]))["otherSheets"]
for n in ("InvHistory", "InvQuotes", "InvBars", "InvInfo", "InvDividends", "InvSplits"): print("SUITE :", n, len(s.get(n, {}).get("rows", s.get(n, {}).get("records", []))))
FIN
for r in summary portfolio performance allocation dividends gains markets alerts plans reinforce importer accounts; do
  ferme; open "$APP" --args -bourse.section $r; sleep 7; vit "$r"; vue $r
  case $r in summary|performance|allocation|dividends|markets) defile; sleep 2; vit "$r, plus bas"; vue $r-bas;; esac
  echo "SUITE : $r ouverte"
done
ferme

#!/bin/bash
# Double-cliquez sur ce fichier pour lancer Kobo Manager.
cd "$(dirname "$0")" || exit 1
if ! /usr/bin/env python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 7) else 1)' 2>/dev/null; then
  echo "Python 3 est nécessaire. macOS va proposer d'installer les « outils de ligne de commande » d'Apple."
  echo "Acceptez, attendez la fin de l'installation, puis relancez Kobo Manager."
  xcode-select --install 2>/dev/null
  read -n 1 -s -r -p "Appuyez sur une touche pour fermer."
  exit 1
fi
exec /usr/bin/env python3 kobo_manager.py "$@"

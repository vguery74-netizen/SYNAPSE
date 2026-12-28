"""Kobo Manager dans SYNAPSE : le même serveur local, démarré et arrêté par l'app.

SYNAPSE lit le port sur la sortie standard, puis garde l'entrée standard ouverte. Quand elle se ferme
(fenêtre fermée, SYNAPSE quittée ou plantée), le service termine ce qui est en cours, puis s'arrête.
"""

import json
import os
import socketserver
import sys
import threading
from http.server import ThreadingHTTPServer

import kobo_manager


class Server(ThreadingHTTPServer):
    daemon_threads = False   # à la fermeture, on attend la fin d'une écriture en cours

    def server_bind(self):
        # HTTPServer cherche ici le nom réseau du Mac, ce qui peut prendre vingt secondes pour rien.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]


def main():
    kobo_manager.Handler.timeout = 20   # une connexion muette ne retient pas l'arrêt
    server = None
    for port in range(8765, 8785):
        try:
            server = Server(("127.0.0.1", port), kobo_manager.Handler)
            break
        except OSError:
            continue
    if not server:
        print(json.dumps({"error": "Aucun port libre pour Kobo Manager."}), flush=True)
        return
    print(json.dumps({"port": server.server_address[1]}), flush=True)

    def until_host_leaves():
        try:
            while sys.stdin.buffer.read(1024):
                pass
        finally:
            server.shutdown()

    threading.Thread(target=until_host_leaves, daemon=True).start()
    server.serve_forever()
    server.server_close()
    sys.stdout.flush()
    os._exit(0)   # sans attendre une recherche en ligne, qui n'écrit rien sur la liseuse


if __name__ == "__main__":
    main()

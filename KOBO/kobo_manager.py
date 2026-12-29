#!/usr/bin/env python3
"""Kobo Manager — gérer sa Kobo depuis le Mac.

Lance un petit serveur local (accessible uniquement depuis ce Mac) et ouvre
l'interface dans le navigateur. Aucune dépendance à installer.

Usage : python3 kobo_manager.py [--port 8765] [--no-browser] [--kobo /Volumes/KOBOeReader]
"""

import argparse
import json
import mimetypes
import os
import secrets
import sys
import tempfile
import threading
import traceback
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import epubtools  # noqa: E402
import kobo  # noqa: E402
import online  # noqa: E402

SUGGESTIONS = online.SuggestionJob()
STATIC = {"app.css": "text/css; charset=utf-8", "app.js": "text/javascript; charset=utf-8", "outfit.woff2": "font/woff2"}

TOKEN = secrets.token_urlsafe(24)
STATE = {"device": None, "port": 8765}
_device_lock = threading.Lock()
_cover_cache = {}
_COVER_CACHE_MAX = 400


def current_device():
    """Renvoie la Kobo active (en change si elle a été débranchée ou si une autre est branchée)."""
    with _device_lock:
        found = kobo.find_devices()
        dev = STATE["device"]
        if dev and dev.root in found and os.path.exists(dev.db_path):
            return dev
        if found:
            dev = STATE["device"] = kobo.KoboDevice(found[0])
            try:
                dev.compat(refresh=True)
                fixed, given_up = dev.reconcile()
                msgs = []
                if fixed:
                    msgs.append("%d livre(s) remis dans leurs collections : la Kobo les avait perdues à l'import." % fixed)
                if given_up:
                    msgs.append("La Kobo retire les collections de %d livre(s) malgré deux corrections. "
                                "Rangez-les directement sur la liseuse." % given_up)
                dev.notice = " ".join(msgs)
            except Exception:
                traceback.print_exc()
        else:
            STATE["device"] = None
        return STATE["device"]


class Handler(BaseHTTPRequestHandler):
    server_version = "KoboManager/1.0"

    def log_message(self, fmt, *args):  # journal discret
        if os.environ.get("KOBO_DEBUG"):
            sys.stderr.write(fmt % args + "\n")

    # ---------------------------------------------------------------- sécurité
    # Le serveur n'écoute que sur 127.0.0.1. On vérifie en plus l'en-tête Host
    # (contre le « DNS rebinding ») et un jeton aléatoire sur chaque appel d'API
    # (une page web tierce ne peut pas l'envoyer : elle ne le connaît pas).

    def _host_ok(self):
        host = (self.headers.get("Host") or "").split(":")[0]
        return host in ("127.0.0.1", "localhost")

    def _token_ok(self):
        return secrets.compare_digest(self.headers.get("X-Token", ""), TOKEN)

    def _send(self, code, body, ctype="application/json; charset=utf-8", extra=None):
        if isinstance(body, (dict, list)):
            body = json.dumps(body, ensure_ascii=False).encode("utf-8")
        elif isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _error(self, code, msg):
        self._send(code, {"error": msg})

    def _json_body(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n > 5_000_000:
            raise ValueError("Requête trop grosse.")
        return json.loads(self.rfile.read(n) or b"{}")

    # ---------------------------------------------------------------- GET

    def do_GET(self):
        if not self._host_ok():
            return self._error(403, "Hôte refusé.")
        url = urlparse(self.path)
        if url.path in ("/", "/index.html"):
            with open(os.path.join(HERE, "web", "index.html"), encoding="utf-8") as f:
                html = f.read().replace("__TOKEN__", TOKEN)
            return self._send(200, html, "text/html; charset=utf-8",
                              {"Content-Security-Policy": "default-src 'self'; img-src 'self' data: blob:; "
                                                          "style-src 'self' 'unsafe-inline'; script-src 'self'; connect-src 'self'; "
                                                          "frame-ancestors 'none'"})
        if url.path.startswith("/static/"):
            name = url.path[len("/static/"):]
            if name not in STATIC:
                return self._error(404, "Introuvable.")
            with open(os.path.join(HERE, "web", name), "rb") as f:
                return self._send(200, f.read(), STATIC[name])
        if not url.path.startswith("/api/"):
            return self._error(404, "Introuvable.")
        if url.path == "/api/online/cover":
            return self._online_cover(parse_qs(url.query))
        if url.path == "/api/cover":
            return self._cover(parse_qs(url.query))
        if not self._token_ok():
            return self._error(403, "Jeton manquant.")
        if url.path == "/api/state":
            dev = current_device()
            if not dev:
                return self._send(200, {"device": None, "unmounted": kobo.find_unmounted(), "online": online.enabled()})
            try:
                lib = dev.library()
            except Exception as e:
                traceback.print_exc()
                return self._error(500, "Lecture de la Kobo impossible : %s" % e)
            notice, dev.notice = dev.notice, ""
            return self._send(200, {"device": dev.info(), "notice": notice, "online": online.enabled(), **lib})
        if url.path == "/api/online/meta":
            return self._online_meta(parse_qs(url.query))
        if url.path == "/api/suggestions":
            return self._suggestions(parse_qs(url.query))
        if url.path == "/api/backups":
            dev = current_device()
            return self._send(200, {"backups": dev.list_backups() if dev else []})
        return self._error(404, "Introuvable.")

    # ------------------------------------------------------------- en ligne

    def _book(self, dev, cid):
        for b in dev.library()["books"]:
            if b["id"] == cid:
                return b
        raise ValueError("Livre introuvable.")

    def _online_meta(self, q):
        dev = current_device()
        if not dev:
            return self._error(409, "Aucune Kobo branchée.")
        try:
            book = self._book(dev, (q.get("id") or [""])[0])
            return self._send(200, online.metadata_candidates(book))
        except online.OfflineError as e:
            return self._error(403, str(e))
        except ValueError as e:
            return self._error(400, str(e))
        except Exception as e:
            traceback.print_exc()
            return self._error(502, "Recherche en ligne impossible : %s" % e)

    def _online_cover(self, q):
        if not secrets.compare_digest((q.get("t") or [""])[0], TOKEN):
            return self._error(403, "Jeton manquant.")
        try:
            data = online.cover_bytes((q.get("i") or [""])[0], (q.get("s") or ["M"])[0])
        except online.OfflineError as e:
            return self._error(403, str(e))
        except Exception:
            return self._error(404, "Pas de couverture.")
        self._send(200, data, "image/jpeg", {"Cache-Control": "private, max-age=86400"})

    def _suggestions(self, q):
        dev = current_device()
        if not dev:
            return self._error(409, "Aucune Kobo branchée.")
        if not online.enabled():
            return self._send(200, {"status": "off", "items": []})
        basis = (q.get("basis") or ["library"])[0]
        value = (q.get("value") or [""])[0]
        books = dev.library()["books"]
        if basis == "collection":
            chosen = [b for b in books if value in b["collections"]]
            cols = [value]
        elif basis == "book":
            chosen = [b for b in books if b["id"] == value]
            cols = chosen[0]["collections"] if chosen else []
        else:
            chosen = books
            counts = {}
            for b in books:
                for c in b["collections"]:
                    counts[c] = counts.get(c, 0) + 1
            cols = sorted(counts, key=lambda c: -counts[c])
        if not chosen:
            return self._send(200, {"status": "ready", "items": []})
        dismissed = online.load_settings().get("dismissed", [])
        sig = "%s|%s|%d|%d" % (basis, value, len(books), len(dismissed))
        res = SUGGESTIONS.get(sig, lambda: online.suggestions(books, chosen, cols, dismissed))
        return self._send(200, {"status": res["status"], "items": res["items"], "error": res["error"]})

    def _cover(self, q):
        # Les images sont demandées par <img> (sans en-tête) : le jeton passe dans l'URL.
        if not secrets.compare_digest((q.get("t") or [""])[0], TOKEN):
            return self._error(403, "Jeton manquant.")
        dev = current_device()
        cid = (q.get("id") or [""])[0]
        path = dev.path_for(cid) if dev else None
        if not path or not os.path.isfile(path) or not path.lower().endswith(".epub"):
            return self._error(404, "Pas de couverture.")
        key = (path, os.path.getmtime(path))
        if key not in _cover_cache:
            data, ctype = epubtools.read_cover(path)
            if len(_cover_cache) > _COVER_CACHE_MAX:
                _cover_cache.clear()
            _cover_cache[key] = (data, ctype)
        data, ctype = _cover_cache[key]
        if not data:
            return self._error(404, "Pas de couverture.")
        self._send(200, data, ctype or "image/jpeg", {"Cache-Control": "private, max-age=3600"})

    # ---------------------------------------------------------------- POST

    def do_POST(self):
        if not self._host_ok():
            return self._error(403, "Hôte refusé.")
        if not self._token_ok():
            return self._error(403, "Jeton manquant.")
        url = urlparse(self.path)
        if url.path == "/api/mount":
            try:
                kobo.mount(self._json_body().get("id"))
                return self._send(200, {"ok": True})
            except ValueError as e:
                return self._error(400, str(e))
        dev = current_device()
        if not dev:
            return self._error(409, "Aucune Kobo branchée.")
        try:
            if url.path == "/api/upload":
                return self._upload(dev, parse_qs(url.query))
            if url.path == "/api/books/cover":
                return self._upload_cover(dev, parse_qs(url.query))
            body = self._json_body()
            if url.path == "/api/collections":
                return self._collections(dev, body)
            if url.path == "/api/books/delete":
                return self._send(200, dev.delete_books(body.get("ids") or []))
            if url.path == "/api/eject":
                res = dev.eject()
                if res.get("ok"):
                    STATE["device"] = None
                return self._send(200, res)
            if url.path == "/api/backup":
                return self._send(200, {"name": dev.full_backup(), "folder": dev.backup_dir()})
            if url.path == "/api/restore":
                dev.restore(body.get("name"))
                return self._send(200, {"ok": True})
            if url.path == "/api/override":
                c = dev.compat()
                if not c["can_override"]:
                    raise ValueError("Impossible de forcer l'écriture sur cette Kobo.")
                dev.full_backup()   # sauvegarde complète obligatoire avant de forcer
                dev.override = True
                return self._send(200, {"ok": True})
            if url.path == "/api/reveal":
                if sys.platform == "darwin":
                    import subprocess
                    subprocess.run(["open", dev.backup_dir()])
                return self._send(200, {"ok": True})
            if url.path == "/api/books/meta":
                fields = body.get("fields") or {}
                allowed = {"title", "authors", "series", "series_index", "description", "publisher", "year", "language", "isbn"}
                fields = {k: v for k, v in fields.items() if k in allowed}
                if "authors" in fields and isinstance(fields["authors"], str):
                    fields["authors"] = [a.strip() for a in fields["authors"].split("&")]
                for k in fields:
                    if k != "authors":
                        fields[k] = str(fields[k] or "")[:5000]
                cover = None
                if body.get("cover_online"):
                    cover = (online.cover_bytes(body["cover_online"], "L"), "image/jpeg")
                res = dev.update_metadata(body.get("id", ""), fields, cover)
                _cover_cache.clear()
                return self._send(200, res)
            if url.path == "/api/settings":
                st = online.load_settings()
                if "online" in body:
                    st["online"] = bool(body["online"])
                    SUGGESTIONS.clear()
                online.save_settings(st)
                return self._send(200, {"online": st["online"]})
            if url.path == "/api/suggestions/dismiss":
                st = online.load_settings()
                key = str(body.get("key", ""))[:300]
                if key and key not in st["dismissed"]:
                    st["dismissed"].append(key)
                    online.save_settings(st)
                return self._send(200, {"ok": True})
            if url.path == "/api/clean":
                return self._send(200, {"cleaned": dev.clean_apple_files()})
            return self._error(404, "Introuvable.")
        except ValueError as e:
            return self._error(400, str(e))
        except Exception as e:
            traceback.print_exc()
            return self._error(500, "Erreur : %s" % e)

    def _collections(self, dev, b):
        action = b.get("action")
        if action == "create":
            dev.create_collection(b.get("name"))
        elif action == "rename":
            dev.rename_collection(b.get("name"), b.get("new_name"))
        elif action == "delete":
            dev.delete_collection(b.get("name"))
        elif action in ("add", "remove"):
            dev.set_membership(b.get("name"), b.get("ids") or [], action == "add")
        else:
            raise ValueError("Action inconnue.")
        self._send(200, {"ok": True})

    def _upload_cover(self, dev, q):
        length = int(self.headers.get("Content-Length") or 0)
        if not 0 < length <= 15 * 1024 * 1024:
            raise ValueError("Image vide ou trop lourde (15 Mo au plus).")
        data = self.rfile.read(length)
        if len(data) != length:
            raise ValueError("Transfert interrompu : la couverture n'a pas changé.")
        if data[:3] == b"\xff\xd8\xff":
            mime = "image/jpeg"
        elif data[:8] == b"\x89PNG\r\n\x1a\n":
            mime = "image/png"
        elif data[:6] in (b"GIF87a", b"GIF89a"):
            mime = "image/gif"
        else:
            raise ValueError("Format d'image non reconnu (JPEG, PNG ou GIF).")
        res = dev.update_metadata((q.get("id") or [""])[0], {}, (data, mime))
        _cover_cache.clear()
        self._send(200, res)

    def _upload(self, dev, q):
        name = os.path.basename((q.get("name") or [""])[0])
        if not name:
            raise ValueError("Nom de fichier manquant.")
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0:
            raise ValueError("Fichier vide.")
        if length > 2 * 1024 ** 3:
            raise ValueError("Fichier trop gros.")
        free = dev.info()["free"]
        if free and length * 2 > free:
            raise ValueError("Plus assez de place sur la Kobo.")
        suffix = ".kepub.epub" if name.lower().endswith(".kepub.epub") else os.path.splitext(name)[1]
        fd, tmp = tempfile.mkstemp(suffix=suffix)
        try:
            with os.fdopen(fd, "wb") as f:
                remaining = length
                while remaining:
                    chunk = self.rfile.read(min(1 << 20, remaining))
                    if not chunk:
                        break
                    f.write(chunk)
                    remaining -= len(chunk)
            if remaining:  # fenêtre fermée pendant l'envoi : ne jamais copier un livre tronqué
                raise ValueError("Transfert interrompu : rien n'a été copié.")
            collections = [c for c in (q.get("collections") or [""])[0].split("\n") if c.strip()]
            res = dev.add_book(
                tmp, name,
                convert=(q.get("convert") or ["1"])[0] == "1",
                collections=collections,
                allow_duplicate=(q.get("force") or ["0"])[0] == "1",
            )
        finally:
            if os.path.exists(tmp):
                os.remove(tmp)
        self._send(200, res)


def main():
    ap = argparse.ArgumentParser(description="Kobo Manager")
    ap.add_argument("--port", type=int, default=8765)
    ap.add_argument("--no-browser", action="store_true")
    ap.add_argument("--kobo", help="Chemin de la Kobo (sinon détection automatique dans /Volumes)")
    args = ap.parse_args()
    if args.kobo:
        os.environ["KOBO_PATH"] = args.kobo
    mimetypes.add_type("application/epub+zip", ".epub")

    server = None
    for port in range(args.port, args.port + 20):
        try:
            server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
            break
        except OSError:
            continue
    if not server:
        sys.exit("Impossible de démarrer : aucun port libre.")
    url = "http://127.0.0.1:%d/" % server.server_address[1]
    print("Kobo Manager est lancé : %s" % url)
    print("Laissez cette fenêtre ouverte. Fermez-la (ou Ctrl+C) pour quitter.")
    if not args.no_browser:
        threading.Timer(0.6, lambda: webbrowser.open(url)).start()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nAu revoir.")


if __name__ == "__main__":
    main()

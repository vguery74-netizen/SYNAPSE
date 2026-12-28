"""Essais du moteur et du service, sur de fausses Kobo. Usage : python3 KOBO/test/essais.py [programme synapse-kobo]"""

import glob
import json
import os
import re
import shutil
import socket
import sqlite3
import subprocess
import sys
import tempfile
import unittest
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
PROGRAM = [sys.argv.pop(1)] if len(sys.argv) > 1 and os.path.exists(sys.argv[1]) else [sys.executable, os.path.join(HERE, "..", "service.py")]
TMP = os.path.realpath(tempfile.mkdtemp())
os.environ["HOME"] = TMP   # les sauvegardes d'essai ne vont jamais dans les vraies
sys.path[:0] = [HERE, os.path.join(HERE, "..")]
import fabrique  # noqa: E402
import kobo  # noqa: E402


def fake(name, **how):
    root = os.path.join(TMP, name)
    shutil.rmtree(root, ignore_errors=True)
    return fabrique.make(root, **how)


def rows(root, sql):
    con = sqlite3.connect(os.path.join(root, ".kobo", "KoboReader.sqlite"))
    try:
        return con.execute(sql).fetchall()
    finally:
        con.close()


class Engine(unittest.TestCase):
    def test_collections_are_saved_after_a_backup(self):
        root = fake("collections")
        dev = kobo.KoboDevice(root)
        self.assertEqual(dev.compat()["level"], "ok")
        self.assertEqual(len(dev.library()["books"]), 4)
        book = dev.library()["books"][0]["id"]
        dev.create_collection("À lire")
        dev.set_membership("À lire", [book], True)
        self.assertEqual(rows(root, "SELECT ShelfName, ContentId, _IsDeleted FROM ShelfContent"), [("À lire", book, "false")])
        saved = glob.glob(os.path.join(dev.backup_dir(), "auto-*.sqlite"))
        self.assertTrue(saved and saved[0].startswith(TMP))
        dev.restore(os.path.basename(saved[0]))
        self.assertEqual(rows(root, "SELECT COUNT(*) FROM Shelf"), [(0,)])

    def test_book_is_added_converted_and_never_twice(self):
        root = fake("ajout")
        dev = kobo.KoboDevice(root)
        src = fabrique.epub(os.path.join(TMP, "neuf.epub"), "Livre neuf", "Personne Fictive")
        first = dev.add_book(src, "neuf.epub", collections=["Noël"])
        self.assertEqual((first["status"], first["converted"]), ("ok", True))
        self.assertTrue(os.path.exists(os.path.join(root, first["file"])))
        self.assertEqual(dev.add_book(src, "neuf.epub")["status"], "doublon")

    def test_unknown_database_is_read_only(self):
        dev = kobo.KoboDevice(fake("future", dbversion=230))
        self.assertEqual(dev.compat()["level"], "lecture")
        with self.assertRaises(kobo.ReadOnlyError):
            dev.create_collection("Non")

    def test_metadata_goes_to_file_and_database(self):
        root = fake("infos")
        dev = kobo.KoboDevice(root)
        book = next(b for b in dev.library()["books"] if b["title"] == "Le Phare fictif")
        dev.update_metadata(book["id"], {"title": "Le Phare", "series": "Côtes", "series_index": "2"})
        self.assertEqual(rows(root, "SELECT Title, Series, SeriesNumber FROM content WHERE Title = 'Le Phare'"), [("Le Phare", "Côtes", "2")])
        self.assertEqual(kobo.epubtools.read_metadata(dev.path_for(book["id"]))["title"], "Le Phare")


class Service(unittest.TestCase):
    def setUp(self):
        self.root = fake("service")
        self.process = subprocess.Popen(PROGRAM, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=dict(os.environ, KOBO_PATH=self.root))
        self.port = json.loads(self.process.stdout.readline())["port"]
        self.base = "http://127.0.0.1:%d" % self.port
        page = urllib.request.urlopen(self.base + "/").read().decode()
        self.token = re.search(r'name="km-token" content="([^"]{20,})"', page).group(1)

    def tearDown(self):
        self.process.stdin.close()
        self.assertEqual(self.process.wait(25), 0)
        self.process.stdout.close()

    def get(self, path, **headers):
        try:
            return 200, json.loads(urllib.request.urlopen(urllib.request.Request(self.base + path, headers=headers)).read())
        except urllib.error.HTTPError as e:
            return e.code, None

    def test_state_needs_the_token_and_the_right_host(self):
        code, state = self.get("/api/state", **{"X-Token": self.token})
        self.assertEqual((code, state["device"]["model"], len(state["books"]), state["online"]), (200, "Kobo Clara BW", 4, False))
        self.assertEqual(self.get("/api/state")[0], 403)
        self.assertEqual(self.get("/api/state", **{"X-Token": self.token, "Host": "exemple.invalid"})[0], 403)

    def test_interrupted_upload_copies_nothing(self):
        before = sorted(os.listdir(os.path.join(self.root, "Livres")))
        with socket.create_connection(("127.0.0.1", self.port)) as s:
            s.sendall(("POST /api/upload?name=coupe.epub HTTP/1.0\r\nHost: 127.0.0.1\r\nX-Token: %s\r\nContent-Length: 100000\r\n\r\nPK" % self.token).encode())
            s.shutdown(socket.SHUT_WR)
            self.assertIn(b"interrompu", s.makefile("rb").read())
        self.assertEqual(sorted(os.listdir(os.path.join(self.root, "Livres"))), before)


if __name__ == "__main__":
    try:
        unittest.main(verbosity=1)
    finally:
        shutil.rmtree(TMP, ignore_errors=True)

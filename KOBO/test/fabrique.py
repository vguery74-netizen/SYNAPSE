"""Fabrique une fausse Kobo, avec des livres inventés, pour les essais. Usage : python3 fabrique.py DOSSIER [version de base]"""

import os
import sqlite3
import sys
import zipfile

ONBOARD = "file:///mnt/onboard/"


def epub(path, title, author):
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("mimetype", "application/epub+zip", zipfile.ZIP_STORED)
        z.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>'
                   '<rootfile full-path="c.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        z.writestr("c.opf", '<?xml version="1.0" encoding="utf-8"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="i">'
                   '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="i">x-%s</dc:identifier><dc:title>%s</dc:title><dc:creator>%s</dc:creator>'
                   '<dc:language>fr</dc:language></metadata><manifest><item id="a" href="a.xhtml" media-type="application/xhtml+xml"/></manifest>'
                   '<spine><itemref idref="a"/></spine></package>' % (title, title, author))
        z.writestr("a.xhtml", '<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>a</title></head>'
                   '<body><p>Une phrase. Une autre.</p></body></html>')
    return path


def make(root, dbversion=222, firmware="4.45.23640"):
    os.makedirs(os.path.join(root, ".kobo"))
    os.makedirs(os.path.join(root, "Livres"))
    with open(os.path.join(root, ".kobo", "version"), "w") as f:
        f.write("N000FICTIF,4.1.15,%s,4.1.15,4.1.15,00000000-0000-0000-0000-000000000391" % firmware)
    con = sqlite3.connect(os.path.join(root, ".kobo", "KoboReader.sqlite"))
    con.executescript("""
        CREATE TABLE dbversion (version INTEGER);
        CREATE TABLE content (ContentID TEXT PRIMARY KEY, ContentType INTEGER, BookID TEXT, Title TEXT, Attribution TEXT, Series TEXT, SeriesNumber TEXT,
            SeriesNumberFloat REAL, SeriesID TEXT, ReadStatus INTEGER, ___PercentRead INTEGER, DateLastRead TEXT, ___FileSize INTEGER, MimeType TEXT,
            DateAdded TEXT, Description TEXT, Publisher TEXT, DateCreated TEXT, Language TEXT, ISBN TEXT, IsDownloaded TEXT, ImageId TEXT);
        CREATE TABLE Shelf (Id TEXT, Name TEXT, InternalName TEXT, Type TEXT, CreationDate TEXT, LastModified TEXT, _IsDeleted TEXT, _IsVisible TEXT, _IsSynced TEXT);
        CREATE TABLE ShelfContent (ShelfName TEXT, ContentId TEXT, DateModified TEXT, _IsDeleted TEXT, _IsSynced TEXT);
    """)
    con.execute("INSERT INTO dbversion VALUES (?)", (dbversion,))
    books = [("Le Phare fictif", "Autrice Inventée", 1, 42, "2026-12-20T20:00:00Z"), ("Terminé hier", "Auteur Imaginaire", 2, 100, "2026-12-27T20:00:00Z"),
             ("Pas commencé", "Autrice Inventée", 0, 0, None), ("Ancien en cours", "Auteur Imaginaire", 1, 10, "2026-01-02T20:00:00Z")]
    for title, author, status, percent, read in books:
        path = epub(os.path.join(root, "Livres", title.encode("ascii", "ignore").decode() + ".epub"), title, author)
        con.execute("INSERT INTO content (ContentID, ContentType, Title, Attribution, ReadStatus, ___PercentRead, DateLastRead, ___FileSize, MimeType, IsDownloaded) "
                    "VALUES (?, 6, ?, ?, ?, ?, ?, ?, 'application/epub+zip', 'true')",
                    (ONBOARD + "Livres/" + os.path.basename(path), title, author, status, percent, read, os.path.getsize(path)))
    con.execute("INSERT INTO content (ContentID, ContentType, Title, ReadStatus, IsDownloaded) VALUES ('achat-non-telecharge', 6, 'Extrait', 1, 'false')")
    con.commit()
    con.close()
    return root


if __name__ == "__main__":
    make(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 222)

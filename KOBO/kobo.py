"""Accès à une liseuse Kobo branchée en USB : bibliothèque, collections, transferts.

La Kobo décrit sa bibliothèque dans .kobo/KoboReader.sqlite :
  - table content       : un enregistrement par livre (ContentType = 6)
  - table Shelf         : les collections
  - table ShelfContent  : qui est dans quelle collection (par NOM de collection)
  - table dbversion     : version du format de la base
Les livres copiés sur la Kobo ne sont ajoutés à la base qu'après l'éjection,
quand la liseuse « importe » le contenu.

Compatibilité : les règles d'écriture suivent celles du pilote Kobo de Calibre,
éprouvé sur toutes les versions du logiciel Kobo jusqu'à la 6.0 (base version 222).
Au-delà de ce qui est connu, l'outil passe en lecture seule pour ne pas abîmer la base.
"""

import csv
import datetime
import glob
import json
import os
import plistlib
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import threading
import unicodedata

import epubtools

ONBOARD = "file:///mnt/onboard/"
BOOK_EXTS = (".kepub.epub", ".epub", ".pdf", ".mobi", ".cbz", ".cbr", ".txt", ".html", ".rtf")
UPLOAD_DIR = "Livres"
APP_DIR = os.path.join(os.path.expanduser("~"), "Library", "Application Support", "Kobo Manager")
MAX_AUTO_BACKUPS = 10

# --- Versions connues (alignées sur Calibre, décembre 2026) -------------------
KNOWN_MAX_DBVERSION = 222          # logiciel Kobo 6.0.x
KNOWN_MAX_FIRMWARE = (6, 0, 279225)
MIN_DBVERSION = 53                 # en dessous : logiciel Kobo très ancien (avant 2013)

# Identifiants de modèle (dernier champ du fichier .kobo/version)
MODELS = {
    "310": "Kobo Touch", "320": "Kobo Touch", "330": "Kobo Glo", "340": "Kobo Mini", "350": "Kobo Aura HD",
    "360": "Kobo Aura", "370": "Kobo Aura H2O", "371": "Kobo Glo HD", "372": "Kobo Touch 2.0",
    "373": "Kobo Aura ONE", "374": "Kobo Aura H2O Édition 2", "375": "Kobo Aura Édition 2",
    "376": "Kobo Clara HD", "377": "Kobo Forma", "378": "Kobo Aura H2O Édition 2", "379": "Kobo Aura Édition 2",
    "380": "Kobo Forma", "381": "Kobo Aura ONE", "382": "Kobo Nia", "383": "Kobo Sage", "384": "Kobo Libra H2O",
    "386": "Kobo Clara 2E", "387": "Kobo Elipsa", "388": "Kobo Libra 2", "389": "Kobo Elipsa 2E",
    "390": "Kobo Libra Colour", "391": "Kobo Clara BW", "393": "Kobo Clara Colour",
    "690": "Tolino Vision Color", "691": "Tolino Shine 5", "693": "Tolino Shine Color",
}
TOLINO_IDS = {"690", "691", "693"}

_write_lock = threading.Lock()


class ReadOnlyError(ValueError):
    pass


def now_iso():
    return datetime.datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%SZ")


def norm(s):
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", " ", s).strip()


def safe_filename(s, maxlen=100):
    # Noms de fichiers en ASCII : macOS et la Kobo n'encodent pas toujours les accents
    # de la même façon (NFC/NFD), ce qui casserait le lien entre fichier et collections.
    s = (s or "").replace("\u0152", "OE").replace("\u0153", "oe").replace("\u00c6", "AE").replace("\u00e6", "ae")
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode().strip()
    s = re.sub(r'[\\/:*?"<>|\x00-\x1f]', "", s)
    s = re.sub(r"\s+", " ", s).strip(" .")
    return s[:maxlen].rstrip(" .") or "Sans titre"


def parse_version(s):
    try:
        return tuple(int(x) for x in s.strip().split("."))
    except (ValueError, AttributeError):
        return ()


def is_true(v):
    if isinstance(v, str):
        return v.lower() in ("true", "1")
    return bool(v)


# Condition SQL vraie quelle que soit la façon dont la base code les booléens
# ('true'/'false' sur les Kobo, 1/0 sur les logiciels dérivés de Tolino).
def B(col, value):
    return "%s IN ('true', 1)" % col if value else "(%s IS NULL OR %s IN ('false', 0))" % (col, col)


# ------------------------------------------------------------------ détection


def find_devices():
    roots = []
    env = os.environ.get("KOBO_PATH")
    if env:
        roots.append(env)
    roots.extend(sorted(glob.glob("/Volumes/*")))
    found = []
    for r in roots:
        if os.path.isfile(os.path.join(r, ".kobo", "KoboReader.sqlite")) and r not in found:
            found.append(r)
    return found


def find_unmounted():
    """Kobo branchées que macOS n'a pas montées (cas fréquent depuis macOS 26 Tahoe)."""
    if sys.platform != "darwin":
        return []
    try:
        out = subprocess.run(["diskutil", "list", "-plist", "external"], capture_output=True, timeout=10).stdout
        data = plistlib.loads(out)
    except Exception:
        return []
    res = []
    for disk in data.get("AllDisksAndPartitions", []):
        for part in [disk] + list(disk.get("Partitions", [])):
            name = part.get("VolumeName") or ""
            if name.upper().startswith(("KOBO", "TOLINO")) and not part.get("MountPoint"):
                res.append({"id": part.get("DeviceIdentifier"), "name": name})
    return res


def mount(dev_id):
    if not re.match(r"^disk\d+(s\d+)?$", dev_id or ""):
        raise ValueError("Identifiant de disque invalide.")
    r = subprocess.run(["diskutil", "mount", dev_id], capture_output=True, text=True, timeout=30)
    if r.returncode != 0:
        raise ValueError("macOS n'a pas pu monter la Kobo : " + (r.stderr or r.stdout).strip())


class KoboDevice:
    def __init__(self, root):
        self.root = os.path.abspath(root)
        self.db_path = os.path.join(self.root, ".kobo", "KoboReader.sqlite")
        self._pending_path = os.path.join(self.root, ".kobomanager", "collections-en-attente.json")
        self._backed_up = False
        self._compat = None
        self.override = False   # l'utilisateur a choisi d'écrire malgré une version inconnue
        self.notice = ""        # message à afficher une fois

    # ---------------------------------------------------------------- infos

    def version_info(self):
        try:
            with open(os.path.join(self.root, ".kobo", "version")) as f:
                parts = f.read().strip().split(",")
        except OSError:
            parts = []
        serial = parts[0] if parts else ""
        firmware = parts[2] if len(parts) > 2 else ""
        model_id = (parts[-1] if len(parts) >= 6 else "")[-3:]
        return serial, firmware, model_id

    def info(self):
        serial, firmware, model_id = self.version_info()
        try:
            du = shutil.disk_usage(self.root)
            total, free = du.total, du.free
        except OSError:
            total = free = 0
        return {
            "root": self.root,
            "name": os.path.basename(self.root) or self.root,
            "model": MODELS.get(model_id, "Kobo"),
            "serial": serial,
            "firmware": firmware,
            "total": total,
            "free": free,
            "compat": self.compat(),
        }

    # ------------------------------------------------------------- base SQL

    def _connect(self):
        con = sqlite3.connect(self.db_path, timeout=10)
        con.row_factory = sqlite3.Row
        return con

    @staticmethod
    def _columns(con, table):
        return [r[1] for r in con.execute('PRAGMA table_info("%s")' % table)]

    @staticmethod
    def _tables(con):
        return {r[0] for r in con.execute("SELECT name FROM sqlite_master WHERE type='table'")}

    def dbversion(self, con):
        try:
            return int(con.execute("SELECT version FROM dbversion").fetchone()[0])
        except Exception:
            return 0

    # ------------------------------------------------------- compatibilité

    def compat(self, refresh=False):
        """Évalue une fois par connexion si l'on peut modifier la base sans risque.

        level : « ok », « attention » (écriture permise, avec un avertissement)
                ou « lecture » (lecture seule ; « override » dit si l'on peut forcer).
        """
        if self._compat is not None and not refresh:
            c = dict(self._compat)
            c["writable"] = c["level"] != "lecture" or (c["can_override"] and self.override)
            c["override"] = self.override
            return c
        _, firmware, model_id = self.version_info()
        fw = parse_version(firmware)
        notes, blockers, soft = [], [], []
        try:
            con = self._connect()
            try:
                check = con.execute("PRAGMA quick_check").fetchone()[0]
                dbv = self.dbversion(con)
                tables = self._tables(con)
                need = {
                    "content": {"ContentID", "ContentType"},
                    "Shelf": {"Name", "InternalName", "CreationDate", "LastModified", "_IsDeleted", "_IsVisible", "_IsSynced"},
                    "ShelfContent": {"ShelfName", "ContentId", "DateModified", "_IsDeleted", "_IsSynced"},
                }
                missing = []
                for t, cols in need.items():
                    if t not in tables:
                        missing.append(t)
                    else:
                        missing += ["%s.%s" % (t, c) for c in cols - set(self._columns(con, t))]
                self.real_bools = self._detect_real_bools(con, dbv, model_id)
            finally:
                con.close()
        except sqlite3.DatabaseError as e:
            check, dbv, missing = "illisible (%s)" % e, 0, []
            self.real_bools = False

        check = (check or "").splitlines()[0][:120] if check != "ok" else check
        if check != "ok":
            blockers.append("La base de la Kobo semble endommagée (contrôle d'intégrité : %s). "
                            "Ne la modifiez pas : restaurez une sauvegarde ou laissez la Kobo la reconstruire." % check)
        if missing:
            blockers.append("Structure de base inattendue (manque : %s)." % ", ".join(missing[:6]))
        if dbv and dbv < MIN_DBVERSION:
            blockers.append("Logiciel Kobo trop ancien (base version %d). Mettez la liseuse à jour." % dbv)
        if dbv > KNOWN_MAX_DBVERSION:
            soft.append("Votre Kobo utilise un format de base plus récent (version %d) que ceux connus (jusqu'à %d). "
                        "Par prudence, les collections et suppressions sont désactivées. Le transfert de livres reste possible."
                        % (dbv, KNOWN_MAX_DBVERSION))
        if fw and fw > KNOWN_MAX_FIRMWARE and dbv <= KNOWN_MAX_DBVERSION:
            notes.append("Logiciel Kobo %s plus récent que le dernier testé (%s), mais le format de la base est connu."
                         % (firmware, ".".join(map(str, KNOWN_MAX_FIRMWARE))))
        if fw and fw[0] >= 6:
            notes.append("Logiciel Kobo 6 (bêta « Kobo OS ») : des utilisateurs signalent des collections qui ne "
                         "s'affichent pas après des modifications faites depuis l'ordinateur. Kobo Manager vérifie "
                         "et réapplique vos collections à chaque branchement.")
        if fw and fw[0] == 5 or model_id in TOLINO_IDS:
            notes.append("Logiciel Kobo 5 (dérivé de Tolino) : prise en charge identique à Calibre, moins éprouvée.")

        level = "lecture" if (blockers or soft) else ("attention" if notes else "ok")
        self._compat = {
            "level": level, "dbversion": dbv, "firmware": firmware, "model_id": model_id,
            "messages": blockers + soft + notes, "can_override": bool(soft) and not blockers,
        }
        return self.compat()

    def _detect_real_bools(self, con, dbv, model_id):
        """La base code-t-elle les booléens en 1/0 (et non 'true'/'false') ? On regarde les données elles-mêmes."""
        for table, col in (("ShelfContent", "_IsDeleted"), ("Shelf", "_IsDeleted"), ("content", "IsDownloaded")):
            try:
                row = con.execute('SELECT typeof("%s") FROM "%s" WHERE "%s" IS NOT NULL LIMIT 1' % (col, table, col)).fetchone()
            except sqlite3.DatabaseError:
                continue
            if row:
                return row[0] == "integer"
        return dbv >= 188 and model_id in TOLINO_IDS  # même règle que Calibre

    def _bool(self, v):
        return (1 if v else 0) if getattr(self, "real_bools", False) else ("true" if v else "false")

    # ------------------------------------------------------------ sauvegardes

    def backup_dir(self):
        serial = self.version_info()[0] or "kobo"
        d = os.path.join(APP_DIR, "sauvegardes", safe_filename(serial))
        os.makedirs(d, exist_ok=True)
        return d

    def _sqlite_copy(self, src_path, dst_path):
        src = sqlite3.connect(src_path, timeout=10)
        try:
            dst = sqlite3.connect(dst_path)
            with dst:
                src.backup(dst)
            dst.close()
        finally:
            src.close()

    def backup(self):
        """Copie automatique de la base avant la première modification de la session."""
        if self._backed_up:
            return
        folder = self.backup_dir()
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
        self._sqlite_copy(self.db_path, os.path.join(folder, "auto-%s.sqlite" % stamp))
        autos = sorted(glob.glob(os.path.join(folder, "auto-*.sqlite")))
        for old in autos[:-MAX_AUTO_BACKUPS]:
            try:
                os.remove(old)
            except OSError:
                pass
        self._backed_up = True

    def full_backup(self):
        """Sauvegarde complète : base, réglages de la liseuse et inventaire des livres (CSV)."""
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
        folder = os.path.join(self.backup_dir(), "complete-%s" % stamp)
        os.makedirs(folder)
        self._sqlite_copy(self.db_path, os.path.join(folder, "KoboReader.sqlite"))
        for rel in (os.path.join(".kobo", "version"), os.path.join(".kobo", "Kobo", "Kobo eReader.conf")):
            p = os.path.join(self.root, rel)
            if os.path.isfile(p):
                shutil.copyfile(p, os.path.join(folder, os.path.basename(p)))
        lib = self.library()
        with open(os.path.join(folder, "livres.csv"), "w", newline="", encoding="utf-8-sig") as f:
            w = csv.writer(f, delimiter=";")
            w.writerow(["Titre", "Auteur", "Série", "Collections", "Progression %", "Statut", "Fichier"])
            for b in lib["books"]:
                w.writerow([b["title"], b["author"], b["series"], ", ".join(b["collections"]), b["percent"],
                            ["non lu", "en cours", "terminé"][min(b["status"], 2)], b["id"].replace(ONBOARD, "")])
        return os.path.basename(folder)

    def list_backups(self):
        folder = self.backup_dir()
        out = []
        for p in sorted(glob.glob(os.path.join(folder, "auto-*.sqlite")) +
                        glob.glob(os.path.join(folder, "complete-*", "KoboReader.sqlite")), reverse=True):
            name = os.path.relpath(p, folder)
            m = re.search(r"(\d{8})-(\d{6})", name)
            when = datetime.datetime.strptime("".join(m.groups()), "%Y%m%d%H%M%S").isoformat() if m else ""
            out.append({"name": name, "kind": "complète" if name.startswith("complete-") else "automatique",
                        "when": when, "size": os.path.getsize(p)})
        out.sort(key=lambda x: x["when"], reverse=True)
        return out

    def restore(self, name):
        folder = self.backup_dir()
        if name not in {b["name"] for b in self.list_backups()}:
            raise ValueError("Sauvegarde introuvable.")
        src = os.path.join(folder, name)
        con = sqlite3.connect(src)
        try:
            if con.execute("PRAGMA quick_check").fetchone()[0] != "ok":
                raise ValueError("Cette sauvegarde est elle-même endommagée.")
        finally:
            con.close()
        with _write_lock:
            # on garde la base actuelle avant de l'écraser
            stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
            try:
                self._sqlite_copy(self.db_path, os.path.join(folder, "auto-%s-avant-restauration.sqlite" % stamp))
            except sqlite3.DatabaseError:
                pass  # base actuelle illisible : rien à garder
            self._sqlite_copy(src, self.db_path)
        self._compat = None
        self._backed_up = True

    # ---------------------------------------------------------- chemins

    def content_id_for(self, path):
        rel = os.path.relpath(path, self.root).replace(os.sep, "/")
        return ONBOARD + rel

    def path_for(self, content_id):
        if not content_id.startswith(ONBOARD):
            return None
        rel = content_id[len(ONBOARD):]
        p = os.path.normpath(os.path.join(self.root, *rel.split("/")))
        if not p.startswith(self.root + os.sep):
            return None  # pas de sortie du volume
        return p

    # -------------------------------------------------------- bibliothèque

    def library(self):
        con = self._connect()
        try:
            cols = set(self._columns(con, "content"))
            want = ["ContentID", "Title", "Attribution", "Series", "SeriesNumber", "ReadStatus",
                    "___PercentRead", "DateLastRead", "___FileSize", "MimeType", "DateAdded",
                    "Description", "Publisher", "DateCreated", "Language", "ISBN"]
            sel = ", ".join(c if c in cols else "NULL AS %s" % c for c in want)
            where = "ContentType = 6"
            if "IsDownloaded" in cols:
                where += " AND (IsDownloaded IS NULL OR IsDownloaded IN ('true', 1))"
            rows = con.execute("SELECT %s FROM content WHERE %s" % (sel, where)).fetchall()
            shelves, membership = self._shelves(con)
        finally:
            con.close()

        books, known = [], set()
        for r in rows:
            cid = r["ContentID"]
            known.add(cid)
            path = self.path_for(cid)
            added = r["DateAdded"] or ""
            if not added and path:
                try:
                    added = datetime.datetime.utcfromtimestamp(os.path.getmtime(path)).strftime("%Y-%m-%dT%H:%M:%SZ")
                except OSError:
                    pass
            books.append({
                "id": cid,
                "title": r["Title"] or (os.path.basename(path) if path else "Sans titre"),
                "author": r["Attribution"] or "",
                "series": r["Series"] or "",
                "series_index": r["SeriesNumber"] or "",
                "status": int(r["ReadStatus"] or 0),
                "percent": int(r["___PercentRead"] or 0),
                "last_read": r["DateLastRead"] or "",
                "added": added,
                "size": int(r["___FileSize"] or 0),
                "sideloaded": path is not None,
                "missing": bool(path) and not os.path.exists(path),
                "pending": False,
                "format": _fmt(cid, r["MimeType"]),
                "collections": sorted(membership.get(cid, [])),
                "desc": epubtools._strip_html(r["Description"] or ""),
                "publisher": r["Publisher"] or "",
                "year": (re.search(r"\d{4}", r["DateCreated"] or "") or [""])[0] if r["DateCreated"] else "",
                "lang": r["Language"] or "",
                "isbn": r["ISBN"] or "",
            })

        # Fichiers présents sur la Kobo mais pas encore importés (avant éjection)
        for path in self._scan_files():
            cid = self.content_id_for(path)
            if cid in known:
                continue
            meta = epubtools.read_metadata(path) if path.lower().endswith(".epub") else {}
            st = os.stat(path)
            books.append({
                "id": cid,
                "title": meta.get("title") or os.path.basename(path),
                "author": " & ".join(meta.get("authors") or []),
                "series": meta.get("series", ""),
                "series_index": meta.get("series_index", ""),
                "status": 0, "percent": 0, "last_read": "",
                "added": datetime.datetime.utcfromtimestamp(st.st_mtime).strftime("%Y-%m-%dT%H:%M:%SZ"),
                "size": st.st_size, "sideloaded": True, "missing": False, "pending": True,
                "format": _fmt(cid, None),
                "collections": sorted(membership.get(cid, [])),
                "desc": meta.get("description", ""), "publisher": meta.get("publisher", ""),
                "year": meta.get("year", ""), "lang": meta.get("language", ""), "isbn": meta.get("isbn", ""),
            })
        return {"books": books, "collections": shelves}

    def _scan_files(self):
        for dirpath, dirnames, filenames in os.walk(self.root):
            dirnames[:] = [d for d in dirnames if not d.startswith(".")]
            for fn in filenames:
                if not fn.startswith(".") and fn.lower().endswith(BOOK_EXTS):
                    yield os.path.join(dirpath, fn)

    def _shelves(self, con):
        tables = self._tables(con)
        if "Shelf" not in tables:
            return [], {}
        scols = set(self._columns(con, "Shelf"))
        where = "WHERE " + B("_IsDeleted", False) if "_IsDeleted" in scols else ""
        # Les collections « système » (liste de souhaits, etc.) ne sont pas affichées
        if "Type" in scols:
            where += (" AND " if where else "WHERE ") + "(Type IS NULL OR Type <> 'SystemTag')"
        shelves = [dict(name=r["Name"], modified=r["LastModified"] or "")
                   for r in con.execute("SELECT Name, LastModified FROM Shelf %s" % where) if r["Name"]]
        membership, counts = {}, {}
        if "ShelfContent" in tables:
            ccols = set(self._columns(con, "ShelfContent"))
            cw = "WHERE " + B("_IsDeleted", False) if "_IsDeleted" in ccols else ""
            for r in con.execute("SELECT ShelfName, ContentId FROM ShelfContent %s" % cw):
                membership.setdefault(r["ContentId"], set()).add(r["ShelfName"])
                counts[r["ShelfName"]] = counts.get(r["ShelfName"], 0) + 1
        names = {s["name"] for s in shelves}
        for s in shelves:
            s["count"] = counts.get(s["name"], 0)
        membership = {k: {n for n in v if n in names} for k, v in membership.items()}
        shelves.sort(key=lambda s: norm(s["name"]))
        return shelves, membership

    # ------------------------------------------------------------ écriture

    def _write(self, fn):
        if not self.compat()["writable"]:
            raise ReadOnlyError("Modification bloquée : votre Kobo est en lecture seule dans Kobo Manager "
                                "(voir le bandeau en haut de la fenêtre).")
        with _write_lock:
            self.backup()
            con = self._connect()
            try:
                with con:
                    result = fn(con)
            finally:
                con.close()
            return result

    def _has_activity(self, con):
        return "Activity" in self._tables(con) and {"Id", "Type"} <= set(self._columns(con, "Activity"))

    # ------------------------------------------------------------ collections

    def create_collection(self, name):
        name = (name or "").strip()
        if not name:
            raise ValueError("Le nom de la collection est vide.")
        f, t = self._bool(False), self._bool(True)

        def op(con):
            row = con.execute("SELECT _IsDeleted FROM Shelf WHERE Name = ?", (name,)).fetchone()
            ts = now_iso()
            if row:
                if is_true(row[0]):
                    con.execute("UPDATE Shelf SET _IsDeleted = ?, _IsVisible = ?, LastModified = ? WHERE Name = ?",
                                (f, t, ts, name))
                    return
                raise ValueError("La collection « %s » existe déjà." % name)
            # Mêmes champs que Calibre : Id = nom, Type = UserTag
            cols = set(self._columns(con, "Shelf"))
            values = {"CreationDate": ts, "InternalName": name, "LastModified": ts, "Name": name,
                      "_IsDeleted": f, "_IsVisible": t, "_IsSynced": f, "Id": name, "Type": "UserTag"}
            keys = [k for k in values if k in cols]
            con.execute('INSERT INTO Shelf (%s) VALUES (%s)' % (", ".join('"%s"' % k for k in keys), ", ".join("?" * len(keys))),
                        [values[k] for k in keys])

        self._write(op)

    def rename_collection(self, old, new):
        new = (new or "").strip()
        if not new:
            raise ValueError("Le nouveau nom est vide.")
        if new == old:
            return

        def op(con):
            if con.execute("SELECT 1 FROM Shelf WHERE Name = ? AND " + B("_IsDeleted", False), (new,)).fetchone():
                raise ValueError("La collection « %s » existe déjà." % new)
            ts = now_iso()
            con.execute("DELETE FROM Shelf WHERE Name = ? AND " + B("_IsDeleted", True), (new,))
            con.execute("UPDATE Shelf SET Name = ?, InternalName = ?, LastModified = ? WHERE Name = ?", (new, new, ts, old))
            con.execute("DELETE FROM ShelfContent WHERE ShelfName = ? AND " + B("_IsDeleted", True), (new,))
            con.execute("UPDATE ShelfContent SET ShelfName = ?, DateModified = ? WHERE ShelfName = ?", (new, ts, old))
            if self._has_activity(con):  # tuile de la collection sur l'écran d'accueil
                con.execute("UPDATE Activity SET Id = ? WHERE Type = 'Shelf' AND Id = ?", (new, old))

        self._write(op)
        self._pending_rename(old, new)

    def delete_collection(self, name):
        """Supprime la collection (les livres restent sur la Kobo)."""
        def op(con):
            con.execute("DELETE FROM ShelfContent WHERE ShelfName = ?", (name,))
            con.execute("DELETE FROM Shelf WHERE Name = ?", (name,))
            if self._has_activity(con):
                con.execute("DELETE FROM Activity WHERE Type = 'Shelf' AND Id = ?", (name,))

        self._write(op)
        self._pending_rename(name, None)

    def set_membership(self, name, content_ids, member, remember=True):
        f = self._bool(False)

        def op(con):
            if not con.execute("SELECT 1 FROM Shelf WHERE Name = ?", (name,)).fetchone():
                raise ValueError("Collection inconnue : %s" % name)
            ts = now_iso()
            for cid in content_ids:
                if member:
                    row = con.execute("SELECT _IsDeleted FROM ShelfContent WHERE ShelfName = ? AND ContentId = ?",
                                      (name, cid)).fetchone()
                    if row is None:
                        con.execute('INSERT INTO ShelfContent ("ShelfName", "ContentId", "DateModified", "_IsDeleted", "_IsSynced") '
                                    "VALUES (?, ?, ?, ?, ?)", (name, cid, ts, f, f))
                    elif is_true(row[0]):
                        con.execute("UPDATE ShelfContent SET _IsDeleted = ?, DateModified = ? WHERE ShelfName = ? AND ContentId = ?",
                                    (f, ts, name, cid))
                else:
                    con.execute("DELETE FROM ShelfContent WHERE ShelfName = ? AND ContentId = ?", (name, cid))
            con.execute("UPDATE Shelf SET LastModified = ? WHERE Name = ?", (ts, name))

        self._write(op)
        if remember:
            self._remember(name, content_ids, member)

    # --- mémo des collections ------------------------------------------------
    # Chaque appartenance livre ↔ collection décidée ici est notée dans un petit fichier
    # sur la Kobo, jusqu'à ce qu'on la retrouve dans la base après l'import du livre.
    # Si la Kobo l'a perdue (import, logiciel 6 bêta…), on la réapplique au branchement
    # suivant, deux fois au plus. Une fois confirmée, on l'oublie : ce que vous changez
    # ensuite directement sur la liseuse est respecté.
    MAX_TRIES = 2

    def _pending_load(self):
        try:
            with open(self._pending_path, encoding="utf-8") as f:
                data = json.load(f)
        except (OSError, ValueError):
            return {}
        if data.get("v") == 2:
            return data.get("items", {})
        return {cid: {"names": names, "tries": 0} for cid, names in data.items() if isinstance(names, list)}

    def _pending_save(self, items):
        if not items:
            if os.path.exists(self._pending_path):
                os.remove(self._pending_path)
            return
        os.makedirs(os.path.dirname(self._pending_path), exist_ok=True)
        tmp = self._pending_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump({"v": 2, "items": items}, f, ensure_ascii=False, indent=1)
        os.replace(tmp, self._pending_path)

    def _remember(self, name, content_ids, member):
        items = self._pending_load()
        for cid in content_ids:
            it = items.get(cid, {"names": [], "tries": 0})
            names = set(it["names"])
            if member:
                names.add(name)
            else:
                names.discard(name)
            if names:
                items[cid] = {"names": sorted(names), "tries": 0}
            else:
                items.pop(cid, None)
        self._pending_save(items)

    def _pending_rename(self, old, new):
        items = self._pending_load()
        changed = False
        for cid, it in list(items.items()):
            if old in it["names"]:
                names = [n for n in it["names"] if n != old] + ([new] if new else [])
                changed = True
                if names:
                    it["names"] = sorted(set(names))
                else:
                    del items[cid]
        if changed:
            self._pending_save(items)

    def reconcile(self):
        """Au branchement : vérifie les collections mémorisées. Renvoie (nb réappliqués, nb abandonnés)."""
        items = self._pending_load()
        if not items or not self.compat()["writable"]:
            return 0, 0
        con = self._connect()
        try:
            imported = {r[0] for r in con.execute("SELECT ContentID FROM content WHERE ContentType = 6")}
            shelves = {r[0] for r in con.execute("SELECT Name FROM Shelf WHERE " + B("_IsDeleted", False))}
            present = {(r[0], r[1]) for r in con.execute(
                "SELECT ShelfName, ContentId FROM ShelfContent WHERE " + B("_IsDeleted", False))}
        finally:
            con.close()
        keep, missing, given_up = {}, {}, 0
        for cid, it in items.items():
            path = self.path_for(cid)
            if cid not in imported:
                if path and os.path.exists(path):
                    keep[cid] = it          # pas encore importé : on attend
                continue                    # sinon : livre supprimé, on oublie
            lost = [n for n in it["names"] if n in shelves and (n, cid) not in present]
            if not lost:
                continue                    # tout est confirmé
            if it["tries"] >= self.MAX_TRIES:
                given_up += 1
                continue
            keep[cid] = {"names": lost, "tries": it["tries"] + 1}
            for n in lost:
                missing.setdefault(n, []).append(cid)
        fixed = 0
        for n, ids in missing.items():
            self.set_membership(n, ids, True, remember=False)
            fixed += len(ids)
        self._pending_save(keep)
        return fixed, given_up

    # ---------------------------------------------------------------- transferts

    def add_book(self, tmp_path, original_name, convert=True, collections=(), allow_duplicate=False):
        """Copie un livre sur la Kobo (conversion kepub si EPUB). Renvoie un dict de résultat."""
        lower = original_name.lower()
        if not lower.endswith(BOOK_EXTS):
            return {"status": "refusé", "message": "Format non pris en charge par la Kobo."}
        is_epub = lower.endswith(".epub")
        meta = epubtools.read_metadata(tmp_path) if is_epub else {}
        title = meta.get("title") or re.sub(r"(\.kepub)?\.[^.]+$", "", original_name)
        author = " & ".join(meta.get("authors") or [])

        if not allow_duplicate:
            for b in self.library()["books"]:
                if norm(b["title"]) == norm(title) and norm(b["author"]) == norm(author):
                    return {"status": "doublon", "message": "Déjà sur la Kobo : %s" % b["title"], "title": title}

        src, conv_tmp, converted = tmp_path, None, False
        if is_epub and convert and not lower.endswith(".kepub.epub"):
            fd, conv_tmp = tempfile.mkstemp(suffix=".kepub.epub")
            os.close(fd)
            try:
                epubtools.convert_to_kepub(tmp_path, conv_tmp)
                src, converted = conv_tmp, True
            except Exception as e:  # EPUB abîmé : on transfère l'original
                sys.stderr.write("Conversion kepub impossible (%s), transfert de l'EPUB tel quel\n" % e)

        ext = ".kepub.epub" if (converted or lower.endswith(".kepub.epub")) else os.path.splitext(lower)[1]
        base = safe_filename(title + (" - " + author if author else ""))
        folder = os.path.join(self.root, UPLOAD_DIR)
        os.makedirs(folder, exist_ok=True)
        dest = os.path.join(folder, base + ext)
        i = 2
        while os.path.exists(dest):
            dest = os.path.join(folder, "%s (%d)%s" % (base, i, ext))
            i += 1
        try:
            # copyfile ne copie pas les attributs macOS → pas de fichiers « ._ » parasites
            shutil.copyfile(src, dest)
            with open(dest, "rb") as fh:
                os.fsync(fh.fileno())
        finally:
            if conv_tmp and os.path.exists(conv_tmp):
                os.remove(conv_tmp)

        cid = self.content_id_for(dest)
        note = ""
        wanted = [n.strip() for n in collections or () if n.strip()]
        if wanted and not self.compat()["writable"]:
            note = "Copié, mais pas rangé : la Kobo est en lecture seule."
        else:
            for name in wanted:
                try:
                    self.create_collection(name)
                except ReadOnlyError:
                    raise
                except ValueError:
                    pass  # existe déjà
                self.set_membership(name, [cid], True)
        return {"status": "ok", "id": cid, "title": title, "author": author, "note": note,
                "converted": converted, "file": os.path.relpath(dest, self.root)}

    def delete_books(self, content_ids):
        """Supprime des livres copiés (fichier + entrées dans la base). Les achats Kobo sont ignorés."""
        deleted, skipped = [], []

        def op(con):
            tables = self._tables(con)
            for cid in content_ids:
                path = self.path_for(cid)
                if not path:
                    skipped.append(cid)
                    continue
                # Même ordre et mêmes tables que Calibre
                con.execute("DELETE FROM ShelfContent WHERE ContentId = ?", (cid,))
                con.execute("DELETE FROM content WHERE BookID = ?", (cid,))
                con.execute("DELETE FROM content WHERE ContentID = ?", (cid,))
                for table, col in (("Bookmark", "VolumeID"), ("volume_shortcovers", "volumeId"),
                                   ("content_keys", "volumeId"), ("content_settings", "ContentID"),
                                   ("ratings", "ContentID"), ("Activity", "Id")):
                    if table in tables and col in self._columns(con, table):
                        con.execute('DELETE FROM "%s" WHERE "%s" = ?' % (table, col), (cid,))
                deleted.append((cid, path))

        self._write(op)
        for cid, path in deleted:
            for p in (path, os.path.join(os.path.dirname(path), "._" + os.path.basename(path))):
                try:
                    os.remove(p)
                except OSError:
                    pass
        data = self._pending_load()
        if any(cid in data for cid, _ in deleted):
            for cid, _ in deleted:
                data.pop(cid, None)
            self._pending_save(data)
        return {"deleted": len(deleted), "skipped": len(skipped)}

    # ------------------------------------------------------------ métadonnées

    def update_metadata(self, cid, fields, cover=None):
        """Met à jour les métadonnées d'un livre, dans le fichier ET dans la base de la Kobo.

        fields : title, authors (liste), series, series_index, description, publisher, year, language, isbn
                 (seuls les champs présents sont modifiés)
        cover  : (octets, type MIME) ou None
        """
        path = self.path_for(cid)
        con = self._connect()
        try:
            row = con.execute("SELECT * FROM content WHERE ContentID = ? AND ContentType = 6", (cid,)).fetchone()
            cols = set(self._columns(con, "content"))
        finally:
            con.close()
        if row is None and not (path and os.path.exists(path)):
            raise ValueError("Livre introuvable sur la Kobo.")
        if row is not None and not self.compat()["writable"]:
            raise ReadOnlyError("Modification bloquée : votre Kobo est en lecture seule dans Kobo Manager.")

        file_written = False
        if path and os.path.exists(path) and path.lower().endswith(".epub"):
            epubtools.write_metadata(path, fields, cover)
            file_written = True
        elif cover and row is None:
            raise ValueError("Ce format ne permet pas de changer la couverture.")

        if row is not None:
            sets, vals = [], []

            def put(col, val):
                if col in cols:
                    sets.append('"%s" = ?' % col)
                    vals.append(val)

            if "title" in fields and fields["title"].strip():
                put("Title", fields["title"].strip())
            if "authors" in fields and [a for a in fields["authors"] if a.strip()]:
                put("Attribution", " & ".join(a.strip() for a in fields["authors"] if a.strip()))
            if "publisher" in fields:
                put("Publisher", fields["publisher"].strip() or None)
            if "description" in fields:
                put("Description", fields["description"].strip() or None)
            if "language" in fields:
                put("Language", fields["language"].strip() or None)
            if "isbn" in fields:
                put("ISBN", re.sub(r"[^\dXx]", "", fields["isbn"]).upper() or None)
            if "year" in fields:
                y = re.sub(r"[^\d]", "", fields["year"])[:4]
                put("DateCreated", "%s-01-01T00:00:00Z" % y if len(y) == 4 else None)
            if "series" in fields or "series_index" in fields:
                series = (fields.get("series") or "").strip() or None
                idx = (fields.get("series_index") or "").strip().replace(",", ".") or None
                put("Series", series)
                put("SeriesNumber", idx if series else None)
                try:
                    num = float(idx) if (series and idx) else None
                except ValueError:
                    num = None
                put("SeriesNumberFloat", num)
                if path:  # livres copiés : la Kobo regroupe les séries par SeriesID (comme Calibre)
                    put("SeriesID", series)
            if file_written:
                put("___FileSize", os.path.getsize(path))

            if sets:
                def op(c):
                    c.execute("UPDATE content SET %s WHERE ContentID = ? AND ContentType = 6" % ", ".join(sets), vals + [cid])
                self._write(op)
            if cover:
                self._clear_cover_cache(row["ImageId"] if "ImageId" in cols and row["ImageId"] else self._image_id(cid))
        return {"ok": True, "file": file_written, "database": row is not None}

    @staticmethod
    def _image_id(cid):
        return cid.replace("/", "_").replace(" ", "_").replace(":", "_").replace(".", "_")

    def _clear_cover_cache(self, image_id):
        """Efface les vignettes que la Kobo a mises en cache : elle les recrée depuis la nouvelle couverture."""
        h = 0
        for x in image_id.encode("utf-8"):
            h = (h << 4) + x
            h ^= (h & 0xF0000000) >> 23
            h &= 0x0FFFFFFF
        safe = image_id.replace("/", "_").replace("\\", "_") or "_"
        removed = 0
        for folder in (os.path.join(self.root, ".kobo-images", str(h & 0xFF), str((h & 0xFF00) >> 8)),
                       os.path.join(self.root, ".kobo", "images")):
            for f in glob.glob(os.path.join(glob.escape(folder), glob.escape(safe) + " - *")):
                try:
                    os.remove(f)
                    removed += 1
                except OSError:
                    pass
        return removed

    # ---------------------------------------------------------------- éjection

    def clean_apple_files(self):
        """Supprime les fichiers « ._xxx » créés par macOS (sinon la Kobo affiche des livres fantômes)."""
        removed = 0
        for dirpath, dirnames, filenames in os.walk(self.root):
            dirnames[:] = [d for d in dirnames if not d.startswith(".")]
            for fn in filenames:
                if fn.startswith("._"):
                    try:
                        os.remove(os.path.join(dirpath, fn))
                        removed += 1
                    except OSError:
                        pass
        return removed

    def eject(self):
        cleaned = self.clean_apple_files()
        if sys.platform != "darwin":
            return {"ok": False, "cleaned": cleaned, "message": "Éjection automatique disponible sur Mac uniquement."}
        r = subprocess.run(["diskutil", "eject", self.root], capture_output=True, text=True, timeout=60)
        ok = r.returncode == 0
        msg = "Kobo éjectée : elle va importer les nouveaux livres." if ok else (
            "Éjection refusée par macOS (%s). Fermez les fenêtres du Finder ouvertes sur la Kobo et réessayez."
            % (r.stderr or r.stdout).strip())
        return {"ok": ok, "cleaned": cleaned, "message": msg}


def _fmt(cid, mime):
    c = cid.lower()
    if c.endswith(".kepub.epub"):
        return "kepub"
    for ext in ("epub", "pdf", "mobi", "cbz", "cbr", "txt", "html", "rtf"):
        if c.endswith("." + ext):
            return ext
    if not c.startswith(ONBOARD):
        return "Kobo"
    return (mime or "").split("/")[-1] or "?"

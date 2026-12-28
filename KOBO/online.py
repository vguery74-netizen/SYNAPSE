"""Fonctions en ligne : métadonnées (BnF, Open Library), couvertures et suggestions de lecture.

Désactivées par défaut. Quand elles sont activées, seuls des titres, des noms d'auteurs,
des noms de séries, des sujets et des ISBN sont envoyés — jamais la liste complète de la
bibliothèque ni la progression de lecture. Aucune IA : les suggestions suivent des règles
simples (même série, même auteur, même genre que vos collections).

Bibliothèque standard uniquement (Python 3.9).
"""

import json
import os
import re
import ssl
import threading
import time
import unicodedata
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

import kobo

UA = "KoboManager/2.0 (gestionnaire personnel de liseuse Kobo; usage non commercial)"
SETTINGS_PATH = os.path.join(kobo.APP_DIR, "reglages.json")
CACHE_PATH = os.path.join(kobo.APP_DIR, "cache-en-ligne.json")
COVER_DIR = os.path.join(kobo.APP_DIR, "couvertures-en-ligne")
CACHE_TTL = 7 * 24 * 3600
CACHE_MAX = 3000
MIN_INTERVAL = {"openlibrary.org": 1.05, "catalogue.bnf.fr": 0.5, "covers.openlibrary.org": 0.3}

LANG3 = {"fr": "fre", "en": "eng", "de": "ger", "es": "spa", "it": "ita", "nl": "dut", "pt": "por"}
LANG2 = {"fre": "fr", "fra": "fr", "eng": "en", "ger": "de", "deu": "de", "spa": "es", "ita": "it", "dut": "nl", "por": "pt"}


class OfflineError(RuntimeError):
    pass


# ------------------------------------------------------------------ réglages

_settings_lock = threading.Lock()


def load_settings():
    try:
        with open(SETTINGS_PATH, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        data = {}
    data.setdefault("online", False)
    data.setdefault("dismissed", [])
    return data


def save_settings(data):
    with _settings_lock:
        os.makedirs(kobo.APP_DIR, exist_ok=True)
        tmp = SETTINGS_PATH + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=1)
        os.replace(tmp, SETTINGS_PATH)


def enabled():
    return bool(load_settings().get("online"))


# ------------------------------------------------------------------- réseau

_ctx = None
_last_call = {}
_net_lock = threading.Lock()
_cache = None
_cache_lock = threading.Lock()


def _ssl_context():
    """Contexte TLS vérifié. Le Python d'Apple n'a parfois aucun certificat racine chargé :
    on utilise alors ceux de macOS (/etc/ssl/cert.pem). La vérification n'est jamais désactivée."""
    global _ctx
    if _ctx is None:
        ctx = ssl.create_default_context()
        try:
            if ctx.cert_store_stats().get("x509_ca", 0) == 0 and os.path.exists("/etc/ssl/cert.pem"):
                ctx.load_verify_locations("/etc/ssl/cert.pem")
        except Exception:
            pass
        _ctx = ctx
    return _ctx


def _load_cache():
    global _cache
    if _cache is None:
        try:
            with open(CACHE_PATH, encoding="utf-8") as f:
                _cache = json.load(f)
        except (OSError, ValueError):
            _cache = {}
    return _cache


def _save_cache():
    with _cache_lock:
        c = _load_cache()
        if len(c) > CACHE_MAX:
            for k, _ in sorted(c.items(), key=lambda kv: kv[1][0])[: len(c) - CACHE_MAX]:
                c.pop(k, None)
        os.makedirs(kobo.APP_DIR, exist_ok=True)
        tmp = CACHE_PATH + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(c, f, ensure_ascii=False)
        os.replace(tmp, CACHE_PATH)


def _fixture(url):
    """Pour les tests : réponses enregistrées (variable KM_ONLINE_FIXTURES = fichier JSON {extrait d'URL: réponse})."""
    path = os.environ.get("KM_ONLINE_FIXTURES")
    if not path:
        return None
    with open(path, encoding="utf-8") as f:
        fx = json.load(f)
    for key, body in fx.items():
        if key in url:
            return body
    return ""


def fetch(url, binary=False):
    """GET avec limite de débit par site, cache disque (7 jours) et identification de l'application."""
    if not enabled():
        raise OfflineError("Les fonctions en ligne sont désactivées.")
    fx = _fixture(url)
    if fx is not None:
        if binary:
            import base64
            return base64.b64decode(fx) if fx else b""
        return fx
    if not binary:
        hit = _load_cache().get(url)
        if hit and time.time() - hit[0] < CACHE_TTL:
            return hit[1]
    host = urllib.parse.urlparse(url).hostname or ""
    with _net_lock:
        wait = MIN_INTERVAL.get(host, 0.5) - (time.time() - _last_call.get(host, 0))
        if wait > 0:
            time.sleep(wait)
        _last_call[host] = time.time()
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json, application/xml;q=0.9, */*;q=0.5"})
    try:
        with urllib.request.urlopen(req, timeout=15, context=_ssl_context()) as r:
            data = r.read(8 * 1024 * 1024)
    except Exception as e:
        raise RuntimeError("Connexion à %s impossible : %s" % (host, getattr(e, "reason", e)))
    if binary:
        return data
    text = data.decode("utf-8", "replace")
    with _cache_lock:
        _load_cache()[url] = [time.time(), text]
    _save_cache()
    return text


# ----------------------------------------------------------- outils de texte

def norm(s):
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower()
    s = re.sub(r"^(le|la|les|l|un|une|the|a|an)\s+", "", re.sub(r"[^a-z0-9]+", " ", s).strip())
    return s


def surname(author):
    parts = (author or "").split()
    return parts[-1] if parts else ""


def _local(tag):
    return tag.rsplit("}", 1)[-1]


# ----------------------------------------------------------------------- BnF

def _bnf_author(raw):
    """« Voltaire (1694-1778). Auteur du texte » → « Voltaire » ; « Flaubert, Gustave (1821-1880) » → « Gustave Flaubert »."""
    s = raw.strip()
    role = ""
    m = re.match(r"(.*?)\.\s+([A-ZÉ][^.]*)$", s)
    if m and "(" in m.group(1):
        s, role = m.group(1), m.group(2)
    s = re.sub(r"\s*\([^)]*\)", "", s).strip(" .")
    if "," in s:
        last, first = [x.strip() for x in s.split(",", 1)]
        s = (first + " " + last).strip()
    return s, role.lower()


def _bnf_publisher(raw):
    s = re.sub(r"\s*\([^)]*\)", "", raw).strip(" ;,")
    if " : " in s:
        s = s.split(" : ", 1)[1]
    return s.strip()


def bnf_search(title, author="", isbn=""):
    if isbn:
        q = 'bib.isbn all "%s"' % isbn
    else:
        q = 'bib.title all "%s"' % title.replace('"', " ")
        if author:
            q += ' and bib.author all "%s"' % surname(author).replace('"', " ")
    url = ("https://catalogue.bnf.fr/api/SRU?version=1.2&operation=searchRetrieve&recordSchema=dublincore"
           "&maximumRecords=6&query=" + urllib.parse.quote(q))
    xml = fetch(url)
    try:
        root = ET.fromstring(xml.encode("utf-8"))
    except ET.ParseError:
        return []
    out = []
    for rec in root.iter():
        if _local(rec.tag) != "dc":
            continue
        f = {}
        for el in rec:
            f.setdefault(_local(el.tag), []).append((el.text or "").strip())
        titles = [t for t in f.get("title", []) if t]
        if not titles:
            continue
        t = re.sub(r"\s*\[[^\]]*\]", "", titles[0]).split(" / ")[0].strip(" .")
        authors = []
        for c in f.get("creator", []):
            name, role = _bnf_author(c)
            if name and (not role or "auteur" in role):
                authors.append(name)
        isbn_found, ark = "", ""
        for ident in f.get("identifier", []):
            if ident.upper().startswith("ISBN") and not isbn_found:
                isbn_found = re.sub(r"[^\dX]", "", ident.upper()[4:])
            elif "ark:/" in ident and not ark:
                ark = ident[ident.index("ark:/"):]
        year = ""
        for d in f.get("date", []):
            m = re.search(r"\d{4}", d)
            if m:
                year = m.group(0)
                break
        langs = [LANG2.get(x.lower(), x.lower()) for x in f.get("language", []) if x]
        out.append({
            "source": "BnF · Catalogue général",
            "title": t, "authors": authors,
            "publisher": _bnf_publisher((f.get("publisher") or [""])[0]),
            "year": year, "isbn": isbn_found, "language": langs[0] if langs else "",
            "description": "", "cover": None,
            "link": ("https://catalogue.bnf.fr/" + ark) if ark else "",
        })
    return out


# --------------------------------------------------------------- Open Library

OL_FIELDS = ("key,title,author_name,first_publish_year,publisher,isbn,language,cover_i,subject,"
             "editions,editions.key,editions.title,editions.publisher,editions.isbn,editions.language,editions.cover_i")


def _ol_query(params):
    params = dict(params)
    params.setdefault("fields", OL_FIELDS)
    url = "https://openlibrary.org/search.json?" + urllib.parse.urlencode(params)
    try:
        data = json.loads(fetch(url) or "{}")
    except ValueError:
        return []
    return data.get("docs", []) if isinstance(data, dict) else []


def _ol_edition(doc, lang3):
    eds = ((doc.get("editions") or {}).get("docs") or []) if isinstance(doc.get("editions"), dict) else []
    for e in eds:
        if lang3 in (e.get("language") or []):
            return e
    return eds[0] if eds else {}


def _isbn13(lst):
    for x in lst or []:
        d = re.sub(r"[^\dX]", "", str(x).upper())
        if len(d) == 13:
            return d
    for x in lst or []:
        d = re.sub(r"[^\dX]", "", str(x).upper())
        if len(d) == 10:
            return d
    return ""


def ol_description(work_key):
    if not work_key or not re.match(r"^/works/OL\d+W$", work_key):
        return ""
    try:
        data = json.loads(fetch("https://openlibrary.org%s.json" % work_key) or "{}")
    except ValueError:
        return ""
    d = data.get("description", "")
    if isinstance(d, dict):
        d = d.get("value", "")
    return re.sub(r"\s*\(\[source\].*$", "", str(d), flags=re.S).strip()


def ol_search(title, author="", isbn="", lang="fr"):
    lang3 = LANG3.get(lang, "fre")
    params = {"limit": 4, "lang": lang}
    if isbn:
        params["q"] = "isbn:%s" % isbn
    else:
        params["title"] = title
        if author:
            params["author"] = author
    out = []
    for i, doc in enumerate(_ol_query(params)):
        ed = _ol_edition(doc, lang3)
        langs = ed.get("language") or doc.get("language") or []
        out.append({
            "source": "Open Library",
            "title": ed.get("title") or doc.get("title", ""),
            "authors": doc.get("author_name") or [],
            "publisher": (ed.get("publisher") or doc.get("publisher") or [""])[0],
            "year": str(doc.get("first_publish_year") or ""),
            "isbn": _isbn13(ed.get("isbn") or doc.get("isbn")),
            "language": LANG2.get(lang3, "") if lang3 in langs else (LANG2.get(langs[0], "") if langs else ""),
            "description": ol_description(doc.get("key")) if i == 0 else "",
            "cover": ed.get("cover_i") or doc.get("cover_i"),
            "link": "https://openlibrary.org" + (ed.get("key") or doc.get("key") or ""),
        })
    return out


def metadata_candidates(book):
    """Éditions trouvées pour un livre : BnF d'abord (éditions françaises), puis Open Library."""
    title, author, isbn = book.get("title", ""), (book.get("author") or "").split(" & ")[0], book.get("isbn", "")
    lang = book.get("lang") or "fr"
    results, errors = [], []
    for fn in (bnf_search, lambda t, a, i: ol_search(t, a, i, lang)):
        try:
            found = fn(title, author, isbn)
            if not found and isbn:  # ISBN inconnu : on retente par titre et auteur
                found = fn(title, author, "")
            results.extend(found[:3])
        except OfflineError:
            raise
        except Exception as e:
            errors.append(str(e))
    return {"candidates": results[:6], "errors": errors}


def cover_bytes(cover_id, size="M"):
    """Couverture Open Library (mise en cache sur le disque)."""
    cover_id = str(cover_id)
    if not cover_id.isdigit() or size not in ("S", "M", "L"):
        raise ValueError("Couverture invalide.")
    os.makedirs(COVER_DIR, exist_ok=True)
    path = os.path.join(COVER_DIR, "%s-%s.jpg" % (cover_id, size))
    if os.path.exists(path):
        with open(path, "rb") as f:
            return f.read()
    data = fetch("https://covers.openlibrary.org/b/id/%s-%s.jpg?default=false" % (cover_id, size), binary=True)
    if not data or len(data) < 200:
        raise ValueError("Pas de couverture.")
    with open(path, "wb") as f:
        f.write(data)
    return data


# --------------------------------------------------------------- suggestions

SUBJECTS = [
    (("science fiction", "sf", "anticipation"), "science fiction"),
    (("fantasy", "fantastique", "fantasie"), "fantasy"),
    (("policier", "polar", "thriller", "enquete", "noir"), "detective and mystery stories"),
    (("jeunesse", "enfant", "enfants", "ado", "young adult"), "juvenile fiction"),
    (("classique", "classiques", "litterature classique"), "classic literature"),
    (("romance", "amour", "sentimental"), "love stories"),
    (("historique", "histoire", "roman historique"), "historical fiction"),
    (("horreur", "epouvante"), "horror tales"),
    (("bd", "bande dessinee", "bandes dessinees", "manga", "comics"), "comic books, strips"),
    (("poesie", "poemes"), "poetry"),
    (("theatre",), "drama"),
    (("biographie", "biographies", "memoires"), "biography"),
    (("philosophie",), "philosophy"),
    (("aventure", "aventures"), "adventure stories"),
]


def subject_for(collection_name):
    n = norm(collection_name)
    for keys, subject in SUBJECTS:
        if any(n == k or n.startswith(k + " ") or (" " + k) in (" " + n) for k in keys):
            return subject
    return None


def _sugg_from_docs(docs, lang3, owned, dismissed, reason, kind, seen):
    out = []
    for doc in docs:
        langs = doc.get("language") or []
        if langs and lang3 not in langs:
            continue  # pas d'édition dans votre langue : on ne propose pas
        ed = _ol_edition(doc, lang3)
        title = (ed.get("title") if lang3 in (ed.get("language") or []) else None) or doc.get("title", "")
        key = norm(title)
        if not key or key in owned or key in dismissed or key in seen:
            continue
        seen.add(key)
        out.append({
            "key": key, "title": title, "author": ", ".join((doc.get("author_name") or [])[:2]),
            "year": doc.get("first_publish_year") or "", "reason": reason, "kind": kind,
            "cover": ed.get("cover_i") or doc.get("cover_i"),
            "url": "https://openlibrary.org" + (doc.get("key") or ""),
        })
    return out


def suggestions(books, basis_books, collections_of_basis, dismissed, limit=18):
    """Suggestions par règles : suite de série, même auteur, même genre que vos collections."""
    owned = {norm(b["title"]) for b in books}
    dismissed = set(dismissed)
    langs = [b.get("lang") for b in basis_books if b.get("lang")]
    lang = max(set(langs), key=langs.count) if langs else "fr"
    lang3 = LANG3.get(lang[:2], "fre")
    fields = "key,title,author_name,first_publish_year,language,cover_i,editions,editions.title,editions.language,editions.cover_i"
    seen, series_items, author_items, genre_items = set(), [], [], []

    series = []
    for b in basis_books:
        if b.get("series") and (b["series"], b["author"]) not in series:
            series.append((b["series"], b["author"], b["title"]))
    for s, a, t in series[:3]:
        docs = _ol_query({"q": s, "author": a.split(" & ")[0], "lang": lang, "limit": 15, "fields": fields})
        series_items += _sugg_from_docs(docs, lang3, owned, dismissed, "Même série que « %s »" % t, "série", seen)

    counts = {}
    example = {}
    for b in basis_books:
        for a in (b.get("author") or "").split(" & "):
            if a.strip():
                counts[a.strip()] = counts.get(a.strip(), 0) + 1
                example.setdefault(a.strip(), b["title"])
    for a in sorted(counts, key=lambda x: -counts[x])[:4]:
        docs = _ol_query({"author": a, "lang": lang, "sort": "editions", "limit": 15, "fields": fields})
        author_items += _sugg_from_docs(docs, lang3, owned, dismissed, "Même auteur que « %s »" % example[a], "auteur", seen)[:4]

    subjects = []
    for c in collections_of_basis:
        sub = subject_for(c)
        if sub and (sub, c) not in subjects:
            subjects.append((sub, c))
    for sub, c in subjects[:2]:
        docs = _ol_query({"q": 'subject:"%s"' % sub, "lang": lang, "sort": "editions", "limit": 25, "fields": fields})
        genre_items += _sugg_from_docs(docs, lang3, owned, dismissed, "Proche de vos livres « %s »" % c, "genre", seen)[:5]

    # mélange : une suite de série, un même auteur, un même genre…
    out, lists = [], [series_items, author_items, genre_items]
    while any(lists) and len(out) < limit:
        for lst in lists:
            if lst and len(out) < limit:
                out.append(lst.pop(0))
    return out


class SuggestionJob:
    """Calcule les suggestions en arrière-plan (les requêtes sont espacées d'une seconde)."""

    def __init__(self):
        self.lock = threading.Lock()
        self.jobs = {}   # clé -> {"status", "items", "error", "at"}

    def get(self, key, compute):
        with self.lock:
            job = self.jobs.get(key)
            if job and (job["status"] == "pending" or time.time() - job["at"] < 1800):
                return dict(job)
            job = {"status": "pending", "items": [], "error": "", "at": time.time()}
            self.jobs[key] = job

        def run():
            try:
                items = compute()
                res = {"status": "ready", "items": items, "error": "", "at": time.time()}
            except Exception as e:
                res = {"status": "error", "items": [], "error": str(e), "at": time.time()}
            with self.lock:
                self.jobs[key] = res

        threading.Thread(target=run, daemon=True).start()
        return dict(job)

    def clear(self):
        with self.lock:
            self.jobs.clear()

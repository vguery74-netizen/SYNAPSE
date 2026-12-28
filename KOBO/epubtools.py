"""Outils EPUB : lecture des métadonnées, extraction de couverture, conversion kepub.

Bibliothèque standard uniquement (compatible Python 3.9, celui fourni par macOS).
La conversion reprend le principe de kepubify : chaque morceau de texte du corps
est entouré d'un <span class="koboSpan" id="kobo.P.S">, ce qui permet à la Kobo de
suivre la position de lecture, la pagination par chapitre et les statistiques.
"""

import posixpath
import re
import zipfile
import xml.etree.ElementTree as ET

NS = {
    "c": "urn:oasis:names:tc:opendocument:xmlns:container",
    "opf": "http://www.idpf.org/2007/opf",
    "dc": "http://purl.org/dc/elements/1.1/",
}

# ---------------------------------------------------------------- métadonnées


def _opf_path(z):
    try:
        root = ET.fromstring(z.read("META-INF/container.xml"))
        rf = root.find(".//c:rootfile", NS)
        if rf is not None and rf.get("full-path"):
            return rf.get("full-path")
    except Exception:
        pass
    for name in z.namelist():
        if name.lower().endswith(".opf"):
            return name
    return None


def _parse_opf(z):
    path = _opf_path(z)
    if not path:
        return None, None
    try:
        return path, ET.fromstring(z.read(path))
    except Exception:
        return path, None


def read_metadata(epub_path):
    """Renvoie les métadonnées principales (valeurs possiblement vides)."""
    meta = {"title": "", "authors": [], "series": "", "series_index": "", "language": "",
            "description": "", "publisher": "", "year": "", "isbn": ""}
    try:
        with zipfile.ZipFile(epub_path) as z:
            _, opf = _parse_opf(z)
    except Exception:
        return meta
    if opf is None:
        return meta
    md = opf.find("opf:metadata", NS)
    if md is None:
        return meta

    def first(tag):
        el = md.find(tag, NS)
        return (el.text or "").strip() if el is not None and el.text else ""

    meta["title"] = first("dc:title")
    meta["authors"] = [c.text.strip() for c in md.findall("dc:creator", NS) if c.text and c.text.strip()]
    meta["language"] = first("dc:language")
    meta["publisher"] = first("dc:publisher")
    meta["description"] = _strip_html(first("dc:description"))
    m = re.search(r"\d{4}", first("dc:date"))
    meta["year"] = m.group(0) if m else ""
    for ident in md.findall("dc:identifier", NS):
        isbn = _isbn_from(ident.text or "", ident.attrib)
        if isbn:
            meta["isbn"] = isbn
            break
    for m in md.findall("opf:meta", NS):
        name, prop = m.get("name", ""), m.get("property", "")
        if name == "calibre:series":
            meta["series"] = m.get("content", "")
        elif name == "calibre:series_index":
            meta["series_index"] = m.get("content", "")
        elif prop == "belongs-to-collection" and m.text and not meta["series"]:
            meta["series"] = m.text.strip()
        elif prop == "group-position" and m.text and not meta["series_index"]:
            meta["series_index"] = m.text.strip()
    return meta


def _strip_html(s):
    s = re.sub(r"<br\s*/?>|</p>", "\n", s or "", flags=re.I)
    s = re.sub(r"</?(?:p|br|div|span|i|b|em|strong|a|ul|ol|li|h\d|blockquote|small|sup|sub)\b[^>]*>", "", s, flags=re.I)
    import html as _html
    return re.sub(r"\n{3,}", "\n\n", _html.unescape(s)).strip()


def _isbn_from(text, attrib=None):
    """Extrait un ISBN-10/13 d'un identifiant (« urn:isbn:… », « ISBN 978… », ou attribut scheme=ISBN)."""
    t = (text or "").strip()
    scheme = ""
    for k, v in (attrib or {}).items():
        if k.endswith("scheme"):
            scheme = (v or "").lower()
    low = t.lower()
    if scheme == "isbn" or "isbn" in low or re.fullmatch(r"[\d\-\s]{10,17}[\dXx]?", t):
        digits = re.sub(r"[^\dXx]", "", t.split(":")[-1])
        if len(digits) in (10, 13) and (len(digits) == 10 or digits[:3] in ("978", "979")):
            return digits.upper()
    return ""


def read_cover(epub_path):
    """Renvoie (octets, type MIME) de l'image de couverture, ou (None, None)."""
    try:
        with zipfile.ZipFile(epub_path) as z:
            opf_path, opf = _parse_opf(z)
            if opf is None:
                return None, None
            base = posixpath.dirname(opf_path)
            manifest = opf.find("opf:manifest", NS)
            items = manifest.findall("opf:item", NS) if manifest is not None else []
            cover = None
            # EPUB 3
            for it in items:
                if "cover-image" in (it.get("properties") or "").split():
                    cover = it
                    break
            # EPUB 2
            if cover is None:
                md = opf.find("opf:metadata", NS)
                cid = None
                if md is not None:
                    for m in md.findall("opf:meta", NS):
                        if m.get("name") == "cover":
                            cid = m.get("content")
                for it in items:
                    if cid and it.get("id") == cid:
                        cover = it
                        break
            # Dernier recours : une image dont le nom contient « cover »
            if cover is None:
                for it in items:
                    if (it.get("media-type") or "").startswith("image/") and "cover" in (
                        (it.get("href") or "") + (it.get("id") or "")
                    ).lower():
                        cover = it
                        break
            if cover is None or not (cover.get("media-type") or "").startswith("image/"):
                return None, None
            href = posixpath.normpath(posixpath.join(base, _unquote(cover.get("href"))))
            return z.read(href), cover.get("media-type")
    except Exception:
        return None, None


def _unquote(s):
    from urllib.parse import unquote

    return unquote(s or "")


# ------------------------------------------------------------- conversion kepub

TOKEN_RE = re.compile(
    r"<!--.*?-->"
    r"|<!\[CDATA\[.*?\]\]>"
    r"|<\?.*?\?>"
    r"|<!(?:[^>\"']|\"[^\"]*\"|'[^']*')*>"
    r"|<(?:[^\"'>]|\"[^\"]*\"|'[^']*')*>",
    re.S,
)
TAG_NAME_RE = re.compile(r"<\s*(/)?\s*([A-Za-z_][\w:.\-]*)")
SENTENCE_RE = re.compile(r".*?(?:[.!?\u2026]+[\"'\u00bb\u201d\u2019)\]]*\s+|$)", re.S)

# Éléments dont on ne touche pas le texte
SKIP = {"head", "script", "style", "svg", "math", "title", "textarea", "select", "option"}
# Éléments qui ouvrent un nouveau « paragraphe » au sens Kobo
BLOCKS = {
    "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "td", "th",
    "dt", "dd", "pre", "figcaption", "caption", "section", "article", "aside",
    "header", "footer", "ol", "ul", "table", "figure",
}
VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"}

STYLE_HACK = (
    '<style type="text/css" class="kobostylehacks">'
    "div#book-inner { margin-top: 0; margin-bottom: 0; }"
    "</style>"
)


def _split_sentences(text):
    parts = [m.group(0) for m in SENTENCE_RE.finditer(text) if m.group(0)]
    return parts or [text]


def kepubify_xhtml(src):
    """Ajoute les koboSpans à un document XHTML (chaîne) et renvoie la chaîne modifiée."""
    if "koboSpan" in src:
        return src  # déjà converti
    out = []
    stack = []
    in_body = False
    style_added = False
    para = 0
    seg = 0

    def skipping():
        return any(n in SKIP for n in stack)

    pos = 0
    for m in TOKEN_RE.finditer(src):
        text = src[pos:m.start()]
        pos = m.end()
        if text:
            if in_body and not skipping() and text.strip():
                if para == 0:
                    para, seg = 1, 0
                lead = text[: len(text) - len(text.lstrip())]
                trail = text[len(text.rstrip()):]
                core = text.strip()
                out.append(lead)
                for piece in _split_sentences(core):
                    seg += 1
                    out.append('<span class="koboSpan" id="kobo.%d.%d">%s</span>' % (para, seg, piece))
                out.append(trail)
            else:
                out.append(text)
        tok = m.group(0)
        tm = TAG_NAME_RE.match(tok)
        if not tm:
            out.append(tok)
            continue
        closing = bool(tm.group(1))
        name = tm.group(2).lower().split(":")[-1]
        self_closing = tok.rstrip(">").rstrip().endswith("/")
        if closing:
            if name == "head" and not style_added:
                out.append(STYLE_HACK)
                style_added = True
            if name == "body" and in_body:
                out.append("</div></div>")
                in_body = False
            # dépile jusqu'à l'élément correspondant (tolère un balisage imparfait)
            if name in stack:
                while stack:
                    if stack.pop() == name:
                        break
            out.append(tok)
            continue
        if name == "img" and in_body and not skipping():
            para += 1
            seg = 1
            out.append('<span class="koboSpan" id="kobo.%d.1">%s</span>' % (para, tok))
            continue
        out.append(tok)
        if self_closing or name in VOID:
            continue
        stack.append(name)
        if name == "body":
            in_body = True
            out.append('<div id="book-columns"><div id="book-inner">')
        elif name in BLOCKS and in_body and not skipping():
            para += 1
            seg = 0
    out.append(src[pos:])
    return "".join(out)


def _decode(data):
    if data.startswith(b"\xef\xbb\xbf"):
        return data[3:].decode("utf-8"), "utf-8", b"\xef\xbb\xbf"
    m = re.match(rb"<\?xml[^>]*encoding=[\"']([\w.\-]+)[\"']", data)
    enc = m.group(1).decode("ascii").lower() if m else "utf-8"
    try:
        return data.decode(enc), enc, b""
    except (UnicodeDecodeError, LookupError):
        try:
            return data.decode("utf-8"), "utf-8", b""
        except UnicodeDecodeError:
            return data.decode("latin-1"), "latin-1", b""


def _well_formed(s):
    try:
        ET.fromstring(s.encode("utf-8") if not s.lstrip().startswith("<?xml") else re.sub(r"^\s*<\?xml[^>]*\?>", "", s).encode("utf-8"))
        return True
    except Exception:
        return False


def _fix_opf_cover(opf_bytes):
    """Ajoute properties="cover-image" à l'item de couverture EPUB 2 (aide la Kobo à afficher la couverture)."""
    text, enc, bom = _decode(opf_bytes)
    m = re.search(r"<meta\b[^>]*\bname=[\"']cover[\"'][^>]*>", text)
    if not m:
        return opf_bytes
    cm = re.search(r"\bcontent=[\"']([^\"']+)[\"']", m.group(0))
    if not cm or "cover-image" in text:
        return opf_bytes
    cid = re.escape(cm.group(1))
    item_re = re.compile(r"(<item\b(?=[^>]*\bid=[\"']%s[\"'])[^>]*?)(\s*/?>)" % cid)
    new, n = item_re.subn(lambda mm: mm.group(1) + ' properties="cover-image"' + mm.group(2), text, count=1)
    return bom + new.encode(enc) if n else opf_bytes


def convert_to_kepub(src_path, dst_path):
    """Convertit un EPUB en kepub. Renvoie le nombre de fichiers XHTML convertis."""
    converted = 0
    with zipfile.ZipFile(src_path) as zin:
        opf_path, opf = _parse_opf(zin)
        xhtml = set()
        if opf is not None:
            base = posixpath.dirname(opf_path)
            man = opf.find("opf:manifest", NS)
            for it in (man.findall("opf:item", NS) if man is not None else []):
                if it.get("media-type") in ("application/xhtml+xml", "text/html"):
                    xhtml.add(posixpath.normpath(posixpath.join(base, _unquote(it.get("href")))))
        else:
            xhtml = {n for n in zin.namelist() if n.lower().endswith((".xhtml", ".html", ".htm"))}

        with zipfile.ZipFile(dst_path, "w") as zout:
            names = zin.namelist()
            # « mimetype » doit être le premier fichier, non compressé
            zout.writestr(zipfile.ZipInfo("mimetype"), b"application/epub+zip", compress_type=zipfile.ZIP_STORED)
            for name in names:
                if name == "mimetype":
                    continue
                data = zin.read(name)
                if name in xhtml:
                    text, enc, bom = _decode(data)
                    new = kepubify_xhtml(text)
                    # Sécurité : si le document était bien formé et ne l'est plus, on garde l'original
                    if new != text and (_well_formed(new) or not _well_formed(text)):
                        data = bom + new.encode(enc)
                        converted += 1
                elif name == opf_path:
                    data = _fix_opf_cover(data)
                zout.writestr(name, data, compress_type=zipfile.ZIP_DEFLATED)
    return converted


# ------------------------------------------------------- écriture des métadonnées

_DC = "http://purl.org/dc/elements/1.1/"


def _xml_text(s):
    from xml.sax.saxutils import escape
    return escape(s or "", {'"': "&quot;"})


def _remove_elems(meta_xml, pattern):
    return re.sub(pattern, "", meta_xml, flags=re.S)


def write_metadata(epub_path, fields, cover=None):
    """Réécrit l'OPF d'un EPUB/kepub avec les champs donnés (seuls les champs présents changent).

    fields : title, authors (liste), series, series_index, description, publisher, year, language, isbn
    cover  : (octets, type MIME) pour remplacer la couverture, ou None.
    L'EPUB est réécrit dans un fichier temporaire puis remplacé : en cas d'erreur, l'original reste intact.
    """
    import os
    import tempfile
    with zipfile.ZipFile(epub_path) as zin:
        opf_path = _opf_path(zin)
        if not opf_path:
            raise ValueError("Ce fichier EPUB n'a pas de description (OPF) lisible.")
        raw = zin.read(opf_path)
        text, enc, bom = _decode(raw)
        new_text, cover_name = _rewrite_opf(text, fields, opf_path, cover)
        try:
            ET.fromstring(re.sub(r"^\s*<\?xml[^>]*\?>", "", new_text).encode("utf-8"))
        except ET.ParseError as e:
            raise ValueError("Réécriture des métadonnées impossible (OPF invalide : %s)." % e)
        fd, tmp = tempfile.mkstemp(suffix=".epub", dir=os.path.dirname(os.path.abspath(epub_path)))
        os.close(fd)
        try:
            with zipfile.ZipFile(tmp, "w") as zout:
                zout.writestr(zipfile.ZipInfo("mimetype"), b"application/epub+zip", compress_type=zipfile.ZIP_STORED)
                for info in zin.infolist():
                    if info.filename == "mimetype" or info.filename == cover_name:
                        continue
                    data = zin.read(info.filename)
                    if info.filename == opf_path:
                        data = bom + new_text.encode(enc)
                    zout.writestr(info.filename, data, compress_type=zipfile.ZIP_DEFLATED)
                if cover_name:
                    zout.writestr(cover_name, cover[0], compress_type=zipfile.ZIP_STORED)
            with open(tmp, "rb") as f:
                os.fsync(f.fileno())
            os.replace(tmp, epub_path)
        except Exception:
            if os.path.exists(tmp):
                os.remove(tmp)
            raise


def _rewrite_opf(text, f, opf_path, cover):
    m = re.search(r"(<(?:\w+:)?metadata\b[^>]*>)(.*?)(</(?:\w+:)?metadata>)", text, re.S)
    if not m:
        raise ValueError("Bloc <metadata> introuvable dans l'OPF.")
    head, body, tail = m.group(1), m.group(2), m.group(3)
    # préfixe utilisé pour Dublin Core
    pm = re.search(r'xmlns:(\w+)="%s"' % re.escape(_DC), text)
    dc = pm.group(1) if pm else "dc"
    if not pm:
        head = head[:-1] + ' xmlns:dc="%s">' % _DC
    version3 = bool(re.search(r'<(?:\w+:)?package\b[^>]*\bversion="3', text))
    uid = ""
    um = re.search(r'<(?:\w+:)?package\b[^>]*\bunique-identifier="([^"]+)"', text)
    if um:
        uid = um.group(1)
    E = r"(?:\s*<{p}:{t}\b[^>]*/>|\s*<{p}:{t}\b[^>]*>.*?</{p}:{t}>)"
    META = r"\s*<(?:\w+:)?meta\b[^>]*{cond}[^>]*(?:/>|>.*?</(?:\w+:)?meta>)"

    def drop_refines(b, ids):
        for i in ids:
            b = re.sub(META.format(cond=r'\brefines="#%s"' % re.escape(i)), "", b, flags=re.S)
        return b

    def ids_of(b, tag):
        return re.findall(r'<%s:%s\b[^>]*\bid="([^"]+)"' % (dc, tag), b)

    add = []
    ind = "\n    "
    if "title" in f and f["title"].strip():
        body = drop_refines(body, ids_of(body, "title"))
        body = _remove_elems(body, E.format(p=dc, t="title"))
        add.append('<%s:title>%s</%s:title>' % (dc, _xml_text(f["title"].strip()), dc))
    if "authors" in f:
        authors = [a.strip() for a in f["authors"] if a.strip()]
        if authors:
            body = drop_refines(body, ids_of(body, "creator"))
            body = _remove_elems(body, E.format(p=dc, t="creator"))
            for i, a in enumerate(authors):
                if version3:
                    add.append('<%s:creator id="km-creator%d">%s</%s:creator>' % (dc, i, _xml_text(a), dc))
                    add.append('<meta refines="#km-creator%d" property="role" scheme="marc:relators">aut</meta>' % i)
                    add.append('<meta refines="#km-creator%d" property="file-as">%s</meta>' % (i, _xml_text(_file_as(a))))
                else:
                    add.append('<%s:creator opf:role="aut" opf:file-as="%s">%s</%s:creator>' % (dc, _xml_text(_file_as(a)), _xml_text(a), dc))
    for key, tag in (("description", "description"), ("publisher", "publisher"), ("language", "language")):
        if key in f:
            body = _remove_elems(body, E.format(p=dc, t=tag))
            if f[key].strip():
                add.append('<%s:%s>%s</%s:%s>' % (dc, tag, _xml_text(f[key].strip()), dc, tag))
    if "year" in f:
        body = _remove_elems(body, E.format(p=dc, t="date"))
        y = re.sub(r"[^\d]", "", f["year"])[:4]
        if len(y) == 4:
            add.append('<%s:date>%s-01-01</%s:date>' % (dc, y, dc))
    if "isbn" in f:
        isbn = re.sub(r"[^\dXx]", "", f["isbn"]).upper()
        # supprime les identifiants ISBN, sauf l'identifiant unique du livre (qu'on met à jour)
        def repl(mm):
            el = mm.group(0)
            idm = re.search(r'\bid="([^"]+)"', el)
            txt = re.sub(r"<[^>]+>", "", el)
            attrs = dict(re.findall(r'([\w:]+)="([^"]*)"', el))
            if not _isbn_from(txt, attrs):
                return el
            if idm and idm.group(1) == uid:
                return re.sub(r">[^<]*<", ">urn:isbn:%s<" % isbn, el, count=1) if isbn else el
            return ""
        body = re.sub(E.format(p=dc, t="identifier"), repl, body, flags=re.S)
        if isbn and not re.search(r"isbn:%s|>%s<" % (isbn, isbn), body, re.I):
            add.append('<%s:identifier opf:scheme="ISBN">urn:isbn:%s</%s:identifier>' % (dc, isbn, dc) if not version3
                       else '<%s:identifier>urn:isbn:%s</%s:identifier>' % (dc, isbn, dc))
    if "series" in f or "series_index" in f:
        body = _remove_elems(body, META.format(cond=r'\bname="calibre:series(?:_index)?"'))
        coll_ids = re.findall(r'<(?:\w+:)?meta\b[^>]*\bproperty="belongs-to-collection"[^>]*\bid="([^"]+)"', body)
        coll_ids += re.findall(r'<(?:\w+:)?meta\b[^>]*\bid="([^"]+)"[^>]*\bproperty="belongs-to-collection"', body)
        body = drop_refines(body, coll_ids)
        body = _remove_elems(body, META.format(cond=r'\bproperty="belongs-to-collection"'))
        series = (f.get("series") or "").strip()
        idx = (f.get("series_index") or "").strip().replace(",", ".")
        if series:
            add.append('<meta name="calibre:series" content="%s"/>' % _xml_text(series))
            if idx:
                add.append('<meta name="calibre:series_index" content="%s"/>' % _xml_text(idx))
            if version3:
                add.append('<meta property="belongs-to-collection" id="km-series">%s</meta>' % _xml_text(series))
                add.append('<meta refines="#km-series" property="collection-type">series</meta>')
                if idx:
                    add.append('<meta refines="#km-series" property="group-position">%s</meta>' % _xml_text(idx))
    if "opf:" in "".join(add) and "xmlns:opf=" not in text:
        head = head[:-1] + ' xmlns:opf="http://www.idpf.org/2007/opf">'

    cover_name = None
    if cover:
        data, mime = cover
        ext = {"image/png": "png", "image/gif": "gif", "image/webp": "webp"}.get(mime, "jpg")
        base = posixpath.dirname(opf_path)
        href = "km-cover.%s" % ext
        cover_name = posixpath.join(base, href) if base else href
        # retire l'ancien marquage de couverture
        body = _remove_elems(body, META.format(cond=r'\bname="cover"'))
        text_after = text[:m.start()] + head + body + tail + text[m.end():]
        text_after = re.sub(r'(<(?:\w+:)?item\b[^>]*\bproperties=")([^"]*)\bcover-image\b\s*', r"\1\2", text_after)
        text_after = re.sub(r'<(?:\w+:)?item\b[^>]*\bid="km-cover"[^>]*/>\s*', "", text_after)
        text_after = re.sub(r"(</(?:\w+:)?manifest>)",
                            '  <item id="km-cover" href="%s" media-type="%s" properties="cover-image"/>\n  \\1' % (href, mime),
                            text_after, count=1)
        add.append('<meta name="cover" content="km-cover"/>')
        m2 = re.search(r"(<(?:\w+:)?metadata\b[^>]*>)(.*?)(</(?:\w+:)?metadata>)", text_after, re.S)
        body2 = m2.group(2).rstrip() + "".join(ind + a for a in add) + "\n  "
        return text_after[:m2.start()] + m2.group(1) + body2 + m2.group(3) + text_after[m2.end():], cover_name

    body = body.rstrip() + "".join(ind + a for a in add) + "\n  "
    return text[:m.start()] + head + body + tail + text[m.end():], cover_name


def _file_as(name):
    """« Antoine de Saint-Exupéry » → « Saint-Exupéry, Antoine de » (forme de classement)."""
    parts = name.split()
    if len(parts) < 2:
        return name
    particles = {"de", "du", "des", "d'", "van", "von", "der", "la", "le", "di", "da"}
    i = len(parts) - 1
    while i > 1 and parts[i - 1].lower() in particles:
        i -= 1
    given, parts_particles = parts[:i], []
    surname = parts[-1] if i == len(parts) - 1 else " ".join(parts[i:])
    if i < len(parts) - 1:
        parts_particles = parts[i:-1]
        surname = parts[-1]
    return "%s, %s" % (surname, " ".join(given + parts_particles))

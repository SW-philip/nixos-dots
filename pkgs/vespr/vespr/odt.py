"""Plain text in from .odt and out to it, a line to a paragraph. Italic and bold are
*asterisks* and **pairs** in the text. Never writes to an .odt that exists."""

import re
import zipfile
from pathlib import Path
from xml.etree import ElementTree as ET
from xml.sax.saxutils import escape

NS = {
    "office": "urn:oasis:names:tc:opendocument:xmlns:office:1.0",
    "text": "urn:oasis:names:tc:opendocument:xmlns:text:1.0",
    "style": "urn:oasis:names:tc:opendocument:xmlns:style:1.0",
    "fo": "urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0",
}
MIME = "application/vnd.oasis.opendocument.text"


def q(name):
    prefix, tag = name.split(":")
    return f"{{{NS[prefix]}}}{tag}"


# Generated, deleted, or about the text rather than in it
SKIP = {q("text:tracked-changes"), q("text:table-of-content"), q("text:sequence-decls"),
        q("office:annotation"), q("office:annotation-end"), q("text:note-citation")}


def _styles(roots):
    """style name -> (parent, italic, bold); None where the style doesn't say."""
    out = {}
    for root in roots:
        for s in root.iter(q("style:style")):
            props = s.find(q("style:text-properties"))
            slant = weight = None
            if props is not None:
                slant, weight = props.get(q("fo:font-style")), props.get(q("fo:font-weight"))
            out[s.get(q("style:name"))] = (
                s.get(q("style:parent-style-name")),
                None if slant is None else slant in ("italic", "oblique"),
                None if weight is None else weight in ("bold", "600", "700", "800", "900"))
    return out


def _look(styles, name, inherited):
    italic = bold = None
    seen = set()
    while name in styles and name not in seen and (italic is None or bold is None):
        seen.add(name)
        name, i, b = styles[name]
        italic, bold = i if italic is None else italic, b if bold is None else bold
    return (inherited[0] if italic is None else italic, inherited[1] if bold is None else bold)


def _runs(el, styles, look):
    """(text, look) pieces of a paragraph, in order."""
    def plain(s):
        return re.sub(r"[ \t\r\n]+", " ", s or "")
    yield plain(el.text), look
    for child in el:
        if child.tag == q("text:s"):
            yield " " * int(child.get(q("text:c"), 1)), look
        elif child.tag == q("text:tab"):
            yield "\t", look
        elif child.tag == q("text:line-break"):
            yield "\n", look
        elif child.tag == q("text:note"):
            body = " ".join("".join(p.itertext()) for p in child.iter(q("text:p")))
            yield f" [{plain(body).strip()}]", look
        elif child.tag not in SKIP:
            inner = look
            if child.tag == q("text:span"):
                inner = _look(styles, child.get(q("text:style-name")), look)
            yield from _runs(child, styles, inner)
        yield plain(child.tail), look


def _marked(runs):
    merged = []
    for text, look in runs:
        # a mark pair can't cross a line, so a run is cut at line breaks
        for part in re.split(r"(\n)", text):
            here = (False, False) if part == "\n" else look
            if part and merged and merged[-1][1] == here and part != "\n":
                merged[-1][0] += part
            elif part:
                merged.append([part, here])
    out = ""
    for text, (italic, bold) in merged:
        core, stars = text.strip(), "*" * (italic + 2 * bold)
        if stars and re.search(r"\w", core):  # a bold "***" is still just a section break
            lead = text[:len(text) - len(text.lstrip())]
            out += lead + stars + core + stars + text[len(lead) + len(core):]
        else:
            out += text
    return out


def read(path):
    with zipfile.ZipFile(path) as z:
        content = ET.fromstring(z.read("content.xml"))
        named = [ET.fromstring(z.read("styles.xml"))] if "styles.xml" in z.namelist() else []
    styles = _styles([*named, content])
    lines = []

    def walk(el):
        for child in el:
            if child.tag == q("text:h"):  # bold by being a heading; marks would only repeat it
                lines.append("".join(t for t, _ in _runs(child, {}, (False, False))))
            elif child.tag == q("text:p"):
                look = _look(styles, child.get(q("text:style-name")), (False, False))
                lines.append(_marked(_runs(child, styles, look)))
            elif child.tag not in SKIP:
                walk(child)
    walk(content.find(f"{q('office:body')}/{q('office:text')}"))
    text = "\n".join(line.rstrip() for line in "\n".join(lines).split("\n")).rstrip("\n")
    return text + "\n" if text else ""


MARK = re.compile(r"(?<!\*)(\*{1,3})(?=[^\s*])([^*\n]+?)(?<=[^\s*])\1(?!\*)")


def _inline(s):
    s = escape(re.sub(r"[\x00-\x08\x0b-\x1f\ufffe\uffff]", "", s))
    # ODF collapses runs of spaces, and drops one that opens a paragraph
    s = re.sub(r"^ +| {2,}", lambda m: f'<text:s text:c="{len(m[0])}"/>', s)
    return s.replace("\t", "<text:tab/>")


def _paragraph(line):
    out, at = "", 0
    for m in MARK.finditer(line):
        out += _inline(line[at:m.start()])
        out += f'<text:span text:style-name="V{len(m[1])}">{_inline(m[2])}</text:span>'
        at = m.end()
    return f'<text:p text:style-name="Standard">{out}{_inline(line[at:])}</text:p>'


def write(path, text):
    xmlns = " ".join(f'xmlns:{k}="{v}"' for k, v in NS.items())
    italic, bold = 'fo:font-style="italic"', 'fo:font-weight="bold"'
    looks = "".join(f'<style:style style:name="V{n}" style:family="text"><style:text-properties {p}/></style:style>'
                    for n, p in ((1, italic), (2, bold), (3, f"{italic} {bold}")))
    body = "".join(_paragraph(line) for line in text.removesuffix("\n").split("\n"))
    content = (f'<?xml version="1.0" encoding="UTF-8"?><office:document-content {xmlns} office:version="1.3">'
               f"<office:automatic-styles>{looks}</office:automatic-styles>"
               f"<office:body><office:text>{body}</office:text></office:body></office:document-content>")
    manifest = ('<?xml version="1.0" encoding="UTF-8"?><manifest:manifest '
                'xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.3">'
                f'<manifest:file-entry manifest:full-path="/" manifest:version="1.3" manifest:media-type="{MIME}"/>'
                '<manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>'
                "</manifest:manifest>")
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "xb") as f, zipfile.ZipFile(f, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("mimetype", MIME, zipfile.ZIP_STORED)
        z.writestr("content.xml", content)
        z.writestr("META-INF/manifest.xml", manifest)


def export(folder, stem, text):
    """Write text to folder/odt/stem.odt, or -2, -3: an earlier one may have been formatted since."""
    n, path = 2, Path(folder) / "odt" / f"{stem}.odt"
    while path.exists():
        path, n = path.with_name(f"{stem}-{n}.odt"), n + 1
    write(path, text)
    return path

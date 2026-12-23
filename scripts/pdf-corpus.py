#!/usr/bin/env python3
"""Writes the PDF corpus in spec/pdf/corpus/manifest.json: small synthetic files, one per structure a signer meets.

The manifest is the corpus. Each entry of "files" holds the bytes of one PDF as Base64 (pdfBase64, standard
alphabet, padded, one line), their SHA-256 digest (sha256, lowercase hex) and what a core must make of the file.
Every core (Swift, Kotlin, C#) checks the bytes against the digest and signs each file in its tests. The files
hold no personal data and no third-party content; all text is written here.

    python3 scripts/pdf-corpus.py                # rewrite the corpus (needs pikepdf for a few variants)
    python3 scripts/pdf-corpus.py --check        # read every file back with pikepdf and compare with the manifest
    python3 scripts/pdf-corpus.py --export DIR   # write the files as DIR/<name>.pdf; standard library only

Most files are written byte by byte so that they keep the exact oddity they are named after; pikepdf (qpdf)
writes only what cannot be made by hand in a few lines: linearized files, files it compresses into object
streams, encrypted files. The encrypted ones change bytes between runs (encryption keys); commit them once.
Without pikepdf those six are taken from the manifest as they are; when one is not there, nothing is written.

A manifest is read only when it holds all 44 cases, no other, and for each the bytes its digest names.

--export writes nothing over a file that exists, and takes no name from the manifest that could leave DIR.
"""
import argparse
import base64
import binascii
import hashlib
import io
import json
import os
import pathlib
import re
import stat
import sys
import tempfile
import zlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "spec" / "pdf" / "corpus"
MANIFEST = OUT / "manifest.json"
HEADER = b"%PDF-1.7\n%\xe2\xe3\xcf\xd3\n"


def b(text):
    return text.encode("latin-1") if isinstance(text, str) else text


# ---------------------------------------------------------------------------------------------------------
# Logical documents: {number: body} where body is bytes (a plain object) or (dict bytes, stream bytes).

def page_content(title, line):
    text = f"BT /F1 20 Tf 60 740 Td ({title}) Tj ET\nBT /F1 11 Tf 60 715 Td ({line}) Tj ET\n"
    text += "0.85 0.85 0.85 RG 60 80 475 600 re S\n"
    return b(text)


def document(title, pages=1, catalog_extra="", page_extra=None, pages_extra="/MediaBox [0 0 595 842]", info=True,
             content_extra=b""):
    """1 catalog, 2 page tree, 3 font, 4 info, then for page i: 5+2i the page, 6+2i its content."""
    objects = {}
    kids = " ".join(f"{5 + 2 * i} 0 R" for i in range(pages))
    objects[1] = b(f"<< /Type /Catalog /Pages 2 0 R {catalog_extra} >>")
    objects[2] = b(f"<< /Type /Pages /Kids [{kids}] /Count {pages} {pages_extra} >>")
    objects[3] = b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"
    if info:
        objects[4] = b(f"<< /Title ({title}) /Producer (eSemnBun corpus) >>")
    for index in range(pages):
        extra = page_extra(index) if page_extra else ""
        objects[5 + 2 * index] = b(
            f"<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 3 0 R >> >> /Contents {6 + 2 * index} 0 R {extra} >>")
        objects[6 + 2 * index] = (b"", page_content(title, f"Page {index + 1} of {pages}") + content_extra)
    return objects


def serialize(number, body, generation=0, eol=b"\n"):
    if isinstance(body, tuple):
        entries, data = body
        head = b"<< " + entries + b" /Length " + str(len(data)).encode() + b" >>"
        body = head + eol + b"stream\n" + data + b"\nendstream"
    return str(number).encode() + b" " + str(generation).encode() + b" obj" + eol + body + eol + b"endobj" + eol


class Writer:
    def __init__(self, header=HEADER):
        self.data = bytearray(header)
        self.offsets = {}           # number -> (offset, generation)

    def add(self, number, body, generation=0, eol=b"\n"):
        self.offsets[number] = (len(self.data), generation)
        self.data += serialize(number, body, generation, eol)

    def add_all(self, objects, eol=b"\n", generations=None):
        for number in sorted(objects):
            self.add(number, objects[number], (generations or {}).get(number, 0), eol)

    def table(self, trailer, size=None, eol=b"\n", first=0, only=None, free=()):
        """One classic cross-reference section. Returns its offset."""
        start = len(self.data)
        numbers = sorted(only if only is not None else self.offsets)
        size = size if size is not None else max(list(self.offsets) + [0]) + 1
        entry_end = b" " + eol if len(eol) == 1 else eol
        out = b"xref" + eol
        if only is None:
            out += str(first).encode() + b" " + str(size - first).encode() + eol
            for number in range(first, size):
                if number in self.offsets and number not in free:
                    offset, generation = self.offsets[number]
                    out += b"%010d %05d n" % (offset, generation) + entry_end
                else:
                    out += b"%010d %05d f" % (0, 65535 if number == 0 else 0) + entry_end
        else:
            out += b"0 1" + eol + b"0000000000 65535 f" + entry_end
            for number in numbers:
                offset, generation = self.offsets[number]
                out += str(number).encode() + b" 1" + eol + b"%010d %05d n" % (offset, generation) + entry_end
        out += b"trailer" + eol + b"<< /Size " + str(size).encode() + b" " + b(trailer) + b" >>" + eol
        self.data += out
        return start

    def stream_section(self, number, trailer, compressed=None, only=None, flate=True, predictor=False, size=None):
        """A cross-reference stream as object `number`. compressed: {object: (stream, index)}. Returns its offset."""
        start = len(self.data)
        self.offsets[number] = (start, 0)
        compressed = compressed or {}
        numbers = sorted(set(only if only is not None else list(self.offsets) + list(compressed)) | {number})
        size = size if size is not None else max(numbers) + 1
        rows = []
        if only is None:
            index = [(0, size)]
            for n in range(size):
                if n in compressed:
                    rows.append(bytes([2]) + compressed[n][0].to_bytes(4, "big") + compressed[n][1].to_bytes(2, "big"))
                elif n in self.offsets:
                    rows.append(bytes([1]) + self.offsets[n][0].to_bytes(4, "big") + self.offsets[n][1].to_bytes(2, "big"))
                else:
                    rows.append(bytes([0]) + (0).to_bytes(4, "big") + (65535 if n == 0 else 0).to_bytes(2, "big"))
        else:
            index = []
            for n in numbers:
                if index and index[-1][0] + index[-1][1] == n:
                    index[-1] = (index[-1][0], index[-1][1] + 1)
                else:
                    index.append((n, 1))
                if n in compressed:
                    rows.append(bytes([2]) + compressed[n][0].to_bytes(4, "big") + compressed[n][1].to_bytes(2, "big"))
                else:
                    rows.append(bytes([1]) + self.offsets[n][0].to_bytes(4, "big") + self.offsets[n][1].to_bytes(2, "big"))
        data = b"".join(rows)
        entries = f"/Type /XRef /Size {size} /W [1 4 2] /Index [{' '.join(f'{a} {c}' for a, c in index)}] {trailer}"
        if predictor:
            # PNG "Up" predictor on 7-byte rows, as most writers store cross-reference streams.
            previous = bytes(7)
            filtered = b""
            for row in rows:
                filtered += bytes([2]) + bytes((x - y) & 0xFF for x, y in zip(row, previous))
                previous = row
            data = zlib.compress(filtered)
            entries += " /Filter /FlateDecode /DecodeParms << /Predictor 12 /Columns 7 >>"
        elif flate:
            data = zlib.compress(data)
            entries += " /Filter /FlateDecode"
        self.data += serialize(number, (b(entries), data))
        return start

    def object_stream(self, number, members, flate=True):
        """Packs plain objects {number: body} into one object stream. Returns {number: (stream, index)}."""
        head, body, where = b"", b"", {}
        for index, n in enumerate(sorted(members)):
            head += str(n).encode() + b" " + str(len(body)).encode() + b" "
            body += members[n] + b"\n"
            where[n] = (number, index)
        data = head + body
        entries = f"/Type /ObjStm /N {len(members)} /First {len(head)}"
        if flate:
            data = zlib.compress(data)
            entries += " /Filter /FlateDecode"
        self.add(number, (b(entries), data))
        return where

    def end(self, startxref, eol=b"\n", last=True):
        self.data += b"startxref" + eol + str(startxref).encode() + eol + b"%%EOF" + (eol if last else b"")
        return self

    def bytes(self):
        return bytes(self.data)


def classic(objects, trailer="/Root 1 0 R /Info 4 0 R", eol=b"\n", **table):
    writer = Writer()
    writer.add_all(objects, eol)
    if 4 not in objects:
        trailer = trailer.replace(" /Info 4 0 R", "")
    return writer.end(writer.table(trailer, eol=eol, **table), eol).bytes()


# ---------------------------------------------------------------------------------------------------------
# The corpus. Each entry: name -> (bytes, expectation).

def expect(result="signed", pages=1, field="Signature1", xref="table", stamp=True, note="", limit=False):
    entry = {"result": result, "pages": pages, "field": field, "xref": xref, "stamp": stamp, "note": note}
    if limit:
        entry["limit"] = True
    return entry


def build():
    corpus = {}

    corpus["classic-minimal"] = (classic(document("Classic minimal")), expect(note="one page, one cross-reference table"))

    corpus["classic-crlf"] = (classic(document("CRLF line ends"), eol=b"\r\n"),
                              expect(note="CR LF line ends everywhere, 20-byte entries ending in CR LF"))

    corpus["classic-cr"] = (classic(document("CR line ends"), eol=b"\r"),
                            expect(note="CR line ends, as old Mac writers produced"))

    corpus["classic-no-info"] = (classic(document("No info", info=False)), expect(note="no /Info and no /ID in the trailer"))

    corpus["classic-id"] = (classic(document("With ID"), trailer="/Root 1 0 R /Info 4 0 R /ID [<00112233445566778899AABBCCDDEEFF> <FFEEDDCCBBAA99887766554433221100>]"),
                            expect(note="/ID must be carried into the new trailer"))

    # The last trailer of the file has no /Root: only the first section, which startxref names, has it.
    objects = document("Linearized by hand", pages=2)
    first_page = {n: objects[n] for n in (1, 2, 3, 4, 5, 6)}
    rest = {n: objects[n] for n in (7, 8)}
    # Layout of a linearized file: first-page section first (with /Root and /Prev), main section last.
    linear = bytearray(HEADER)
    offsets = {}
    for n in sorted(first_page):
        offsets[n] = len(linear)
        linear += serialize(n, first_page[n])
    first_at = len(linear)
    placeholder = b"%010d" % 0
    table = b"xref\n1 6\n" + b"".join(b"%010d 00000 n \n" % offsets[n] for n in sorted(first_page))
    table += b"trailer\n<< /Size 9 /Root 1 0 R /Info 4 0 R /Prev " + placeholder + b" >>\nstartxref\n0\n%%EOF\n"
    linear += table
    for n in sorted(rest):
        offsets[n] = len(linear)
        linear += serialize(n, rest[n])
    main_at = len(linear)
    linear += b"xref\n0 1\n0000000000 65535 f \n7 2\n" + b"".join(b"%010d 00000 n \n" % offsets[n] for n in sorted(rest))
    linear += b"trailer\n<< /Size 9 >>\nstartxref\n" + str(first_at).encode() + b"\n%%EOF\n"
    linear = bytes(linear).replace(b"/Prev " + placeholder, b"/Prev " + b"%010d" % main_at, 1)
    corpus["linearized-layout"] = (linear, expect(pages=2, note="the file's last trailer has no /Root; startxref leads to the first-page section, whose /Prev names the main one"))

    corpus["incremental-three"] = (three_revisions(), expect(pages=2, note="three revisions; the newest replaces a page and adds one"))

    corpus["generation-reused"] = (generation_reused(), expect(note="a page object with generation 2 and a free list"))

    data = classic(document("Size too small", pages=2))
    assert b"/Size 9 " in data
    corpus["size-too-small"] = (data.replace(b"/Size 9 ", b"/Size 6 "),
                                expect(pages=2, note="/Size smaller than the highest object: new objects must not reuse numbers"))

    corpus["xref-from-one"] = (xref_from_one(), expect(note="one subsection that starts at object 1, without the free head"))

    corpus["free-objects"] = (free_objects(), expect(note="unused numbers in the middle of the table and /Size above the last object"))

    corpus["trailing-bytes"] = (classic(document("Trailing bytes")) + b"\n\n\x00\x00\x00  \r\n",
                                expect(note="zero bytes and blank lines after the last %%EOF"))

    corpus["no-final-newline"] = (classic(document("No final newline"))[:-1], expect(note="the file ends with %%EOF, no line end"))

    junk = b"\x00\x00<!-- downloaded -->\n"
    corpus["junk-before-header"] = (junk + classic(document("Junk before header")),
                                    expect(note="bytes before %PDF; offsets count from the header, in the file and in the update"))

    data = classic(document("Wrong startxref"))
    at = data.rindex(b"startxref\n") + 10
    end = data.index(b"\n", at)
    corpus["startxref-wrong"] = (data[:at] + str(int(data[at:end]) + 37).encode() + data[end:],
                                 expect(note="startxref points into the middle of the table: objects are found by scanning"))

    data = classic(document("No table"))
    corpus["xref-missing"] = (data[:data.rindex(b"xref\n0 ")] + b"trailer\n<< /Root 1 0 R /Size 7 >>\n%%EOF\n",
                              expect(note="no cross-reference table at all, only a trailer"))

    decoy = b"% a comment and text that only look like structure\nBT /F1 8 Tf 60 60 Td (trailer << /Root 99 0 R >> startxref 12 %%EOF 7 0 obj << /Type /Catalog >> endobj) Tj ET\n"
    corpus["decoy-text"] = (classic(document("Decoy text", catalog_extra="/Lang (trailer /Root 98 0 R \\) /AcroForm 97 0 R) % /AcroForm 96 0 R\n",
                                             content_extra=decoy)),
                            expect(note="keywords inside strings, comments and stream data must not be taken for structure"))

    corpus["name-escapes"] = (classic(document("Name escapes", catalog_extra="/Acro#46orm << /Fields [] /DA (/Helv 0 Tf 0 g) >>")),
                              expect(note="/AcroForm spelled /Acro#46orm, inline, with other entries to keep"))

    corpus["form-inline"] = (form(inline=True), expect(note="inline /AcroForm in the catalog with a text field"))
    corpus["form-indirect"] = (form(inline=False), expect(note="/AcroForm in its own object, /Fields in another"))
    corpus["form-sigflags"] = (form(inline=False, flags=" /SigFlags 1 /NeedAppearances true"),
                               expect(note="/SigFlags 1 must become 3 and the other form entries stay"))

    corpus["signature-fields"] = (signature_fields(), expect(field="Signature8",
                                  note="empty signature fields named '/T (Signature1)' with a space, Signature3, and Signature7 as a kid"))

    corpus["extensions-adbe"] = (classic(document("Extensions", catalog_extra="/Extensions << /ADBE << /BaseVersion /1.7 /ExtensionLevel 8 >> >>")),
                                 expect(note="an /Extensions dictionary of another vendor: ESIC is added beside it"))

    corpus["pages-nested-rotated"] = (pages_nested(), expect(pages=4, note="nested page tree, inherited boxes, rotations 0/90/180/270, crop box away from the origin"))

    corpus["annots-indirect"] = (annots(), expect(pages=2, note="page 1 keeps /Annots in another object, page 2 has a direct array"))

    corpus["pages-many"] = (classic(document("Many pages", pages=24)), expect(pages=24, note="for stamps on chosen pages"))

    corpus["userunit"] = (classic(document("User unit", page_extra=lambda i: "/UserUnit 2")),
                          expect(stamp=False, note="signs; a visible stamp is refused because of /UserUnit"))

    corpus["xref-stream"] = (xref_stream(), expect(xref="stream", note="cross-reference stream, no object streams, PDF 1.5"))
    corpus["xref-stream-predictor"] = (xref_stream(predictor=True), expect(xref="stream", note="cross-reference stream with the PNG Up predictor"))
    corpus["object-streams"] = (object_streams(), expect(pages=2, xref="stream", note="catalog, page tree and pages inside an object stream"))
    corpus["object-streams-form"] = (object_streams(with_form=True), expect(pages=2, xref="stream",
                                     note="the form and its fields inside an object stream"))
    corpus["hybrid"] = (hybrid(), expect(xref="table", note="classic table with /XRefStm: the font and the info live in an object stream"))
    corpus["pdf-2.0"] = (xref_stream(header=b"%PDF-2.0\n%\xe2\xe3\xcf\xd3\n"), expect(xref="stream", note="PDF 2.0 header"))

    corpus["not-a-pdf"] = (b"PK\x03\x04 this is not a PDF file\n" * 8, expect(result="damaged", pages=0, stamp=False))
    data = classic(document("Truncated", pages=3))
    corpus["truncated"] = (data[:260], expect(result="damaged", pages=0, stamp=False, note="cut inside the first objects"))
    corpus["no-catalog"] = (classic({2: b"<< /Type /Pages /Kids [] /Count 0 >>"}, trailer="/Root 9 0 R"),
                            expect(result="damaged", pages=0, stamp=False, note="/Root names an object that does not exist"))

    corpus["limit-many-entries"] = (many_entries(), expect(xref="table", note=(
        "a cross-reference stream of compressed zeros that lists 400,000 objects in a file of 3 KB: not believed, "
        "the file is read by scanning it and the update carries a complete table")))
    corpus["limit-heavy-object-streams"] = (heavy_object_streams(), expect(result="damaged", pages=0, stamp=False, limit=True, note=(
        "the catalog and the pages in an object stream of 12 KB that unpacks to 12 MiB: refused for what it unpacks to")))

    add_pikepdf_variants(corpus)
    return corpus


def three_revisions():
    objects = document("Three revisions", pages=1)
    writer = Writer()
    writer.add_all(objects)
    first = writer.table("/Root 1 0 R /Info 4 0 R")
    writer.end(first)
    # Revision 2: new info.
    writer.add(4, b"<< /Title (Three revisions) /Producer (eSemnBun corpus) /Subject (second revision) >>")
    second = writer.table(f"/Root 1 0 R /Info 4 0 R /Prev {first}", size=7, only=[4])
    writer.end(second)
    # Revision 3: a second page.
    writer.add(2, b"<< /Type /Pages /Kids [5 0 R 7 0 R] /Count 2 /MediaBox [0 0 595 842] >>")
    writer.add(7, b"<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 3 0 R >> >> /Contents 8 0 R >>")
    writer.add(8, (b"", page_content("Three revisions", "Page 2 of 2, added by the third revision")))
    third = writer.table(f"/Root 1 0 R /Info 4 0 R /Prev {second}", size=9, only=[2, 7, 8])
    return writer.end(third).bytes()


def generation_reused():
    objects = document("Generation reused")
    writer = Writer()
    for number in sorted(objects):
        writer.add(number, objects[number], 2 if number == 5 else 0)
    # Object 7 is free and next in the free list after object 0.
    start = len(writer.data)
    out = b"xref\n0 8\n0000000007 65535 f \n"
    for number in range(1, 7):
        offset, generation = writer.offsets[number]
        out += b"%010d %05d n \n" % (offset, generation)
    out += b"0000000000 00003 f \n"
    out += b"trailer\n<< /Size 8 /Root 1 0 R /Info 4 0 R >>\n"
    writer.data += out
    data = writer.end(start).bytes()
    return data.replace(b"/Kids [5 0 R]", b"/Kids [5 2 R]")


def xref_from_one():
    objects = document("Table from one")
    writer = Writer()
    writer.add_all(objects)
    start = len(writer.data)
    out = b"xref\n1 6\n"
    for number in range(1, 7):
        out += b"%010d 00000 n \n" % writer.offsets[number][0]
    out += b"trailer\n<< /Size 7 /Root 1 0 R /Info 4 0 R >>\n"
    writer.data += out
    return writer.end(start).bytes()


def free_objects():
    objects = document("Free objects")
    moved = {1: objects[1], 2: objects[2], 3: objects[3], 4: objects[4]}
    moved[12] = b(objects[5].decode("latin-1").replace("/Contents 6 0 R", "/Contents 15 0 R"))
    moved[15] = objects[6]
    moved[2] = b(moved[2].decode("latin-1").replace("5 0 R", "12 0 R"))
    writer = Writer()
    writer.add_all(moved)
    return writer.end(writer.table("/Root 1 0 R /Info 4 0 R", size=20)).bytes()


def form(inline, flags=""):
    field = "<< /FT /Tx /T (name) /V (Ion Popescu) /Type /Annot /Subtype /Widget /Rect [60 600 300 620] /P 5 0 R /DA (/F1 11 Tf 0 g) >>"
    resources = "/DR << /Font << /F1 3 0 R >> >> /DA (/F1 11 Tf 0 g)"
    if inline:
        objects = document("Inline form", catalog_extra=f"/AcroForm << /Fields [7 0 R] {resources} >>",
                           page_extra=lambda i: "/Annots [7 0 R]")
        objects[7] = b(field)
    else:
        objects = document("Indirect form", catalog_extra="/AcroForm 8 0 R", page_extra=lambda i: "/Annots [7 0 R]")
        objects[7] = b(field)
        objects[8] = b(f"<< /Fields 9 0 R {resources}{flags} >>")
        objects[9] = b"[7 0 R]"
    return classic(objects)


def signature_fields():
    objects = document("Signature fields", catalog_extra="/AcroForm << /Fields [7 0 R 8 0 R 9 0 R] /SigFlags 1 >>",
                       page_extra=lambda i: "/Annots [7 0 R 8 0 R 10 0 R]")
    widget = "/Type /Annot /Subtype /Widget /P 5 0 R /F 4"
    objects[7] = b(f"<< /FT /Sig /T (Signature1) {widget} /Rect [60 500 260 560] >>")
    objects[8] = b(f"<< /FT /Sig /T(Signature3) {widget} /Rect [300 500 500 560] >>")
    objects[9] = b"<< /T (group) /Kids [10 0 R] >>"
    objects[10] = b(f"<< /FT /Sig /T <5369676E617475726537> /Parent 9 0 R {widget} /Rect [60 400 260 460] >>")
    data = classic(objects)
    # iText writes a space between the key and the string.
    assert b"/T (Signature1)" in data
    return data


def pages_nested():
    objects = {
        1: b"<< /Type /Catalog /Pages 2 0 R >>",
        2: b"<< /Type /Pages /Kids [10 0 R 20 0 R] /Count 4 /MediaBox [0 0 595 842] >>",
        3: b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
        4: b"<< /Title (Nested pages) /Producer (eSemnBun corpus) >>",
        10: b"<< /Type /Pages /Parent 2 0 R /Kids [11 0 R 12 0 R] /Count 2 /Rotate 90 >>",
        20: b"<< /Type /Pages /Parent 2 0 R /Kids [21 0 R 22 0 R] /Count 2 /CropBox [40 60 555 782] /Resources << /Font << /F1 3 0 R >> >> >>",
    }
    specs = {11: "/Rotate 0", 12: "", 21: "/Rotate 180", 22: "/Rotate 270 /MediaBox [0 0 842 595] /CropBox [20 20 822 575]"}
    for index, (number, extra) in enumerate(specs.items()):
        parent = 10 if number < 20 else 20
        resources = "/Resources << /Font << /F1 3 0 R >> >>" if parent == 10 else ""
        objects[number] = b(f"<< /Type /Page /Parent {parent} 0 R {resources} /Contents {number + 20} 0 R {extra} >>")
        objects[number + 20] = (b"", page_content("Nested pages", f"Page {index + 1} of 4"))
    return classic(objects)


def annots():
    objects = document("Annotations", pages=2, page_extra=lambda i: "/Annots 9 0 R" if i == 0 else "/Annots [11 0 R]")
    objects[9] = b"[10 0 R]"
    objects[10] = b"<< /Type /Annot /Subtype /Link /Rect [60 700 300 730] /Border [0 0 0] /A << /S /URI /URI (https://example.org/) >> >>"
    objects[11] = b"<< /Type /Annot /Subtype /Text /Rect [60 700 80 720] /Contents (A note \\(with brackets\\)) >>"
    return classic(objects)


def xref_stream(predictor=False, header=None):
    objects = document("Cross-reference stream")
    writer = Writer(header or b"%PDF-1.5\n%\xe2\xe3\xcf\xd3\n")
    writer.add_all(objects)
    start = writer.stream_section(7, "/Root 1 0 R /Info 4 0 R", predictor=predictor, flate=not predictor)
    return writer.end(start).bytes()


def many_entries():
    """A sound file whose cross-reference stream lists 400,000 objects, nearly all free, in a few kilobytes."""
    objects = document("Many entries")
    writer = Writer(b"%PDF-1.5\n%\xe2\xe3\xcf\xd3\n")
    writer.add_all(objects)
    number = max(objects) + 1
    start = len(writer.data)
    writer.offsets[number] = (start, 0)
    size = 400_000
    rows = b""
    for n in range(number + 1):
        if n in writer.offsets:
            rows += bytes([1]) + writer.offsets[n][0].to_bytes(4, "big") + writer.offsets[n][1].to_bytes(2, "big")
        else:
            rows += bytes([0]) + bytes(4) + (65535 if n == 0 else 0).to_bytes(2, "big")
    rows += bytes(7) * (size - number - 1)
    entries = f"/Type /XRef /Size {size} /W [1 4 2] /Index [0 {size}] /Root 1 0 R /Info 4 0 R /Filter /FlateDecode"
    writer.data += serialize(number, (b(entries), zlib.compress(rows, 9)))
    return writer.end(start).bytes()


def heavy_object_streams():
    """A sound file of about 13 KB whose plain objects sit in one object stream padded to 12 MiB."""
    objects = document("Heavy object streams")
    plain = {n: body for n, body in objects.items() if not isinstance(body, tuple)}
    streams = {n: body for n, body in objects.items() if isinstance(body, tuple)}
    writer = Writer(b"%PDF-1.6\n%\xe2\xe3\xcf\xd3\n")
    writer.add_all(streams)
    container = max(objects) + 1
    head, body, where = b"", b"", {}
    for index, n in enumerate(sorted(plain)):
        head += str(n).encode() + b" " + str(len(body)).encode() + b" "
        body += plain[n] + b"\n"
        where[n] = (container, index)
    data = head + body + b" " * (12 * 1024 * 1024)
    writer.add(container, (b(f"/Type /ObjStm /N {len(plain)} /First {len(head)} /Filter /FlateDecode"), zlib.compress(data, 9)))
    start = writer.stream_section(container + 1, "/Root 1 0 R /Info 4 0 R", compressed=where, predictor=True, flate=False)
    return writer.end(start).bytes()


def object_streams(with_form=False):
    extra = "/AcroForm 9 0 R" if with_form else ""
    objects = document("Object streams", pages=2, catalog_extra=extra,
                       page_extra=(lambda i: "/Annots [10 0 R]" if i == 0 else "") if with_form else None)
    if with_form:
        objects[9] = b"<< /Fields [10 0 R] /DA (/F1 11 Tf 0 g) /DR << /Font << /F1 3 0 R >> >> >>"
        objects[10] = b"<< /FT /Tx /T (name) /V (Ion Popescu) /Type /Annot /Subtype /Widget /Rect [60 600 300 620] /P 5 0 R /DA (/F1 11 Tf 0 g) >>"
    plain = {n: body for n, body in objects.items() if not isinstance(body, tuple)}
    streams = {n: body for n, body in objects.items() if isinstance(body, tuple)}
    writer = Writer(b"%PDF-1.6\n%\xe2\xe3\xcf\xd3\n")
    writer.add_all(streams)
    container = max(objects) + 1
    where = writer.object_stream(container, plain)
    start = writer.stream_section(container + 1, "/Root 1 0 R /Info 4 0 R", compressed=where, predictor=True, flate=False)
    return writer.end(start).bytes()


def hybrid():
    objects = document("Hybrid")
    hidden = {3: objects[3], 4: objects[4]}
    visible = {n: body for n, body in objects.items() if n not in hidden}
    writer = Writer(b"%PDF-1.5\n%\xe2\xe3\xcf\xd3\n")
    writer.add_all(visible)
    where = writer.object_stream(7, hidden)
    table_offsets = dict(writer.offsets)
    stream_at = writer.stream_section(8, "", compressed=where, only=[3, 4], size=9)
    # The classic table lists the hidden objects as free; /XRefStm tells newer readers where they are.
    start = len(writer.data)
    out = b"xref\n0 9\n0000000000 65535 f \n"
    for number in range(1, 9):
        if number in (3, 4):
            out += b"0000000000 00000 f \n"
        else:
            offset = table_offsets.get(number, writer.offsets.get(number, (0, 0)))[0]
            out += b"%010d 00000 n \n" % offset
    out += b"trailer\n<< /Size 9 /Root 1 0 R /Info 4 0 R /XRefStm " + str(stream_at).encode() + b" >>\n"
    writer.data += out
    return writer.end(start).bytes()


def add_pikepdf_variants(corpus):
    try:
        import pikepdf
    except ImportError:
        print("pikepdf is not installed: keeping the linearized, compressed and encrypted files that are in the manifest",
              file=sys.stderr)
        # All six or nothing: without pikepdf a variant that is not in the manifest cannot be made, and a
        # manifest written without it would be a corpus with a case less.
        try:
            kept = stored(only=VARIANTS)
        except CorpusError as error:
            raise CorpusError(f"{error}. pikepdf is not installed, so these six cannot be made here: nothing was "
                              "written. Install pikepdf or put the manifest back") from error
        for name, pages, xref, result, note in PIKEPDF_FILES:
            corpus[name] = (kept[name][0], expect(result=result, pages=pages, xref=xref, stamp=result == "signed", note=note))
        return
    source = classic(document("Written by qpdf", pages=3))

    def save(**options):
        out = io.BytesIO()
        with pikepdf.open(io.BytesIO(source)) as pdf:
            pdf.save(out, **options)
        return out.getvalue()

    plain = dict(static_id=True, compress_streams=False)
    made = {
        "qpdf-linearized": save(linearize=True, object_stream_mode=pikepdf.ObjectStreamMode.disable, **plain),
        "qpdf-linearized-streams": save(linearize=True, object_stream_mode=pikepdf.ObjectStreamMode.generate, **plain),
        "qpdf-object-streams": save(object_stream_mode=pikepdf.ObjectStreamMode.generate, static_id=True),
        "encrypted-rc4": save(encryption=pikepdf.Encryption(owner="owner", user="", R=3, metadata=False, aes=False), static_id=True),
        "encrypted-aes256": save(encryption=pikepdf.Encryption(owner="owner", user="", R=6), static_id=True),
        "encrypted-user-password": save(encryption=pikepdf.Encryption(owner="owner", user="user", R=6), static_id=True),
    }
    for name, pages, xref, result, note in PIKEPDF_FILES:
        corpus[name] = (made[name], expect(result=result, pages=pages, xref=xref, stamp=result == "signed", note=note))


PIKEPDF_FILES = [
    ("qpdf-linearized", 3, "table", "signed", "linearized by qpdf with classic tables: the last trailer has no /Root"),
    ("qpdf-linearized-streams", 3, "stream", "signed", "linearized by qpdf with object streams and cross-reference streams"),
    ("qpdf-object-streams", 3, "stream", "signed", "qpdf object streams with compressed stream data"),
    ("encrypted-rc4", 0, "table", "encrypted", "RC4, opens without a password, restrictions set"),
    ("encrypted-aes256", 0, "stream", "encrypted", "AES-256, opens without a password"),
    ("encrypted-user-password", 0, "stream", "encrypted", "AES-256, needs a password to open"),
]
VARIANTS = tuple(name for name, *_ in PIKEPDF_FILES)

# Every case of the corpus by name: the ones build() writes by hand, then the six of pikepdf. A manifest is
# read only when it holds exactly these, so a corpus that lost a case is refused by --check and --export too.
# A new case goes into build() and into this list; writing fails when the two differ.
CASES = (
    "annots-indirect", "classic-cr", "classic-crlf", "classic-id", "classic-minimal", "classic-no-info",
    "decoy-text", "extensions-adbe", "form-indirect", "form-inline", "form-sigflags", "free-objects",
    "generation-reused", "hybrid", "incremental-three", "junk-before-header", "limit-heavy-object-streams",
    "limit-many-entries", "linearized-layout", "name-escapes", "no-catalog", "no-final-newline", "not-a-pdf",
    "object-streams", "object-streams-form", "pages-many", "pages-nested-rotated", "pdf-2.0",
    "signature-fields", "size-too-small", "startxref-wrong", "trailing-bytes", "truncated", "userunit",
    "xref-from-one", "xref-missing", "xref-stream", "xref-stream-predictor",
) + VARIANTS


# ---------------------------------------------------------------------------------------------------------
# The manifest: reading it back, checking it, writing the files out.

class CorpusError(Exception):
    """The manifest, or a place to write to, is not what it must be."""


# A name becomes "<name>.pdf" in a folder: letters, digits, dot, hyphen and underscore, starting with a letter
# or a digit ("pdf-2.0" is one). Nothing that could name another folder, a hidden file, a drive or, on Windows,
# a device.
SAFE_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,63}")
DEVICES = {"CON", "PRN", "AUX", "NUL"} | {f"{port}{n}" for port in ("COM", "LPT") for n in range(10)}
DIGEST = re.compile(r"[0-9a-f]{64}")


def safe_name(name):
    if (not isinstance(name, str) or not SAFE_NAME.fullmatch(name) or name.endswith(".")
            or name.split(".")[0].upper() in DEVICES):
        raise CorpusError(f"{name!r} cannot be a file name")
    return name


def no_name_twice(pairs):
    """For json.loads: a name written twice in one object is an error, not "the last one counts"."""
    out = {}
    for key, value in pairs:
        if key in out:
            raise CorpusError(f"{key!r} is there twice")
        out[key] = value
    return out


def embed(data):
    """The two manifest fields for the bytes of one file."""
    return {"sha256": hashlib.sha256(data).hexdigest(), "pdfBase64": base64.b64encode(data).decode("ascii")}


def stored(path=None, only=None):
    """Reads the manifest: {name: (bytes, entry)}. Raises CorpusError unless it holds every case, no other, and
    for each the bytes it names.

    This is checked for every file before anything is done with one, also for the files that are damaged on
    purpose: a PDF that must not open still has to be the PDF that was written.

    only: read just these cases, each of which must be there, and leave the others unread. For the six files
    this script cannot make again without pikepdf.
    """
    path = MANIFEST if path is None else path
    try:
        manifest = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=no_name_twice)
    except (OSError, ValueError, CorpusError) as error:
        raise CorpusError(f"{path}: {error}") from error
    files = manifest.get("files") if isinstance(manifest, dict) else None
    if not isinstance(files, dict) or not files:
        raise CorpusError(f"{path}: no \"files\"")
    if only is None:
        folded = {}
        for name in files:
            safe_name(name)
            if name.casefold() in folded:
                raise CorpusError(f"{name}: differs from {folded[name.casefold()]} only by case")
            folded[name.casefold()] = name
        unknown = sorted(set(files) - set(CASES))
        if unknown:
            raise CorpusError(f"{path}: {', '.join(unknown)} is not a case of this corpus")
    wanted = CASES if only is None else only
    missing = [name for name in wanted if name not in files]
    if missing:
        raise CorpusError(f"{path}: {len(missing)} of {len(wanted)} cases missing: {', '.join(missing)}")
    return {name: (decoded(name, files[name]), files[name]) for name in wanted}


def decoded(name, entry):
    """The bytes of one entry, or CorpusError when the entry does not hold exactly the bytes it names."""
    if not isinstance(entry, dict):
        raise CorpusError(f"{name}: not an entry")
    text, digest = entry.get("pdfBase64"), entry.get("sha256")
    if not isinstance(text, str) or not text:
        raise CorpusError(f"{name}: no pdfBase64")
    if not isinstance(digest, str) or not DIGEST.fullmatch(digest):
        raise CorpusError(f"{name}: sha256 must be 64 lowercase hex digits")
    try:
        data = base64.b64decode(text, validate=True)
    except (binascii.Error, ValueError) as error:
        raise CorpusError(f"{name}: pdfBase64 is not Base64: {error}") from error
    if base64.b64encode(data).decode("ascii") != text:
        raise CorpusError(f"{name}: pdfBase64 is not the one way to write these bytes")
    if hashlib.sha256(data).hexdigest() != digest:
        raise CorpusError(f"{name}: the bytes do not have the digest in sha256")
    return data


def check():
    import pikepdf
    files = stored()             # the bytes and their digests first: no expected failure below may hide these
    failures = 0
    for name, (data, entry) in files.items():
        try:
            with pikepdf.open(io.BytesIO(data), password="user" if "user-password" in name else "") as pdf:
                pages = len(pdf.pages)
                state = "encrypted" if pdf.is_encrypted else "signed"
        except Exception as error:   # noqa: BLE001
            pages, state = 0, "damaged"
            if entry["result"] != "damaged":
                print(f"{name}: pikepdf cannot read it: {error}")
        if entry.get("limit"):
            # A sound file that the cores refuse for what it unpacks to: another reader opens it.
            if state == "damaged":
                failures += 1
                print(f"{name}: must be a sound file, pikepdf cannot read it")
            continue
        want_pages = entry["pages"] if entry["result"] == "signed" else pages
        if state != entry["result"] or pages != want_pages:
            failures += 1
            print(f"{name}: manifest says {entry['result']} with {entry['pages']} pages, pikepdf says {state} with {pages}")
    print(f"{len(files)} files checked, {failures} differ")
    return 1 if failures else 0


def export(folder):
    """Writes every file of the manifest as <folder>/<name>.pdf. Standard library only; nothing is written over."""
    files = stored()             # all of it is checked before the first byte is written
    folder = pathlib.Path(folder)
    if os.path.lexists(folder) and not folder.is_dir():
        raise CorpusError(f"{folder} is not a folder")
    targets = {name: folder / f"{name}.pdf" for name in sorted(files)}
    for target in targets.values():
        if target.parent != folder:
            raise CorpusError(f"{target.name} would leave {folder}")
    there = sorted(target.name for target in targets.values() if os.path.lexists(target))
    if there:
        raise CorpusError(f"{folder} already has {', '.join(there[:3])}{' and more' if len(there) > 3 else ''}: "
                          "nothing was written. Give a folder without these files")
    try:
        folder.mkdir(parents=True, exist_ok=True)
        for name, target in targets.items():
            try:
                with open(target, "xb") as out:      # "x": fails for a file, or a link, that appeared meanwhile
                    out.write(files[name][0])
            except FileExistsError as error:
                raise CorpusError(f"{target} appeared while writing: it was left as it is") from error
    except OSError as error:
        raise CorpusError(f"cannot write to {folder}: {error}") from error
    print(f"{len(targets)} files in {folder}")
    return 0


def write():
    corpus = build()
    manifest = {"about": "Written by scripts/pdf-corpus.py. result: signed | encrypted | damaged. field: the name the new "
                         "signature field gets. xref: the form of the appended cross-reference section. stamp: whether a "
                         "visible stamp can be placed. limit: a sound file the cores refuse for what it unpacks to "
                         "(PDFStructure.unpackedLimit). sha256: the SHA-256 digest of the file, lowercase hex. pdfBase64: "
                         "the file's bytes in Base64, on one line; `scripts/pdf-corpus.py --export DIR` writes them "
                         "out as <name>.pdf.", "files": {}}
    if sorted(corpus) != sorted(CASES):
        apart = sorted(set(corpus) ^ set(CASES))
        raise CorpusError(f"build() and CASES differ in {', '.join(apart)}: nothing was written")
    for name in sorted(corpus):
        data, expectation = corpus[name]
        manifest["files"][safe_name(name)] = {**expectation, **embed(data)}
    text = json.dumps(manifest, indent=2, ensure_ascii=False) + "\n"
    OUT.mkdir(parents=True, exist_ok=True)
    # The manifest is the only copy of the files. The new one is written beside it under a name of its own,
    # read back and compared, and only then put in its place; when anything fails the old one stays as it is.
    mode = stat.S_IMODE(MANIFEST.stat().st_mode) if MANIFEST.exists() else 0o644
    handle, fresh = tempfile.mkstemp(dir=OUT, prefix="manifest.", suffix=".new")
    fresh = pathlib.Path(fresh)
    try:
        with os.fdopen(handle, "w", encoding="utf-8", newline="\n") as out:
            out.write(text)
        back = stored(fresh)
        for name, (data, _) in corpus.items():
            if back[name][0] != data:
                raise CorpusError(f"{name}: read back with other bytes than were written")
        os.chmod(fresh, mode)
        os.replace(fresh, MANIFEST)
    except BaseException:
        fresh.unlink(missing_ok=True)
        raise
    print(f"{len(corpus)} files in {MANIFEST.relative_to(ROOT)}")
    return 0


def main():
    parser = argparse.ArgumentParser(description="The PDF corpus in spec/pdf/corpus/manifest.json. "
                                                 "Without an option: writes the corpus again.")
    how = parser.add_mutually_exclusive_group()
    how.add_argument("--check", action="store_true",
                     help="read every file back with pikepdf and compare with the manifest")
    how.add_argument("--export", metavar="DIR",
                     help="write the files as DIR/<name>.pdf; nothing is written over a file that exists")
    options = parser.parse_args()
    try:
        if options.check:
            return check()
        if options.export is not None:
            return export(options.export)
        return write()
    except CorpusError as error:
        print(f"pdf-corpus: {error}", file=sys.stderr)
        return 1
    except OSError as error:
        print(f"pdf-corpus: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())

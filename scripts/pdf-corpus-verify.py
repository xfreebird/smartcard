#!/usr/bin/env python3
"""Reads signed PDFs with libraries that share no code with the signer.

    MSIGN_PDF_CORPUS_OUT=/tmp/out swift test --filter PDFCorpusTests      (in swift/MoldSignKit)
    python3 scripts/pdf-corpus-verify.py /tmp/out [--render <tool>]

For every PDF in the folder: qpdf (through pikepdf) must read it without a warning, pypdf must find the same
pages and the signature fields, and OpenSSL must accept each CMS over the bytes its /ByteRange names.
`--render` names a program called as `<tool> <pdf> <page> <png>` that must draw the first and the last page
(on a Mac: a few lines of PDFKit), which catches files a strict parser accepts and a viewer does not.
Needs pikepdf and pypdf; `openssl` on the PATH.
"""
import pathlib
import re
import subprocess
import sys
import tempfile


def unpad_cms(contents):
    """Keep the complete DER sequence, including any zero bytes at the end of its value."""
    if len(contents) < 2 or contents[0] != 0x30:
        raise ValueError("expected a CMS sequence")
    size = contents[1]
    header = 2
    if size >= 0x80:
        width = size & 0x7f
        header += width
        if not 1 <= width <= 4 or len(contents) < header:
            raise ValueError("invalid CMS length")
        size = int.from_bytes(contents[2:header], "big")
    end = header + size
    if end > len(contents) or any(contents[end:]):
        raise ValueError("truncated CMS or nonzero padding")
    return contents[:end]


def signatures(data):
    """(byte range, CMS bytes) of every signature, found by its /ByteRange."""
    found = []
    for match in re.finditer(rb"/ByteRange\s*\[\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s*\]", data):
        a, b, c, d = (int(x) for x in match.groups())
        if b == 0 or c + d > len(data):
            continue
        hexed = data[a + b + 1:c - 1]
        cms = unpad_cms(bytes.fromhex(hexed.decode("ascii")))
        found.append(((a, b, c, d), cms, data[a:a + b] + data[c:c + d]))
    return found


def openssl_accepts(cms, content, folder):
    (folder / "cms.der").write_bytes(cms)
    (folder / "content.bin").write_bytes(content)
    result = subprocess.run(["openssl", "cms", "-verify", "-binary", "-noverify", "-inform", "DER", "-in", str(folder / "cms.der"),
                             "-content", str(folder / "content.bin"), "-out", "/dev/null"], capture_output=True, text=True)
    return result.returncode == 0, result.stderr.strip().splitlines()[-1:] if result.returncode else []


def main():
    import pikepdf
    import pypdf

    arguments = [a for a in sys.argv[1:] if not a.startswith("--")]
    render = sys.argv[sys.argv.index("--render") + 1] if "--render" in sys.argv else None
    if render:
        arguments.remove(render)
    folder = pathlib.Path(arguments[0])
    failures = 0
    files = sorted(folder.glob("*.pdf"))
    with tempfile.TemporaryDirectory() as scratch:
        scratch = pathlib.Path(scratch)
        for path in files:
            problems = []
            data = path.read_bytes()
            try:
                with pikepdf.open(path) as pdf:
                    pages = len(pdf.pages)
                    problems += [f"qpdf: {line}" for line in pdf.check_pdf_syntax()]
                    form = pdf.Root.get("/AcroForm")
                    if form is None or len(form.get("/Fields", [])) == 0:
                        problems.append("qpdf: no form fields")
            except Exception as error:  # noqa: BLE001
                problems.append(f"qpdf cannot read it: {error}")
                pages = -1
            try:
                # pypdf's strict mode refuses bytes before the header, which the source file already had.
                reader = pypdf.PdfReader(str(path), strict=data.startswith(b"%PDF-"))
                if len(reader.pages) != pages:
                    problems.append(f"pypdf sees {len(reader.pages)} pages, qpdf {pages}")
                fields = reader.get_fields() or {}
                signed_fields = [name for name, field in fields.items() if field.get("/FT") == "/Sig" and field.get("/V") is not None]
            except Exception as error:  # noqa: BLE001
                problems.append(f"pypdf cannot read it: {error}")
                signed_fields = []
            try:
                found = signatures(data)
            except ValueError as error:
                problems.append(f"invalid signature contents: {error}")
                found = []
            want = 2 if path.name.endswith(".twice.pdf") else 1
            if len(found) < want or len(signed_fields) < want:
                problems.append(f"{len(found)} byte ranges and {len(signed_fields)} signed fields, expected at least {want}")
            for index, (numbers, cms, content) in enumerate(found):
                ok, why = openssl_accepts(cms, content, scratch)
                if not ok:
                    problems.append(f"openssl rejects signature {index + 1}: {why}")
            if found and found[-1][0][2] + found[-1][0][3] != len(data):
                problems.append("the last signature does not cover the file to its end")
            if render and pages > 0:
                for page in sorted({0, pages - 1}):
                    target = scratch / "page.png"
                    target.unlink(missing_ok=True)
                    result = subprocess.run([render, str(path), str(page), str(target)], capture_output=True, text=True)
                    if result.returncode != 0 or not target.exists() or target.stat().st_size < 500:
                        problems.append(f"the viewer cannot draw page {page + 1}: {result.stderr.strip()[:120]}")
            if problems:
                failures += 1
                print(f"{path.name}:")
                for line in problems[:6]:
                    print(f"    {line[:200]}")
    print(f"{len(files)} files, {failures} with problems")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()

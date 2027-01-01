"""Take the last signature out of a signed PDF, so that OpenSSL can check it.

python open_signature.py signed.pdf      # writes covered.bin and signature.der
openssl cms -verify -binary -inform DER -in signature.der -content covered.bin -noverify -out checked.bin
"""
from pathlib import Path
import re
import sys


def open_signature(pdf):
    ranges = [[int(number) for number in found] for found in re.findall(rb"/ByteRange\s*\[\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s*\]", pdf)]
    if not ranges:
        raise ValueError("no signature")
    start, gap, after, length = max(ranges, key=lambda found: found[2] + found[3])
    if start != 0 or not gap < after or after + length != len(pdf):
        raise ValueError("the signature does not cover the whole file")
    hole = pdf[gap:after]
    if not re.fullmatch(rb"<[0-9A-Fa-f]+>", hole):
        raise ValueError("something else is hidden in the gap")
    return pdf[:gap] + pdf[after:], bytes.fromhex(hole[1:-1].decode())


if __name__ == "__main__":
    covered, signature = open_signature(Path(sys.argv[1]).read_bytes())
    Path("covered.bin").write_bytes(covered)
    Path("signature.der").write_bytes(signature)
    print(f"{len(covered)} bytes are covered")

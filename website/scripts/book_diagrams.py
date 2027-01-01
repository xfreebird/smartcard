"""Diagrams of the developer book. Sequences come from src/data/protocols.json, which also drives the animations."""

import json
from pathlib import Path

from diagram_kit import (AMBER, BLUE, GREEN, GREY, INK, LILAC, MINT, MUTED, SAND, SKY, WHITE,
                         arrow, box, heading, rect, route, svg, text, wrap)

PROTOCOLS = Path(__file__).resolve().parents[1] / "src/data/protocols.json"
LANES = {2: (215, 785), 3: (170, 500, 830), 4: (130, 377, 623, 870)}


def say(value, locale="en"):
    return value.get(locale, value["en"]) if isinstance(value, dict) else value


def sequence(name, data):
    lanes = [[say(part) for part in lane] for lane in data["lanes"]]
    places = LANES[len(lanes)]
    parts, y, number = heading(say(data["title"]), "Replies are dashed. Amber steps are checks that can stop everything."), 200, 0
    if len(say(data["title"])) > 58:
        parts[0] = text(32, 44, say(data["title"]), size=24, weight=700)
    body = []
    for step in data["steps"]:
        if "phase" in step:
            y += 10 if number else 0
            body += [rect(20, y, 960, 34, "#e2e8f0", "#e2e8f0", 6), text(34, y + 23, say(step["phase"]), size=16, weight=650)]
            y += 34
            continue
        number += 1
        label, code = say(step["label"]), step.get("code", "")
        start, end = places[step["from"]], places[step["to"]]
        stop = step.get("kind") == "stop"
        if start == end:
            width = {2: 470, 3: 300, 4: 236}[len(places)]
            x = min(max(start - width / 2, 20), 980 - width)
            names, codes = wrap(label, width - 58, 16), wrap(code, width - 28, 12.5, mono=True) if code else []
            height = 20 + 21 * len(names) + 17 * len(codes) + (4 if codes else 0)
            y += 14
            color = AMBER if stop else BLUE
            body += [rect(x, y, width, height, SAND if stop else WHITE, color, 10),
                     f'<circle cx="{x + 20}" cy="{y + 19}" r="11" fill="{color}"/>',
                     text(x + 20, y + 23.5, str(number), size=12.5, color=WHITE, anchor="middle", weight=700),
                     text(x + 38, y + 25, names, size=16, weight=600, step=21)]
            if codes:
                body.append(text(x + 14, y + 25 + 21 * len(names), codes, size=12.5, color=MUTED, mono=True, step=17))
            y += height + 6
            continue
        span = abs(end - start) - 34
        names = wrap(label, span, 16)
        codes = wrap(code, span, 12.5, mono=True) if code else []
        middle = (start + end) / 2
        y += 26 + 20 * (len(names) - 1)
        body.append(text(middle, y - 20 * (len(names) - 1), names, size=16, anchor="middle", weight=600, step=20, halo=True))
        y += 13
        toward = 1 if end > start else -1
        body += [arrow(start + 13 * toward, y, end - 3 * toward, y, reply=step.get("kind") == "reply"),
                 f'<circle cx="{start}" cy="{y}" r="12" fill="{AMBER if stop else BLUE}"/>',
                 text(start, y + 4.5, str(number), size=12.5, color=WHITE, anchor="middle", weight=700)]
        if codes:
            body.append(text(middle, y + 19, codes, size=12.5, color=MUTED, anchor="middle", mono=True, step=16, halo=True))
            y += 16 * len(codes) + 4
        y += 12
    height = int(y + 40)
    width = {2: 330, 3: 280, 4: 222}[len(places)]
    for x, (lane, detail) in zip(places, lanes):
        parts += [f'<path d="M{x},176 V{height - 24}" stroke="#94a3b8" stroke-dasharray="5 6"/>',
                  rect(x - width / 2, 100, width, 76, LILAC),
                  text(x, 133 if detail else 144, lane, size=18, anchor="middle", weight=700),
                  text(x, 158, detail, size=14, color=MUTED, anchor="middle")]
    said = " ".join(f"{index}. {lanes[step['from']][0]} to {lanes[step['to']][0]}: {say(step['label'])}."
                    for index, step in enumerate((item for item in data["steps"] if "from" in item), 1))
    svg(f"seq-{name}.svg", say(data["title"]), said, height, parts + body)


def book_map():
    parts = heading("The path through this book", "Every part ends with something that runs. Do not skip the tests to get to the card.")
    stages = [
        ("I  Understand", LILAC, [("1", "What we build", "the pieces and the rules"), ("2", "Talk to a card", "PC/SC, APDU, status words")]),
        ("II  Sign", SKY, [("3", "A protected session", "keys, counter, seal"), ("4", "Certificate, PIN, signature", "one attempt, one card"),
                           ("5", "A signed PDF", "PAdES and the timestamp"), ("6", "Signed XML, and checking", "XAdES, validation")]),
        ("III  Connect", MINT, [("7", "Websites", "the local bridge"), ("8", "Tokens, NFC, phones", "other ways to the key"),
                                ("9", "Apps, scripts, agents", "one core, many doors")]),
        ("IV  Keep it alive", SAND, [("10", "Prove it", "simulators and vectors"), ("11", "Ship it", "build, sign, release"), ("12", "Maintain it", "when the world changes")]),
    ]
    y = 104
    for index, (name, fill, chapters) in enumerate(stages):
        parts += [rect(32, y, 936, 132, fill), text(52, y + 30, name, size=18, weight=700)]
        width = (936 - 40 - 14 * (len(chapters) - 1)) / len(chapters)
        for position, (number, title, detail) in enumerate(chapters):
            x = 52 + position * (width + 14)
            names = wrap(title, width - 60, 16)
            parts += [rect(x, y + 46, width, 70, WHITE), f'<circle cx="{x + 24}" cy="{y + 81}" r="15" fill="{BLUE}"/>',
                      text(x + 24, y + 86, number, size=14, color=WHITE, anchor="middle", weight=700),
                      text(x + 48, y + (76 if len(names) == 1 else 67), names, size=16, weight=650, step=18),
                      text(x + 48, y + (97 if len(names) == 1 else 105), detail, size=13, color=MUTED)]
        if index < 3:
            parts.append(arrow(500, y + 133, 500, y + 157))
        y += 160
    svg("book-map.svg", "The twelve chapters of the developer book",
        "Four parts. Understand: what we build, talk to a card. Sign: a protected session, certificate, PIN and signature, a signed PDF, "
        "signed XML and checking. Connect: websites, tokens, NFC and phones, apps, scripts and agents. Keep it alive: prove it, ship it, maintain it.",
        y - 4, parts)


def components():
    parts = heading("Components of one eSemnBun process", "Everything in the frame runs inside the app or the command. There is no server of ours.")
    parts.append(rect(20, 190, 960, 612, "#ffffff", "#64748b", 16))
    for index, (title, detail) in enumerate([("Person", "in the app"), ("Script", "esemnbun CLI"), ("Website", "in any browser"), ("AI agent", "MCP client"), ("System", "share, open with")]):
        x = 32 + index * 190
        parts += [box(x, 100, 176, 62, title, detail, LILAC), arrow(x + 88, 163, x + 88, 213)]
    doors = [("Screens", "SwiftUI, Compose, WinUI, WPF, GTK"), ("Commands", "arguments, exit codes"), ("Browser bridge", "18480 and 18443, site list"), ("MCP listener", "18481, one token per client"), ("Intake", "files only, never a PIN")]
    for index, (title, detail) in enumerate(doors):
        x = 32 + index * 190
        parts += [box(x, 214, 176, 84, title, wrap(detail, 150, 14.5), SKY), arrow(x + 88, 299, x + 88, 333)]
    parts += [rect(32, 335, 936, 146, MINT), text(52, 363, "Signing service: the only place that may start a card operation", size=18, weight=700)]
    for index, (title, detail) in enumerate([("Card lock", "one operation at a time"), ("Identity check", "live certificate = chosen one"), ("Approval and PIN", "prompt or unlocked saved PIN"), ("Result", "new file, progress, errors")]):
        parts.append(box(52 + index * 226, 380, 212, 82, title, wrap(detail, 186, 14.5)))
    parts += [arrow(170, 482, 170, 520), arrow(500, 482, 500, 520), arrow(830, 482, 830, 520)]
    parts += [box(32, 522, 292, 116, "Document builders", ["PAdES: PDF update, CMS, stamp", "XAdES: BES, T, C", "Validator: offline checks"], SAND),
              box(354, 522, 292, 116, "Drivers for the key", ["CosmoX eID · ePass2003 · IDPrime", "Installed client · Paired phone", "Chosen by the answer to reset"], SAND),
              box(676, 522, 292, 116, "Trust services client", ["Timestamp (RFC 3161)", "OCSP and CRL for XAdES-C", "Small HTTP client of its own"], SAND)]
    parts += [arrow(500, 639, 500, 672), arrow(178, 639, 178, 672), arrow(822, 639, 822, 672)]
    parts += [box(32, 674, 292, 108, "Files and secrets", ["Pickers, sandbox, new files only", "Keychain, Keystore, DPAPI,", "Secret Service"], GREY),
              box(354, 674, 292, 108, "Transport", ["PC/SC · CryptoTokenKit · WinSCard", "Android USB CCID · NFC", "Bluetooth LE to a phone"], GREY),
              box(676, 674, 292, 108, "Sockets", ["Loopback listeners with TLS", "Plain HTTP out, no proxy", "Nothing listens to the network"], GREY)]
    parts += [arrow(178, 784, 178, 838), arrow(500, 784, 500, 838), arrow(822, 784, 822, 838),
              box(32, 840, 292, 62, "Operating system", "files, protected store", LILAC),
              box(354, 840, 292, 62, "Card, token or phone", "the private key stays there", LILAC),
              box(676, 840, 292, 62, "Public trust services", "tsp.pki.gov.md, pki.md", LILAC)]
    svg("components.svg", "Component diagram of eSemnBun",
        "People, scripts, websites, AI agents and system share menus each enter through their own door: screens, commands, browser bridge, MCP listener, file intake. "
        "All doors lead to one signing service with a card lock, an identity check and an approval. It uses document builders, key drivers and a trust services client, "
        "which use the file system and protected store, the card transport and sockets.", 926, parts)


def apdu():
    parts = heading("Anatomy of a command and its answer", "A short APDU. Every field is one byte unless it says otherwise.")

    def cells(y, items):
        x = 32
        for value, name, note, width, fill in items:
            parts.extend([rect(x, y, width, 58, fill, "#64748b", 6), text(x + width / 2, y + 36, value, size=18, anchor="middle", weight=650, mono=True),
                          text(x + width / 2, y + 82, name, size=15, anchor="middle", weight=700),
                          text(x + width / 2, y + 103, wrap(note, width - 6, 13), size=13, color=MUTED, anchor="middle", step=17)])
            x += width + 8
    parts.append(text(32, 118, "Command: read the certificate file 0001", size=18, weight=650))
    cells(132, [("00", "CLA", "class; 0C when protected", 112, LILAC), ("A4", "INS", "instruction: SELECT", 112, LILAC),
                ("02", "P1", "how to select", 112, LILAC), ("04", "P2", "what to return", 112, LILAC),
                ("02", "Lc", "two data bytes follow", 112, SKY), ("00 01", "Data", "the file number", 190, SKY), ("00", "Le", "send up to 256 bytes", 130, SAND)])
    parts.append(text(32, 302, "Answer: data first, then always two status bytes", size=18, weight=650))
    cells(316, [("30 82 07 03 …", "Data", "may be empty", 420, MINT), ("90", "SW1", "class of result", 160, SAND), ("00", "SW2", "detail", 160, SAND)])
    parts.append(text(32, 486, "Status words worth knowing by heart", size=18, weight=650))
    rows = [("90 00", "Success", MINT), ("61 xx", "xx more bytes: GET RESPONSE", MINT), ("63 Cx", "Wrong PIN, x attempts left: stop", SAND), ("69 83", "PIN blocked: stop", SAND),
            ("69 85", "Wrong moment or stuck card", GREY), ("69 88", "Broken protection: end the session", GREY), ("6A 82", "File or application not found", GREY), ("6B 00", "Offset past the end of the file", GREY)]
    for index, (code, meaning, fill) in enumerate(rows):
        x, y = 32 + index % 2 * 474, 502 + index // 2 * 50
        parts += [rect(x, y, 462, 42, fill, radius=8), text(x + 14, y + 27, code, size=16, weight=700, mono=True), text(x + 92, y + 27, meaning, size=16)]
    svg("apdu-anatomy.svg", "Fields of an APDU command and answer",
        "A command has CLA, INS, P1, P2, Lc, data and Le. An answer has data and two status bytes. 90 00 is success, 61 xx more data, 63 Cx wrong PIN with x attempts left, "
        "69 83 blocked, 69 85 wrong state, 69 88 broken secure messaging, 6A 82 not found, 6B 00 past the end.", 724, parts)


def key_ladder():
    parts = heading("From files on the card to session keys", "Chapter 3. All arrows are computed on your side; the card does the same on its side.")
    parts += [box(32, 104, 220, 78, "Seed", "file D004, 16 bytes", SKY), box(272, 104, 220, 78, "Serial number", "file D003, 16 of 18 bytes", SKY),
              box(512, 104, 220, 78, "Class key", "shared by all cards", SAND), box(752, 104, 216, 78, "Constant", "00000002 or 00000003", GREY)]
    for x in (142, 382, 622, 860):
        parts.append(route([(x, 183), (x, 206), (500, 206), (500, 228)]) if x != 500 else "")
    parts += [box(330, 230, 340, 54, "SHA-256 of all four, joined", (), WHITE), route([(420, 285), (420, 302), (250, 302), (250, 322)]), route([(580, 285), (580, 302), (750, 302), (750, 322)]),
              box(100, 324, 300, 78, "Card encryption key", "protects the challenge exchange", MINT), box(600, 324, 300, 78, "Card MAC key", "seals the challenge exchange", MINT),
              arrow(250, 403, 250, 440), arrow(750, 403, 750, 440),
              box(32, 442, 936, 92, "EXTERNAL AUTHENTICATE", ["Our random, our ID, the card's random, the card's ID, our key half: encrypted and sealed. The card answers with its key half.", "Both random values must come back unchanged, or the session does not start."], LILAC),
              route([(250, 535), (250, 572)]), route([(750, 535), (750, 572)]),
              box(100, 574, 300, 78, "Our key half ⊕ card key half", "32 bytes, new every session", SKY), box(600, 574, 300, 78, "Counter", "8 bytes of each random value", SKY),
              arrow(250, 653, 250, 690), box(32, 692, 436, 78, "Session encryption key, session MAC key", "SHA-256(secret ‖ 00000001) and SHA-256(secret ‖ 00000002)", MINT, size=16, small=13.5),
              route([(750, 653), (750, 731), (476, 731)]),
              text(610, 760, "together they protect every command", size=14, color=MUTED)]
    svg("key-ladder.svg", "Key derivation for the protected session",
        "Seed, serial number, class key and a constant are hashed into two card keys. They protect the EXTERNAL AUTHENTICATE exchange, in which both sides contribute a key half. "
        "The halves are combined and hashed into the session encryption and MAC keys. The counter starts from both random values.", 800, parts)


def secure_message():
    parts = heading("A protected command, byte by byte", "The worked example of chapter 3: SELECT master file, first message, made-up keys.")

    def row(y, items, *, left=32):
        x = left
        for value, width, fill in items:
            parts.extend([rect(x, y, width, 44, fill, "#64748b", 5), text(x + width / 2, y + 28, value, size=14, anchor="middle", mono=True, weight=600)])
            x += width + 6
    parts += [text(32, 116, "Plain", size=17, weight=700)]
    row(128, [("00 A4 00 0C", 170, LILAC), ("02", 50, GREY), ("3F 00", 90, SKY), ("00", 50, SAND)])
    parts += [text(440, 156, "header · length · data · wanted answer length", size=15, color=MUTED),
              text(32, 212, "Hide the data", size=17, weight=700)]
    row(224, [("3F 00 80 00 00 00 00 00 00 00 00 00 00 00 00 00", 450, SKY)])
    parts += [text(500, 252, "padded with 80 and zeros to 16 bytes", size=15, color=MUTED), arrow(256, 270, 256, 304),
              text(276, 293, "AES-256-CBC, vector = AES of the counter", size=15, color=MUTED)]
    row(306, [("B0 E2 3C 32 BF 8A AB 4B 57 A3 0F EC 5B D2 B9 8E", 450, MINT)])
    parts += [text(32, 392, "Seal it: CMAC over all of this, padded, first 8 bytes kept", size=17, weight=700)]
    row(404, [("counter 00…01", 150, SAND), ("0C A4 00 0C 80 00 …", 200, LILAC), ("87 11 01 | B0 E2 … 8E", 230, MINT), ("97 01 00", 100, SAND)])
    parts += [text(32, 478, "Counter, padded header, hidden data, wanted length", size=14, color=MUTED), arrow(500, 450, 500, 500)]
    parts += [text(32, 520, "What goes to the reader", size=17, weight=700)]
    row(532, [("0C A4 00 0C", 130, LILAC), ("20", 42, GREY), ("87 11 01 | B0 E2 3C … B9 8E", 270, MINT), ("97 01 00", 100, SAND), ("8E 08 | C0 67 17 65 4D 1C FD 84", 300, "#fee2e2"), ("00", 42, GREY)])
    for x, label in [(97, "class says"), (191, "32"), (353, "hidden data, tag 87"), (544, "tag 97"), (750, "seal, tag 8E"), (927, "always")]:
        parts.append(text(x, 598, label, size=13.5, color=MUTED, anchor="middle"))
    parts += [text(97, 615, "protected", size=13.5, color=MUTED, anchor="middle"), text(191, 615, "bytes", size=13.5, color=MUTED, anchor="middle"),
              rect(32, 640, 936, 62, SAND, "#fdba74"),
              text(50, 666, ["The counter goes up by one for this command and by one more for its answer, even when the answer is only a status.",
                             "Your value and the card's value must always be the same. If one message is lost, the session is over."], size=15, step=22)]
    svg("secure-message.svg", "One protected command, step by step",
        "The plain SELECT command has header, length, data and wanted answer length. The data is padded and encrypted with AES-256-CBC. "
        "A CMAC over the counter, the padded header, the hidden data and the wanted length is cut to eight bytes. The final command carries tags 87, 97 and 8E and always ends in 00.", 722, parts)


def pdf_layout():
    parts = heading("What a signature does to a PDF", "The file grows at the end. Nothing before the old end changes.")
    left, width = 60, 470
    blocks = [(110, 150, "Original file", "every byte stays as it was", GREY), (264, 40, "Page with /Annots", "", SKY), (308, 40, "Signature dictionary, first half", "", MINT),
              (352, 84, "/Contents < 30 82 … 00 00 >", "the hole: signature, certificates, timestamp", SAND), (440, 40, "Signature dictionary, second half", "", MINT),
              (484, 40, "Field, form, catalog", "", MINT), (528, 40, "Cross-reference, trailer, %%EOF", "", MINT)]
    for y, height, title, detail, fill in blocks:
        parts += [rect(left, y, width, height, fill, "#64748b", 5), text(left + 16, y + (26 if height < 80 else 34), title, size=16, weight=650)]
        if detail:
            parts.append(text(left + 16, y + 58, detail, size=14.5, color=MUTED))
    parts += [f'<path d="M548,112 H562 V350 H548" fill="none" stroke="{GREEN}" stroke-width="3"/>', f'<path d="M548,438 H562 V566 H548" fill="none" stroke="{GREEN}" stroke-width="3"/>',
              text(580, 206, "Range 1: bytes 0 to a", size=17, weight=650, color=GREEN), text(580, 230, "from the first byte of the file", size=14.5, color=MUTED),
              text(580, 390, "Not covered: the hole itself", size=17, weight=650, color=AMBER), text(580, 414, "a signature cannot cover its own bytes", size=14.5, color=MUTED),
              text(580, 496, "Range 2: c bytes from b", size=17, weight=650, color=GREEN), text(580, 520, "must end at the end of the file", size=14.5, color=MUTED),
              text(60, 606, "/ByteRange [0 a b c]", size=18, weight=700, mono=True), text(330, 606, "c is a length. Numbers have a fixed width, so filling them in moves nothing.", size=15, color=MUTED),
              rect(32, 632, 936, 92, SAND, "#fdba74"),
              text(50, 660, ["The check everybody forgets", "Hashing the two ranges is not enough. Also prove that the gap is exactly this signature's own /Contents",
                             "and that the last range ends at the end of the file. Otherwise a file changed after signing still says “valid”."], size=15, step=23)]
    svg("pdf-layout.svg", "Layout of a signed PDF and its ByteRange",
        "The original file stays. An update adds a signature dictionary with a reserved hole for the signature, the field, form and catalog, and a new cross-reference table. "
        "ByteRange covers everything from the start to the hole and from the hole to the end of the file.", 746, parts)


def tree(name, title, subtitle, description, nodes, footer=()):
    parts, y = heading(title, subtitle), 104
    levels = {}
    for depth, label, note, fill in nodes:
        x = 32 + depth * 44
        if depth:
            parent = levels[depth - 1]
            parts.append(f'<path d="M{x - 24},{parent + 38} V{y + 19} H{x - 2}" fill="none" stroke="#94a3b8" stroke-width="1.5"/>')
        parts += [rect(x, y, 410, 38, fill, radius=8), text(x + 14, y + 25, label, size=15.5, weight=650), text(x + 428, y + 25, note, size=14.5, color=MUTED)]
        levels[depth] = y
        y += 46
    if footer:
        parts += [rect(32, y + 8, 936, 26 + 23 * len(footer), SAND, "#fdba74"), text(50, y + 34, list(footer), size=15, step=23)]
        y += 42 + 23 * len(footer)
    svg(name, title, description, y + 14, parts)


def trees():
    tree("cms-tree.svg", "Inside the hole: the CMS signature", "What a validator opens, from the outside in",
         "ContentInfo contains SignedData with the digest algorithm, the certificates and one SignerInfo. The SignerInfo has the issuer and serial number, signed attributes, the RSA signature and the timestamp as an unsigned attribute.",
         [(0, "ContentInfo", "says: this is signed data", GREY), (1, "SignedData", "version 1", GREY), (2, "digestAlgorithms", "SHA-256", WHITE),
          (2, "encapContentInfo", "empty: the content is the PDF around it", WHITE), (2, "certificates", "signer, MDQSign, mdtrustca", SKY), (2, "signerInfos", "one signer", GREY),
          (3, "issuer and serial number", "which certificate; copied byte for byte", SKY), (3, "signedAttrs", "this is what the card signs", MINT),
          (4, "contentType", "id-data", MINT), (4, "signingTime", "the signer's own clock, a claim", MINT), (4, "messageDigest", "hash of the two ranges", MINT),
          (4, "signingCertificateV2", "hash of the certificate, three SEQUENCEs deep", MINT), (3, "signature", "512 or 256 bytes from the card", SAND), (3, "unsignedAttrs", "added after signing", GREY), (4, "timeStampToken", "RFC 3161, over the signature", SAND)],
         ("The two expensive mistakes", "The attributes are stored with tag A0 but hashed with tag 31. And the certificate hash needs its full nesting:",
          "with one SEQUENCE missing, the portal said only “the document contains no signatures”."))
    tree("xades-tree.svg", "A signed XML file", "XAdES: the same ideas in another alphabet",
         "The ds:Signature element contains SignedInfo with references to the files and to the signed properties, the signature value, the certificate and an object with qualifying properties. XAdES-T adds a timestamp, XAdES-C adds references to certificates and revocation data.",
         [(0, "ds:Signature", "root of the .xml file", GREY), (1, "ds:SignedInfo", "canonical form of this is what the card signs", MINT), (2, "Reference to SignedProperties", "hash of time and certificate", MINT),
          (2, "Reference to each file", "hash of the file, by name", MINT), (1, "ds:SignatureValue", "from the card, base64", SAND), (1, "ds:KeyInfo", "the signer's certificate", SKY), (1, "ds:Object", "", GREY),
          (2, "SignedProperties", "claimed time, certificate hash, file types", MINT), (2, "UnsignedProperties", "added after signing", GREY), (3, "SignatureTimeStamp", "XAdES-T and C", SAND),
          (3, "CompleteCertificateRefs", "XAdES-C", SAND), (3, "CompleteRevocationRefs", "XAdES-C: CRL and OCSP references", SAND), (1, "ds:Object with the file", "only when the file is inside the XML", SKY)],
         ("Hash the canonical form, not the text you wrote", "Expand empty elements, add the namespaces inherited from outside, sort attributes, use LF. One missing", "xmlns gives a different hash and no hint why."))


def driver_choice():
    parts = heading("Which driver may talk to this device?", "The answer to reset (ATR) decides, before any command is sent")
    parts += [box(360, 104, 280, 62, "Device connected", "read the ATR, send nothing", LILAC), arrow(500, 167, 500, 203),
              box(330, 205, 340, 62, "Is the ATR in our token table?", "spec/tokens/token-families.json", WHITE),
              route([(330, 236), (145, 236), (145, 322)]), text(196, 226, "no", size=15, color=MUTED), arrow(410, 268, 410, 322), arrow(630, 268, 630, 322),
              route([(670, 236), (858, 236), (858, 322)]), text(760, 226, "yes, but unknown profile", size=15, color=MUTED, anchor="middle"),
              box(32, 324, 226, 112, "CosmoX eID driver", ["mutual authentication,", "then a protected session"], MINT), box(292, 324, 226, 112, "ePass2003 driver", ["two known models,", "PIN never on the cable"], MINT),
              box(552, 324, 200, 112, "IDPrime driver", ["930, 930 Plus, 940;", "local readers only"], MINT), box(772, 324, 196, 112, "Stop", ["clear message,", "no command, no PIN"], SAND, stroke="#fdba74"),
              route([(870, 437), (870, 478)], reply=True), box(552, 480, 416, 88, "Vendor's installed client (desktop)", ["Java eToken 5110 through SafeNet Client,", "CryptoMate64 through the ACS client; off by default"], GREY),
              rect(32, 480, 486, 88, SAND, "#fdba74"), text(50, 508, ["Never try a token as an eID “to see if it works”.", "Never fall back to another driver after an error.", "Both can cost the person a PIN attempt."], size=15, step=22)]
    svg("driver-choice.svg", "How the driver is chosen from the answer to reset",
        "An ATR that is not in the token table goes to the eID driver. Known ePass2003 and IDPrime profiles go to their native drivers. A known token with an unknown profile stops, "
        "unless the person enabled the vendor's installed client on a desktop.", 592, parts)


def outcomes():
    parts = heading("The life of one PIN attempt", "Three ends are certain. The fourth is the one people forget.")
    parts += [box(32, 104, 200, 72, "Ready", "nothing secret sent", LILAC), arrow(233, 140, 288, 140), box(290, 104, 200, 72, "Identity checked", "live = chosen", LILAC), arrow(491, 140, 546, 140),
              box(548, 104, 200, 72, "Approved", "person entered the PIN", LILAC), arrow(749, 140, 804, 140), box(806, 104, 162, 72, "PIN sent", "one time", SAND, stroke="#f59e0b"),
              route([(132, 177), (132, 236)]), route([(390, 177), (390, 236)]), box(32, 238, 458, 66, "Any problem up to here costs nothing", "wrong card, unreadable file, cancelled: just say so", GREY),
              route([(886, 177), (886, 330), (142, 330), (142, 364)])]
    parts += [arrow(380, 330, 380, 364), arrow(620, 330, 620, 364), arrow(856, 330, 856, 364)]
    for x, title, lines, fill in [(32, "90 00", ["Sign, check the result,", "log out, save the file"], MINT), (270, "63 Cx or 63 00", ["Wrong PIN. Forget a saved", "PIN, show attempts if known"], SAND),
                                  (508, "69 83", ["Blocked. Explain the PUK", "and who can help"], SAND), (746, "No clear answer", ["Unknown! It may have worked,", "it may have cost an attempt"], "#fee2e2")]:
        parts.append(box(x, 366, 222, 96, title, lines, fill))
    parts += [route([(857, 463), (857, 496)]), box(32, 498, 936, 70, "After an unknown result: stop, say that the result is unknown, delete the saved PIN, and never send it again by yourself",
              "An automatic retry turns one bad cable into a blocked card.", WHITE, size=16, stroke="#ef4444")]
    svg("pin-outcomes.svg", "States of one PIN attempt",
        "Ready, identity checked, approved, PIN sent. Problems before the PIN is sent cost nothing. After it there are four ends: success, wrong PIN, blocked, and unknown. "
        "An unknown result is never followed by an automatic retry.", 592, parts)


def boundaries():
    parts = heading("Who may ask, and who decides", "Requests come through different doors. The decision always belongs to a person.")
    rows = [("Website", "Its address is on the site list", "Certificates, one document it sends", "A path, a saved PIN, silence", "Person in the app"),
            ("AI agent", "Its own token, 256 random bits", "File names in one folder", "PIN, card, approval, other files", "Person, after seeing the PDF"),
            ("Paired phone", "Keys from the pairing", "One digest, document names", "The document, the PIN", "Owner, on the phone"),
            ("Script", "Runs as the user", "Everything the command offers", "The PIN as an argument", "Whoever types the PIN"),
            ("Linux service client", "Token set up by the operator", "Documents for one certificate", "Paths, a PIN, another card", "Operator, once, beforehand")]
    columns = [(32, 168, "Who asks"), (206, 190, "How we know it"), (402, 196, "What it may send or see"), (604, 184, "What it never gets"), (794, 174, "Who approves")]
    for x, width, name in columns:
        parts += [rect(x, 104, width, 38, "#e2e8f0", "#e2e8f0", 6), text(x + 12, 129, name, size=15, weight=700)]
    for index, row in enumerate(rows):
        y = 150 + index * 74
        for (x, width, _), value, fill in zip(columns, row, (LILAC, WHITE, MINT, SAND, SKY)):
            parts += [rect(x, y, width, 66, fill, radius=8), text(x + 12, y + (39 if len(wrap(value, width - 22, 15)) == 1 else 28), wrap(value, width - 22, 15), size=15, step=20, weight=650 if x == 32 else 400)]
    y = 150 + len(rows) * 74
    parts += [rect(32, y + 6, 936, 66, WHITE, "#94a3b8"), text(50, y + 33, ["A program that runs as the user can do what the user can do. The site list, the tokens and the loopback address keep out websites", "and other people. They do not protect against malware on the same computer. The PIN and the approval are the last line."], size=14.5, step=22)]
    svg("trust-boundaries.svg", "Trust boundaries for every kind of caller",
        "A table of five callers: website, AI agent, paired phone, script and Linux service client. For each: how it is recognised, what it may see, what it never gets, and who approves.", y + 94, parts)


def evidence():
    parts = heading("What each kind of test proves", "Start at the bottom. A higher step never replaces a lower one.")
    steps = [("Golden bytes", "spec/vectors, spec/pdf", "The three cores write the same bytes", "seconds, on every change", MINT),
             ("Simulated card", "SimulatedCosmoXCard and friends", "The flow, the counters, every error, wrong PINs", "seconds, on every change", MINT),
             ("Independent reader", "OpenSSL, qpdf, pypdf, JDK, iText", "Somebody else's code accepts the file", "minutes, for format changes", SKY),
             ("App without a device", "demo cards, VMs, emulators", "The screens, not the card", "minutes to hours", SKY),
             ("Real card, by its owner", "one document, one PIN", "This card, this reader, this system", "rarely, on purpose", SAND),
             ("Portal", "msign.gov.md, MPass", "The receiver accepts it today", "before a release", SAND)]
    for index, (name, tool, proves, when, fill) in enumerate(reversed(steps)):
        y, inset = 104 + index * 82, (len(steps) - 1 - index) * 0 + index * 0
        shift = (len(steps) - 1 - index) * 26
        parts += [rect(32 + shift, y, 936 - 2 * shift, 74, fill), text(52 + shift, y + 31, name, size=17, weight=700), text(52 + shift, y + 55, tool, size=14, color=MUTED),
                  text(500, y + 31, wrap(proves, 330, 15.5)[:2], size=15.5, step=19) if len(wrap(proves, 330, 15.5)) == 1 else text(500, y + 25, wrap(proves, 330, 15.5), size=15.5, step=19),
                  text(500, y + (55 if len(wrap(proves, 330, 15.5)) == 1 else 62), when, size=13, color=MUTED)]
    parts += [text(32, 624, "“Works with the simulator” proves our understanding of the card. It does not prove the card. Say which of the two you have.", size=15.5, color=MUTED)]
    svg("evidence-ladder.svg", "Six kinds of evidence",
        "From the bottom: golden bytes, simulated card, independent reader, app without a device, a real card used by its owner, and the portal. Each proves something the others cannot.", 648, parts)


def maintenance():
    parts = heading("When something outside changes", "Find the layer first. Then change one thing, and leave a test behind.")
    signals = [("Card refuses the session", "new card batch, new firmware", "Capture a trace of the vendor's program, compare step by step", "AIDs, key derivation, vectors"),
               ("Portal says “no signature”", "stricter receiver", "Sign the same file with the vendor's program, compare bytes", "CMS nesting, PDF update"),
               ("Portal finds no card", "browser, router or certificate", "Name lookup, port, TLS date, site list, network permission", "Bridge, localhost identity"),
               ("Timestamp fails", "server moved or HTTP blocked", "Ask the server directly, check proxy and path", "Address, HTTP client"),
               ("Reader is not seen", "new system or driver", "PC/SC list, CCID descriptor, idle setting", "Transport only"),
               ("Token is refused", "new model inside an old case", "Read the ATR with probe, add a profile and a simulator first", "Token table, driver")]
    for x, width, name in [(32, 232, "What you see"), (270, 356, "Where to look"), (632, 336, "What usually changes")]:
        parts += [rect(x, 104, width, 36, "#e2e8f0", "#e2e8f0", 6), text(x + 12, 128, name, size=15, weight=700)]
    for index, (sign, cause, look, change) in enumerate(signals):
        y = 148 + index * 72
        parts += [rect(32, y, 232, 64, SAND, radius=8), text(44, y + 27, sign, size=15.5, weight=650), text(44, y + 49, cause, size=13.5, color=MUTED),
                  rect(270, y, 356, 64, WHITE, radius=8), text(282, y + (38 if len(wrap(look, 336, 15)) == 1 else 28), wrap(look, 336, 15), size=15, step=20),
                  rect(632, y, 336, 64, MINT, radius=8), text(644, y + 38, change, size=15)]
    y = 148 + len(signals) * 72 + 12
    for index, (title, line) in enumerate([("1  Reproduce", "in a simulator or a file"), ("2  Fix the contract", "spec/ and vectors"), ("3  Fix three cores", "Swift, Kotlin, C#"), ("4  Check outside", "other programs, owner"), ("5  Write it down", "docs and PLAN.md")]):
        x = 32 + index * 190
        parts.append(box(x, y, 176, 66, title, line, SKY, size=15.5, small=13.5))
        if index:
            parts.append(arrow(x - 14, y + 33, x - 1, y + 33))
    svg("maintenance.svg", "Symptoms, layers and the repair loop",
        "Six symptoms with the place to look and what usually changes: card session, portal format, portal bridge, timestamp, reader and token. "
        "Then a loop of five steps: reproduce, fix the contract, fix the three cores, check with an independent reader, write it down.", y + 90, parts)


MCP_TEXT = {
    "en": ("Two ways for an agent", "MCP asks the desktop app. The command line asks the person at the terminal.",
           ("Your AI agent", "one of the 20 listed, or another"), ("MCP", "recommended"), ("Command line", "for scripts and terminals"),
           ("eSemnBun desktop app", ["token per agent, one folder", "shows the PDF and who asks", "all six tools go through here"]), ("esemnbun command", ["check, read, inspect: no PIN", "sign: a window asks for the PIN", "local card reader only"]),
           ("You approve", "PDF review and PIN in the app"), ("You approve", "file name and PIN in the window"), ("Card, USB token or paired phone", "the private key stays there"),
           "The agent never sees the PIN. In both ways a result that is not clear is not repeated."),
    "ro": ("Două căi pentru un agent", "MCP întreabă aplicația desktop. Linia de comandă întreabă persoana de la terminal.",
           ("Agentul tău AI", "unul dintre cei 20 sau altul"), ("MCP", "recomandat"), ("Linia de comandă", "pentru scripturi și terminale"),
           ("Aplicația desktop eSemnBun", ["token per agent, un singur dosar", "arată PDF-ul și cine cere", "toate cele șase instrumente trec pe aici"]), ("Comanda esemnbun", ["verificare și citire: fără PIN", "semnare: o fereastră cere PIN-ul", "doar cititor de carduri local"]),
           ("Tu aprobi", "verifici PDF-ul și dai PIN-ul în aplicație"), ("Tu aprobi", "numele fișierului și PIN-ul în fereastră"), ("Card, token USB sau telefon asociat", "cheia privată rămâne acolo"),
           "Agentul nu vede niciodată PIN-ul. Pe ambele căi, un rezultat neclar nu se repetă."),
    "ru": ("Два пути для агента", "MCP обращается к приложению. Командная строка обращается к человеку за терминалом.",
           ("Ваш ИИ-агент", "один из 20 в списке или другой"), ("MCP", "рекомендуется"), ("Командная строка", "для скриптов и терминала"),
           ("Приложение eSemnBun", ["токен для каждого агента, одна папка", "показывает PDF и кто просит", "все шесть инструментов идут сюда"]), ("Команда esemnbun", ["проверка и чтение: без PIN", "подпись: окно запрашивает PIN", "только локальный считыватель"]),
           ("Вы одобряете", "просмотр PDF и PIN в приложении"), ("Вы одобряете", "имя файла и PIN в окне"), ("Карта, USB-токен или телефон", "закрытый ключ остаётся там"),
           "Агент никогда не видит PIN. На обоих путях неясный результат не повторяется."),
}


def mcp_paths():
    for locale, (title, subtitle, agent, mcp, cli, app, command, left, right, key, note) in MCP_TEXT.items():
        parts = heading(title, subtitle)
        parts += [box(330, 104, 340, 66, *agent, LILAC), route([(420, 171), (420, 196), (250, 196), (250, 232)]), route([(580, 171), (580, 196), (750, 196), (750, 232)]),
                  text(92, 214, mcp[0], size=17, weight=700), text(92, 233, mcp[1], size=13.5, color=MUTED), text(772, 214, cli[0], size=17, weight=700), text(772, 233, cli[1], size=13.5, color=MUTED),
                  box(80, 244, 380, 112, app[0], app[1], SKY), box(540, 244, 380, 112, command[0], command[1], GREY), arrow(270, 357, 270, 392), arrow(730, 357, 730, 392),
                  box(80, 394, 380, 66, *left, SAND, stroke="#f59e0b"), box(540, 394, 380, 66, *right, SAND, stroke="#f59e0b"),
                  route([(270, 461), (270, 484), (440, 484), (440, 508)]), route([(730, 461), (730, 484), (560, 484), (560, 508)]), box(290, 510, 420, 66, *key, MINT),
                  text(500, 612, note, size=15.5, color=MUTED, anchor="middle")]
        svg(f"mcp-paths-{locale}.svg", title, f"{subtitle} {note}", 636, parts)


def network_map():
    parts = heading("What can leave your device", "Each line is a separate reason. Most of the time there is no connection at all.")
    parts += [rect(32, 104, 250, 532, LILAC), text(50, 136, "Your device", size=19, weight=700),
              text(50, 166, ["eSemnBun does the work", "here: reading the card,", "preparing and checking", "the document."], size=15, color=MUTED, step=21),
              box(50, 262, 214, 112, "Not sent by the app", ["the document", "the PIN", "usage statistics"], WHITE),
              box(50, 392, 214, 92, "Stays on the card", ["the private key,", "always"], WHITE),
              box(50, 502, 214, 112, "Only this device", ["the connection for", "websites and agents", "(127.0.0.1)"], WHITE)]
    rows = [("You sign a PDF, XAdES-T or -C", "32-byte hash of the signature", "Timestamp server", "tsp.pki.gov.md", MINT),
            ("You sign XAdES-C", "certificate number, issuer hashes", "Certificate status", "mdqsign.ocsp.pki.md, pki.md", MINT),
            ("Desktop app, once in 7 days", "only the request itself", "Update page", "esemnbun.md", SKY),
            ("You open or use a website", "web traffic; certificate, signature", "That website", "the one you opened", SAND),
            ("You sign with your phone", "hash and document names, encrypted", "Your phone", "Bluetooth, not the internet", GREY)]
    for index, (when, what, where, address, fill) in enumerate(rows):
        y = 104 + index * 108
        parts += [text(480, y + 34, when, size=16, weight=650, anchor="middle"), arrow(283, y + 50, 684, y + 50),
                  text(480, y + 74, what, size=15, color=MUTED, anchor="middle"), box(686, y + 8, 282, 84, where, address, fill)]
    svg("network-map.svg", "What eSemnBun sends, when and where",
        "Signing with a timestamp sends a 32-byte hash of the signature to tsp.pki.gov.md. XAdES-C also sends the certificate number to the status service. "
        "Desktop apps ask esemnbun.md for updates at most once in 7 days. Websites you open get web traffic, and the certificate and signature when you use them. "
        "A paired phone gets the hash and document names over encrypted Bluetooth. The app does not send the document, the PIN or usage statistics, and the private key stays on the card.", 668, parts)


def book():
    for name, data in json.loads(PROTOCOLS.read_text(encoding="utf-8")).items():
        sequence(name, data)
    for draw in (book_map, components, apdu, key_ladder, secure_message, pdf_layout, trees, driver_choice, outcomes, boundaries, evidence, maintenance, mcp_paths, network_map):
        draw()

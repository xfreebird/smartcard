# Feitian ePass2003 (new COS): findings from a real token

Date: 2026-12-24. Token issued by STISC with an MDQSign certificate (RSA-2048, 2026-12 → 2028-12).
Host: macOS 27.2.1, Apple M3 Pro, built-in CCID driver. Only read-only commands were sent. No PIN was entered,
no VERIFY, MSE, PSO or write. Personal data (certificate contents, labels, IDs, serial numbers) is left out.

## 1. Identification

- USB: "FS USB Token", VID:PID `096E:0807`
- ATR: `3B9F958131FE9F006646530540081871DF000000000053`. It matches the `epass2003` pattern in
  `spec/tokens/token-families.json` through the mask. The masked bytes are `40 08 18` here, where older ePass2003
  tokens have `01 00 11` / `00 00 00`, and the TCK is `53`.
- `esemnbun probe` (CLI built from `96b9a6e`) report, the full Windows APDU log of §6, the test PDF and its signed copy
  and the proxy source were sent to the maintainer by e-mail on 2026-12-24. They are not in the repository: the log
  holds the owner's certificate as read from the token.

## 2. Plaintext is refused, secure messaging is mandatory

In plaintext the token answers `6985` to every command in the probe plan, SELECT `3F00` and every SELECT by
AID included. The one exception is GET DATA `00 CA 01 86 00` → `9000`, 17 bytes:

```
80 01 01   81 02 xx xx   82 01 00   83 02 00 00   84 01 01
```

The value of `81` is omitted here. OpenSC 0.27 reads this object before its mutual authentication.

With OpenSC's `epass2003` driver (OpenSC 0.27, debug 9), mutual authentication succeeds on this token
(`gen_init_key` → EXTERNAL AUTHENTICATE `9000`). After that, every wrapped command works: SELECT `3F00` → `9000`
(FCI below), and unknown files → `6A82`. So the secure-messaging scheme is the one public implementations already
speak. What is new is the plaintext refusal and the file layout (§3), which is why OpenSC's PKCS#15 binding fails
("Unsupported card") and why the vendor's macOS `libcastle` fails too.

Your own driver has to open SM before the first SELECT. Today `CosmoXCard.authenticate()` sends SELECT IAS AID in
plaintext, and the token answers `6985`, which is exactly what the app shows.

(OpenSC is LGPL-2.1. Nothing from it is quoted here. It only served as a black-box client.)

## 3. File layout: Microsoft minidriver CardFS + Castle PKCS#11 objects, no PKCS#15

All commands below were sent inside SM.

`3F00` FCI: `6F 28 82 02 38 00 83 02 3F 00 84 10 "1PAY.SYS.DDF01" 00 00 85 02 00 10 86 08 90 90 FF 90 FF FF FF FF`

`3F00/2003` FCI: `6F 28 82 02 38 00 83 02 20 03 84 10 "ENTERSAFE-ESPK" 00 00 85 02 00 7F 86 08 90 90 FF 96 FF FF FF FF`

`2F00`, `5015` and `5031` do not exist (`6A82`).

**Listing files:** `80 34 00 00` (case 1, no Le) in DF `2003` → `9000` with a list of 2-byte FIDs. With Le
`00`/`FF` it returns `6700`. With P2 `01`/`02` it returns `6A86`.

FIDs in DF `2003`. Types are from FCI tag `82`, sizes from tag `80`. Names come from the directory table in
`6F01` (parent directory, name, flags, size, FID LE):

| FID | CardFS path | Size | Notes |
|---|---|---|---|
| `6F01` | directory table | 1500 | entries: `mscp`, `pkcs11`, `internal`, `tkinfdir` dirs and the files below |
| `9F00` | (unnamed) | 2 | `0A 0A` |
| `2400` | `mscp/cmapfile` | 3072 | container GUIDs, UTF-16LE |
| `2420` | `internal/containermap` | 1024 | |
| `2440` | `tkinfdir/tokeninfo` | 40 | token label (`STISC_…`) |
| `2460` | `cardid` | 16 | |
| `2480` | `pkcs11/pubk0001` | 501 | public key object |
| `24A0` | `pkcs11/prvk0001` | 534 | private key object (attributes only) |
| `24C0` | `pkcs11/cert0001` | 2372 | certificate object |
| `8000` | (internal EF, FCI `82 02 12 00`, `85 02 08 00`, `87 02 00 66`) | | RSA key file |

Transparent EFs have FCI `6F 16 80 02 <size> 82 02 01 00 83 02 <fid> 86 08 90 96 FF 96 FF FF FF FF`, and READ
BINARY works without a PIN. `tokeninfo` and `cardid` have `86 08 90 90 …`.

## 4. Castle object format (`pkcs11/*`)

8-byte header `00 00 00 00 04 00 00 00`, then repeated `type u32 LE · length u32 LE · value`, where `type` is a
PKCS#11 `CKA_*` code.

- `cert0001`: CLASS=1 (CKO_CERTIFICATE), TOKEN, PRIVATE=0, LABEL[34], VALUE[1716] = the X.509 DER, CERTIFICATE_TYPE=0,
  ISSUER, SERIAL_NUMBER, TRUSTED=1, CERTIFICATE_CATEGORY=0, SUBJECT, ID[20], MODIFIABLE, COPYABLE, DESTROYABLE.
- `pubk0001`: CLASS=2, KEY_TYPE=0 (RSA), ID[20], ENCRYPT/WRAP/VERIFY/VERIFY_RECOVER=1, MODULUS[256],
  MODULUS_BITS=2048, PUBLIC_EXPONENT=010001, LOCAL=1, and vendor attribute `0x80000100` = `0x00008000`, which looks
  like the key file FID `8000`.
- `prvk0001`: CLASS=3, KEY_TYPE=0, ID[20] (same as the certificate's), SENSITIVE, DECRYPT, UNWRAP, SIGN,
  SIGN_RECOVER=1, MODULUS[256], EXTRACTABLE=0, NEVER_EXTRACTABLE=1, ALWAYS_AUTHENTICATE=0, and `0x80000100` =
  `0x0000A020` (a key reference?).

So the certificate can be found without PKCS#15: SM, then SELECT `3F00`, `2003`, then list or parse `6F01`, then
read `pkcs11/cert*` and pair objects by `CKA_ID`.

## 5. Consequences for the plan

- TOK-02: the pattern works for this COS. Worth adding this ATR as a confirmed vector.
- TOK-04: the key is **RSA-2048** (STISC 2-year certificate), not 4096.
- TOK-07/08: the order is GET DATA `0186` → mutual auth / SM → SELECT `3F00`/`2003` → object files. Signing
  (VERIFY in SM, then the security environment for key `8000`/`A020`, then compute signature) is not captured yet.
  A trace of the working Windows path (MoldSign 2.4.14, `eps2003csp11.dll`) is possible on a Windows 11 ARM VM.
- For comparison: on the same token, the vendor's macOS `libcastle` 1.20 opens SM but then sends LIST FILES with P1
  `01` and gets `6A86`. Its Windows build signs correctly.

## 6. Signing trace on Windows (MoldSign 2.4.14, `eps2003csp11.dll`)

File: `apdu-trace-windows-sign.log` (sent by e-mail, not committed). It is a full WinSCard log of a 32-bit proxy DLL (`winscard-proxy.c`), loaded by
MoldSign Server: connect, transactions, every APDU and response in hex. It covers one session: enumeration, PIN entry,
one PAdES signature of `test-capture.pdf`. The result is `test-capture.signed.pdf`, a valid signature.

**One pair is masked:** the data of `0C 82 01 81` (PIN-based EXTERNAL AUTHENTICATE, 29 bytes) and its response. Because
the SM session keys can be derived from the logged mutual authentication, that pair would allow an offline PIN search.
Everything else is untouched, so the log can serve as test vectors for SM wrap and unwrap.

Sequence:

1. `00 CA 01 86 00`: GET DATA, plaintext, the only plaintext command.
2. `80 50 00 00 08 <host challenge>` → 28 bytes + `9000`, then `84 82 03 00 10 <cryptogram+MAC>` → `9000`.
   This is the mutual authentication / SM establishment.
3. From here on, all commands are `0C`/`8C` SM-wrapped: `0C CA 01 84`, SELECT `0C A4 00 00`, and LIST FILES
   `8C 34 01 00`, which returns `6A86` here as well and is ignored. The driver then reads the files with extended-length
   READ BINARY (`0C B0 xx xx 0E`, Le up to `0738`): `6F01`, then `cert`/`pubk`/`prvk`, etc.
4. `0C CA 01 81` / `01 82` / `01 83`: polled repeatedly, about once a second while idle. These are probably token
   status / PIN counters.
5. PIN: **no VERIFY (`20`)**. The order is `0C 84 00 00` GET CHALLENGE (SM), then `0C 82 01 81` EXTERNAL AUTHENTICATE
   with a PIN-derived response (masked).
6. `0C 22 41 B8` MSE SET (DST, 29 bytes SM data), which probably selects key `8000`/ref `A020` from `prvk0001`.
7. `0C 2A 80 86 00 01 22 …` PSO DECIPHER with extended Lc (290 bytes SM data, about 256 bytes plaintext) → 293 bytes.
   This is a raw RSA operation: the host builds the PKCS#1 v1.5 DigestInfo block itself.

# Feitian ePass2003 with STISC CardFS

**Status on 25 December 2026.** A native Swift prototype can reproduce the public certificate
reads and the RSA signature operation from a contributor's Windows session. The simulator signs a
PDF. We still need a physical check of the PIN method for COS `40 08 18`. Normal builds can read
the certificate on explicit request and cannot submit a token PIN.

## What the evidence establishes

A contributor supplied a macOS probe, file layout, redacted Windows signing session from
MoldSign 2.4.14 and an unsigned/signed PDF pair. The raw material stays private. The certificate,
document, object IDs, session values and actual PIN exchange have no place in a test fixture.
[The vectors](../spec/vectors/epass2003.json) use invented challenges, a fictional test PIN and a
counter pattern in place of the final RSA result. The simulator uses a locally generated RSA key.

| Check | Result |
|---|---|
| Device report | FS USB Token, USB `096E:0807`. The existing ePass2003 mask matches. The single supported ATR is in [the shared table](../spec/tokens/token-families.json). |
| Session | The public AES profile reproduces both handshake cryptograms. All 45 unmasked protected replies authenticate, including responses after the omitted pair. |
| CardFS | The Swift implementation reproduced all five public file reads, parsed the directory and three objects and found a byte-for-byte match with the PDF signer. The issuer and root in the PDF match the bundled MDQSign and mdtrustca certificates. |
| Key and RSA input | Both the protected MSE command and PSO built from the PDF signed attributes match the trace. The 256-byte result equals the PDF signature and verifies with the certificate. |
| Signed revision | The input is an exact prefix. OpenSSL verified the detached CMS against the bundled root, rejected a one-byte edit and verified the timestamp signature. The SHA-256 timestamp imprint equals the hash of the RSA result. No revocation, TSA chain or portal check was performed. |
| Complete vendor PDF | The signed revision ends at byte 90,723. Another 128,600 bytes include a DSS and CRL data. The whole-file check correctly reports `signatureValid=true`, `chainTrusted=true`, `contentIntact=false`. Keep [SEC-10](05-offline-validation.md) intact. |

## Check a token without a PIN

In the Swift CLI on macOS or Linux, use the exact reader name from the first command.
Close other programs that have the token open. The second command takes exclusive PC/SC access,
opens secure messaging, reads public metadata and disconnects with an unpower request.
It does not issue a PIN challenge, select a signing key or sign. The output contains personal
information. Keep it local. For feedback, report only success or the failure stage.

```sh
esemnbun readers --experimental-tokens
esemnbun cert --experimental-tokens --epass2003 --reader "<reader name>"
```

The regular device probe remains unauthenticated and cannot perform this check. The experimental
switch on its own still prevents automatic eID commands from reaching recognized tokens.
The bridge, card list, saved PINs, NFC, raw signing and file decryption have no ePass2003 route.

## Protocol for the observed profile

1. Require the exact ATR. Before any SELECT, obtain `0186` with GET DATA. Require the 17-byte
   AES profile with secure messaging enabled. The two bytes of tag 81 vary. Reject other profiles.
2. Send INITIALIZE UPDATE with a fresh eight-byte host challenge. Require the 28-byte reply and
   verify the card cryptogram before host authentication. The transport profile follows the
   [OpenSC ePass2003 implementation](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/card-epass2003.c).
   Its transport parameters are public. They do not establish the holder's identity.
3. For this profile the host MAC followed by eight zeros initializes the counter. Increment it
   once per command and use the same value for the reply. Authenticate the protected header and
   objects using the first eight bytes of the final AES-CBC block. Use zero IV for object encryption.
   Require protected status 99, matching outer status, valid MAC and strict padding before use.
   Reject bare status, truncation, a failed MAC or disagreement. Never reconnect or retry.
4. SELECT `2003` directly, checking the DF name `ENTERSAFE-ESPK` and FCI. Read EF `6F01` (1,500
   bytes). Each 30-byte record has a little-endian FID, directory (10), filename (13), access byte
   and little-endian used and allocated lengths (2 each). Read only the three expected metadata
   files, checking the FCI size and FID each time. Maximum READ BINARY chunk is `0738`. The
   Windows driver also polls unrelated objects and tries a LIST FILES command that fails.
   The prototype omits these operations.
5. Each object starts with CKA_CLASS. Its first eight bytes are the attribute type and length,
   both little-endian 32-bit words. The same framing repeats for subsequent values. Require one
   certificate (`24C0`), public key (`2480`) and signing key metadata (`24A0`) with the same
   nonempty 20-byte CKA_ID, matching RSA-2048 key material, signing capability and the observed
   handles. Never read a private key file. Refuse other layouts and multiple containers.
6. Require the selected certificate SHA-256, MDQSign chain and validity period. Prepare the PDF
   before prompting. The capture shows an eight-byte challenge then EXTERNAL AUTHENTICATE at
   reference `81`. The answer and reply are redacted. The prototype implements the
   [OpenSC external-key method](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/card-epass2003.c#L3124-L3153)
   for synthetic testing. Its 4–16 printable ASCII restriction is a conservative pilot limit.
   [OpenSC issue 3834](https://github.com/OpenSC/OpenSC/issues/3834) and
   [the associated hardware report](https://github.com/OpenSC/OpenSC/pull/3835) describe a
   similar layout on a different COS. They do not confirm this token's PIN method.
7. After success, use MSE `22 41 B8` with algorithm `84` and private handle `A020` in tag 81.
   PSO `2A 80 86` consumes a full 256-byte EMSA-PKCS1-v1_5 block over the SHA-256 DigestInfo.
   Only the PAdES callback can supply the input. Require an RSA signature that verifies with
   the selected certificate, end the session, then request the timestamp.

## Remaining acceptance work

Run `swift test --filter EPass2003` in `swift/MoldSignKit` and exercise the portable backend
with `scripts/test-portable-macos.sh --filter EPass2003`. Signing in the CLI is compiled only
for a Debug build with the additional Swift condition `EPASS2003_SIGNING`. This build is for a
dedicated test token with a known PIN and a known recovery procedure. Keep it out of releases.

First validate the no-PIN command on that unit. Confirm the challenge-response method with the
issuer or an independently verified test token before trying a production token. The lab command
requires explicit `sign`, both token flags, the reader, and `--signing-certificate` from the prior
check. It ignores `MSIGN_PIN`. Stop on the first error, including an unknown result after transport
loss. Never request a PIN or an unmasked PIN exchange from a contributor.

Before enabling signing, verify a fresh PAdES-T with OpenSSL, iText and the portal, reject an
edited document, and confirm the retry counter has not fallen. XAdES, more token layouts, the
Kotlin and C# ports and app integration are separate follow-ups.

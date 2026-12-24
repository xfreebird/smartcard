# 05 — Offline Validation (`esemnbun verify`)

`swift/MoldSignKit/Sources/MoldSignKit/Formats/Validation.swift` (`Validator`). Everything runs offline in ms —
no SecTrust (it hangs fetching missing intermediates), no revocation calls.

## PAdES: `Validator.validatePDF`

1. **Locate signatures**: each `/ByteRange [a b c d]` gives a report for each CMS signer. An unreadable signature still produces a failed report. The file is read as
   Latin-1, one character per byte, so a place in the text is a byte offset. Names are resolved within a
   ±6000-char window looking for `/T(...Signature...)` (note iText's space: `/T (Signature1)`). A range
   that cannot be used is reported as a signature that does not verify; it is never left out.
2. **What the range must be** (SEC-10; before it, the two ranges were hashed and nothing else was asked,
   so a signed file with bytes added after the signature read as valid):
   - `a` is 0, and `0 < b < c`, `c + d` not past the end of the file. The numbers come from the file:
     they are compared with its length before anything is added or cut.
   - the bytes between the ranges, `[b, c)`, are exactly one hexadecimal string `<…>` (PDF white space
     between the digits allowed) that stands right after a `/Contents` key. The signature is read from
     that string, and after the signature the string holds only zeros (the space a signer reserves).
   - the signature whose range reaches furthest ends at the last byte of the file. Otherwise its report
     says how many bytes after the signed range are not covered and the content is not intact.
   - an earlier signature of a counter-signed file ends before the end of the file: it stays intact for
     the document as it was, and its report says which part of the file that is.
3. **Digest**: SHA-256 over the two ranges, compared with the CMS signedAttrs `messageDigest`
   (`contentIntact`, together with step 2).
4. **Signer and RSA verification**. In Swift, resolve each SignerInfo by its issuer and serial number or subject key identifier. Check the first signed `signingCertificateV2` reference against the SHA-256 fingerprint when present. If the match is missing or ambiguous, report failure and omit the signer details. Certificate ordering is irrelevant. See [RFC 5652 §5.3](https://www.rfc-editor.org/rfc/rfc5652#section-5.3) and [RFC 5035 §3](https://www.rfc-editor.org/rfc/rfc5035#section-3).

   Extract signedAttrs `[0]` region from SignerInfo; hash it as a SET
   (`0x31 + len + content — the IMPLICIT tag swapped back); verify card signature with
   `SecKeyVerifySignature(key, .rsaSignatureDigestPKCS1v15SHA256, attrsHash, sig)`.
5. **Chain, manually** (this replaces SecTrust on purpose):
   - `leaf.issuer == MDQSign.subject`, `MDQSign.issuer == mdtrustca.subject` (raw DER Name equality);
   - `SecKeyVerifySignature(caKey, .rsaSignatureMessagePKCS1v15SHA256, leafTBS, leafSig)`;
   - same for CA against embedded `ChainCerts.mdTrustCA` DER.
   SecTrust tried to fetch the missing intermediates for Econom Natalia's older chain and
   hung for minutes; the manual ladder is instant and deterministic — embed the exact
   intermediates you trust.
6. **Timestamp**. When the unsigned timestamp attribute is present, report `PAdES-B-T` and read the time from the token’s TSTInfo `genTime` field when available. The offline report does not authenticate the timestamp or check revocation.

## XAdES: `Validator.validateXAdES`

1. SignedInfo/substring extraction, then per Reference:
   - `#SignedProperties-<u>`: c14n subset (inject inherited `xmlns:ds` + `xmlns:xades`,
     prefix-sorted; expand `<e/>` to `<e></e>` quote-aware) → sha256 vs DigestValue.
   - `file:/name`: sha256 of the supplied file bytes (CLI resolves relative to cwd or
     `docsDir`; server resolves basename-mapped `signedFiles`).
   - digestValue MUST be searched against the FULL URI string; helpers that strip the
     `file:/`/`#`-prefix before lookup break silently (real bug).
2. RSA: c14n(SignedInfo) (inject `xmlns:ds` only) → `SecKeyVerifySignature(…SHA256, c14nHash, sig)`.
3. Manual chain + level detection (`SignatureTimeStamp` → `-T`, `CompleteCertificateRefs` → `-C`).

### The same rule in the three validators, and what none of them looks at

| | Swift (`Validator`) | Kotlin (`OfflineValidator`) | C# (`Validator`) |
|---|---|---|---|
| Range starts at 0 and lies in the file | required | required; a range with a number past the file gives no report | required |
| The bytes left out | one hex string after a `/Contents` key; after the signature, zeros only | one hex string, white space around it allowed; what follows the signature inside it is not looked at | the `/Contents` string of the object that holds the `/ByteRange`; after the signature, zeros only |
| Which signature must end at the end of the file | the one whose range reaches furthest, exactly | the one whose range reaches furthest, exactly | the last signature object in the file; white space after it allowed |
| Earlier signature of a counter-signed file | intact for its revision | intact for its revision | intact for its revision |

- Swift and Kotlin do not check that the `/Contents` string belongs to the dictionary that holds the
  `/ByteRange` (C# reads both from one object). What they do establish: every byte of the file outside
  that one string is under the digest the signature signs.
- Bytes after the last signature are never interpreted. A document timestamp or validation data (DSS)
  that another program added after the last signature reads as "not covered" in all three, and so does
  a line end added after `%%EOF` in Swift and Kotlin. Our signers add nothing after the signature.
- None of them checks that a signature dictionary is the value of a field of the document's AcroForm,
  or what a viewer would draw for the signed bytes. In Swift and Kotlin a `/ByteRange` anywhere in the
  bytes of the file counts, also in a comment or an unreferenced object: such a file is reported with a
  signature that does not verify (Kotlin: none, when a number is past the file), not with a hidden one.
- A report says what is true of the bytes: who signed which of them. It does not say the signer is
  someone to trust; that is the chain. The CLI's text output and exit code and the bridge's `verify`
  answer do not ask for a trusted chain (see "Report shape"), so a file that someone signed again with a
  certificate of their own reads VALID there, with `chain untrusted` on that line. The apps, `--json`
  and the MCP tool call such a file unconfirmed.
- Swift’s `CMSSignerIdentityTests` use synthetic keys and certificates to cover issuer and serial matching, key identifiers, reordered certificates, missing and ambiguous identities, conflicting signed references and two signers for one revision.
- Tested: `PDFValidationCoverageTests` (Swift; bytes added after one signature and after a counter-signed
  file, a changed signed byte, a range moved off the start, a gap one byte wider on either side, a
  string that is not a `/Contents` value, bytes after the signature inside its string, numbers outside
  the file and numbers no integer holds, a counter-signed file), `OfflineValidatorTest` (Kotlin),
  `SigningCoreTests` (C#). The Swift tests use files this repo's signer wrote and change them in place;
  no file from another signer was added for this rule beyond the fixtures the suite already verifies.

## Report shape

`Signature1: VALID — Ghimbovschi Nicolae, PAdES-B-T, signed 261024211300Z, tst …,
chain trusted[, content modified!][, bad signature!][ (details; …)]` — the CLI exits non-zero if any
signature fails content or crypto (chain-trust state is reported but not fatal). `Report.details` holds
the reasons of step 2 in English, for technical details: why the content is not intact, or which part of
the file an earlier signature covers.

## Gotchas encoded

- The PDF is decoded as Latin-1 for the regex (one character, one UTF-16 unit, per byte), so a match's
  place is a byte offset. Decoded as UTF-8 a byte above 0x7F shifts every later offset.
- NSRegularExpression over an entire 400KB doc with materialized match arrays was the
  local hang — scope every regex to object regions / windows.
- DER zero-padding after a CMS (the `/Contents` hex padding) — strip via first-TLV total
  length before walking.

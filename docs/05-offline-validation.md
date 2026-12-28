# 05 — Offline Validation (`esemnbun verify`)

The Swift core on Apple platforms and Linux checks signatures without a card or network connection.
The entry points are in `swift/MoldSignKit/Sources/MoldSignKit/Formats/Validation.swift`.
Read the result **per signer and per revision**. An earlier signature can pass every check for the
revision it covers while later changes remain outside that signer's approval.

## PAdES with `Validator.validatePDF`

1. **Find active signature fields.** `PDFStructure` reads the cross-reference data without rebuilding
   a damaged index. `PDFSignatureFields.swift` walks the current catalog's `/AcroForm` → `/Fields`
   tree, including `/Kids` and inherited `/FT /Sig`. Empty fields are skipped. Each signed field's
   `/V` must reference a standalone, uncompressed signature dictionary. The report uses the field's
   `/T` or a generated name. Text in a comment, page stream or unreferenced object cannot create a
   signature report.
2. **Require an unambiguous structure.** The reader checks reference generations, rejects duplicate
   keys used to locate signatures (including equivalent escaped names), repeated field references,
   reused signature objects and cycles, and bounds traversal depth and field counts. An unreadable
   field tree produces a failed report. An unreadable signature dictionary, range or CMS produces a
   failed report for that field. A PDF that cannot be opened without repair, or one without supported
   signature fields, can return no reports.
3. **Check the bytes.** `/ByteRange [0 b c d]` must contain four integers with `0 < b < c`,
   `c <= fileLength` and `0 <= d <= fileLength - c`. Offsets count from the first byte, including any
   prefix before the PDF header. The gap `[b, c)` must coincide exactly with the physical `/Contents`
   token in **that same signature dictionary**. The token must be a single hex string with an even
   number of digits. PDF whitespace is allowed inside the string. Only zero padding may follow the
   first DER object in the decoded bytes.
4. **Identify the revision.** The signed prefix ends at `c + d` and must include the entire signature
   object and a complete PDF trailer. An earlier prefix must reopen without repair at the same PDF
   origin, with its cross-reference offset in the active revision history. The same field must already
   reference the same signature at the same byte location in that revision.
   - Every range reaching furthest must end exactly at the end of the file. Extra bytes, even a line
     ending or appended validation data, make `contentIntact` false for those reports.
     The Swift report also says what followed in `unsignedAddition`: `validationData` when the update
     only adds certificates, OCSP responses and CRLs through the catalog's `/DSS`, as the vendor's
     application does after signing, or `other`. This never changes `contentIntact` or a verdict.
   - A shorter accepted range sets `coversPriorRevision` to `true` for its signers. The report gives
     the covered byte count in `details`. Integrity applies only to that prefix. The flag says nothing
     about the validity of any later signature.
5. **Verify each CMS signer.** Compare the SHA-256 digest of the two covered ranges with each
   SignerInfo's signed `messageDigest`. Resolve the certificate by issuer and serial number or subject
   key identifier, independently of certificate order. When present, the first signed
   `signingCertificateV2` reference must match the certificate's SHA-256 fingerprint. Missing or
   ambiguous matches fail without signer details. See [RFC 5652 §5.3](https://www.rfc-editor.org/rfc/rfc5652#section-5.3)
   and [RFC 5035 §3](https://www.rfc-editor.org/rfc/rfc5035#section-3).
   `RSAVerifier` checks RSA PKCS#1 v1.5 with SHA-256 over the DER SET OF signed attributes
   (replace the implicit `[0]` tag with `0x31`). A field with multiple CMS signers yields a separate
   report for each signer.

## XAdES with `Validator.validateXAdES`

Swift accepts detached and enveloping MoldSign signatures. The default profile uses RSA-SHA256
and SHA-256 digests. Some providers still request RSA-SHA1 with SHA-1 digests. Swift signs and
verifies that legacy profile for compatibility. **A matching SHA-1 signature still has unconfirmed
trust**, even when its certificate chain verifies. The verifier checks the declared profile once.
It rejects unknown or mixed algorithms and never retries a failed SHA-256 check with SHA-1.

1. `XAdESDocument.swift` parses UTF-8 XML with one root `ds:Signature`, fixed `ds` and `xades`
   namespace bindings and unique, nonempty `Id` values. Nested signatures, DTDs, entity declarations,
   CDATA, comments and processing instructions are refused. External entities are never resolved.
2. `XMLSignatureValidator.swift` requires a single `SignedInfo`, `SignatureValue` and embedded signing
   certificate. It accepts inclusive C14N or its `#WithComments` identifier. Canonicalization preserves
   text, includes inherited namespaces, sorts attributes and expands empty elements. Each reference
   has a unique URI and an explicit digest method matching the signature profile. SHA-256 digests
   must contain 32 bytes and SHA-1 digests must contain 20. Additional transforms are unsupported.
   Exactly one reference must have the ETSI SignedProperties type and a `#SignedProperties-…` URI.
   There must also be 1–1,024 document references.
3. Verify the RSA signature over canonical `SignedInfo`. The `QualifyingProperties` target must point to
   this signature. The referenced `SignedProperties` ID and canonical digest must match, and the signed
   `SigningCertificate` digest must match the embedded certificate. Only then does the report expose
   signer details and the required `SigningTime` from those verified `SignedSignatureProperties`.
4. Check every document reference. A `#FileObject-…` reference covers the canonical direct `ds:Object`
   with that ID and `Encoding="UTF-8"`. Each embedded file must be referenced exactly once.
   A `file:/name` reference covers the supplied file's raw bytes. The name must be a single basename.
   The CLI looks beneath the supplied documents directory or the current directory. If the only
   problem is an unavailable original, `missingDetachedReferences` lists the missing names and
   `contentIntact` is false. The result is incomplete until the originals are supplied.

## Report shape

| Swift report field | Meaning |
| --- | --- |
| `contentIntact` | The covered PDF revision or all required XML references passed their checks. |
| `coversPriorRevision` | The PDF signature covers an earlier revision. Interpret the other results for that revision only. |
| `signatureValid` | RSA verified over the signed attributes or `SignedInfo`. Check content separately, including XML properties and document digests. |
| `chainTrusted` | Issuer names match the embedded MDQSign and mdtrustca subjects as raw DER, and each issuer verifies the child certificate's signature. |
| `usesLegacySHA1` | The RSA signature verified under the legacy SHA-1 profile. Document integrity still requires checking every reference. |
| `trustConfirmed` | The content, RSA signature and offline chain all passed, and the signature uses a supported modern algorithm. |
| `signingTime` | The signer's claimed time from CMS signed attributes or verified XML signed properties, when available. |
| `hasUnverifiedTimestamp` | The validator detected an unsigned timestamp attribute or XML `SignatureTimeStamp`. |

The offline chain check uses embedded certificates to avoid fetching intermediates over the network.
It does not establish current certificate validity, check revocation or prove a signing time.
Swift does not verify the timestamp authority's signature, chain or message imprint.
It withholds `timestampTime`, reports
`timestamp unverified` when detected and keeps the baseline levels `PAdES-B-B` and `XAdES-BES`.
Unsigned timestamp and certificate references cannot raise the reported level. Signing can still
embed timestamp tokens.

- The Swift CLI prints `VALID` or `PRIOR REVISION` when integrity and RSA pass for the modern profile.
  An intact legacy signature prints `UNCONFIRMED` with a SHA-1 warning. The certificate chain result
  appears separately. A failure prints `INVALID`. Missing detached originals give `INCOMPLETE` for either profile.
  The CLI exits 2 for failed or incomplete verification or no recognized signatures. An untrusted
  chain alone does not cause a nonzero exit. The Swift bridge's verification result also checks
  integrity and RSA independently of chain trust.
- Swift `verify --json` includes the boolean `coversPriorRevision` on every entry and reports
  `usesLegacySHA1` only when true.
  [MCP `verify_pdf`](../spec/mcp.md#verify_pdf) includes `covers_prior_revision` only when true.
  Both consider all reports for the overall status and return `unconfirmed` when the signatures and
  content pass but at least one chain is untrusted. Swift `verify --json` also returns `unconfirmed`
  for an intact legacy SHA-1 signature. A valid overall result can include signatures limited to earlier revisions.

## Differences between platforms

| Check | Swift (`Validator`) | Android (`OfflineValidator`) | Windows (`Validator`) |
| --- | --- | --- | --- |
| PDF discovery | Active AcroForm signature fields | Scans for `/ByteRange` text. Out-of-bounds numbers can yield no report. | Scans PDF objects containing `/ByteRange` |
| Gap in the covered bytes | Exact hex `/Contents` of the field's signature dictionary, zero padding only | One hex string with surrounding whitespace allowed. No check of its key or padding. | Exact hex `/Contents` in the same object, zero padding only |
| Required end of coverage | Furthest range, exactly at file end | Furthest range, exactly at file end | Last signature object, trailing whitespace allowed |
| Earlier signatures | Reopens the signed revision and sets `coversPriorRevision` | Checks the earlier byte range without a dedicated scope flag | Checks the earlier byte range without a dedicated scope flag |
| PDF timestamp | Withholds token time and keeps the baseline level | Can report time and B-T after an imprint match | Can report time and B-T. An imprint mismatch fails the verdict. |
| XAdES SHA-1 verification | Supported with unconfirmed trust | Supported | Supported |

None of these offline checks authenticates the timestamp authority or determines what a PDF viewer
renders. A lack of recognized signatures cannot establish that a document was never signed.

Swift regression coverage includes `PDFValidationCoverageTests`, `CMSSignerIdentityTests`,
`OfflinePAdESTests`, `XMLSignatureValidatorTests` and `MCPVerificationTests`. The other cores have
`OfflineValidatorTest` (Android) and `SigningCoreTests` (Windows).

## Existing signatures in the signing queue

The Sign list names each recognized PDF signer and the certificate company, on Apple, Android,
GNOME and current/compatibility Windows. The company is display data and never selects a signing
key. A queued file is inspected without a card or network access. Unreadable or unsupported PDFs
show no preview; an empty successful inspection says **No recognized signature**, which is not a
claim that a document was never signed.

The list uses the same integrity/trust verdict as Verify. In particular, unsigned validation-data
updates do not receive a green whole-file verdict. Swift's `unsignedAddition` remains supplemental
structural information, not an acceptance exception for SEC-10. Changed-file metadata invalidates
the cached preview; removed or superseded queue entries cannot receive late results. Providers
without revision metadata are re-inspected periodically on Android. Signing independently reads
and signs its actual input; preview results never authorize signing.

The original queue feature and unsigned-addition explanation were contributed by
[asimionese in PR #42](https://github.com/xfreebird/smartcard/pull/42).

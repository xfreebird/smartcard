# Documents and trust services

Part of the [integration guide](../18-integration-guide.md). The formats are fixed by what the portals and the vendor's software accept. Read
[PAdES signing](../02-pades-signing.md) and [XAdES signing](../03-xades-signing.md) before changing a byte.

## Which format

| Format | For | Contains |
|---|---|---|
| PAdES-T | PDF | Signature and timestamp inside the PDF. Several people can sign one after another |
| XAdES-BES | Any file | XML signature, no timestamp |
| XAdES-T | Any file | The same with a timestamp |
| XAdES-C | Any file | XAdES-T plus references to the certificates, CRLs and OCSP answers |

XAdES is detached (the XML names the file and its digest) or enveloping (the file is inside the XML).

## PAdES

```mermaid
sequenceDiagram
    autonumber
    participant S as Document builder
    participant P as PDF reader
    participant K as Card, token or phone
    participant T as Timestamp server
    S->>P: Read the structure of the original
    P-->>S: Catalog, form, existing signatures
    Note over S: Refuse encrypted or unreadable files
    S->>S: Append an update: signature field, optional stamp,<br/>empty space for the signature
    S->>S: SHA-256 of everything except that space
    S->>S: Signed attributes: digest, time, signing certificate
    S->>K: DigestInfo of the signed attributes
    K-->>S: Signature
    S->>T: SHA-256 of the signature, plain HTTP
    T-->>S: Timestamp token
    S->>S: Build the CMS, write it into the space
    Note over S: The original bytes stay as they were
```

The original is never rewritten, only extended. This is why a second signature does not break the first. The space for the signature has a fixed size, so no
offset moves when it is filled. The stamp is described in [visible signature](../../spec/pdf/visible-signature.md).

## XAdES

```mermaid
sequenceDiagram
    autonumber
    participant S as Document builder
    participant K as Card, token or phone
    participant T as Timestamp server
    participant V as OCSP and CRL servers
    S->>S: Digest of each file and of the signed properties
    S->>S: Canonical SignedInfo
    S->>K: DigestInfo of SignedInfo
    K-->>S: Signature
    opt XAdES-T and XAdES-C
        S->>T: SHA-256 of the canonical SignatureValue element
        T-->>S: Timestamp token
    end
    opt XAdES-C
        S->>V: CRLs and the OCSP status of the signer
        V-->>S: Answers, only their references are stored
    end
    S->>S: Write the XML
```

Several details copy the vendor's software on purpose, for example two identical OCSP references. They look like mistakes and are load-bearing.
SHA-256 is the default. SHA-1 is used only where a portal asks for it.

## Trust services

| Service | Address | When |
|---|---|---|
| Timestamp (RFC 3161) | `http://tsp.pki.gov.md/moldsign2/` | PAdES-T, XAdES-T, XAdES-C |
| OCSP | `http://mdqsign.ocsp.pki.md` | XAdES-C |
| CRL | `http://pki.md/crl/mdqsign.crl`, `http://pki.md/crl/mdtrustca.crl` | XAdES-C |

- The addresses are plain HTTP. The answers are signed by the service, so HTTP does not weaken them, but observers can see that a request was made.
- The Swift core has its own small HTTP client. `URLSession` changes the address to HTTPS, where the server does not answer.
- Kotlin and C# for Windows 10+ repeat a failed network request once. This is safe: it happens after the card step and sends no PIN. Swift and the Windows 7 build do not repeat.
- If the timestamp cannot be fetched, no file is written, although the card already signed. Signing again needs a new approval, and usually the PIN.

The certificate chain is signer, MDQSign and the mdtrustca root. The two CA certificates are public and built into every core. Tokens must chain to MDQSign to be offered at all.

## Checking a signature

Checking is offline. It needs no card, no PIN and no network.

```mermaid
flowchart TD
    file[Signed file] --> kind{PDF or XML?}
    kind -->|PDF| range[The signature covers the whole file<br/>except its own space?]
    kind -->|XML| refs[Digest of every referenced file matches?]
    range --> crypto[RSA signature valid<br/>for the embedded certificate?]
    refs --> crypto
    crypto --> chain[Certificate chains to the built-in root?]
    chain --> report[Report per signer: content, signature, chain]
```

A file extended after signing is not "valid" just because the signed part is intact. An earlier signature of a countersigned PDF covers only its own revision, and the
report says so. **The check does not ask whether a certificate was revoked, and does not verify the timestamp server's own signature.** The three
validators differ in some checks: see the table in [offline validation](../05-offline-validation.md#differences-between-platforms).

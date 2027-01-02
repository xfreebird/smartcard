# Phone signer contract

A computer running eSemnBun asks a **paired phone** for one card signature. The phone holds the card
(NFC or its own reader), asks its owner, collects the PIN and returns the signature. The computer builds
the document, verifies the signature, adds a timestamp when the profile requires one and writes the file.

Separately, a Mac can request a saved card preview from a paired iPhone. Every transfer needs the
owner's approval and a fresh unlock on the phone (§4.1). Signing never requests a preview.

Reference implementation: `swift/MoldSignKit/Sources/MoldSignKit/PhoneSigner/`, tests in
`Tests/MoldSignKitTests/PhoneSignerTests.swift`. Plan items: PS-01…PS-15 in [`../PLAN.md`](../PLAN.md),
decision D-16. Version of this contract: **1**.

## 1. What crosses the link, and what never does

| Crosses (encrypted) | Never leaves the phone | Never leaves the computer |
|---|---|---|
| One DigestInfo per signature | The PIN and CAN, in any form | The document |
| Display names of the documents, the web origin if a portal asked | Card commands, secure-messaging keys | The timestamp and PKI traffic |
| The card's public certificate | Saved-PIN records | |
| The 512-byte signature, progress, a failure code | | |
| Optional saved card preview with portrait and personal details (§4.1) | Raw chip records, Keychain account identifiers and access credentials | |

The phone signs a digest it cannot inspect. It therefore trusts a paired computer exactly as much as a
card reader plugged into that computer would: pairing is deliberate, and every signature still needs
approval, the PIN (or the device owner's biometric release of a saved PIN) and the card on the phone.

## 2. Roles and link

* **Computer**: starts every exchange. **Phone**: answers; it never contacts a computer on its own.
* The link carries whole **records** in order, both ways (`PhoneSignerLink`). Version 1 defines one
  carrier, Bluetooth LE (§6). Nothing above the carrier depends on it.
* On a byte stream each record is framed as a 2-byte big-endian length followed by the record.
  Length 0 and lengths above **16 384** are refused and end the link.
* Record types (first byte): `01` session offer, `02` session answer, `11` pairing offer,
  `12` pairing answer, `20` encrypted message, `0F` reject (phone → computer, one byte, instead of an answer).

## 3. Keys and encryption

Primitives: P-256 ECDH (raw 32-byte x coordinate), HKDF-SHA256, AES-256-GCM, SHA-256. Public keys are
33-byte compressed points. `P = "eSemnBun phone signer v1"` (ASCII). `S` are long-term device keys, `E`
keys made for one handshake; `d` is the computer, `p` the phone. `AEAD(k, x, aad)` is AES-256-GCM with a
12-byte zero nonce (every such key is used once), output `ciphertext ‖ tag`.

Each device creates its long-term key on first use and keeps it in the platform credential store, on
that device only. It authenticates the device to its peers and nothing else.

### 3.1 Pairing

The computer shows a QR code with
`esemnbun://pair?v=1&k=<base64url Sd, 33 bytes>&s=<base64url secret, 16 random bytes>&n=<computer name>`.
A code is valid for **300 s** and for one pairing. The phone opens it from the system camera and asks its
owner before anything is sent.

```
offer   computer → phone   11 ‖ Ed ‖ C          C = SHA256(P ‖ "pair-commit" ‖ Ed ‖ nonce), nonce = 16 random bytes
answer  phone → computer   12 ‖ Ep ‖ AEAD(k, Sp ‖ phone name, th1)
        th1 = SHA256(P ‖ offer ‖ 12 ‖ Ep)
        k   = HKDF(ikm = secret ‖ DH(Ed,Ep) ‖ DH(Sd,Ep), salt = th1, info = "pair-m2", 32)
        th2 = SHA256(th1 ‖ sealed)
        ikm2 = secret ‖ DH(Ed,Ep) ‖ DH(Sd,Ep) ‖ DH(Ed,Sp)
        keys    = HKDF(ikm2, salt = th2, info = "pair-session", 64)
        codeKey = HKDF(ikm2, salt = th2, info = "pair-code", 32)
        code    = the first 8 bytes of HMAC-SHA256(codeKey, nonce) as a big-endian number, mod 10^6,
                  written with 6 digits
```

`keys` = `toPhone ‖ toComputer` (32 bytes each); channel associated data = `th2`. A phone without a
scanned, accepted and unexpired code answers a pairing offer with `0F`.

**Connection code.** The answer proves that the phone scanned this computer's code. Before either device
stores the other, the owner types on the phone the six digits the computer shows:

1. The computer shows `code` and the phone's name, and sends `pair`.
2. The phone asks its owner for the digits and sends them in `pairCode`. Nothing else is answered on a
   pairing link before that.
3. Right digits: the computer answers `paired` with `nonce`. Wrong: `failure{id:"pair", code:"wrongCode",
   attemptsLeft}`; after **3** wrong codes, or when the link ends for any reason once the digits were
   shown, the scanned code is spent and a new one must be shown.
4. The phone checks that `nonce` matches `C` from the offer and yields the digits its owner typed. Only
   then it stores the computer and answers `paired` without a nonce; the computer stores the phone and the
   link continues as a session (`hello`, §4). Otherwise the phone stores nothing and ends the link.
5. The owner may give up on the phone (`failure{id:"pair", code:"cancelled"}`) or on the computer (it ends
   the link; the phone stops asking).

The digits are not a secret from an eavesdropper (the channel is already encrypted); they tie the pairing
to the screen in front of the owner. A phone cannot learn them without its owner reading them (they
depend on `nonce`), so a phone that only obtained a picture of the QR code cannot complete pairing. A
computer cannot pick them (`C` fixes `nonce` before the phone's key exists), so a QR code printed or sent
somewhere cannot come with digits that will be right.

### 3.2 Session between paired devices

```
offer   computer → phone   01 ‖ Ed ‖ AEAD(k1, SHA256(Sd), Ed)
        k1  = HKDF(ikm = DH(Ed,Sp), salt = SHA256(P ‖ 01 ‖ Ed), info = "m1", 32)
answer  phone → computer   02 ‖ Ep ‖ AEAD(k2, "", th)
        th  = SHA256(P ‖ offer ‖ 02 ‖ Ep)
        okm = HKDF(ikm = DH(Ed,Sp) ‖ DH(Sd,Sp) ‖ DH(Ed,Ep) ‖ DH(Sd,Ep), salt = th, info = "session", 96)
        k2 ‖ toPhone ‖ toComputer = okm
```

Channel associated data = `th`. The phone answers only when `SHA256(Sd)` matches a stored computer;
otherwise `0F`. The answer proves the phone. The computer is proven by its first channel message
(`hello`): **the phone shows nothing and starts nothing before that message opens.**

### 3.3 Channel

Record `20 ‖ AES-256-GCM(key, nonce, plaintext, aad)` with `ciphertext ‖ tag`. One key per direction;
nonce = 4 zero bytes ‖ 8-byte big-endian counter starting at 0, one step per record. Records are strictly
ordered: a record that does not open (altered, replayed, reordered, reflected) ends the link.

## 4. Messages

Plaintext is one JSON object, UTF-8, at most **15 360** bytes. Binary values are standard base64. Unknown
fields are ignored; an unknown `type` ends the link. Lengths of names are counted in Unicode scalars.

| `type` | Direction | Fields |
|---|---|---|
| `hello` | computer → phone | `name` (1…200), `version` (this contract: 1), optional `ceiSigning` (integer 1 for Romanian document signing) |
| `identity` | phone → computer | `name` (1…200), `certificate` (DER, absent when the phone has no card chosen), optional `supportsPreview` (boolean, default false), optional `token` (the USB token that holds the certificate: `epass2003` or `idprime`, the identifiers of `spec/tokens/token-families.json`; absent for an identity card) |
| `previewRequest` | computer → phone | `id` (1…64 bytes), `certificateSHA256` (64 lowercase hex) |
| `previewChunk` | phone → computer | `id`, `certificateSHA256`, `offset`, `total`, `chunk` (base64) |
| `pair` | computer → phone, pairing links only, first message | `name` |
| `pairCode` | phone → computer, pairing links only | `code`: exactly 6 ASCII digits |
| `paired` | pairing links only: computer → phone with `nonce` (16 bytes), then phone → computer without | `nonce` |
| `sign` | computer → phone | `id`, `batch` (1…64 bytes each), `index`, `documents` (1…50 names, each 1…64), `origin` (optional, ≤ 200), `certificateSHA256` (64 lowercase hex), `digestInfo` |
| `progress` | phone → computer | `id`, `stage`: `waitingForApproval`, `waitingForCard`, `signing` |
| `signature` | phone → computer | `id`, `signature`, `certificate` (DER of the card that signed) |
| `failure` | phone → computer | `id`, `code`, `attemptsLeft` (with `wrongPIN`, left out when the token names no count) |
| `cancel` | computer → phone | `id` |

`documents` lists the display names of the whole batch and is identical in each of its requests; `index`
is this request's position in it. A request made for a web page (`origin` present) is the exception: the
page hands the computer one document at a time and its batch is not known in advance, so `documents` holds
that one document and `index` is 0 (§5, Browser bridge). Senders remove control characters and shorten a longer name to
40 scalars + `…` + its last 23. A phone that speaks another `version` answers `hello` with
`failure{id:"hello", code:"unsupported"}`.

Failure codes: `declined`, `cancelled`, `busy`, `noCard`, `cardChanged`, `wrongPIN`, `pinBlocked`,
`cardError`, `connectionLost`, `invalidRequest`, `unsupported`, `wrongCode` (pairing only). An unknown
code reads as `cardError`.

The phone sends `identity` in answer to `hello` and again, unasked, whenever its owner switches to another
card or to none; the computer replaces what it knew.

`token` says what the computer draws: the token's picture and product, never an identity card. It decides
nothing else, and the certificate still names the signer. A computer keeps it with the cached certificate, so the
same device is shown while the phone is away. Without it (an identity card, or a phone from before this field) and
for a family the computer does not know, the certificate is shown as an identity card. For a token the phone sends
`supportsPreview` as absent, and a computer offers no document details, never lists the certificate among the saved
cards, and does not ask the owner to hold a card to the phone.

### 4.1 Optional saved card preview

Both phone apps support this extension on the paired, encrypted session after `hello`. The announced certificate determines the preview format. See §4.1a for a Romanian CEI.

The phone sets `supportsPreview: true` in each `identity` only when the app handles preview requests.
The flag says nothing about whether the owner saved any cards. Older computers ignore the field.
A computer receiving a missing or false flag sends no preview messages, so existing phones can
continue signing unchanged. Pairing, reconnection, browser and agent requests never start a transfer.

1. On an explicit user action the computer issues a fresh request ID and the SHA-256 of the exact
   DER certificate announced on the live session. One request can run at a time, including signatures.
   The phone checks its current certificate before showing anything. A changed card, no card or
   another operation in progress results in `cardChanged`, `noCard` or `busy` respectively.
2. The phone names the paired computer, asks which saved copy to send and requires device-owner
   authentication to open that copy. A signing approval or an unlocked preview cannot authorize
   sharing. The phone checks the Moldovan personal number (IDNP) against the signing certificate
   and encodes the fields and original portrait using `IdentityDocument.savedPreview(certificateDER:)`
   (IDP v1). No signing PIN or chip interaction is involved. The phone rechecks the selected
   certificate after approval and before sending each chunk.
3. Each chunk repeats the request ID, certificate digest and total decoded byte count
   (**1…263 168**). The first byte offset is 0. Each subsequent offset equals the bytes accepted so
   far. Send exactly **9 216** decoded bytes per message or all remaining bytes for the final
   chunk, whichever is smaller. Base64 slashes are unescaped so the JSON fits the plaintext limit.
   The sender waits for the carrier to accept each record before queuing another. Bluetooth still
   fragments each record at the negotiated packet size (§6).
4. The computer ignores late chunks for other IDs and rejects changed totals, gaps, overlaps,
   wrong sizes and mismatched certificate digests. Only a complete result can be decoded with
   `IdentityDocument(savedPreview:certificateDER:)`. The app checks the live phone, selected
   certificate and holder again before display. A preview is a saved copy and cannot establish
   that the chip is currently present. Saving on the Mac requires a separate user action.
5. A refusal uses `failure` with `declined`. The computer sends `cancel` when withdrawing a request.
   Cancellation, a 180-second deadline for the entire operation, a change of card, or loss of the
   link ends the request and discards partial bytes. Never retry automatically. Keep preview data
   out of the pairing record, diagnostics and logs.

### 4.1a Romanian CEI details, portrait and handwriting

A CEI requires both `hello.ceiSigning = 1` and `identity.supportsPreview = true`. Older phones can sign without supporting image reads. The computer sends a separate `previewRequest` for the exact announced signing DER. The phone shows the name saved at pairing, lists the data and asks for one-time approval. It reads a fresh CEI using its local CAN and checks the same presentation's signing certificate. No PIN, CAN or saved preview crosses the link.

Use the encrypted chunks, ordering, single request slot and cancellation rules of §4.1. The CEI limit is **614 400 bytes total**. The payload is the four ASCII bytes `CEI1`, SHA-256 of the signing DER (32 bytes), then EF.SOD, DG1, DG2 and DG7 in order. Each file starts with a four-byte big-endian byte count. Only DG7 may be absent, represented by zero. Reject bad lengths, trailing bytes, changed identities and incomplete transfers. Never try the MD decoder on these bytes.

Both ends verify the document signer signature, file digests, Romanian issuing state and image structure. The computer relies on the approved phone read for the link between the document files and the signing certificate. This check does not establish national CSCA trust. Keep the result scoped to the live selection. The user can separately save details or handwriting under the existing protected storage policy.

### 4.2 Optional HUB MAI login

An iPhone or Android phone can advertise `"supportsHUB":true` in an encrypted `identity`, even with
no signing certificate selected. Absence means unavailable. The computer checks this capability on
the live paired session. Windows 7 does not offer this action.

| Direction | Message | Fields |
|---|---|---|
| Computer to phone | `hubLogin` | `id` (fresh UUID) |
| Phone to computer | `hubRedirect` | the same `id`, `destination` (up to 8192 printable ASCII bytes) |

The request carries no URL, digest or card command. Both peers allow only the direct HTTPS return
to `hub.mai.gov.ro` on its standard port. Treat that URL as a session secret. Never log it or
send it to an external browser. No response cookies are transferred.

On the proven link the phone displays the stored computer name and explains which computer will
be signed in. The holder chooses NFC or a reader, reviews the authentication identity and enters
the CEI authentication PIN on the phone. The phone establishes its own fixed TLS connection
([country profiles](country-profiles.md)). Signing, preview and login share a single request slot.
Cancellation and failure use the existing messages. Disconnect, dismissal, navigation or five
minutes without completion ends the attempt. Ignore a response for any other request. Only the
initiating in-app tab may navigate. A live authenticated return and its portability between devices
still require verification.

## 5. Rules

### Romanian CEI document signing

The computer sends `"ceiSigning":1` in its first encrypted `hello`. A phone with a CEI selected
announces its P-384 signing certificate only to a peer that requested this version. Absence or
an unknown version means the phone announces no card for that selection, including after a card change.
The original RSA requests stay unchanged. HUB MAI login negotiates independently.

The desktop apps on macOS, Windows (WinUI) and Linux accept this identity for local documents
and PDF requests reviewed through MCP. The MoldSign bridge excludes it. For a CEI request,
`origin` must be absent and `digestInfo` must be exactly `3041300D060960864801650304020205000430`
followed by the 48 bytes of SHA-384. Both ends check the selected certificate and profile before
approval. Only the 48 bytes reach the CEI signing operation. Both ends verify the returned
DER ECDSA signature. PAdES-B-B uses DER and plain XAdES uses 48-byte r followed by 48-byte s.
Neither format contacts the Moldovan timestamp service.

The phone uses its selected USB reader or saved NFC card. NFC opens PACE with a six-digit CAN,
entered locally when missing. The phone compares the full signing certificate before sending the
signing PIN. Batch reuse also requires the same document names in the same order and the next index.
The last CEI signature clears the batch. Document signing never requests CEI images. Sharing them requires §4.1a approval.

### Phone

1. For RSA accept `digestInfo` only in these exact forms: SHA-256 (`3031300D060960864801650304020105000420` ‖ 32
   bytes) or SHA-1 (`3021300906052B0E03021A05000414` ‖ 20 bytes; the portal asks for it in XAdES).
   A SafeNet token signs SHA-256, and SHA-1 only for one document from exactly `https://mpass.gov.md`
   with its user-PIN key.
   Anything else, including a bare hash or a raw RSA block, is `invalidRequest` before the owner is asked.
2. Refuse a request whose `certificateSHA256` is not the card the phone currently signs with
   (`cardChanged`), before the owner is asked.
3. One request at a time (`busy` otherwise, also while the phone is in a flow of its own).
4. Per batch (same computer, `batch`, card): one approval and one PIN entry; per request: one card
   presentation. The approval names the computer, every document, the origin and the card holder. The
   batch is forgotten after any failure, after 300 s without a signature, and when the app leaves the
   foreground. The PIN of a batch lives in memory only.
5. Follow the card-specific NFC sequence in docs/16 and docs/17. Compare the exact certificate before
   VERIFY. Never retry a failed authentication, PIN command or signature automatically.
6. Return a signature only after verifying it against the certificate and the DigestInfo.
7. Serve only while the app is on screen. Nothing is signed from the background.

### Computer

1. Build the document for the certificate the phone announced; send one DigestInfo per signature.
2. Accept a signature only if the returned certificate is that same certificate **and** the signature
   verifies against it; otherwise the document is not written.
3. Never ask for, display or store a PIN for the phone's card.
4. Timestamps, revocation data and file output stay on the computer, after the card step.
5. A lost link fails the waiting request (`connectionLost`). The request is not repeated automatically:
   the phone may already have used the card, so the owner decides.

### Browser bridge

While the owner has chosen the phone, the computer's browser bridge (docs/04) signs with the phone's card
(PS-08):

1. `/certificates` lists the card the phone announced and nothing else. No reader's card is listed or asked
   beside it; while the phone cannot be asked the list is empty and a signing request fails with the reason.
2. A page's request for another certificate (a reader's card it was shown earlier) is refused; neither card
   is asked.
3. The computer shows no consent sheet and asks for no PIN: the phone's approval is the consent. Every
   request carries the page's `origin`, which the phone shows beside the computer's name. A PDF stamp
   preview, where the owner has enabled it, is still shown on the computer, before the phone is asked.
4. `batch` is the bridge session that started the page's batch: a later request continues it only under the
   rule by which a reader's PIN would be reused (`use_pin_session` naming that session, same origin, same
   card, kept by `keep_pin_session=1`, used within 5 minutes). One approval and one PIN entry on the phone
   then serve the page's batch, as one consent and one PIN do on the computer. The approval names the
   first document; unnamed content is named by its format (`XAdES-T`).
5. XAdES honours the digest the page asks for (the portal: SHA-1, phone rule 1; a SafeNet token: only the MPass login); PAdES stays SHA-256.
6. A failure reported by the phone says nothing about a PIN saved on the computer for the same card: the
   computer keeps it.

Swift retains portal approval for up to five minutes from the initial decision, independent
of document count. Explicitly retained follow-up IDs share the first ID and deadline on the
phone. Each new batch gets its own identifier and needs a new approval.

The optional Swift native desktop client sends paths instead of web content. For every such
request the computer shows all inputs and the destination before opening files. Approval
is bound to the selected connected phone. The phone receives every document name and a
`Local app → <output path>` label in the origin field. The computer refuses a destination
that would truncate that label. A single XML signature can cover several inputs, listed
together for this decision. Native requests never reuse a batch or ask for a PIN on the host
when the phone signs.

### Local agents

While the owner has chosen the phone, a local agent's request to the approval broker (`prepare_signing`,
docs/15) is signed by the phone's card (PS-13):

1. The computer still shows the PDF and asks for approval first: the phone never sees the document, so this
   is the only place its content can be reviewed. The approval names the document and says that the
   confirmation and the PIN follow on the phone, which it names. The card is the one the phone announced, or
   the one it had when it was last connected; the phone shows its holder before the PIN is asked.
2. After that approval the request goes to the phone, which asks its owner and takes the PIN. The computer
   asks for no PIN and leaves a PIN saved for the same card alone. If the phone is not connected by then the
   job fails with `NO_CARD`; if it announces another card, `CARD_CHANGED`. No reader's card stands in.
3. The job stays `awaiting_user` until the phone's owner approved (the phone reports `waitingForCard` or
   `signing`, or the signature arrives) and is `signing` from then on. Until then a cancellation by the
   agent, the job's deadline or turning the broker off withdraws the request from the phone (`cancel`);
   afterwards the outcome is kept, as with a reader.
4. The phone's answers become the broker's codes: `declined` and `cancelled` are `USER_CANCELLED` (or
   `EXPIRED` past the deadline), `busy` `BUSY`, `noCard` `NO_CARD`, `cardChanged` `CARD_CHANGED`, `wrongPIN`
   `PIN_INCORRECT`, `pinBlocked` `PIN_BLOCKED`, `invalidRequest` and `unsupported` `SIGNING_FAILED`. A lost
   link or a card error the phone could not name (`connectionLost`, `cardError`) is `OUTCOME_UNKNOWN`: the
   agent must not send the request again by itself (computer rule 5).
5. Shortcuts and launcher actions only queue a document for the Sign screen, which follows the choice.
   Unattended signing (`sign_document`) is a separate helper with its own reader and credential provider:
   it has no link to the phone and does not follow the choice.

## 6. Bluetooth LE profile

| | UUID | Properties |
|---|---|---|
| Service | `C19EFC63-1BA4-46FF-BB2F-55999BBA8864` | advertised by the phone |
| To phone | `1CD9562E-5253-4A96-9CE7-3913EEC4552F` | write with response |
| To computer | `008CA4F3-59A5-403D-9C3F-425C69157B08` | notify |

* The phone is the peripheral and advertises the service (no device name) while the app is on screen and
  either a computer is paired or a pairing code was just accepted. The computer is the central and scans
  only while its owner has chosen the phone as the card source, or a pairing code is on screen.
* The service identifier is the same for every phone, so an advertisement says "eSemnBun is open" and
  nothing about whose phone it is. Bluetooth pairing/bonding is not used, and a computer must not read other
  attributes of the phone: an iPhone's battery level, for one, is refused without a system pairing, and a
  Bluetooth stack that then starts one on its own ends the link (PLAN.md LNX-19).
* Framed records (§2) are cut to the negotiated packet size: one ATT write per piece toward the phone,
  one notification per piece toward the computer. The bytes of one direction form one stream. A piece is
  never longer than 512 bytes, the largest attribute value: a 517-byte packet has room for 514, but a
  write or notification that long is refused.
* A conversation starts with the first write after subscription or after the previous conversation ended.
  The phone allows at most 8 conversations per connection. A computer that receives `0F` for each of its
  paired phones' keys leaves that peripheral alone for 5 minutes (3 s while a pairing code is on screen,
  because the owner may be about to scan it). A link that merely broke, or a phone that did not answer,
  is tried again after 1.5 s, doubling up to 2 minutes while it keeps failing.
* A computer that is told the phone's services changed while it is still setting up the link reads them
  again; with a live link it treats the change as the end of the link.
* Timeouts: handshake 10 s, each try of the connection code 120 s, one request 180 s.

## 7. What the owner sees

* **Computer**: a "Card reader / Phone" choice in the toolbar of the Sign screen (macOS: a segmented
  control in the middle of the toolbar, like a view mode; Windows: a selector in the Sign page's title row;
  GNOME: a linked pair at the start of the header bar, icons only on narrow windows; the card area below
  shows only the card). Without a phone: one button,
  "Connect a phone…", which shows the QR code and three steps, then six large digits to type on the phone. With a phone: the card it signs with and one
  status line ("Open eSemnBun on ‹phone›" → "‹phone› is connected" → "Confirm on your phone" → "Hold the
  card to the phone" → "Signing…"). No PIN field.
* **Phone**: the Camera opens the app on "Connect this phone to ‹computer›?", then six boxes for the
  computer's digits (sent when the last one is typed). Afterwards the phone only has to be open: a request appears as a sheet (computer, documents, holder; Refuse / Sign), then the PIN
  sheet or the biometric prompt, then the usual card step.
  * **Android**: Settings › "Sign on a computer" › "Connect a computer" scans the code inside the app (the
    camera is asked for there, after the screen says why); a code opened from the phone's own Camera app
    arrives the same way. A request is one sheet: the computer (and the site it relays), the documents,
    the holder and the PIN field, with the saved PIN behind the biometric prompt when there is one.
    Bluetooth ("Nearby devices" on Android 12 and later) is asked for when the owner confirms the first
    computer, after the sheet says what it is used for. Nothing is advertised before a computer is paired
    or while the app is off screen.
* Either device forgets the other from its settings. Forgetting the last peer also discards the
  device's long-term key.

## 8. Ports and what version 1 leaves out

| Role | Platform | Code | Bluetooth |
|---|---|---|---|
| Computer | macOS | Swift core + `apple/Apps/macOS/PhoneSigner` | CoreBluetooth central |
| Computer | Windows | C# port `MoldSign.Core/PhoneSigner` (PS-10) | WinRT `BluetoothLEAdvertisementWatcher` + GATT |
| Computer | Linux (GNOME) | Swift core, OpenSSL backend (PS-12) | BlueZ over the system D-Bus for discovery, the app's own attribute-protocol socket for the link |
| Phone | iOS | Swift core + `apple/Apps/Shared/Services/PhoneSigner` | CoreBluetooth peripheral |
| Phone | Android | Kotlin port `md.moldsign.core.phonesigner` + `md.moldsign.app.phonesigner` (PS-09) | `BluetoothGattServer` + LE advertiser |

`spec/vectors/phone-signer.json` (handshakes with fixed keys, channel records, messages) and
`spec/vectors/qr-code.json` are written by the Swift reference and checked by the Swift, C# and Kotlin
suites (Kotlin: `phone-signer.json`; a phone draws no QR code); a
port is not a port until it reproduces them (PS-11). The computer-side rules of §5 and §6 are the same in
all three apps and are unit-tested against a fake Bluetooth side in each (`PhoneSignerComputerControllerTests`
in the core for macOS and Linux, `PhoneSignerComputerTests` for Windows). The phone-side rules of §5 run
on Android against a computer that follows the contract over an in-memory link and a simulated card
(`PhoneSignerPhoneSessionTest` in the core, `md.moldsign.app.phonesigner` in the app).

The browser-bridge rules of §5 are tested against the real bridge in each language: `BridgeEndToEndTests`
(the listing, both digests, PDF, batches, refusals) and `PhoneSignerTests` (a page's request through an
in-memory phone session) in the Swift core for macOS and Linux, `BridgeHostTests` and
`PhoneSignerSessionTests` for Windows.

Not covered: file decryption, the CLI, Android as the computer.

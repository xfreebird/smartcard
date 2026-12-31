# 18. Integration guide: how the pieces talk to each other

This guide is for a developer who is new to the project. It explains every connection eSemnBun makes: to a card,
a token, a phone, a browser, an agent and the trust services. Each connection has a sequence diagram and points to
the code. Byte-level details stay in the documents linked from each part.

The diagrams follow the code as of December 2026. Where the Swift, Kotlin and C# cores behave differently, the text says so.
"Tested on a real device" and "simulated" are stated separately. If this guide and the code disagree, the code is right:
please correct the guide in the same change.

## Read in this order

| Part | Question it answers |
|---|---|
| This page | What are the pieces, what crosses each boundary, how does a signature come about? |
| [Device connections](integration/device-connections.md) | How do we talk to an eID, an ePass2003, a SafeNet or a CryptoMate64 token? |
| [PIN change](integration/pin-change.md) | How is a PIN changed, and where is that deliberately not offered? |
| [Phone as the card of a computer](integration/phone-as-card.md) | How do pairing and signing over Bluetooth work? |
| [Browser integration](integration/browser.md) | How does a portal reach the card, and how does MPass login work? |
| [Documents and trust services](integration/documents-and-trust.md) | How are PAdES and XAdES files built, timestamped and checked? |
| [Other entry points](integration/entry-points.md) | What can the CLI, agents, Shortcuts, file menus and the Linux service do? |
| [Safety rules, failures and tests](integration/rules-and-tests.md) | What must never change, how do failures look, how to test without hardware, where is the code? |

Setup and build commands are in [developer onboarding](13-developer-onboarding.md). The contracts between layers are in
[architecture](09-architecture.md).

## The pieces

There is no shared binary core. Three cores implement the same contracts and are held together by the files in
[`spec/`](../spec):

| Core | Code | Used by |
|---|---|---|
| Swift | [`swift/MoldSignKit`](../swift/MoldSignKit) | macOS app, iOS app, GNOME app, CLI on macOS and Linux |
| Kotlin | [`android/core`](../android/core), [`android/transport-usb`](../android/transport-usb) | Android app |
| C# | [`windows/src/MoldSign.Core`](../windows/src/MoldSign.Core), [`MoldSign.Desktop`](../windows/src/MoldSign.Desktop) | Windows 10 and 11 app and CLI. The [Windows 7 to 8.1 app and CLI](../windows/legacy/README.md) compile most of the same card and format code and have their own transport, bridge and service |

`MoldSign` is the codename in code. The product is eSemnBun.

```mermaid
flowchart LR
    subgraph callers[Who asks]
        user[Person in the app]
        cli[esemnbun CLI]
        portal[Portal page in a browser]
        agent[Local agent, MCP]
        client[Authorized local client, Linux only]
    end
    subgraph app[One process: app or CLI]
        approval[Approval and PIN]
        bridge[Browser bridge<br/>18480 and 18443]
        mcp[MCP listener<br/>18481, desktop apps]
        service[SigningService<br/>card lock, document builders]
        driver[Card drivers]
    end
    subgraph devices[Private key]
        eid[eID card]
        token[USB token]
        phone[Paired phone]
    end
    trust[Timestamp, OCSP and CRL servers]
    user --> service
    cli --> service
    portal --> bridge --> service
    client --> bridge
    agent --> mcp --> service
    service <--> approval
    service --> driver
    driver -->|PC/SC, CCID, CryptoTokenKit, NFC| eid
    driver -->|USB| token
    service -->|Bluetooth LE| phone
    service -->|plain HTTP| trust
```

### Which process talks to which

| Boundary | What crosses it | What never crosses it |
|---|---|---|
| App to card or token | APDUs. eID and ePass2003 commands travel in secure messaging. The digest to sign, not the document | The private key never leaves the card |
| App to SafeNet IDPrime over USB | APDUs, including the PIN in clear, as the token's own protocol requires. Local USB readers only | |
| Page to bridge | Document bytes (base64), chosen certificate, format. Back: certificates and the signed file | Local file paths from a page. For tokens, NFC and phone cards a PIN typed on the page is never used |
| Computer to phone | Document **names**, the site, a DigestInfo. Back: signature and certificate, over an encrypted channel | The document, the PIN |
| Agent to MCP | File names in one chosen folder. Back: job state, hashes, verification results | PIN, certificate choice, approval |
| App to timestamp server | SHA-256 of the signature value | The document and its digest |
| App to OCSP and CRL servers | Certificate identifiers (XAdES-C only) | The document |
| App to app settings | Preferences, public certificates | PINs. Those go to the platform's protected store, only if the person asks |

## What works where

A dash means the code does not offer it.

| | macOS | iOS | Android | Windows 10+ | Windows 7 to 8.1 | Linux (GNOME) | CLI |
|---|---|---|---|---|---|---|---|
| eID in a reader | PC/SC | CryptoTokenKit | USB CCID driver in the app | WinSCard | WinSCard | pcsc-lite | yes |
| eID over NFC | - | Core NFC | IsoDep | - | - | - | - |
| ePass2003 | native | native | native | native | native | native | yes |
| SafeNet IDPrime | native | native | native | native | native | native | yes |
| Installed SafeNet or ACS client | optional, not in the Mac App Store build | - | - | optional | optional | optional, not in Flatpak or Snap | yes, explicit flags |
| Phone as the card | asks | answers | answers | asks | asks | asks | - |
| Browser bridge | yes | inside the app's browser | yes | yes | yes | yes | macOS and Linux |
| Built-in browser | yes | yes | yes | yes | - | yes | - |
| MCP for agents | yes | - | - | yes | yes | yes | - |
| Unattended service | - | - | - | - | - | - | Linux |
| eID PIN change | reader | reader | reader | reader | reader | reader | reader |
| Token PIN change | ePass2003 AES, md940 user PIN | same | same | same | same | same | same |
| PAdES-T, XAdES-BES/T/C, offline check | yes | yes | yes | yes | yes | yes | yes |

"Native" means our own driver sends the APDUs and needs no vendor library. It is on by default and can be turned off.
What has been tried on real devices is listed per connection in [device connections](integration/device-connections.md).

## The common signing pipeline

Every entry point ends in the same pipeline. Only the source of the approval and the PIN and the transport change.

```mermaid
sequenceDiagram
    autonumber
    actor P as Person
    participant A as App or CLI
    participant S as SigningService
    participant C as Card or token
    participant T as Timestamp server
    P->>A: Choose document, format and card
    A->>S: Sign with this certificate
    Note over S: Take the process-wide card lock
    S->>C: Read the certificate from the live device
    C-->>S: Certificate
    S->>S: Compare with the chosen certificate
    Note over S: A different certificate ends here, no PIN sent
    S->>S: Build the document around the certificate and hash it
    S->>A: Ask for approval and PIN
    A->>P: Show requester, documents and holder
    P-->>A: Approve and enter the PIN, or unlock a saved one
    S->>C: Check the device again, send the PIN once
    S->>C: Sign the DigestInfo
    C-->>S: RSA signature
    S->>S: For tokens and phones, verify it against the certificate
    S->>T: SHA-256 of the signature value
    T-->>S: Timestamp token
    S->>S: Insert the signature and the timestamp
    S-->>A: New file, the original is untouched
    A-->>P: Result
```

Points that are easy to miss:

- **What is hashed.** The card signs a DigestInfo: for PAdES the SHA-256 of the CMS signed attributes, for XAdES the digest of
  the canonical `SignedInfo`. The document's own digest is inside that structure.
- **When the PIN is asked.** The Sign screens of the apps collect the PIN before the card session, once for the documents of a
  batch. The drivers ask lazily, inside the signing callback, so that a document that cannot be prepared never costs a PIN
  attempt. NFC always collects the PIN first, because the card must not be held during typing.
- **Where the certificate is bound.** The certificate is compared with the chosen one after it is read from the live device and
  again before the PIN command. Tokens need the exact DER or its SHA-256. The eID also accepts SHA-1 as an old identifier.
- **When the card is released.** Tokens are logged out and powered off right after the signature, before the timestamp request.
  An NFC card can be taken away after the last signature. An eID in a reader stays connected until the operation ends.
- **The output.** `<name>-semnat.<ext>` next to the original, with a number if that name exists. A bridge or MCP request has its
  own rules, described in their parts.

The code for this is `SigningService` and `SigningCredential` in Swift, `CardSigningService` in Kotlin and `SigningService` in C#.
The [code map](integration/rules-and-tests.md#where-is-it-in-the-code) lists the files.

### Which driver answers

The answer to reset (ATR) chooses the route before any other command:

```mermaid
flowchart TD
    start[Device connected] --> atr{ATR known as a token?}
    atr -->|no| eid[eID driver: mutual authentication]
    atr -->|ePass2003, supported model| ep[ePass2003 driver]
    atr -->|IDPrime 930, 930 Plus or 940| idp[IDPrime driver]
    atr -->|known token, no usable driver| stop[Stop with a clear message]
    stop -.->|only if the person enabled it| client[Installed vendor client, desktop]
```

A recognized token is never tried as an eID. That would send authentication commands to a device that does not
understand them. NFC gives no such ATR, so the NFC path accepts only a card that answers as the eID.
The patterns are in [`spec/tokens/token-families.json`](../spec/tokens/token-families.json).

# Browser integration

Part of the [integration guide](../18-integration-guide.md). Portals such as msign.gov.md call a local service that the vendor's MoldSign suite normally provides.
Our apps provide the same service. The endpoint details are in [the server replica](../04-server-replica.md).

## The local service

| | |
|---|---|
| HTTP | `127.0.0.1:18480` |
| HTTPS | `https://localhost.cts.md:18443`, the address portals use |
| Listens on | 127.0.0.1 only |
| TLS identity | The vendor's published certificate for `localhost.cts.md`. Not in this repository, see [onboarding](../13-developer-onboarding.md) |
| Conflicts | The vendor suite and a second bridge use the same ports |

Public DNS answers `localhost.cts.md` with 127.0.0.1. Some routers drop such answers (DNS rebind protection). Then the bridge runs and pages still find no card.
`BridgeNameCheck` detects this and the app explains what to change. The built-in browsers avoid the question:

| App | How its browser finds the bridge |
|---|---|
| macOS, iOS, Android | A small loopback proxy for this one host, `BridgeNameRelay` |
| Windows 10+ | A WebView2 rule that maps the name to 127.0.0.1 |
| GNOME | Only on such a network: all HTTPS of the built-in browser goes through a loopback tunnel, `BridgeNameTunnel` |

The relay and the tunnel pass encrypted bytes. TLS ends at the bridge.

## Who may call

Every request passes these checks before anything else happens:

```mermaid
flowchart TD
    request[Request on 127.0.0.1] --> host{Host names this listener?<br/>Swift and Windows 7}
    host -->|no| deny[403]
    host -->|yes| origin{Origin on the allow-list?}
    origin -->|yes| cors[Answer with CORS for this origin]
    origin -->|no| deny
    origin -->|no Origin at all| native{Native client access enabled<br/>and an allowed route?}
    native -->|yes| approve[Approval in the app for every file operation]
    native -->|no| deny
```

The list is [`spec/bridge/allowed-origins.properties`](../../spec/bridge/allowed-origins.properties). An `Origin` header is a statement by the caller: a local
program can send any value. So the list limits websites and the **approval in the app** protects the card.

A preflight also gets `Access-Control-Allow-Private-Network: true`. Chrome 142 and later ask the person for "Local network access". If refused, the portal
lists no cards.

## Listing and signing

```mermaid
sequenceDiagram
    autonumber
    actor P as Person
    participant W as Portal page
    participant B as Bridge
    participant A as App
    participant C as Card
    W->>B: OPTIONS, then GET /certificates
    B-->>W: Certificates of the connected devices
    P->>W: Choose a certificate
    W->>B: POST /sign/data: document, format, certificate
    B-->>W: 201, empty body, absolute Location, sessionId
    W->>B: GET Location
    Note over W,B: The request stays open, no redirect, no early answer
    B->>A: Origin, document, format, certificate
    A->>P: Approve this request?
    P-->>A: Approve, PIN or saved PIN
    A->>C: Compare the certificate, PIN once, sign
    C-->>A: Signature
    A-->>B: Signed document
    B-->>W: 200 with base64File
    Note over W,B: On failure 400 with an error header
```

The bridge queues the work when the POST arrives. The GET only waits for the result.

The poll is a **long-poll**. The portal sends one GET per document. Never answer "not ready" with a redirect: browsers stop after 20 redirects, and
that broke signing in an early release. `Location` must be absolute, because the portal would resolve a relative one against its own site.

`POST /sign/data` signs PDF content as PAdES with SHA-256. XML and text become XAdES with the digest the page asks for.

## Batches

A portal can sign several documents with one PIN. It names the first session in the later requests.

```mermaid
sequenceDiagram
    autonumber
    participant W as Portal page
    participant B as Bridge
    participant A as App
    W->>B: POST document 1
    B-->>W: 201, session A
    W->>B: GET result A with keep_pin_session=1
    B->>A: Approval and PIN
    B-->>W: Signed document 1
    Note over B: Keep the approval in memory for this origin and card
    W->>B: POST document 2 with use_pin_session=A
    Note over B: Same origin, same certificate, not expired?
    B-->>W: 201, session B
    W->>B: GET result B
    B-->>W: Signed document 2, no new question
    Note over B: Without keep_pin_session the approval ends
```

This is for the eID. A USB token always needs approval in the app for each request.

The cores differ here:

| | Swift (macOS, iOS, GNOME, CLI) | Android | Windows 10+ |
|---|---|---|---|
| Batch lifetime | 5 minutes from the first approval | 5 minutes after the last use | 5 minutes after the last use |
| "Trust this site" for 10 minutes | Apple and GNOME apps, exact origin and card. A batch cannot extend it | - | - |
| PIN typed on the page | eID in a reader: used after approval | Ignored | Ignored |
| `Location` | Always the HTTPS name | HTTPS with the host of the request | Scheme and port of the request, never the caller's host |
| Poll without a result | Stays open | 400 after 10 minutes | 408 after 10 minutes |

The Windows 7 to 8.1 app has its own bridge (`LegacyBridgeHost`) with the same routes and its own limits. A PIN saved in the app stays a separate matter in all of them:
"Trust this site" skips the question, not the PIN rules.

With a **phone** chosen, the bridge lists only the phone's card, see [phone as the card](phone-as-card.md). With **NFC** chosen on a phone, the
app's browser lists the remembered public certificate. Each request then asks for the PIN first and opens a fresh NFC session that compares the certificate.

## Built-in browsers

The macOS, iOS, Android, Windows 10+ and GNOME apps contain a browser. On phones it is needed: iOS suspends the app behind another
browser. It is an ordinary web view plus the name route above. Leave the pages alone: extra scripts or a changed user agent break Cloudflare's human check on some portals.

## MPass login

MPass is the state's sign-in service. With "electronic signature" it asks the bridge to sign a short text as XAdES-T with SHA-1. The signature is the login.

```mermaid
sequenceDiagram
    autonumber
    actor P as Person
    participant W as MPass page
    participant B as Bridge
    participant A as App
    participant C as Card or token
    Note over W: On a phone, the app loads the list of methods<br/>once more as a desktop page
    P->>W: Choose electronic signature
    W->>B: GET /certificates
    B-->>W: Certificates
    W->>B: POST /sign/data: Text, XAdES-T, Embedded, SHA-1
    break SafeNet, but not exactly the MPass login
        B-->>W: Refused, no PIN sent
    end
    alt eID or ePass2003
        B->>A: Ordinary approval and PIN
        A->>C: Sign
    else SafeNet IDPrime 940, user PIN
        B->>A: Approval that names the MPass login
        A->>C: Native driver signs the SHA-1 digest once
    end
    C-->>A: Signature
    A->>A: Verify it for tokens
    B-->>W: XML signature
    W-->>P: Signed in
```

**Exactly the MPass login** means: origin `https://mpass.gov.md`, one text, XAdES-T, embedded, SHA-1, certificate named, no batch and no PIN from the page.
General SHA-1 signing with a SafeNet token stays refused.

MPass leaves the card methods out for a phone's browser. So the phone apps request only that one list again as a desktop page (`DesktopLoginPolicy` on Android,
`MobilePortalLoginPolicy` on iOS). After it the web view is itself again.

**The SafeNet provider path.** The native SHA-1 path is the default. On a desktop, a host can prefer the installed SafeNet client (`prefersInstalledIDPrimeMPass`, `PrefersInstalledIDPrimeMPass`).
The app then reads the token itself first, checks that the library shows the same reader, serial, certificate and key, and lets the library log in and sign once. A missing library stops the request. It
never becomes a second try after a PIN was sent.

**State of testing.** The ePass2003 login passed on a real token on macOS, and the owner confirmed it on Android, iPhone and Windows 7. On Windows 10+ and Linux it is simulated. The owner confirmed the SafeNet login on real devices on 30 December 2026. Which computers and phones were used was not recorded.

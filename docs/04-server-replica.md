# 04 — MoldSign Server Protocol Replica

The [Swift bridge](../swift/MoldSignKit/Sources/MoldSignKit/Bridge/Server.swift) implements the MoldSign
protocol used by the msign.gov.md "Sign with MoldSign / IdCard" flows. The access and approval rules
below apply to Swift hosts. The vendor Java server, Windows and Android have separate implementations.

## Which local server?

The browser bridge handles portal requests. On macOS and Linux the reader-only CLI can host it with `esemnbun server`. The Windows CLI has no server command. Running a CLI bridge and the desktop bridge on the same ports causes a listener conflict.

For automated signing on Linux, run the [unattended user service](../linux/README.md#unattended-signing-for-local-clients) on its own ports. It accepts only explicitly authorized local clients. Each request and result poll needs the client's bearer token. The service rejects browser requests, caller PINs, file paths and batch reuse. It checks the configured card before PIN verification and suspends signing after a failed preparation until an operator restarts it.

For agent requests, use [desktop MCP](../spec/mcp.md) in the macOS, Windows or Linux app. It uses its own folder permission, bearer tokens and Streamable HTTP endpoint at `http://127.0.0.1:18481/mcp`. Neither the browser bridge setting nor the legacy desktop-client option enables MCP.

## Transport

- Binds **http://127.0.0.1:18480** (plain, like vendor) and
  **https://localhost.cts.md:18443** (TLS), the latter being what the portal's
  `GET /api/direct/GetInstrumentConfig` returns as `moldSignDesktopServerUrlPrefix`.
- Public DNS maps `localhost.cts.md` to 127.0.0.1. The TLS identity is the vendor's
  publicly issued Certum DV certificate. The Apple listener also sends the issuing intermediate so clients can build the chain with a fresh trust cache.
- The bridge accepts one `Content-Length` framed request per connection (`Connection: close`).
  Apple uses `NWListener` and Linux uses POSIX sockets. A separate queue handles card operations.

## Request origin and CORS

Every Swift listener requires exactly one `Host` header. Use `127.0.0.1`, `localhost` or
`localhost.cts.md` with the listener's explicit port, for example `localhost.cts.md:18443`.
The same check applies to preflights, native requests and result polls.

Browser requests need one `Origin` matching the [vendor list](../spec/bridge/allowed-origins.properties)
with the v0.2.21 rules. This includes HTTP and intranet sites such as `http://bic.infodebit.md`
and `http://dms` without additional configuration. The wildcard `*.gov.md` includes both HTTP and
HTTPS, while `https://*.maib.md` requires HTTPS. A disallowed origin or invalid listener host
receives `403` without CORS headers. The desktop header cannot override these checks.

Prefer HTTPS where available. A page loaded over HTTP can be modified in transit. A local program
can also send an Origin header, so the allow-list alone cannot authenticate local clients.

The bridge echoes the approved origin. Its CORS allow and expose lists include `Origin`,
`x-requested-with`, `content-type`, `accept`, `error` and `Location`. An approved `OPTIONS` request returns `200` with
`Access-Control-Allow-Methods: GET, POST, OPTIONS`.

## Endpoint inventory

| Swift browser route | Request and response |
|---|---|
| `GET /certificates[?private_only=true]` | Returns `{"certificateModel":[CertificateModel…]}`. |
| `POST /sign/data` | Send the document bytes as base64 in JSON. The response is `201` with an absolute `Location`, a `sessionId` header and an empty body. |
| `GET /sign/data/PKCS11/{sessionId}/{type}[?keep_pin_session=1]` | The long-poll returns `200 {"base64File": "…"}` or `400` with an `error` header. |

Browser requests cannot name local files. Swift denies the vendor verification routes
`/sign/file/verify`, `/verify/pdf` and `/sign/pdf/verify` to both browser and desktop clients.
Use the app's Verify screen or `esemnbun verify` for a local file.

### Optional legacy desktop client

Native desktop access is off by default. GNOME and the directly distributed macOS app can enable it.
The host must enable `allowsLegacyDesktopClient` and `allowsFileSystemRoutes` and supply `authorize`.
The Mac App Store build, iOS and the CLI leave this access disabled. Native requests must omit
`Origin` and every `Sec-Fetch-*` header. The only supported native routes are `GET /hello`,
`GET /certificates?private_only=true` with `moldSign: DesktopSuiteClient`, `POST /certificates/refresh`,
the following two signing operations and their result polls. The chooser header is public. Enabling
this option lets other local software list signing certificates. It never authorizes a signature.
The native client cannot call `/sign/data`.

| Native signing route | Inputs | Result from the returned `Location` |
|---|---|---|
| `POST /sign/pdf` | One `.pdf` in `originalFile` and optional `signedFile` | JSON `path` for a new `.pdf` file |
| `POST /sign/file` | `filesToSign` and optional `destinationFile` | JSON or XML `fileLocation` for a new `.xml` or `.xades` file |

The desktop app shows every absolute input path and the destination for approval before opening the
files. Each signing operation needs fresh approval on the computer, including when a paired phone
holds the card. The bridge ignores caller-supplied PINs and batch parameters on these routes.

Use regular files totaling at most **64 MiB** per request. The output must be a new file in the
first input's directory. The bridge refuses links and existing destinations. If the client omits
the output path, the PDF name ends in `-signed.pdf` and the XAdES name appends `.xades` to the
first input name. Choose a different name if the destination already exists.

## Required wire habits (bugs we hit)

1. **`Location` must be ABSOLUTE** (`https://localhost.cts.md:18443/sign/data/PKCS11/{id}/Any`
   for HTTPS). Swift uses `localhost.cts.md` with the listener's scheme and port. Axios resolves
   relative locations against the portal, which sends the poll to the wrong server.
2. **Long-poll, never 303** (corrected 2026-10-25). The vendor's `GET` handler calls
   `Scheduler.getResult` → `Future.get()`, which blocks until the worker finishes; no vendor class emits 303.
   The portal issues **one** GET per document and fails with "Failed to obtain signature location." if it
   errors. A 0.5 s/303 loop breaks once consent + PIN take > ~10 s, because browsers follow at most 20
   redirects (that regression shipped in 0.1.0). Earlier notes claiming "303 until ready" described our first
   replica, which in practice also long-polled by accident: the poll queued behind the work on one serial queue.
   Failures are `400` with header `error: <message>` (exposed via CORS), like the vendor.
3. The vendor's `re/decompiled/TransferObjects-2.0` defines these wire models. The Swift routes
   above support a subset of them.
   - `SignDataInputModel`: `data`(b64), `contentType`("Pdf"), `algorithm`("SHA-256"),
     `signFormat`("PAdES-T", "XAdES-T"…), `signatureType`("Embedded"/"Detached"),
     `certificate{…}`, `signatureReference`, `requester` (no PIN field).
   - `SignFileInputModel`: `filesToSign[]`, `signatureFile`, `destinationFile`,
     `signatureReference`, `certificate`, `signFormat`, `signAlgorithm`, `pin`, `type`,
     `eachFileSeparately`, `requester`. Formats: `XAdES-BES|XAdES-T|XAdES-C|PAdES|PAdES-T`,
     types `Embedded|Detached`, algos `SHA-1|SHA-256`.
   - `CertificateModel`: `certificateId`(SHA-1(certDER)), `label`, `providerId`
     (`libbit4xpki.dylib-0`), `policy`, `certificateName`, `subjectDN`, `issuerDN`,
     `authority`, `trusted`, `verified`, `privateKeyPresent`, `certificateBase64`.
   - Response models: `SignDataResponseModel{base64File}`, `SignPdfResponseModel{path}`,
     verify models `{valid}`.
   - **Jersey list serialization**: list fields repeat the TAG per item
     (`<filesToSign><filesToSign>/a</filesToSign></filesToSign>`). Parse leaf pairs only;
     outer-first matching consumes the inner open tag (real bug).
4. `certificate` inside a request may legitimately be empty —
   `Data(base64Encoded: "")` returns EMPTY-not-nil Data and crashes the cert parser:
   guard `!b64.isEmpty` before decoding (crashed the whole server once).

## Approval and PIN entry

Apple and GNOME ask for approval for a new website and card. Choosing **Trust this site for
10 minutes** skips the consent sheet for subsequent requests from that exact origin and certificate.
The permission is held in memory. Reuse never extends it. Card changes and bridge shutdown clear it.

The saved-PIN flow is the same as in v0.2.21. Apple still authenticates the device owner when
reading the saved PIN. With an unlocked GNOME keyring, a trusted site can sign without another
prompt. Without a saved or page-supplied PIN the host still asks for one. Trust does not save
the PIN. The paired phone handles its own web approvals. Native desktop files require separate
approval on the computer for each operation.

The [Swift CLI](../spec/cli.md#browser-bridge-on-macos-and-linux) accepts a page PIN, then
`MSIGN_PIN`, then a macOS password dialog unless silent. The CLI has no separate approval step.
Use the authenticated Linux service for client-specific authorization.

## Browser frontend map (chunk-4385ef64 on msign.gov.md)

- `/sign/moldsign/:id` and `/sign/idcard/:id` routes share the local-server flow (re-read 2026-10-25 from
  `chunk-4385ef64.29411252.js`):
  1. `GetInstrumentConfig` → `moldSignDesktopServerUrlPrefix`; `GET {prefix}/certificates?private_only=true`.
  2. `MoldNationalSign/Signing?id=…` → `contentIDs` + content type. Defaults
     `p = {algorithm:"SHA-1", certificate:null, signatureType:"Embedded", signFormat:"XAdES-T"}`.
     PDF content → `p.contentType="Pdf", p.signFormat="PAdES-T"`, `data` = the PDF (`MoldNationalSign/GetContent`).
     Otherwise `p.contentType = "Text"` (hash content) or `"Xml"`, `data` = `contentHash` → **enveloping XAdES-T**.
  3. `POST {prefix}/sign/data[?use_pin_session=<first sessionId>]` → `201` + `Location`. **The body must be empty** (vendor `Response.created(uri)`): mpass login uses
     `$.post({dataType:'json'})` and polls only from `.fail`; a JSON body lands in `.done` and the page hangs on
     "Introduceți PIN-ul semnăturii".
  4. **One** `GET` on `Location` (+ `?keep_pin_session=1` for the first of several documents) → `base64File`.
  5. `POST MoldNationalSign/Signature?id=…` with `base64File` → expects `"Signature received"`, then the next document.
- In the Swift browser bridge, the first successful signature can start a web batch only if its result poll
  explicitly requests `keep_pin_session=1`. Later `POST /sign/data?use_pin_session=<first sessionId>`
  requests can reuse that approval for the same origin and card until **five minutes from the
  original approval**. A later ID works only after its own successful retention poll. All IDs
  share the original deadline. A batch started under site trust expires with that trust if sooner. There is no document-count cap. The bridge keeps state in memory and
  clears it on `stop()`. A reader still verifies the PIN for every document.
- `algorithm` (portal default `"SHA-1"`) is honoured for **XAdES** (R-11), like the vendor
  (`SignFileInputModel.signAlgorithm = SignDataInputModel.algorithm`): `rsa-sha1` + SHA-1 reference,
  SignedProperties and certificate digests, and a SHA-1 DigestInfo to the card. PAdES stays SHA-256; the live portal
  accepted SHA-256 PAdES with macOS 0.1.1. Valid legacy SHA-1 XML signatures are reported as unconfirmed during offline verification.
- Verify flow: `POST /api/direct/verify` with multipart `VerifyContent` + reCAPTCHA —
  portal-side; the LOCAL replica is not involved in portal verification.

## Extending the replica

Vendor adds a route? Decompile the updated `ClientCardServer-2.0.jar`
(`re/cfr-0.152.jar`), read `server/services/*.java` for `@Path`/`@POST/@GET`, mirror the
URI-building `replacePath(...).path(sessionId)` calls — they dictate the Location shapes.


## Several cards, identity guard, names (2026-10-25)

* `/certificates` lists **every** inserted card (vendor `GlobalCertificateProvider`), with decoded names, built
  with `JSONSerialization`. Root cause of "no available signatures" with a second card: the old string-built
  JSON left the `label` unescaped, so `"M\C3\AEndru…"` contained `\C`, an invalid JSON escape the portal couldn't
  parse. (The portal shows that message for an empty list *or* an unparsable body.)
* Sign requests carry the portal's chosen `certificate`. `BridgeRequest.certificateSHA1/certificateHolder` go to
  the consent hook, and the server signs with the reader that holds that card.
* Before VERIFY the server compares the card's certificate with the card the PIN is for (the host's
  `.allow(pin:, certificateSHA1:)`, the request's certificate, or the batch PIN session's card) → `cardChanged`.

## Hardening and embedding (2026-10, F-07 / SEC-01…03)

The replica is now an embeddable component (`MoldSignServer`: `start()` / `stop()` / `run()`), hosted by the
macOS menu-bar app, the iOS app (foreground only), the GNOME app and the macOS/Linux `esemnbun server` CLI. Behavior changes vs. the
first replica:

| Change | Why |
|---|---|
| `BridgeOriginPolicy` and `BridgeRequestSource` check the origin, listener address and port | Browser origins follow the vendor patterns. Native access requires explicit opt-in. |
| **Bound to 127.0.0.1** via `requiredLocalEndpoint` | `NWListener(on:)` listened on all interfaces → LAN-reachable |
| Preflight answers `Access-Control-Allow-Private-Network: true` | Chrome/Edge Private Network / Local Network Access |
| Card work on its own queue; result polls are **long-polls** answered when the session finishes; failures → `400` + `error` header | Matches the vendor (`Future.get()`); consent + PIN may take long. (0.1.0 used 0.5 s/303 and broke browser signing) |
| `authorize` and `onEvent` for hosts | The host handles consent and observes request results. |
| `onListenerError` reports `EADDRINUSE` | The vendor Java server holds 18480/18443 while it runs (MAC-08) |
| HTTP requests capped at 64 MiB | The cap includes base64 and protocol overhead. |

The vendor answers denied origins with `401` + header `error: Web site not authorized` (and still echoes CORS);
ours returns `403` without CORS, so a disallowed page cannot even read the refusal.

## The card on a paired phone (2026-12, PS-08)

In desktop apps with "Phone" chosen on the Sign screen, the bridge signs with the card at the phone
(contract: [`spec/phone-signer.md`](../spec/phone-signer.md) §5 "Browser bridge"). One hook per language carries it:
`MoldSignServer.remoteCard` in the Swift core (macOS, GNOME) and `BridgeHost.RemoteCard` in the Windows host.
It answers nil (the readers sign), a remote card (its certificate and "sign this DigestInfo for this request
and batch"), or throws while the phone is chosen but cannot be asked.

* `/certificates` lists the remote card and nothing else; with the phone away the list is empty. A reader's
  card never stands in for the owner's choice, and a request that names one is refused.
* For web `/sign/data` the phone presents the portal origin and asks for approval and PIN entry.
  The computer shows the PDF stamp preview first when enabled. Swift passes the original batch ID
  only under the bounded web batch rules above.
* For native `/sign/pdf` and `/sign/file`, Swift first asks the user to approve the paths on the
  computer. Each operation then goes to the phone separately. The PIN stays on the phone.
* The computer builds the document around the remote signature, uses the requested digest for XAdES
  and SHA-256 for PAdES, and fetches any timestamp. If the signature fails verification against the
  listed certificate, the request fails.
* Results are marked (`BridgeRequest.remoteCard`, `BridgeOutcome.Remote`): a wrong PIN typed on the phone must
  not delete a PIN saved on the computer for the same card.

## The bridge's name where the router drops it (2026-12)

Pages call the bridge as `https://localhost.cts.md:18443`. Public DNS answers that name with 127.0.0.1. A router
with **DNS Rebind Protection** (FRITZ!Box by default; also some DNS filters) drops answers that point to the
device itself, so the name does not resolve on that network: the bridge runs, and the page lists no card.
`dig localhost.cts.md` is empty there while `dig @1.1.1.1 localhost.cts.md` answers. The vendor's suite fails the
same way.

* **Built-in browsers do not ask the network.** Mac, iPhone and Android give the web view a proxy for that one
  host: `BridgeNameRelay`, a loopback listener that accepts `CONNECT localhost.cts.md:18443` and nothing else and
  joins the connection to 127.0.0.1. It passes bytes on unread, so TLS still ends at the bridge with the same
  certificate. Windows starts WebView2 with a resolver rule for the name. On Android the override applies only
  while the system has no proxy of its own.
* **Browsers outside the app do.** Each app asks the system resolver (`BridgeNameCheck`): all answers loopback is
  fine; no answer (or another address) while a control name (`msign.gov.md`) resolves is "blocked"; nothing
  resolving is "unknown" and shows nothing. Blocked shows a notice that names DNS Rebind Protection and lists what
  helps, the router first:

| Platform | Where the notice is | Changes offered |
|---|---|---|
| macOS | menu bar status, Settings → Browser connection | router exception for `localhost.cts.md`; `127.0.0.1 localhost.cts.md` in `/etc/hosts`; the app's Browser |
| Windows | tray status, Settings → Browser connection | router exception; the same line in `C:\Windows\System32\drivers\etc\hosts`; the app's Browser |
| Linux (GNOME) | banner in the window, Preferences | router exception; the line in `/etc/hosts` |
| Android | Browser screen with "External browser" chosen | Choose **In app** for eID login in either Android edition, including Huawei AppGallery. For an external browser, try a router exception or Private DNS in the phone’s settings (for example `dns.google`). |

The check runs when the bridge starts, when the network changes (the Browser screen coming forward on Android)
and on "Check again". iPhone has no browser outside the app that can reach the bridge, so it has no notice.

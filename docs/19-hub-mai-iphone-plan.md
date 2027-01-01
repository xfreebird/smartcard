# HUB MAI on iPhone — implementation matrix

**Target** — With a CEI in a reader or among the saved cards, open Browser → HUB MAI (no setting). Select USB or NFC and authenticate with the 2025 CEI. The same browser tab must show the signed-in account, stay signed in on reload and support logout. A TLS signature or redirect alone is an intermediate result.

MAI describes its desktop IDPlugManager workflow. eSemnBun can implement the client-certificate exchange directly on iPhone. The public endpoint requested a certificate during TLS 1.2 renegotiation. The [source review](18-romanian-cei.md#hub-mai-login) records the observed exchange and the independent card implementations. [HUB login](https://hub.mai.gov.ro/site/login) · [MAI instructions](https://hub.mai.gov.ro/site/about-cei)

## Work in order

The shared macOS and Linux Swift test uses a local socket pair with a short-lived test CA and a simulated CEI over contact and NFC.
The server receives the GET, requests the certificate during TLS 1.2 renegotiation and verifies the
signature before returning a fictional redirect. The trusted case sends one VERIFY and one INTERNAL
AUTHENTICATE. An untrusted server sends neither command to the card. The next checks are a physical iPhone and the authenticated WebKit handoff. The test uses its own CA and does not contact MAI.

Start with the shared TLS and browser path using a simulated USB card. Run NFC protocol research in parallel. Both transports should deliver the same verified result to the browser. Each row describes proposed work, including the evidence needed to close it.

| Order | Area | Current behavior | What changes | Acceptance |
| --- | --- | --- | --- | --- |
| 1 | TLS test environment | A local fixture exercises contact and PACE with production TLS callbacks. | Add a local HTTPS fixture with a test CA and synthetic P-384 client identity. Request the certificate **after** the GET, as HUB does. Exercise the production callback with a simulated card. Keep fixture endpoints and trust roots confined to tests. | **Without CEI.** The server verifies the transcript signature, receives the expected chain and returns a protected test page. A wrong host, untrusted chain, unexpected issuer or repeated challenge produces zero additional PIN attempts. |
| 2 | USB authentication | `SigningService` and `RomanianCEICard` read EF `CE81`, recheck the approved certificate and use the card PIN (four to twelve digits) and key `81`. | Connect the existing contact path to the TLS fixture. Verify the iOS OpenSSL external-key callback, certificate selection and DER encoding. Reject a changed reader or identity before VERIFY. | **Without CEI.** One VERIFY and one INTERNAL AUTHENTICATE per approval. A swapped card, malformed authentication PIN or failed server trust produces zero VERIFY commands. A lost reply ends the attempt. |
| 3 | Browser session | `RomanianHUB` accepts a direct 302/303 to the main host. The native connection discards cookies. | Each tab now cancels its five-minute attempt on navigation or dismissal. Preserve the existing HUB session. Test redirect-only and cookie-dependent returns separately. If the observed flow requires cookies, transfer only eligible cookies through the active WebKit store and await completion before loading the destination. | **Without CEI.** A test account survives reload. Same-named cookies on different hosts stay separate. Reject foreign destinations, ambiguous redirects, stale results and the unauthenticated help page. Logout clears the test session. |
| 4 | iPhone approval | The sheet shows the site, NFC or USB, the authentication certificate and the authentication PIN. | Check reader removal, cancellation, double taps, localization and backgrounding on device. | No PIN or session data in diagnostics. |
| 5 | NFC protocol evidence | A simulated PACE channel serves EF `CE81`, PIN reference `03` and key `81`. | Verify national authentication through NFC on a physical CEI. | The selected certificate matches before VERIFY. |
| 6 | NFC login | The first presentation identifies the authentication certificate. After review, the second verifies it again and signs the TLS challenge. | Check field loss, timeout and real card timing. | One protected VERIFY and one TLS signature per approval. A swapped card sends no PIN. |
| 7 | Live HUB return | The public request without a certificate redirects to CEI help. | With a consenting holder, record only response status, host, route shape, cookie names and attributes, and the signed-in outcome. Use those observations to select the minimum handoff from row 3. | **Real CEI and HUB account.** Verify USB first, then NFC independently. The account opens in the initiating tab, survives reload and logs out. Record iPhone, iOS, card generation and reader or adapter. |
| 8 | Regression and release | Recognition is automatic and experimental. | Exercise mixed saved cards, MD browser login, RO PDF signing and both HUB methods. Document the supported combinations separately. | **Without CEI.** Run the existing core and Apple suites plus the new fixtures. **Hardware.** Release each method only after its own successful HUB session. |

## Session decision

Public HTTP/1.1 requests to the [login page](https://hub.mai.gov.ro/site/login) and [authentication endpoint](https://cei-auth-hub.mai.gov.ro/site/autentificare-cei) each returned a `PHPSESSID` cookie without a Domain attribute. These are separate host-scoped cookies. The authentication endpoint returned its cookie even on the unauthenticated redirect. The successful response will determine whether a cookie needs to cross the native-to-WebKit boundary.

| Observed authenticated response | Implementation decision |
| --- | --- |
| Direct HTTPS return works with the existing browser session | Load it in the initiating tab. Preserve the main site's cookies. |
| The return requires a cookie | Match the issuing host, domain, path, expiry and security attributes. Transfer only the required cookie using [WebKit's cookie store](https://developer.apple.com/documentation/webkit/wkhttpcookiestore). Never widen its domain or overwrite a different host's session. |
| An intermediate page or additional request is required | Reproduce the documented step in the fixture first. Restrict the native exchange to the observed HTTPS endpoints and methods. Keep any interactive step visible to the user. |
| Help page, missing or ambiguous destination, expired attempt or failed verification | End the attempt with a specific message. Discard pending state. A new attempt requires fresh approval. |

## First deliverable without a Romanian card

Prove a complete synthetic sign-in on the iPhone simulator, from the native approval through TLS renegotiation to a protected page in WebKit. Use a test-only identity and a local service. Include a second case that fails if the two hosts' cookies are mixed. This establishes the app's behavior independently of the live card and gives the first physical session a precise set of remaining checks.

The official mobile reader demonstrates CAN and authentication PIN entry on iOS for identity reading. The NFC key operation for HUB still needs its own evidence. [Romanian identity authority FAQ](https://dgep.mai.gov.ro/category/intrebari-frecvente/)

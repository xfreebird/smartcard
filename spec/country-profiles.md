# Issuing-country and card-profile contract

Status: experimental. The [current implementation](../docs/18-romanian-cei.md) covers local USB signing on macOS, iOS, Windows WinUI and GNOME. Apple supports one baseline PDF per operation and an experimental USB login for HUB MAI. iPhone also offers NFC signing with CAN capture and manual entry. The [Apple parity matrix](../docs/20-romanian-cei-apple.md) tracks remaining work. Paired phone, saved RO PINs, XML and identity reading are planned. Hardware acceptance is pending.

## Country preference

Expose **Settings → Romanian eID support (experimental)** as an off-by-default, persisted feature toggle. While off, hide the country selector and use MD even if an older build stored RO. Enabling reveals **Card country** with **Moldova (MD)** and **Romania (RO)**, keeping the current MD choice until the user selects RO. Disabling returns to MD through the normal country-change transition before hiding the selector. Both controls are unavailable during an active card/signing operation; RO cannot be selected programmatically while disabled.

Use stable stored country values `MD` and `RO`, independently of application language. A missing preference migrates to `MD`, preserving existing installations. With the feature enabled, an unrecognized persisted value requires a valid choice before card operations; invalid explicit CLI values are errors. Do not infer country from Romanian language, a reader's name or a common IDEMIA AID.

Use the existing `AppPreferencesStore` and expose the choice in `MobileSettingsView` on iPhone and General Settings on Mac, separate from language and reader method. Windows uses `DesktopPreferences` and GNOME uses `AppSettings`. The preference contains no secrets. It selects the default eID profile and visible country-specific entry points; it cannot establish that the connected card belongs to that profile. A live credential must be bound to the selected profile and expected certificate before sending a PIN. An unsupported country/generation/transport fails before a PIN prompt or any MD authentication fallback.

Country selection is disabled while a card, signing, browser approval or phone-signing operation is in flight. The operation captures its profile once. On an idle change, clear transient card selection, cached capabilities and temporary website/batch authorizations, then rediscover through the new profile. Preserve saved cards, PIN records, pairing records, custom stamp choices and documents. A selected paired-phone identity that conflicts with the new country becomes unavailable for signing; changing country does not erase the pairing or silently switch it back.

Incomplete RO support can be shown with a clear availability explanation, but cannot expose enabled signing actions or collect credentials for an unimplemented path. A country switch cannot turn on installed middleware, enable an experimental token profile, grant an origin permission or authorize unattended signing.

## Card profiles and capabilities

Use a profile identifier separate from country, initially representing the established MD CosmoX flow and the candidate RO CEI generation issued from 2025. Earlier RO pilot cards need a different identifier and their own evidence. Keep existing USB token families independent of this preference.

A credential descriptor needs these concepts, with equivalent behavior in Swift, Kotlin and C#:

| Concept | Meaning |
| --- | --- |
| Issuing country and profile | The selected and verified card-generation contract; never just a display flag |
| Access medium | Contact, contactless or paired-phone access; `isLocalReader` alone is insufficient |
| Certificate and role | Exact certificate bytes and strong fingerprint, signing versus authentication key |
| Signature capabilities | Supported key/curve, digest, input representation and returned signature representation |
| Access requirements | CAN/PACE, signing PIN or authentication PIN, selected from operation and profile |
| Operations | Public certificate discovery, document signing, identity/eDATA, eMRTD, phone relay, PIN management, decryption; unavailable unless independently implemented |
| Availability | Planned, implemented with synthetic checks, or physically accepted for a named platform/transport |

Do not dispatch all eIDs to `CosmoXCard` and patch its constants from Settings. Introduce an explicit RO driver and session policy. Recognition must use bounded public profile evidence and certificate/key metadata; a shared AID alone cannot distinguish MD from RO. Country mismatch, ambiguous role and unsupported mechanism stop before authentication/PIN rather than trying other profiles.

## Credentials and identity binding

RO signing collects a six-digit ASCII signing PIN. RO national authentication/eDATA uses its separate four-digit ASCII PIN. RO contactless access additionally collects the six-digit CAN. CAN is not either PIN; a contact reader must not request CAN unless its actual access profile requires it. Keep all three values out of logs and diagnostic payloads.

For NFC, offer optional on-device OCR of the six-digit CAN with editable review and manual entry. Keep the PIN separate from camera capture. Collect inputs before presentation, establish PACE, read and compare the exact selected signing certificate, then permit one VERIFY. Binding after PACE is acceptable; binding after VERIFY is not. The ability to read the RO signing certificate before VERIFY remains a hardware gate. A different card must not receive a selected/saved card's PIN. No fallback to MD authentication, automatic CAN/PIN retries or repeated signing after a lost response.

Reader and NFC records for the same RO signing certificate may share an account once both access paths are accepted. Namespace new RO accounts by card profile, credential role and certificate identity. Preserve legacy MD account identifiers; do not relabel, copy or search them as RO accounts. Authentication and signing PINs cannot share a vault entry. CAN persistence is outside the first implementation; initially keep it only for the active operation. Save a PIN only after that exact role/certificate accepted it, under the existing device-owner authentication policy.

Saved identity data needs country/schema metadata and a verified holder-to-certificate link. MD `MDA`/IDNP rules and saved previews must not be reused as RO `ROU`/CNP proof. eMRTD/CSCA verification and signing-certificate trust are separate checks. Preserve protection and explicit approval for stored personal data and phone transfers.

## Document and trust behavior

The document layer receives a typed request identifying the signature algorithm, hash algorithm and input encoding. Keep legacy RSA DigestInfo and ECDSA prehashed input distinct. For the candidate RO profile, support SHA-384/P-384 only after validating the actual certificate and driver contract; reject different curves/algorithms until separately supported. The signature output also declares its representation: fixed-width ECDSA `r || s` needs conversion to CMS DER, while XMLDSig uses its specified fixed-width representation.

Choose the CMS/XAdES algorithm from the bound credential. Explicitly select signing chain, revocation and timestamp policy; do not append MDQSign/mdtrustca certificates to a RO signature. Use only anchors obtained and verified from the appropriate official source. A document-supplied root is not an anchor. Neither country selection nor successful signature math grants issuer trust, current revocation status, timestamp validity or qualified-signature status.

New RO document defaults use a neutral stamp/reason and do not infer a physical location. Preserve explicit user choices. Validation reads each signature's algorithms and issuer independently of Settings and supports mixed MD/RO documents after those validators are implemented. Keep whole-file ByteRange coverage, exact Contents exclusion and append-only counter-signing behavior.

## Entry points

For the first iPhone milestone, app signing and Share/Open With use the same profile/credential decision and return to the foreground app for NFC. Shortcuts may expose only the local capabilities actually implemented. Keep both NFC and reader choices available even when a USB reader is attached; selecting a country cannot choose a method silently. General system authentication and other platforms are deferred. Paired iPhone access on Mac requires explicit capability negotiation.

The Apple in-app browser in RO mode offers HUB MAI login on the official login and CEI help pages. This action requires a local USB reader, exact authentication certificate binding, explicit approval and the four-digit authentication PIN for a single attempt. The client validates the MAI chain and the server independently. Only a direct HTTPS redirect to hub.mai.gov.ro can return to WebKit. The PIN stays local and transient. NFC login and general website authentication need separate evidence. See [HUB MAI login](../docs/18-romanian-cei.md#hub-mai-login).

When those integrations are implemented later, apply the same decision to CLI, native browser approvals and desktop MCP. Proposed CLI selection is `--country MD|RO`; keep it out of published CLI help until implemented. Existing no-option CLI behavior remains MD. PINs and CAN must not be command-line values; define private input handling before adding RO CLI NFC.

MCP clients cannot change country, choose a method, supply CAN/PIN or approve a signature. Keep the existing contract and native review. Website signing uses a documented service protocol and existing origin restrictions; selecting RO does not make MoldSign endpoints a Romanian integration.

The phone owns its card country and credentials. A computer must select a compatible advertised identity and negotiate its signature capabilities before constructing a request. Add a versioned ECDSA/SHA-384 extension; preserve the exact existing RSA messages for older peers. An old peer or a mismatched capability fails before a phone approval or PIN prompt. Computer settings cannot reconfigure a paired phone or transfer its credentials.

PIN change, unblock and card decryption are unavailable for RO until each has its own protocol and acceptance. Existing MD reader-only PIN-change rules apply only to MD; none of their three-object changes may reach a RO card.

## Acceptance

Country/profile tests must cover migration from missing settings, invalid values, separate language, disabled switching during operations, stale asynchronous discovery after a switch, persistent-data preservation and no automatic middleware/origin permission. Credential tests cover country, profile, role, certificate and transport mismatch before PIN, role-separated vault entries and no MD fallback. Mixed-signature validation must give the same result under either selected country.

Test card failures and counters with simulators. Claim physical support only for the actual card generation, OS and reader/phone combinations exercised. Without a Romanian CEI, mark driver behavior and NFC pre-PIN certificate binding as unverified.

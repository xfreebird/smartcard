# USB-token web login: acceptance plan and current blockers

Date: 2026-12-29. **This records owner-run native Mac acceptance, the vendor comparison, and the
remaining source investigation and acceptance plan. Platform and profile limits are stated below.**

The current MPass **Semnătura electronică** browser path requests **SHA-1, enveloping XAdES-T**.
Native ePass2003 supports that operation in the three signing cores and has passed the owner-run
production login on Mac for COS `40 08 18`. The native IDPrime
implementation is currently SHA-256-only and rejects it. **The official vendor stack has now completed
the unchanged login with the exact MD 940 Fusion**, so this is a native interoperability gap; the
earlier portal-wide-blocker conclusion was incomplete. No algorithm fallback or request rewriting
is authorized by this report.

## Candidate integration and release gate

The release requires successful browser logins through eSemnBun for both tokens.
The owner deferred driver-free SafeNet MPass. Desktop clients may use a separately installed
compatible SafeNet Authentication Client (SAC). The release does not bundle SAC. SafeNet
document signing, ePass2003 and eID reader operations remain independent of this installation.

The macOS candidate has a separate MPass option, off by default and independent of experimental
Java-token support. The bridge requires the original HTTPS origin, a single nonempty Text
challenge, Embedded XAdES-T, SHA-1 and the exact locally discovered certificate. It rejects page
PIN fields, batch reuse, file operations and other origins for this provider. The native IDPrime
driver continues to require SHA-256.

Before asking for consent the app checks the local MD 940 profile, a single eligible user-role
identity, its reader and its certificate. It releases the reader and checks the installed
CryptoTokenKit IDPrime extension's slot, token, certificate, hardware key and advertised algorithm.
The app repeats these checks after fresh approval. Only the local XAdES writer supplies the
digest. There is one manual credential submission, no vault access, no remembered approval and
no automatic retry. The returned signature must verify before timestamping.

On macOS 27.2.1 the owner installed Thales SAC 10.9 from the
[GlobalSign distribution for Tahoe](https://support.globalsign.com/digital-certificates/manage-safeNet-eToken/safenet-drivers).
The package passed Apple notarization and installer signature checks. The registered IDPrime
extension matched the signed package and passed strict code-signature verification. With the
token already inserted, the reader was visible before the extension reported an identity.
One reinsertion exposed exactly one IDPrime token at the expected reader. A UI-disabled,
read-only query then matched the baseline certificate byte for byte, bound the hardware RSA
key to the same public key and confirmed the advertised SHA-1 signing operation. No PIN or
signature was requested in this check. This is capability evidence only.

The installed extension retained a shared PC/SC handle. The original CLI stopped with
`readerBusy` during certificate discovery, before any PIN. The macOS CLI now opens a shared
IDPrime connection and requires a held transaction before issuing native commands. There is
no retry from an exclusive connection. With the extension still active, the updated CLI read
both certificates and matched the previously selected DER for each device. A subsequent
read-only CryptoTokenKit check again matched the exact hardware key and requested algorithm.

The focused Swift suite passed 79 checks, including simulated MPass responses for both families,
single-use approval and revocation during signing, and 14 isolated macOS adapter tests. Another
60 Mac app checks passed, including handling an unavailable client before consent. The HTTP tests
check an empty 201, an absolute polling URL, the original challenge, the signature and content,
and the outbound timestamp imprint. The local timestamp responder returns a fixed test token.

### Production Mac follow-up

The first SafeNet attempt through the installed client **failed**. The selected
certificate, hardware key and algorithm checks passed. One manual credential
submission ended in a CryptoTokenKit authentication refusal. The provider then
reported a low attempt count. No retry was made. The local MD 940 user identity
does not establish which credential the provider expects. The candidate now
labels the provider prompt separately and distinguishes a recognized macOS
authentication refusal from an uncertain result. See the [SafeNet hardware report](safenet-desktop-hardware-2026-12-29.md#mac-mpass-authentication-refusal-after-the-opensc-user-change).

In a separate session with both devices present, native ePass2003 login and
sign-out passed again after the owner changed its PIN in Windows MoldSign.
See the [ePass2003 hardware report](epass2003-desktop-hardware-2026-12-29.md#holder-change-and-post-change-acceptance).

### Desktop packages checked

[STISC](https://semnatura.md/productsdownloads) refers users to the
[GlobalSign client downloads](https://support.globalsign.com/digital-certificates/manage-safeNet-eToken/safenet-drivers).
These findings concern available files and architectures. Each app still needs live acceptance.

| Host | Package evidence | Limit |
| --- | --- | --- |
| Apple silicon Mac | SAC 10.9 IDPrime extension is universal arm64 and x86_64. The installed binary matches the signed package. | The reviewed download targets Tahoe. This local run uses macOS 27.2.1. |
| Windows 11 ARM64 | Windows verified the signed and timestamped Thales 10.9 R2 ARM installer. Its default client feature contains ARM64 and x86 providers. | No AMD64 provider in this package. |
| Older Windows on Intel or AMD | The 10.8 R6 x64 package includes x64 and x86 providers. | An archived package listing does not prove that a particular OS, certificate or token is supported. |
| Linux | The examined CentOS 9 and Ubuntu 24.04.4 packages target x86-64. The CentOS core and full packages match the published library layout and their detached signatures verify against the bundled key. | These packages cannot be loaded by the native Fedora ARM64 test app. |

The mobile apps have no desktop middleware integration. They reject this unsupported SafeNet
operation before retrieving a PIN. Native PDF signing and ePass2003 login remain separate.
The focused Android suite passed 40 core and 28 app tests, including all three translations.

## Owner-run vendor evidence added after the initial investigation

Root reports that verified official STISC MoldSign 2.4.14 on Windows 11 ARM64, using the exact
SafeNet eToken Fusion MD 940, completed production MPass **Semnătura electronică** login with the
unchanged SHA-1 XAdES-T request and one authorized native vendor PIN submission. The browser reached
authenticated `/profile`; root signed out and retained no profile data. The vendor certificate list
contained one private trusted identity whose DER matched the baseline selected certificate; its
provider identifier was `eToken.dll-0`.

The sanitized [desktop hardware report](safenet-desktop-hardware-2026-12-29.md#official-moldsign-mpass-comparison)
records this comparison and its limits.

This proves vendor-path compatibility for that device, certificate, configuration and portal flow.
It does not yet identify the PKCS#11 signing mechanism or native APDU contract. It also does not
establish the device's FIPS mode. Do not apply the policy of a different IDPrime profile to this
MD 940. The next step is documented vendor-interface capability analysis, not another PIN attempt.

## Owner-run native Mac comparison

The owner tested eSemnBun macOS Debug **0.2.28 (1)**, executable SHA-256
`823a2d549ef79c66ce1d49e6cf0a9a43c1b6ea60f410fce791db87bc0e037710`:

| Native device | Production MPass Semnătura electronică result |
|---|---|
| ePass2003 COS `40 08 18` | **Passed.** Fresh native website, identity and document consent; one manual PIN; authenticated profile reached. Owner signed out and confirmed the public login page. No account changes. |
| SafeNet Fusion MD 940 | **Refused before consent/PIN:** “Signing failed: SafeNet requires SHA-256”. Zero PIN attempts, no retry. |

The [ePass desktop acceptance report](epass2003-desktop-hardware-2026-12-29.md) records that native result.
The app was quit after testing. Only sanitized results are recorded here; private evidence remains
in ignored local storage. No holder, certificate, challenge, session or profile data is retained in
this report. The ePass result establishes this exact Mac/profile path, including the real portal
contract; it does not establish saved-PIN reuse, the TDEA profile, mobile or other desktop acceptance.
The SafeNet result confirms the current pre-PIN guard and leaves the native interoperability gap open.

In this research track, no physical token, provider, saved PIN or authenticated browser session was used. No app or local
server was launched. Research fetched public pages and static resources, including anonymous MPass
method/instrument pages with a fresh cookie jar; it sent no signing or authentication POST. Session
cookies, challenges and anti-forgery values were not retained in this report or used as fixtures.

## Owner-run ordinary vendor API check on Mac

Root subsequently ran the reviewed public-binding probe against the verified Mac Thales module,
then one ordinary `CKM_RSA_PKCS` signature for the exact MD 940 user-role baseline. One PIN
submission was accepted; the synthetic-message signature passed independent verification, and
logout, session close and module finalization completed cleanly. No authentication failure,
unknown authentication outcome or retry was reported. This directly establishes the standard
provider operation on that device and key.

The provider check established the ordinary signing interface only. It did not establish a
driver-free equivalent. Production app integration uses the system provider directly. PINs,
authentication traffic and real login challenges are excluded from all fixtures.

## Current public MPass browser contract

Anonymous same-session GETs on the production site established this wire flow. Selecting the USB
method opens `/moldsign/login?authenticationType=MoldSign`; the identity-card method uses `IdCard`.
The instrument page fetches `GET https://localhost.cts.md:18443/certificates?private_only=true`,
lists `certificateModel` entries, and passes the chosen complete model unchanged to the signer.

```json
{
  "algorithm": "SHA-1",
  "certificate": { "<all selected model fields>": "<unchanged values from the bridge>" },
  "signatureType": "Embedded",
  "contentType": "Text",
  "signFormat": "XAdES-T",
  "data": "<fresh server challenge, base64>"
}
```

The page posts JSON to `/sign/data`. It expects **201 with an empty body**, reads the absolute
`Location` in jQuery's failure callback, and performs one JSON GET there. It then posts the returned
`base64File` as form field `signature` to `/moldsign/login`, alongside `authenticationType` and the
session anti-forgery token. Success navigates to `/login/done`. No PIN field, digest negotiation or
client-side certificate filter is present in this flow. Both instrument variants request SHA-1.
[Current MPass USB instrument page](https://mpass.gov.md/moldsign/login?authenticationType=MoldSign)

This confirms the MPass-specific empty-201 requirement already recorded in
[the bridge guide](../04-server-replica.md#required-wire-habits-bugs-we-hit). The XML signs the
challenge as the existing document writer specifies; `contentType: Text` is not a request for a bare
RSA signature or a locally invented challenge.

## Mobile visibility is a separate problem

GET `/login` with Android Chrome and iPhone Safari mobile user agents omitted both MoldSign and
IdCard links from the HTML. A desktop Safari response included both. The USB anchor is
`/moldsign/login?authenticationType=MoldSign`; its parent has Bootstrap classes
`col-xs-12 col-sm-6 col-md-4 col-lg-3`, inside `main.container` and a flex `row text-center`.
These ancestors had no mobile-hidden or `display:none` rule. This is server omission, not a hidden
button that can simply be unhidden. [MPass method page](https://mpass.gov.md/login)

Android's existing [DesktopLoginPolicy](../../android/app/src/embeddedBrowser/kotlin/md/moldsign/app/infrastructure/DesktopLoginPolicy.kt)
already requests the exact HTTPS method-list URL once as a desktop page after an initial form
navigation, preserving the service's session without replaying its POST. It restores the stock user
agent afterwards and limits the rule to `/login` and `/login/saml` on `mpass.gov.md`, `testmpass.gov.md`
and `mpass.staging.egov.md`. Reuse this scope when a usable selected native token becomes available;
do not fabricate a missing link or automatically choose a method or certificate.

The iOS owner has replaced the previous blanket desktop user agent with
[MobilePortalLoginPolicy](../../apple/Apps/Shared/Services/MobilePortalLoginPolicy.swift): finish the
original mobile navigation, request the exact allowed method-list URL once as a desktop GET using
the existing session, and restore stock browsing for the instrument and other pages. Its capability
requires a ready selected eID or supported native token, with the stable token preference respected.
This research does not authorize changing the challenge, algorithm or submission handlers.

Visibility capability must depend on a selected usable native ePass2003/IDPrime identity, the stable
USB-token preference, current reader presence and supported profile. A saved/disconnected entry or
an ATR family match alone is insufficient. Losing capability must not select a different signer.

## Certificate and identity requirements

Local native discovery requires a current signing certificate with the supported RSA key and an
unambiguous key/PIN-role mapping. The release's existing trust policy requires an MDQSign issuer
under mdtrustca. Browser token requests must match the exact cached DER, current reader, family and
role; the protocol's SHA-1 `certificateId` cannot replace those checks. See
[SigningService](../../swift/MoldSignKit/Sources/MoldSignKit/Services/SigningService.swift) and the
[token account contract](../09-architecture.md#35-pinvault).

MPass's published authentication-provider contract describes a natural person's qualified
certificate, a recognised CA, current validity and IDNP in Subject `serialNumber` (possibly prefixed),
distinct from the certificate's serial number. It binds proof to the exact one-time challenge and
agrees signature/digest algorithms at onboarding. This does not prove that every eligible local
signing certificate maps to an MPass account; portal acceptance still has to establish that.
[Official MPass provider contract, sections 2-3](https://egov-moldova.github.io/egov4dev/en/guides/mpass/provider-integration-spec/)

Do not change certificate policy, holder parsing, issuer recognition or consent to make a certificate
appear. A PDF signature that verifies locally establishes neither MPass identity mapping nor account
access for a particular service. An organisation certificate also needs the portal's natural-person
identity mapping confirmed rather than inferred from its display name.

## Native, Windows compatibility and phone parity

| Path | Current operation handling | Acceptance gap / owner action |
|---|---|---|
| Swift macOS/Linux/iOS local bridge | `Server.startSignData` builds enveloping XAdES-T. ePass2003 supports the portal request natively. Only a separate, enabled desktop provider may handle the eligible MD 940 operation. | Mac ePass COS `40 08 18` production login passed. The Mac SafeNet provider refused authentication. Linux and iOS require acceptance. Mobile SafeNet MPass is deferred. |
| Android local bridge | `SigningBridgeRoutes` preserves requested digest; native IDPrime rejects SHA-1 before consent. ePass uses its existing SHA-1 path. | Mobile method visibility and real ePass login need acceptance. |
| Modern Windows local bridge | Native ePass reaches the SHA-1 XAdES writer. Only the opted-in SAC MPass route admits an eligible IDPrime request. | Real ePass login and empty-201/poll behavior need acceptance. |
| Windows 7-8.1 compatibility bridge | The initial all-token SHA-256 guard was narrowed by its owner for native ePass/eID using the already supported canonical XAdES operation. | Windows owner reports exact MPass HTTP fixtures 2/2 and parser checks 13/13 passing. The installed SAC MPass route is separate from native IDPrime signing. Real login on the target OS remains unverified. |
| Computer bridge with Phone selected | Lists only the certificate announced by that phone. Computer builds requested XAdES and sends the canonical DigestInfo; phone must enforce the selected token's capability and role. | Phone ePass may use SHA-1. Phone IDPrime must reject the same unsupported request, with no fallback to a local reader or another phone. A remote failure must not delete a computer's saved PIN. |

Code references: [Swift bridge](../../swift/MoldSignKit/Sources/MoldSignKit/Bridge/Server.swift),
[Android routes](../../android/core/src/main/kotlin/md/moldsign/core/bridge/SigningBridgeRoutes.kt),
[modern Windows bridge](../../windows/src/MoldSign.App/Services/BridgeHost.cs),
[Windows compatibility payload](../../windows/legacy/Core/Bridge/BridgePayload.cs),
[Android phone signing](../../android/app/src/main/kotlin/md/moldsign/app/phonesigner/ComputerSigning.kt)
and [phone protocol](../../spec/phone-signer.md#browser-bridge).

All token paths need fresh native web approval before protected saved-PIN lookup. Preserve
`token-v1:<family>:<user|signature>:<full lowercase SHA256 DER>` accounts and exact live validation.
A dedicated signature PIN requires its own approval/entry or protected lookup per document.
Installed clients use fresh manual entry. Website trust, a portal PIN, `use_pin_session` and an eID's
saved account must not authorize a token. Wrong, blocked or uncertain authentication invalidates the
exact local saved credential, stops the operation and never triggers another PIN or provider attempt.
On a phone, these decisions and PIN values stay on the phone.

## SafeNet algorithm evidence and the stronger-algorithm question

The pinned OpenSC IDPrime adapter advertises RSA hashing with SHA-256/384/512 and expressly notes
that SHA-1 mechanisms were not allowed on the author's card. Its PKCS#1 signing MSE mapping has
SHA-256/384/512 selectors, not a documented SHA-1 signing selector. The normal hash-input command
requires an exact returned echo before the signature request. This provides no affirmative support
for a native SHA-1 selector, but it cannot negate the owner's successful MD 940 vendor login.
[OpenSC IDPrime implementation](https://github.com/OpenSC/OpenSC/blob/50bc7b7bfcc3f084b1776ec4603be8c4d7978f1b/src/libopensc/card-idprime.c)

The current native implementation uses MSE `22 41 B6`, algorithm reference `42`, and the selected
key reference; PSO `2A 90 A0` receives tag `90` with a 32-byte SHA-256 hash and requires that exact
32-byte echo; PSO `2A 9E 9A` returns the signature of the selected key size. The key-role binding and
T=0 continuation behavior stay unchanged. This is the existing supported SHA-256 path, **not a
SHA-1 recipe**. [IDPrimeCard](../../swift/MoldSignKit/Sources/MoldSignKit/Card/IDPrimeCard.swift)

Thales' IDPrime 930/3930 FIPS security policies list RSA signature generation with SHA-2 and SHA-1
only for legacy RSA verification. **Those are different profiles and do not determine MD 940
behavior.** A product brochure's SHA-1 hash capability alone also does not identify the signing
interface in a specific firmware/security mode. The actual vendor login is the stronger functional
evidence for the connected MD 940.
[Thales policy on NIST, Level 3, pp. 16-18](https://csrc.nist.gov/CSRC/media/projects/cryptographic-module-validation-program/documents/security-policies/140sp3670.pdf),
[Level 2 policy, pp. 16-18](https://csrc.nist.gov/CSRC/media/projects/cryptographic-module-validation-program/documents/security-policies/140sp3796.pdf),
[Thales Fusion specifications](https://cpl.thalesgroup.com/sites/default/files/content/brochures/FIDO2-security-keys-specifications-br.pdf)

The official MPass SAML consumer API documents no selector for the inner USB-login challenge's
digest. SAML message signatures are a separate layer and cannot establish that the MoldSign
instrument accepts SHA-256 XAdES. The public provider contract permits an algorithm agreement at
onboarding, but documents no client-side negotiation for the existing MoldSign instrument. A review
of all 21 public MPass Markdown pages found no SHA-256/XAdES negotiation parameter.
[MPass SAML API](https://egov-moldova.github.io/egov4dev/en/guides/mpass/api-reference/),
[official documentation repository](https://github.com/egov-moldova/egov4dev/tree/main/docs/guides/mpass)

**Revised conclusion:** the unchanged request is supported by the official vendor path on the
owner's MD 940. Native eSemnBun parity remains unimplemented and its current refusal stays in place
until the ordinary supported interface is established and reviewed. No supported SHA-256 browser
negotiation was found, but portal negotiation is no longer a necessary explanation for the vendor
success. Preserve the portal's algorithm and challenge. Do not infer a SHA-1 selector, change a card
security mode or substitute an undocumented mechanism.

**Update 2026-12-30:** the ordinary supported interface is now established by live capture. The
[ browser-auth capture](safenet-browser-auth-capture-2026-12-30.md) records the vendor's SHA-1
signing exchange on the exact md940 Fusion: MSE `22 41 B6` with algorithm reference `0x02`, PSO
`2A 90 A0` carrying the full 35-byte SHA-1 `DigestInfo` (echoed via `61xx` + GET RESPONSE), then
PSO `2A 9E 9A 00`. This differs from the native SHA-256 path (reference `0x42`, raw 32-byte hash).
The earlier Mac browser refusal was a wrong PIN, resolved categorically in that report; the token
ended healthy. The native driver-free SHA-1 path is now **implemented and simulator-tested end to
end** behind the default-off `safeNetMPassEnabled` gate (scoped MD 940 user-role MPass exemption;
general SHA-1, signature-PIN role, iOS and phone IDPrime stay refused). It remains off until
per-platform owner acceptance; the pre-PIN SHA-256 guard for general signing stays.

## Ordinary provider interface: established facts and remaining gap

Static inspection of the exact official MoldSign 2.4.14 Java artifacts confirms the route also
visible in the repository's older decompilation. `SecurityOperationProvider.configureXsecProvider`
selects `Signature.SHA1withRSA` for SHA-1, `CardReader.getPkcsProvider` binds the chosen module and
exact slot, and `SignXAdESWorker` preserves the requested algorithm.
[Provider selection](../../re/decompiled/PKCS11CardReader-2.0/md/cts/cryptography/providers/SecurityOperationProvider.java),
[module and slot binding](../../re/decompiled/PKCS11CardReader-2.0/md/cts/pkcs11/cards/CardReader.java),
[XAdES worker](../../re/decompiled/PKCS11CardReader-2.0/md/cts/pkcs11/providers/workers/SignXAdESWorker.java)

The bundled IAIK 1.9.5 algorithm registration aliases `SHA1withRSA` to its default external-hash RSA
implementation. Its class uses the provider's SHA-1 digest and DigestInfo library, then standard
`CKM_RSA_PKCS` (`0x00000001`). The separately named internal-hash implementation selects
`CKM_SHA1_RSA_PKCS` (`0x00000006`). This is static evidence of the configured ordinary API, not a
fallback discovered by trying signing mechanisms. The same IAIK JAR is byte-identical in the
acquired official Mac 2.4.12 image and Windows 2.4.14 install (SHA-256
`918aab95f6e3a70ef8f7e8a01ef1c851826b4ebf235e9caa255c4c4661d2dcaf`).

IAIK's primary API documentation describes that external SHA-1 implementation, its off-card hashing,
standard padded `CKM_RSA_PKCS` operation and library DigestInfo preparation. The current published
API is version 1.10.0; the exact bundled 1.9.5 registration and bytecode were checked separately.
The PKCS#11 mechanism is distinct from `CKM_RSA_X_509`. This report supplies no manual RSA encoding
or alternative card-security-mode procedure.
[IAIK ExternalSha1RsaSignature](https://javadoc.sic.tech/pkcs11_provider/current/iaik/pkcs/pkcs11/provider/signatures/rsa/ExternalSha1RsaSignature.html),
[OASIS mechanism specification](https://docs.oasis-open.org/pkcs11/pkcs11-curr/v2.40/os/pkcs11-curr-v2.40-os.html)

A Thales-authored SAC 10.8 R6 administrator guide names the combined SHA-1 mechanism for the original
eToken 5110 GA. It does not establish the MD 940's native command mapping, and no setting change in
that guide is part of this investigation.
[Thales SAC guide, p. 144, distributed by BH Pošta](https://www.posta.ba/wp-content/uploads/2023/12/safenet-authentication-client-108-r6-windows-ga-administrator-guide-rev-h-1.pdf)

The original eSemnBun installed-client adapter does not handle this native IDPrime token:
it admits the Java eToken and ACS families, selects approved system modules and enforces SHA-256.
The vendor observation used `eToken.dll`, which must not be silently substituted for the configured
module. Any explicit provider-based MD 940 extension would require reviewed module provenance,
architecture, exact reader/token/DER/key-ID/PIN-role binding, fresh consent and the existing
one-attempt/unknown-outcome policy. It would remain a separate installed-client feature, not proof
of driver-free mobile support.

### Completed root-owned, PIN-free capability probe

Root ran the bounded metadata wrapper against the exact signed Windows vendor module. It returned
one present slot and 49 mechanisms, without opening a session, logging in, finding keys or signing:

| Mechanism | Present | Signing flag |
|---|---|---|
| `CKM_RSA_PKCS` (`0x00000001`) | Yes | Yes |
| `CKM_SHA1_RSA_PKCS` (`0x00000006`) | Yes | No |
| `CKM_SHA256_RSA_PKCS` (`0x00000040`) | Yes | Yes |

This agrees with the default external-hash IAIK path and corrects the earlier combined-mechanism-only
hypothesis. It still establishes slot advertisement, not selected-key/role permission or a native
APDU contract. Actual vendor login separately establishes the selected credential's functional
compatibility. Neither observation alone authorizes changing a native driver.

The executed wrapper allowed only `C_GetFunctionList`, initialization/finalization, slot enumeration
and mechanism enumeration/information. It took no PIN or message, did not resolve session/login/sign
functions, bounded slots/mechanisms and used a watchdog. Root owned execution; this research agent
and the Windows source reviewer did not load or call the provider. OASIS defines those mechanism
queries as public metadata interfaces; `CKF_SIGN` is `0x00000800`.
[OASIS token/slot operations](https://docs.oasis-open.org/pkcs11/pkcs11-base/v2.40/os/pkcs11-base-v2.40-os.html),
[OASIS header](https://github.com/oasis-tcs/pkcs11/blob/master/published/2-40-errata-1/pkcs11t.h)

### Mac distribution and driver-free scope

The [official STISC download](https://semnatura.md/productsdownloads) supplied MoldSign 2.4.12.
The separate desktop SAC package registers the system extension used by the candidate. The app
does not load the portable MoldSign module, change its signing protections or collect card traffic.

Driver-free SafeNet MPass remains deferred. A future implementation needs a documented signing
interface for the exact profile and role or a supported change to the portal's signature request.
Keep the native SHA-256 path and unknown-profile refusals intact.

## Synthetic checks before an owner-run login

The original research checks were separate from app integration. Platform fixtures should cover
the following behaviors.

1. A synthetic MPass-shaped request with SHA-1, Text, Embedded XAdES-T and a selected full certificate.
   Verify empty 201, absolute Location, a single long-poll, `base64File`, unchanged challenge bytes
   inside the enveloping object, a valid XML signature and a matching timestamp imprint.
2. Both ePass ciphers and renewed/multiple certificates; exact DER/reader/profile/role mismatch,
   stale certificate, disabled native preference, cancellation, declined approval, wrong PIN and an
   uncertain response. Assert one authentication attempt and no fallback or replay.
3. Native IDPrime user and signature roles reject this SHA-1 request before consent/PIN or private-key work.
   SHA-256 succeeds on the existing synthetic path, with exact hash echo and selected-key verification.
   An installed-client SHA-1 capability needs a separate positive fixture for only the documented
   profile/interface, with unknown capabilities still refused and the portal algorithm unchanged.
4. Mobile server-omitted method links: only exact allowed HTTPS method-list hosts/paths get the
   existing desktop-list re-request. Preserve SSO parameters/session, avoid POST replay and reload
   loops, restore normal browsing, refresh once when the selected usable token changes, and never
   auto-click a method or create a link absent from the server response.
5. Native reader vs Phone choice, phone disconnect and a changed remote certificate; origin and
   challenge reach the phone unchanged, each token role follows its own consent rules, and remote
   failure cannot invalidate a computer's local saved credential.

Use synthetic challenges and test certificates only. No live session cookie, anti-forgery token,
certificate, PIN or challenge belongs in a committed fixture.

## Owner-run acceptance recipe

This recipe is for a normal single login explicitly approved by the owner; root owns the physical
device, PIN and browser. The provider's published integration-development guidance uses staging
for integration tests; it does not turn a local signature check into portal acceptance.
[Official integration environments](https://egov-moldova.github.io/egov4dev/en/guides/mpass/integration-development/)

1. Use the candidate GUI, with its stable **USB tokens** setting on, the intended local reader/token
   selected, and a current expected signing identity. Check the exact certificate locally. Do not
   run another MoldSign bridge on the same ports. Select the normal reader method, or explicitly
   select Phone when that route is the acceptance target.
2. Enable the existing browser bridge and use a harmless service's normal sign-in, allowing its
   genuine MPass SSO navigation. On mobile, use the in-app browser and the scoped method-list
   compatibility behavior. Choose **Semnătura electronică**, not a different instrument used as a
   workaround. Stop if the expected method or certificate is absent.
3. Before entering a PIN, establish from metadata-only observation that the request is the supported
   algorithm/format for that token. For the unchanged SHA-1 request, use ePass2003 after its
   platform fixtures pass. SafeNet requires separate installed-client approval and a successful
   read-only check for the exact reader, certificate, user role and signing operation. Stop on a
   pre-PIN refusal. Never retry an authentication of uncertain outcome.
4. Choose the expected certificate once and review the native approval naming the MPass origin and
   exact identity. Authorize one manual PIN submission or one protected lookup. No portal-provided
   PIN, remembered website trust or old batch may bypass this step. On a phone signer, approve on
   that phone and keep its PIN there.
5. Confirm the result through `/login/done` and the requesting service's authenticated page, with the
   correct owner/account. An XML response or local RSA verification alone is insufficient. Stop on
   any refusal, missing response or uncertain authentication result; do not repeat automatically.
6. Sign out, confirm the public page, and record only platform/build, token profile, selected role,
   request algorithm/format, whether consent/lookup occurred once, and success/failure stage. Keep
   holder data, certificates, challenges, cookies, CSRF values, XML and raw network traces private.

Run each family/platform/reader-or-phone scenario separately. Optional saved-PIN reuse is a separate
approved login after a known successful manual login, not a reason to repeat a failed one. Report
mobile owner observations distinctly from independently repeated desktop/browser evidence.

# SafeNet and ePass2003 authenticated PIN change: feasibility

Date: 2026-12-29. Research baseline: `e6b85987b5f06220ae5b7aa52cbd7ead1754707b`.

**The owner changed both tokens in official software. eSemnBun has no direct USB PIN change yet.** The separate OpenSC user-role change worked for SafeNet native PDF signing. The later provider login failed. Avoid recommending an independent user-only update until the issuer confirms linked-role behavior. For ePass2003 the tested AES profile exposes a configured maximum. Remaining attempts and the effect of a native write are still unverified.

The initial investigation used source and vendor documentation. A subsequent [owner-performed change on SafeNet Fusion md940](safenet-desktop-hardware-2026-12-29.md#owner-pin-change-in-official-moldsign-server) succeeded in MoldSign Server 2.4.12. The selected provider confirmed the change. The metadata did not establish native commands or policy. The ePass2003 scope is the physical `40 08 18` AES profile and the app-supported `40 30 18` TDEA profile.

## What can be offered now

| Device/profile | Holder workflow outside eSemnBun | Native app feasibility | Missing acceptance evidence |
|---|---|---|---|
| SafeNet Fusion md940, user role | SAC Tools: select the exact token, **Change Token Password**; the owner also successfully used OpenSC 0.27.1's exact user-role holder change | A pinned OpenSC desktop helper is feasible; there is no app adapter today | Issuer policy enforcement and linked-mode behavior, retry-maximum evidence and app interruption semantics |
| SafeNet IDPrime MD 940, dedicated signature role | SAC Tools Advanced View: **Change Digital Signature PIN** when exposed for the selected device | Separate role-specific operation; must not change the user role implicitly | Whether this issued token uses the role, linked/unlinked configuration, permitted policy and counter behavior |
| SafeNet original Java eToken via installed SAC | SAC's user-password change | A tightly bound vendor `C_SetPIN` adapter is possible on desktop; there is no such adapter today | Provider behavior, session isolation, role mapping and supported client version |
| ePass2003 STISC CardFS, AES or TDEA | EnterSafe/ePass Manager: select the exact token, **Change User PIN**, enter old, new and confirmation | Existing channel can carry an authenticated change, but the generic OpenSC implementation cannot be copied unchanged | STISC retry-policy location/API, issuer PIN policy, update outcome and counter preservation on both profiles |

The SAC user-password workflow is documented in the supplied Thales **10.9 R1 Mac** guide, pp. 31-33, and **10.9 R2 Windows** guide, pp. 34-36. The distribution page links the corresponding vendor packages. These instructions describe a holder change with the current credential, distinct from administrative recovery. [GlobalSign's SAC distribution page](https://support.globalsign.com/digital-certificates/manage-safeNet-eToken/safenet-drivers)

The FEITIAN-authored ePass2003 guide describes **Change User PIN** using the old PIN and a repeated new PIN. It also distinguishes hardware-enforced retry limits. That establishes a vendor workflow, not compatibility of a particular STISC-issued token or a native APDU implementation. [FEITIAN ePass2003 User Guide, sections 2.6 and 3.2](https://www.civilshop.gr/downloads/FTSAFE/ePass2003_User_Guide_E.pdf)

## SafeNet: role and policy are part of the operation

The current native implementation binds a certificate to its container, private-key reference and PIN role. MD 930 and MD 930 Plus use the user PIN; MD 940 accepts only key-map role 1 or role 3. The matching VERIFY references are user `0x11` and signature `0x83`. MD 940 pads each value to 16 bytes; the other supported profiles use the unpadded value. These are current interoperability rules, not the issuer's complete policy. See [IDPrimeIdentity.swift](../../swift/MoldSignKit/Sources/MoldSignKit/Card/IDPrimeIdentity.swift) and [IDPrimeCard.swift](../../swift/MoldSignKit/Sources/MoldSignKit/Card/IDPrimeCard.swift).

OpenSC's IDPrime adapter inherits the ISO PIN operations and opts the card into PIN-status support. Its PKCS#15 description gives the two PIN references and numeric 4-16-character profiles, including zero padding for MD 940. The ISO change builder includes both current and new values in CHANGE REFERENCE DATA; its status operation is a separate no-value query. This is the source basis for the subsequent owner test described below. [OpenSC IDPrime adapter, pinned revision](https://github.com/OpenSC/OpenSC/blob/50bc7b7bfcc3f084b1776ec4603be8c4d7978f1b/src/libopensc/card-idprime.c), [OpenSC PIN descriptions](https://github.com/OpenSC/OpenSC/blob/50bc7b7bfcc3f084b1776ec4603be8c4d7978f1b/src/libopensc/pkcs15-idprime.c), [OpenSC ISO PIN implementation](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/iso7816.c#L1181-L1371)

The [owner’s independent test](safenet-desktop-hardware-2026-12-29.md#independent-holder-change-and-signing-acceptance-on-macos)
confirmed a user PIN change with OpenSC 0.27.1 and a subsequent native eSemnBun
PDF signature with the new PIN. A [status listing](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/tools/pkcs15-tool.c#L1476-L1496)
queried both PIN objects before and after. [OpenSC creates both objects for MD 940](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/pkcs15-idprime.c#L82-L129)
based on the card type. Their presence provides no linked-mode determination.

The subsequent [Mac MPass attempt](safenet-desktop-hardware-2026-12-29.md#mac-mpass-authentication-refusal-after-the-opensc-user-change)
failed during provider authentication. Thales Tools reported two of three
attempts remaining for both Token Password and Digital Signature PIN. Treat this as a stop condition. Neither
the native user counter nor a successful PDF signature identifies the value
the provider expects. The [Thales macOS guide, pp. 90–95](https://repositorio.serpro.gov.br/drivers/safenet/mac-arm/SafeNet_Authentication_Client_10.9_R1_Mac_GA_User_Guide_Rev.B.pdf#page=90)
distinguishes linked and unlinked configurations. On the owner’s device
Advanced View listed Change Password, Unlock Token and Set Token Password.
Separate signature PIN actions were absent despite visible signature policy
nodes. This is consistent with linked mode, without establishing the issuer’s
configuration. [Thales, pp. 43–47](https://repositorio.serpro.gov.br/drivers/safenet/mac-arm/SafeNet_Authentication_Client_10.9_R1_Mac_GA_User_Guide_Rev.B.pdf#page=43)
distinguishes challenge–response unlock from an administrator setting a new
password. Neither operation is part of a sign-in test.

The [STISC Mac guide](https://semnatura.md/instalare/Dist/MoldSign_Desktop_Ghid_Utilizator.pdf#page=19)
distinguishes **PIN nou** from **Schimbați PIN**. In the inspected Mac 2.4.12
application the former opens a PUK dialog and uses the provider's security
officer login and user PIN initialization. The latter changes a PIN using
its current value. There is no evidence that an issuer code labeled PUK is
interchangeable with the separate Thales Digital Signature PUK. No recovery
credential was requested or tested. Token initialization is destructive and
is outside the holder workflow.

**The token accepting a change does not prove issuer policy compliance.**
Thales describes IDPrime 940 PIN length as checked on the device and other
policy checks as a middleware responsibility. A linked user change through the
vendor API may affect both roles. The app must establish the applicable issuer
policy and role scope before it can safely offer this operation. The device test
is not a recommendation to replace the issuer’s manager.
[Thales SAC administrator guide, pp. 13 and 24](https://www.posta.ba/wp-content/uploads/2023/12/safenet-authentication-client-108-r6-windows-ga-administrator-guide-rev-h-1.pdf#page=13)

Thales distinguishes four CC roles: user Token Password, Administrator Password, Digital Signature PIN and Digital Signature PUK. In unlinked mode, the signature PIN has its own holder-change action. In linked mode, one entered Token Password authenticates user and signature operations and must satisfy both policies. SAC can also expose a dedicated signature virtual slot whose `CKU_USER` means role 3. A generic “user” provider login therefore does not identify the physical PIN role without slot validation. [Thales SAC 10.9 R1 Mac guide, pp. 90-96](https://repositorio.serpro.gov.br/drivers/safenet/mac-arm/SafeNet_Authentication_Client_10.9_R1_Mac_GA_User_Guide_Rev.B.pdf)

The supplied Windows guide independently describes linked/unlinked modes, separate signature-PIN changes, and configurable length, history and complexity rules (pp. 87-99). Consequently, neither the Fusion name nor eSemnBun's present 4-16-digit signing-input limit proves that a proposed new PIN meets the token's policy. Native discovery currently does not establish linked mode or read these policy settings. Those are capability gates, not values to guess. The guide is `007-013561-007`, **10.9 R2 Windows Post GA User Guide, Rev. F**, supplied inside the [Windows vendor package](https://www.globalsign.com/en/safenet-drivers/USB/10.9/GlobalSign-SAC-Win-x64-v10.9-R2.zip).

Proposed first native scope: one explicitly confirmed role on a supported, known-unlinked profile, with an issuer-approved policy. Do not implement a multi-role linked change until the vendor supplies its authenticated change contract and partial-failure behavior. Do not infer that two roles contain the same value. The existing SafeNet signing error handling already treats a missing or unexpected PIN reply as unknown and permits no replay; the change driver needs the same boundary.

## OpenSC 0.27.1: reuse the proven md940 holder operation

**Yes: OpenSC can supply this operation on desktop.** The [owner acceptance](safenet-desktop-hardware-2026-12-29.md#independent-holder-change-and-signing-acceptance-on-macos) establishes one successful MD940 user change and subsequent native signing on macOS. It does not establish other firmware/issuance combinations or Windows/Linux change acceptance. The published IDPrime driver recognizes several model/ATR and applet variants; that coverage is not an issuer-policy or firmware-wide acceptance claim. This review used the published `0.27.1` sources and performed no device operation. [OpenSC IDPrime driver](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/card-idprime.c)

### Exact API, role and status

The holder API is `sc_pkcs15_change_pin(card, pinObject, oldValue, oldLength, newValue, newLength)`. It validates representation lengths, locks the card, selects the object's optional path and dispatches one `SC_PIN_CMD_CHANGE`; it does not first call PIN verification. The MD940 object has authentication ID `11`, physical reference `0x11`, numeric 4–16 bounds and a 16-byte padded representation. The separate signature object is `83`/`0x83` and is outside this proposal. Selection must use the object and its validated key/certificate association, not the first PIN or a display label. [Holder API implementation](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/pkcs15-pin.c#L473-L558), [API declarations](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/pkcs15.h#L805-L820), [MD940 object descriptions](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/pkcs15-idprime.c#L61-L140)

`sc_pkcs15_get_pin_info` is separate from changing or authenticating. The IDPrime driver enables the inherited ISO status operation, which sends no PIN value and reports remaining attempts when the response supplies them. A successful query can still leave the count unknown, such as an already-authenticated state. The ISO implementation does not discover the configured retry maximum; the higher layer copies a maximum only when its driver supplies one. The change API has no retry-maximum parameter. This is evidence for a change method that does not request a new maximum, not a measurement of the issued maximum or proof of complete policy preservation. [Status API](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/pkcs15-pin.c#L686-L730), [ISO status/change implementation](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/iso7816.c#L1181-L1367)

These synthesized bounds are not a complete issuer-policy reader: OpenSC's common validation checks length, and this path supplies neither SAC complexity/history policy nor a linked-mode determination. The application proposal of at least eight ASCII digits for **new** USB holder PINs must intersect confirmed issuer policy; it cannot substitute for it. Current values keep the separate prior rules in the [pure contract](../../spec/token-pin-change.md). A known physical user reference does not establish what an issuer expects for linked credentials.

OpenSC's PKCS#11 `C_SetPIN` is a less precise entry point for this narrow feature. It derives the PIN object from slot/session state, and configurable unlogged or context-specific modes can route it to **unblock** instead of holder change. That is distinct from Thales's provider and the owner's direct PKCS#15 test. Use the explicit holder API; do not add login, SO, PUK or reset fallback. [OpenSC PKCS#11 mapping](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/pkcs11/framework-pkcs15.c#L2037-L2097)

### Smallest app route

For the current external workflow, the owner-operated `pkcs15-tool` remains useful: its documented reader/authentication-ID selectors and private old/new/confirmation prompts support selecting this role. Do not put either value in its command-line PIN options. For an embedded app, avoid automating terminal prompts: its generic failure exit does not identify the mutation stage. [Published tool manual](https://github.com/OpenSC/OpenSC/blob/0.27.1/doc/tools/pkcs15-tool.1.xml), [Tool holder-change flow](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/tools/pkcs15-tool.c#L1813-L1907)

The recommended first implementation is a **small, signed local helper built with one pinned OpenSC source/header version**, exposing a bounded app-owned request/result contract. Upstream does not encourage direct external linkage to `libopensc`, and its core headers are not installed as a public SDK. Keep that internal dependency inside the helper rather than loading an arbitrary installed library into each application core. [Upstream linkage guidance](https://github.com/OpenSC/OpenSC/wiki/OpenSSH-and-smart-cards-PKCS%2311), [Header/build definitions](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/Makefile.am#L7-L15)

The helper must retain the existing contract gates: local owner consent; fresh exact reader/insertion, MD940 profile, DER certificate, key and physical user-object binding; confirmed policy and affected saved-account scope; known safe remaining budget; and one holder call. It should receive secrets through private bounded IPC, record the dispatched stage before entering the change call, return categorical outcomes, then clear memory and exit. Loss after dispatch is unknown; no automatic old/new verification, replay or driver fallback follows it. Independently authorized post-change signing remains separate.

OpenSC adds the replacement value to its PIN cache after success when caching is enabled. Disable caching explicitly in this isolated helper, keep debug output off and exclude ambient configuration/debug overrides. The published configuration defaults PIN caching on; neither that cache nor OpenSC's diagnostic output is the application's protected vault. [Cache behavior](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/pkcs15-pin.c#L741-L758), [Published configuration](https://github.com/OpenSC/OpenSC/blob/0.27.1/etc/opensc.conf.example.in#L929-L946)

### Platforms, permissions and distribution

| Target | Evidence and implementation limit |
|---|---|
| macOS desktop | Owner change acceptance exists. Upstream publishes a DMG, but bundling a helper is separate app work. Preserve the smart-card entitlement and sandbox boundaries; an installed tool's success does not prove sandboxed helper acceptance. |
| Windows desktop, including legacy | Upstream 0.27.1 publishes x86, x64 and ARM64 installers. A matching-architecture helper with an app-owned IPC boundary can serve both application generations; holder-change acceptance is still required. |
| Linux desktop | Upstream recommends distribution packages and documents pcsc-lite dependencies. Native packaging and Flatpak access must be designed separately; do not invoke a host tool or load host libraries through a sandbox bypass. |
| iOS/iPadOS and Android | The reviewed upstream release documents desktop distributions. No confirmed mobile holder-change package or transport integration was established; the existing USB reader code does not make the desktop helper available on phones. |

These platform facts come from the [0.27.1 release assets](https://api.github.com/repos/OpenSC/OpenSC/releases/tags/0.27.1), [upstream platform documentation](https://github.com/OpenSC/OpenSC/blob/0.27.1/README.md#downloads) and [Unix build guidance](https://github.com/OpenSC/OpenSC/wiki/Compiling-and-Installing-on-Unix-flavors). Apple explicitly requires the [smart-card entitlement for sandboxed PC/SC access](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.smartcard). No new runtime elevation or global smart-card-driver registration should be part of this holder action.

Pin the source and delivered binary/dependency hashes, architectures and publisher verification in the release process. Upstream records replacing the 0.27.1 Mac binary on 2026-04-18 to correct signing and reports notarized installer images; verify the actual chosen artifact rather than trusting the version string. Bundled helpers/libraries need normal platform signing and applicable sandbox acceptance, without weakening runtime security. [Upstream release note](https://github.com/OpenSC/OpenSC/releases/tag/0.27.1)

OpenSC's reviewed files use LGPL 2.1-or-later terms. A distribution must account for notices, corresponding source and the applicable library replacement/relinking terms, plus dependency licences. The exact linkage and store package need a distribution review before shipping; this research did not clear that release work. [OpenSC licence](https://github.com/OpenSC/OpenSC/blob/0.27.1/COPYING)

Recommendation: use the proven OpenSC path as the first **desktop MD940 physical-user adapter candidate**, with fake-helper/transport tests before owner acceptance on each OS. Keep the feature unavailable until policy, linked-role scope and the shared contract gates are satisfied. This is a reuse recommendation, not new code or a claim of mobile support.

## ePass2003: authenticated change exists, STISC policy mapping remains open

The current native driver authenticates the user external-authentication role at reference `0x81` (role 1). AES `40 08 18` and TDEA `40 30 18` differ in channel protection, not in that role. Current discovery validates the `2003` STISC CardFS application and certificate/key mapping; signing allows one authentication attempt and stops on an unknown response. See [EPass2003Card.swift](../../swift/MoldSignKit/Sources/MoldSignKit/Card/EPass2003Card.swift), [EPass2003Channel.swift](../../swift/MoldSignKit/Sources/MoldSignKit/Card/EPass2003Channel.swift) and [profile documentation](../epass2003.md).

OpenSC 0.27.1 explicitly implements PIN change as authentication with the current role secret followed by updating that role's secret. Its update also encodes the maximum retry count, obtained from `3F00/5015/9F00`. Our supported STISC layout is `2003` CardFS; no evidence here establishes that OpenSC file or its contents on either issued profile. Copying a fixed counter or that file path could alter policy or fail after authentication. OpenSC's counter helper also uses an empty external-authentication request; this investigation does not establish that it is non-consuming on the STISC profiles. [OpenSC ePass2003 PIN implementation](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/card-epass2003.c#L3036-L3252)

On the tested STISC COS profile the native driver now reads the [configured
maximum](../epass2003.md#user-pin-metadata) separately from the
remaining count, which stays unknown. The [official Windows holder change](epass2003-desktop-hardware-2026-12-29.md#holder-change-and-post-change-acceptance)
preserved the certificate and maximum. Subsequent Mac PDF and MPass checks
passed. This confirms interoperability without establishing a native write
contract for this profile.

The supplied FEITIAN Linux SDK (`ePass2003-Linux-20210127`) declares standard `C_SetPIN` and a vendor `EP_GetPinInfo`. Its `AUX_PIN_INFO` separates user/SO maximum retries and counters. The `GetPinInfo` sample obtains that metadata without `C_Login`; the sample's first-slot selection and arbitrary library loading are unsuitable for the app. Static inspection does not prove that this older provider supports these COS versions, what “current counter” means on them, or that the API leaves retries unchanged. Relevant supplied files are `sample/include/{pkcs11f.h,auxiliary.h}` and `sample/source/GetPinInfo/GetPinInfo.cpp`.

FEITIAN's current support page offers its 2026 SDK and a Windows documentation package, with desktop OS support listed. The documentation ZIP requires a password and was not extracted. The public page does not supply an STISC PIN-change wire contract. [FEITIAN SDK and documentation downloads](https://ftsafe.co.jp/support/download/usb/)

Proposed first scope: issuer-confirmed user PIN only. Obtain documented, non-consuming user retry-policy metadata for the STISC layout or a validated vendor API before a native change. Preserve the existing role, retry maximum, enabled security profile and key/certificate objects. Do not use SO credentials or add token administration to this flow.

## Vendor API option and platform reach

PKCS#11 `C_SetPIN` changes the logged-in role, or the normal-user PIN from a read/write public session. The standard defines PIN-policy and locked errors and a separate protected-entry contract. This permits a desktop adapter that does not first perform an unnecessary verification, if the vendor supports the public-session form. It does not guarantee vendor acceptance or select a SafeNet physical role. No automatic login fallback should follow a failed change. [OASIS PKCS#11 v2.40, token management](https://docs.oasis-open.org/pkcs11/pkcs11-base/v2.40/os/pkcs11-base-v2.40-os.html)

| Platform | Feasible native transport | Vendor alternative / limitation |
|---|---|---|
| macOS | Existing PC/SC token session | SAC Tools or FEITIAN Manager, if issuer approved. Existing SAC CryptoTokenKit signing integration is not a PIN-change API. A PKCS#11 mutation adapter would be separate work. |
| Windows | Existing WinSCard token session, including the shared legacy core | Vendor management tools with the matching driver. Existing signing-only PKCS#11 adapter has no mutation contract. Client/OS/architecture support must be checked independently of eSemnBun's support. |
| Linux | Existing pcsc-lite token session | Approved vendor library/manager on a native installation. Host libraries are not generally available inside Flatpak; do not widen module-path loading to enable this. |
| iOS/iPadOS | Existing local USB CryptoTokenKit reader transport, on compatible hardware | No supplied vendor mobile PIN-management API was established. Native implementation and USB acceptance would be required. |
| Android | Existing local USB CCID transport | No supplied vendor mobile PIN-management API was established. Native implementation and device acceptance would be required. |

Transport availability does not enable the feature. Each family/profile/role needs its own affirmative capability; the UI should show a change action only when that capability is established. NFC and a phone acting as a remote reader do not gain a PIN-change operation.

## Shared implementation contract

Retain the existing eID safeguards in [SigningService](../../swift/MoldSignKit/Sources/MoldSignKit/Services/SigningService.swift), [PINManagement](../../swift/MoldSignKit/Sources/MoldSignKit/Card/PINManagement.swift) and [architecture section 3.2b](../09-architecture.md#32b-pin-change-identical-flow-in-every-port-plan-phase-pin): local reader only, a form bound to the current insertion and exact certificate, validation before authentication, explicit holder consent, and failure states that distinguish a refusal from an uncertain mutation. Do not reuse the CosmoX three-object order or its “finish a previous change” logic for tokens.

Proposed state sequence:

1. Read public identity and affirmative change capability. Bind reader, insertion generation, exact profile, application, certificate DER, key mapping and PIN role. For a provider, also bind the approved module, physical token and unambiguous slot/role.
2. Show the exact role and scope: a change may affect every certificate using that PIN on the token. Collect current PIN, new PIN and confirmation locally. Require matching confirmation and a new value different from the current one, and validate against the confirmed policy. Do not use a saved signing PIN as silent consent for changing it.
3. Acquire a fresh isolated local session and repeat the identity/profile/role checks after consent, before sending any secret. Stop on selection, insertion, certificate, role or capability changes. Read counters only through a proven non-consuming method. Refuse blocked/final-try states; show unknown as unknown.
4. Execute exactly the documented authenticated change once. For ePass2003, model current-PIN authentication and secret update as separate stages. Do not switch to another driver, role, profile or provider after any failure.
5. Record only stage and categorical result. A clear refusal means no successful change was established. Loss, malformed response or failed channel authentication after a mutation request means **the PIN may have changed**. Never automatically try the old or new PIN to discover which one works. Do not automatically reconnect, power-cycle and replay.
6. Treat a trustworthy success as the change result. Any policy-required confirmation must be specified and simulator-tested in advance, not added as an ad hoc extra authentication attempt. A failed optional metadata read must not turn confirmed success into “retry change.” Clear entered secrets and close the session on every exit.

The change operation stays unavailable to browser/bridge requests, MCP, the unattended service, phone-signer messages and Shortcuts. No administrator, PUK, initialization or recovery action belongs in the holder-change UI.

## Saved PIN consequences

The agreed account form is `token-v1:<epass2003|idprime>:<user|signature>:<lowercase full SHA256 DER>`. Separate public metadata plus live exact profile/key/role validation is sufficient; this research found no need to add the profile to the account itself. Encoding and padding follow the validated live profile. The same user role remains `0x11` across supported IDPrime profiles, and both ePass2003 ciphers use role 1.

Never migrate eID entries into token accounts or reuse a user PIN for the signature role automatically. Linked-mode documentation does not establish that a particular issued device is linked. A PIN can protect several certificates on one token, including renewed certificates. A future successful change must therefore update or invalidate all saved entries known to belong to that physical token and affected role, not just the selected certificate. On unknown outcome, remove values in the explicitly established affected scope so a stale value cannot spend a retry. An uncertain scope stops preparation until it is established, or the user explicitly consents to an enumerated broader set of native-token accounts under the shared contract; it never authorizes implicit deletion for other devices. Merely learning that a token is linked does not grant permission to copy a value between roles.

## Simulation-first work and acceptance gates

1. Define a shared capability/result contract and per-profile policy fixtures. Keep PIN-change results separate from signing errors: unsupported, changed, refused, wrong-current with known/unknown remaining retries, blocked, canceled before mutation, and outcome unknown after mutation.
2. Extend the existing synthetic IDPrime/ePass2003 simulators in Swift, Kotlin and C#. Assert role, padding, exact mutation count and counter preservation. Include both ePass ciphers; IDPrime user/signature roles; changed key-role mapping; two readers; remove/reinsert; renewed and multiple certificates; disabled capability; cancellation; low/unknown counters; policy rejection; success; refusal; and response loss before/after mutation. Assert no fallback and no second authentication/change attempt after uncertainty.
3. Use an independent fake vendor module for any `C_SetPIN` adapter. Cover public read/write vs read-only/SO/prelogged sessions, unique physical/virtual slots, protected entry, policy flags, vendor errors, device removal, ambiguous certificates and exact scope of saved-PIN invalidation. Do not run the SDK's sample programs on issued tokens.
4. Obtain issuer/vendor confirmation of the physical profile, PIN role, linked-mode configuration, policy, non-consuming counter mechanism, retry maximum and supported change method. Keep the information private where it identifies a token or holder.
5. Only after separate owner approval, perform one planned change on a recoverable test token per family/profile. Record only model/profile, OS/client version, stages and categorical results. Verify the unchanged public certificates/key mapping and the vendor-reported counter policy; a separately authorized signature with the new PIN can prove continued use. Wrong PINs, transport-loss injection, exhausted counters and partial changes belong in simulators.

The [cross-platform preparation and outcome contract](../../spec/token-pin-change.md) now has synthetic tests in Swift, Kotlin and C#, including the compatibility build. It exposes no hardware mutation. Issuer policy and recovery behavior remain unverified.

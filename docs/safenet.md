# SafeNet eToken signing

**Supported IDPrime profiles use the native driver in the apps and CLI.** On 2026-12-29, an
owner-authorized check signed a PDF with the connected SafeNet eToken Fusion on macOS, Windows
(modern and x86/x64 compatibility binaries) and Linux, with one PIN submission per operation.
Independent checks accepted each PDF signature and timestamp and rejected tampering. Compatibility
binaries ran on Windows 11/.NET Framework 4.8, not physical Windows 7–8.1. See the
[desktop hardware report](reports/safenet-desktop-hardware-2026-12-29.md). The owner reports successful existing
SafeNet signing on iOS and Android; that mobile use has not been independently repeated in this
acceptance run. Installed-client integrations retain their separate experimental gates.

## Which path to use

| Token presented to the system | eSemnBun path | Platforms |
| --- | --- | --- |
| Fusion Type A or Type C with a supported IDPrime profile | Native USB driver, `--safenet` | macOS, Windows, Linux, iOS and Android |
| 5110 series with a supported IDPrime profile, including compatible 5110+ variants | Same native USB driver | All five |
| Original 5110 with a known eToken Java profile | Optional installed SafeNet Authentication Client (SAC), `--safenet-client` | macOS, Windows and native Linux installations |
| Other profiles or unknown PIN roles | No signing | All |

The connector alone cannot identify the applet. Thales describes the USB options and several security configurations in its [Fusion specifications](https://cpl.thalesgroup.com/sites/default/files/content/brochures/FIDO2-security-keys-specifications-br.pdf#page=9) and [5110 series comparison](https://cpl.thalesgroup.com/access-management/authenticators/pki-usb-authentication/etoken-5110-usb-token). The [original 5110 policy](https://csrc.nist.gov/CSRC/media/projects/cryptographic-module-validation-program/documents/security-policies/140sp2825.pdf#page=8) describes the Java applet. The table above gives our intended coverage for matching profiles. No model name guarantees compatibility.

The supported native IDPrime profiles use the separate **USB tokens** setting, enabled by default
in Settings/Preferences. An earlier explicit native-token opt-out stays off when migrated; turn it
on there when you want to use the token. On a phone select **Card reader or USB token** and connect a
compatible USB reader or token. The OS must expose the smart-card interface. The CLI uses
`--safenet` without requiring `--experimental-tokens`; the compatibility flag remains accepted.
The original Java token still requires a separate opt-in to **Use SafeNet Authentication Client**
on a supported desktop with SAC already installed. This setting starts off. Its CLI selector
`--safenet-client` also requires the explicit experimental flag. A failed operation never switches drivers.

Select the certificate by holder, expiry and SHA-256 fingerprint. An expired predecessor is skipped. When several certificates qualify, choose one explicitly. The card shows the signing identity and the selector keeps only the fingerprint prefix after selection. Check the full fingerprint locally with [the desktop CLI](../spec/cli.md#native-safenet-etoken) before testing.

## Scope and credential handling

- The existing offline chain policy requires a current signing leaf issued by MDQSign under mdtrustca. The source of a driver download grants no trust to a certificate issuer. GlobalSign certificates and other chains outside this policy will not appear as eligible.
- Supported keys use RSA with exponent 65537 and a 2048, 3072 or 4096 bit modulus. The original MD 930 profile excludes 3072-bit keys. The leaf must permit digital signatures or content commitment. Native SafeNet document signing requires SHA-256 and PKCS#1 v1.5. The md940 also implements the captured SHA-1 MPass login contract (MSE algorithm reference `0x02`, full `DigestInfo` input), but only for the exact gated MPass request on a user-role identity; general SHA-1 stays refused. EC, FIDO, NFC, decryption and protected PIN entry are outside this implementation.
- The apps can optionally save native token PINs in separate family-and-role accounts. A browser must obtain fresh local approval before protected lookup. A dedicated signature PIN requires a separate approval and PIN entry or protected lookup for each document. Installed clients require fresh approval and accept a separately saved credential through a protected lookup. Some multi-file requests must be split. General SHA-1 XML requests are refused.
- Before submitting a PIN, the driver checks the reader, profile and exact selected certificate again. The native path also rechecks the key and PIN role. One attempt is allowed per operation. A missing reply is an uncertain outcome. Stop and check with the issuer before another attempt. Returned signatures must verify against the selected public key before use.

The exact Fusion token successfully logged into MPass through **Semnătura electronică** using
official MoldSign 2.4.14. The [vendor SHA-1 capture](reports/safenet-browser-auth-capture-2026-12-30.md)
established the md940 card contract, and the native driver-free SHA-1 MPass path is now implemented
in the Swift, Kotlin and both C# cores for that exact login request only. It is on by default in every app
under the owner's validation override of 2026-12-30, and the desktop apps have a setting that turns it off. A token
in a phone can also answer that login for a paired computer. The user PIN can be saved after a verified login; it is
the same saved entry that document signing uses. The owner confirmed this login on real
devices on 30 December 2026. General SHA-1 signing remains refused. The compatibility work and native
web-login acceptance are tracked in the [web-login report](reports/token-web-login-acceptance-plan-2026-12-29.md).

An installed-client route also exists for hosts that prefer it; the apps use the built-in route.
It requires a compatible, separately installed SafeNet Authentication Client. The app checks the
MD 940 user role, exact certificate and installed IDPrime extension before approval. Each login
requires explicit approval. Enter the SafeNet Authentication Client PIN or unlock its separate
saved entry. Saving is optional and follows a verified signature. This PIN can differ
from the PIN used for native PDF signing. Never guess or reuse a saved PDF PIN here.
The first live Mac attempt failed during provider authentication and reported
a low attempt count afterward. Leave this option off pending verification. If the extension cannot identify the token or support the requested
operation, signing stops. A missing response after submitting a PIN can mean the token already
received it. Check the token before another attempt.

For this desktop option, start at [STISC downloads](https://semnatura.md/productsdownloads)
and find **Safenet**. Choose the supported operating system and processor architecture in the
[client downloads](https://support.globalsign.com/digital-certificates/manage-safeNet-eToken/safenet-drivers).
eSemnBun does not ship the client. If the token was already connected during Mac installation,
reinsert it once before starting a login. Do not remove it while an operation is in progress.
The installed-client route is unavailable in the mobile apps. The native SafeNet PDF, ePass2003 and eID reader
paths work independently of this installation.

## Saved PINs and device selection

Saving a native PIN is optional. **Remember PIN** during signing saves only after a successful
signature verified against the selected certificate. An explicit selected-device **Save PIN** action,
where offered, stores a double-confirmed entry through the existing protected-vault policy without
testing it against the token; it remains unverified until its first use. The user PIN and dedicated
signature PIN have distinct saved accounts. Public token
metadata stays separate from protected values and from saved eID/NFC identities. Before use the app
checks the exact live certificate, profile, key and role; a rejected, blocked or uncertain authentication
invalidates that exact saved credential and stops without retry. Saved entries remain removable while
the token is disconnected.

Apple and Android retain their existing protected authentication flows; modern Windows retains
Credential Locker and its verification prompt. Windows compatibility uses DPAPI and confirmation,
and Linux uses Secret Service and confirmation. A saved PIN does not grant signing consent.
Thales supports linked and unlinked PIN configurations, but the app never infers that user and
signature roles share a PIN or automatically reuses a value across roles.

Select the token in the stable Sign pager under **Card reader or USB token**. Saved eIDs outside a
reader keep their insertion guidance. Desktop attachment follows the existing reader-monitor and
startup preferences; Android can use the OS USB-device choice where supported. On iOS, open the
app and choose **Card reader or USB token**. A md940 token in a local reader offers a change of its user PIN in the
options menu, under the owner's validation override and confirmed by the owner on real tokens: see
[token PIN change](../spec/token-pin-change.md). For another role or profile, choose **How to change the PIN** for the applicable role. Use the
issuer-approved desktop manager and check whether the signature PIN is linked. Remove any affected
saved PINs on every device before using the token again. The [successful independent holder change and
Mac signing test](reports/safenet-desktop-hardware-2026-12-29.md#independent-holder-change-and-signing-acceptance-on-macos)
does not establish [issuer policy enforcement](reports/token-pin-change-feasibility-2026-12-29.md) inside eSemnBun.
A [vendor PIN-change capture](reports/safenet-pin-change-capture-2026-12-30.md) on 2026-12-30 confirmed the
md940 user-role change command, a non-consuming remaining-counter read and independent user/signature
values on the tested issuance. The complete issuer policy is still open.

## Native IDPrime driver

[ATR patterns](../spec/tokens/token-families.json) admit only the specified MD 930, 930 Plus and 940 layouts to discovery. The overlapping MD 840 identifier is excluded. The [OpenSC IDPrime implementation](https://github.com/OpenSC/OpenSC/blob/master/src/libopensc/card-idprime.c), [its PIN profiles](https://github.com/OpenSC/OpenSC/blob/master/src/libopensc/pkcs15-idprime.c) and [Microsoft's container file format](https://learn.microsoft.com/en-us/windows-hardware/drivers/smartcard/file-system-requirements) inform these interoperability choices.

The PC/SC transports use the negotiated protocol. On T=0, the two commands that send data and expect a response omit their trailing response length. The driver collects additional data with GET RESPONSE and never replays the original command. See [SCardTransmit](https://learn.microsoft.com/en-us/windows/win32/api/winscard/nf-winscard-scardtransmit) and the [OpenSC transport mapping](https://github.com/OpenSC/OpenSC/blob/master/src/libopensc/apdu.c). Android leaves APDU-level conversion to the reader. For a TPDU reader, Android handles known IDPrime T=0 contact profiles only when the reader advertises T=0 and can carry a full response. See the [USB CCID specification](https://www.usb.org/sites/default/files/DWG_Smart-Card_CCID_Rev110.pdf).

1. Select the IDPrime application. Read the active container records in `0204`, the MD 940 key map in `0005` when applicable and the file index in `0101`.
2. Resolve `mscp/kscNN` and `mscp/kxcNN` by their numeric container slot. Empty slots keep their index. Require an active matching container even on MD 940. This can omit identities on devices with incomplete maps. Bound and validate each DER certificate or compressed minidriver envelope. Reject ambiguous references.
3. On MD 930 the slot selects the exchange or signature key. MD 930 Plus has a single key reference per slot. On MD 940 require an explicit key and a known PIN role. The implementation treats index 1 as the user PIN and index 3 as the dedicated signature PIN. Other roles are refused. The issuer must confirm these mappings on hardware.
4. The native driver accepts 4–16 ASCII digits. MD 930 and 930 Plus use the unpadded user PIN. MD 940 pads to 16 bytes. VERIFY carries the PIN directly to the token over the local USB connection. Use only where the issuer permits this. Do not capture commands during login.
5. Select the key, check the SHA-256 digest echo and request the RSA signature. Reject a mismatch, truncated response or invalid signature. The [shared test vector](../spec/vectors/idprime.json) uses an existing synthetic test identity and a sparse directory. It contains no PIN or device capture.

## Optional installed client

The Java route first identifies a known ATR and releases the PC/SC connection. It then asks the installed client for identities on that reader. The SafeNet user PIN (Token Password) must fit the issuer's policy and the application's limit of 4–64 printable ASCII characters. No provider ships with eSemnBun and the application accepts no custom module path.

| System | Provider and checks |
| --- | --- |
| macOS | The installed SAC CryptoTokenKit extension must publish the expected PKCS11-Token class, exact slot and matching RSA signing identity. The app uses [Apple's smart-card APIs](https://developer.apple.com/documentation/cryptotokenkit/using-cryptographic-assets-stored-on-a-smart-card) and a fresh authentication context with interaction disabled. It relies on macOS extension registration. |
| Windows | The matching architecture of `eTPKCS11.dll` must load from the Windows system directory. |
| Linux | A system installation of `libeToken.so` must resolve to an approved root-owned library path. Flatpak normally cannot see the host library and omits this switch. |

The PKCS#11 adapters require a unique hardware slot, recognized provider metadata, public certificate objects with unique key IDs and a fresh public session. They refuse protected entry, locked, final-try and PIN-change states. After one user login they require exactly one matching RSA signing key and end their own session. The vendor's actual slot descriptions, model strings, macOS extension identifiers and PIN behavior still need device checks. Unsupported configurations stop without trying another provider.

## Hardware acceptance

1. Use a recoverable test token for each 5110 and Fusion configuration. Record only model, interface, OS and client version. Keep the certificate listing, serial numbers, raw traces, document and PIN private.
2. Check USB enumeration and certificate discovery without a PIN. Confirm that the expected current signing identity, PIN type and selected reader match the issuer's tools. Stop on any discrepancy.
3. With issuer confirmation, sign one disposable PDF. Independently check the RSA signature, certificate chain and timestamp. Repeat for SHA-256 XML and a locally approved browser request. Verify portal acceptance separately.
4. Test a renewal and a second reader. Remove or change the selected token before approval and confirm signing stops. Test wrong PIN, transport loss and exhausted counters only with the simulators.

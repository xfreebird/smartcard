# Feitian ePass2003 with STISC CardFS

**Supported natively in the apps and CLI.** The Swift, Kotlin and C# drivers support one or more signing
certificates on the STISC CardFS profile described below. They use the system reader or Android USB connection
directly, without loading a FEITIAN library. On 2026-12-29, the owner-authorized desktop check
signed and independently verified a PDF on macOS, Windows and Linux using one physical `40 08 18`
token, after correcting APDU length framing in all three cores. See the
[hardware report](reports/epass2003-desktop-hardware-2026-12-29.md) for the builds and limits.
Physical Kotlin/mobile acceptance remains open. A failed login
can consume a PIN attempt. Use a dedicated test unit with a known PIN and recovery process
for hardware acceptance.

| COS bytes in the ATR | Tag 80 of `0186` | Secure messaging | Drivers |
|---|---|---|---|
| `40 08 18` | `01` | AES-128 | Swift, Kotlin, C# |
| `40 30 18` | `00` | Two-key TDEA with retail MAC | Swift, Kotlin, C# (including Windows compatibility) |

The Swift driver has read the certificate from one physical token of each kind on macOS (Apple silicon),
without a PIN and without a FEITIAN library. On 2026-12-28 a local macOS build signed a PDF with the `40 30 18`
token. The app's validator and OpenSSL both accept the signature, which covers the whole file.
The C# desktop driver also passed the later `40 08 18` hardware check. The Kotlin port uses the same
synthetic vectors. On 2026-12-31 the Android app signed a PDF with the physical `40 08 18` token (OpenSSL accepts
the signature and rejects a changed copy) and the owner signed in on MPass with it. This token accepts CCID
IccPowerOff and still reports its card as active, so the Android driver resets it before it treats the login as
ended. A wrong PIN is refused with `6300`, which names no attempts count; every core reports
a wrong PIN without a number, and never retries. The `40 30 18` Windows/Linux paths
remain simulator-verified.

## Using a token

The supported native profiles use the separate **USB tokens** setting, enabled by default in
Settings/Preferences. An earlier explicit native-token opt-out stays off when migrated; turn it on
there when you want to use the token. Experimental recognition and installed-client gates remain
separate. On a phone or tablet, choose **Card reader or USB token** to use the USB connection.
The CLI uses the explicit `--epass2003` selector without requiring `--experimental-tokens`;
the compatibility flag remains accepted. Other token families and installed-client integrations
keep their own gates.

| Platform | Connection |
|---|---|
| macOS | PC/SC |
| Linux | PC/SC via pcsc-lite |
| Windows | WinSCard |
| iPhone or iPad | CryptoTokenKit with a compatible USB reader |
| Android | USB host, CCID |

1. Connect the token. Check that the OS exposes a reader and that the app shows the expected
   certificate. The app reads public certificate and key metadata without a PIN. An ATR match
   alone does not establish compatibility. A device may fail to expose a compatible reader,
   especially on a phone or tablet.
2. Choose the token on the signing screen. If it has a single eligible certificate, the app
   selects it automatically. When several qualify, choose one by holder, expiry and fingerprint.
   Review the document and enter the token PIN locally, or authorize use of a PIN you chose to save.
   A browser cannot supply it or reuse a previous PIN session. Browser signing requires the app's
   consent interface before any protected saved-PIN lookup.
3. Stop at the first error. A lost login response leaves the number of remaining attempts
   unknown. Check the device and its counter with the issuer before trying again.
4. Verify the resulting PDF or XML independently. When reporting a problem, share the platform,
   version, stage and error category. Keep certificates, documents, PINs and raw traces private.

The token signs PAdES and XAdES through the existing document writers. A paired computer can
also ask a phone with a connected USB reader for a signature. Each token session allows one
login and one signature. A paired computer receives the certificate and may label the
remote credential as a generic card. The apps stop the batch on a token failure. NFC, eID identity data,
file decryption remain unavailable for this USB profile. The apps and the CLI can change its user PIN (see below).

## Saved PINs and device selection

Saving a native token PIN is optional. **Remember PIN** during signing saves it only after a successful
signature verified against the selected certificate. An explicit selected-device **Save PIN** action,
where offered, stores a double-confirmed entry through the existing protected-vault policy without
authenticating the token to test it. That entry remains unverified until its first use. Public token
and certificate metadata is stored separately from the protected
PIN and from saved eID/NFC identities. Saved entries can be removed with the token disconnected.
The app checks the live certificate, profile, key and user-PIN role before use. A rejected, blocked or
uncertain authentication invalidates that exact saved credential and stops the operation without retry.

The platform's existing protection still applies: Apple uses protected Keychain authentication,
Android uses its authenticated Keystore flow, and modern Windows uses Credential Locker with its
existing verification prompt. Windows compatibility uses DPAPI and confirmation; Linux uses Secret
Service and confirmation. A saved PIN does not grant a website or paired computer permission to sign.

Keep the selected device in the Sign pager while preparing documents. A saved eID outside a reader
continues to show its connection or insertion guidance. Desktop token insertion follows the existing
reader-monitor and startup preferences. Android can offer the app through the OS USB-device choice
where supported. On iOS, open the app and choose **Card reader or USB token**.

The token's options menu offers its own PIN change in a local reader, under the owner's
validation override: see [token PIN change](../spec/token-pin-change.md). The owner confirmed it on real COS `40 08 18`
tokens. On COS `40 30 18` it has run on simulated tokens only.
**How to change the PIN** explains the holder procedure through the issuer-approved manager. After a change made
elsewhere, clear any affected saved entries on every device before reusing the token.

## Renewals and multiple certificates

| What the token contains | How eSemnBun responds |
|---|---|
| An expired certificate and a current eligible one | Only the current certificate is available for signing, even when it appears last. |
| Two or more eligible certificates | Select one in the app. The desktop CLI lists them with `cert` and signs only with the full SHA-256 fingerprint. A browser can request a specific certificate from the list and the app asks for local approval. |
| No eligible certificate | Signing is unavailable. Check the issuer, certificate dates and signing permissions. |
| Missing or conflicting key metadata | Discovery stops before login. No other container is tried. |

When several certificates qualify, the blue ePass2003 card shows their count. Open the selector
below it to compare holders, expiry dates and fingerprints. Once you choose, the card shows
the holder, issuer and expiry. The selector keeps the first 16 hexadecimal digits of the SHA-256
fingerprint visible. The app compares the full certificate again on the live reader.

Removing the token clears the local choice. A browser request
for a stale certificate cannot switch to a renewed certificate on the same device. Choose the
certificate on the phone before using the phone as a desktop signer.

## What the evidence establishes

A contributor supplied a macOS probe, file layout, redacted Windows signing session from
MoldSign 2.4.14 and an unsigned/signed PDF pair. The raw material stays private. The certificate,
document, object IDs, session values and actual PIN exchange have no place in a test fixture.
[The vectors](../spec/vectors/epass2003.json) use invented challenges, a fictional test PIN and a
counter pattern in place of the final RSA result. The simulator uses a locally generated RSA key.

| Check | Result |
|---|---|
| Device report | FS USB Token, USB `096E:0807`. The existing ePass2003 mask matches. Both supported ATRs are in [the shared table](../spec/tokens/token-families.json). |
| Session | The public AES profile reproduces both handshake cryptograms. All 45 unmasked protected replies authenticate, including responses after the omitted pair. |
| CardFS | The initial Swift implementation reproduced all five public file reads, parsed the directory and three objects and found a byte-for-byte match with the PDF signer. The issuer and root in the PDF match the bundled MDQSign and mdtrustca certificates. |
| Key and RSA input | Both the protected MSE command and PSO built from the PDF signed attributes match the trace. The 256-byte result equals the PDF signature and verifies with the certificate. |
| Signed revision | The input is an exact prefix. OpenSSL verified the detached CMS against the bundled root, rejected a one-byte edit and verified the timestamp signature. The SHA-256 timestamp imprint equals the hash of the RSA result. No revocation, TSA chain or portal check was performed. |
| Complete vendor PDF | A later revision appends DSS and CRL data. The whole-file check correctly reports `signatureValid=true`, `chainTrusted=true`, `contentIntact=false`. Keep [SEC-10](05-offline-validation.md) intact. |

## Independent evidence for the native driver

An [OpenSC hardware report from 16 December 2026](https://github.com/OpenSC/OpenSC/pull/3835#issuecomment-7776551161)
matches our entire ATR, including COS bytes `40 08 18`, and USB ID `096E:0807`. On Linux the
tester reported successful login, an RSA signature verified with OpenSSL and a validated
PAdES PDF. That token had two containers, with one expired certificate and one current
certificate. Our simulators cover that scenario. The issuer configuration, PIN policy and
actual file layout still need verification with a physical STISC token.

The [tested OpenSC revision](https://github.com/OpenSC/OpenSC/blob/c17ac3385925ad8560655be45ae7e2cfef5f38fa/src/libopensc/pkcs15-entersafe-mscp.c#L59)
sets PIN reference 1. Its [external authentication routine](https://github.com/OpenSC/OpenSC/blob/c17ac3385925ad8560655be45ae7e2cfef5f38fa/src/libopensc/card-epass2003.c#L3177-L3207)
matches the OpenSC 0.27.1 routine used as the reference for the Swift pilot.
The [proposed MSCP adapter](https://github.com/OpenSC/OpenSC/pull/3835) is especially useful
when a token has been renewed. Its
[container map reader](https://github.com/OpenSC/OpenSC/blob/c17ac3385925ad8560655be45ae7e2cfef5f38fa/src/libopensc/pkcs15-entersafe-mscp.c#L470-L514)
pairs key handles when more than one identity is present. Our supported profile requires
explicit object IDs and direct key handles. Some layouts supported by OpenSC may lack these
attributes. We leave such layouts unsupported to avoid guessing which key belongs to a certificate.

Static inspection of the supplied FEITIAN packages gave three additional checks.

- The Windows minidriver INF matches our ATR mask. The Windows provider and universal
  macOS Castle library use the system smart-card interface.
- All ten standard PKCS#11 attribute numbers in `EPass2003Objects` match both Linux SDK
  headers. The SDK's `CKA_REAL_KEY_INDEX` is a different attribute from the CardFS handle.
  Keep the handle check specific to the observed layout.
- The Linux and Mac examples read certificate attributes and query PIN counters without
  calling `C_Login`. Their signing demo delegates authentication to the vendor library and
  creates and deletes key objects. Do not run it on an issued token. Neither the headers
  nor the samples document the PIN exchange for this card.

## User PIN metadata

The local, one-use driver operation rechecks the exact profile,
the reader and the exact current signing certificate before reading the two-byte
file `2003/9F00`. The [OpenSC MSCP implementation under review](https://github.com/manoelnetoufc/OpenSC/blob/4f199f22a7199b39a0f9ac8eb3424752ba924bbb/src/libopensc/card-epass2003.c#L3369-L3389)
uses its first byte as the configured retry limit. On the tested device that byte
was 10. The driver leaves the other byte uninterpreted and the remaining count
unknown. This read never authenticates the holder. It ends the session even on
error. Signing, discovery and web requests never need this file.

Windows MoldSign 2.4.14 listed one matching signing certificate through its
signed FEITIAN provider. Its user-change form required at least eight digits.
The provider reported a minimum of eight, a maximum of 255 and a change-required
flag. The native driver accepts at most 16 characters. A value above that bound
could leave the holder unable to sign in eSemnBun. No low, final-try or locked
warning was present. The [PKCS#11 specification](https://docs.oasis-open.org/pkcs11/pkcs11-spec/v3.1/os/pkcs11-spec-v3.1-os.html)
allows providers to omit low and final-try warnings. A clear flag cannot give
an exact retry count.

The owner then changed the PIN successfully through the Windows application.
The change-required flag cleared. The certificate and configured maximum
matched before and after. Native Mac PDF signing and MPass login passed with
the changed PIN. See the [hardware report](reports/epass2003-desktop-hardware-2026-12-29.md#holder-change-and-post-change-acceptance).

These observations cannot authorize a native PIN update. See the
[holder-change contract](../spec/token-pin-change.md) for the remaining checks.
A [Windows vendor capture](reports/epass2003-pin-change-capture-2026-12-30.md) on
2026-12-30 established the change wire contract (challenge–response auth at ref
`0x81`, `9F00` maximum read-echo, proprietary `80 E5 04 01` digest write) and
recorded the macOS `libcastle` framing blocker. Every core and CLI now implements that
holder change (`pin status/change --epass2003`), with simulator tests. It is on under
the owner's validation override of 2026-12-30. The issuer policy, the non-consuming
remaining probe and per-platform acceptance are still open, so use a dedicated test token.

### PIN change on COS `40 30 18`

Every core sends this model the same change as `40 08 18`, inside its TDEA channel. **No change has been made on a
physical `40 30 18` token, and no vendor change was captured on one.** The support rests on these points:

- PDF signing on a physical `40 30 18` token uses the same PIN login: role 1, reference `0x81`, the same answer to the challenge.
- OpenSC 0.27.1 has one path for both ciphers in `card-epass2003.c` (`external_key_auth`, `get_external_key_maxtries`,
  `update_secret_key`). The cipher changes only the channel around the commands.
- The layout under `2003` is the same. `9F00` was read on a `40 08 18` token only.

Still unknown, and what the driver does about it:

| Question | If the token disagrees |
|---|---|
| Is `2003/9F00` there, with a maximum of 1 to 15? | Stop. No PIN was sent. |
| Does it accept the status question, a login command without data? OpenSC seals it over one block for this model; our cores add a padding block, which the `40 08 18` token accepts. | Stop. No PIN was sent. |
| Does it accept the `80 E5 04 01` write? | The result is reported as unknown, and nothing is repeated. |

First check on a real token: `esemnbun pin status --epass2003` with the reader and certificate. It reads `9F00` and needs no PIN.
Then the owner makes one change with a dedicated test token.

## Check a token without a PIN

In the macOS, Linux or Windows CLI, use the exact reader name from the first command.
Close other programs that have the token open. The second command takes exclusive PC/SC access,
opens secure messaging, reads public metadata and disconnects with an unpower request.
It does not issue a PIN challenge, select a signing key or sign. The output contains personal
information. Keep it local. For feedback, report only success or the failure stage.

```sh
esemnbun readers
esemnbun cert --epass2003 --reader "<reader name>"
```

The regular device probe remains unauthenticated and cannot perform this certificate check.
For a dedicated test token, follow the [CLI instructions](../spec/cli.md#feitian-epass2003)
for PDF, XAdES, DigestInfo or detached CMS signing. Each command requires the reader and the
SHA-256 fingerprint from this check. Use the hidden prompt or explicit redirected PIN input.
The eID environment variable `MSIGN_PIN` is ignored for the token.

## Protocol for the observed profile

1. Require an exact ATR. Before any SELECT, obtain `0186` with GET DATA. Require the 17-byte
   AES profile with secure messaging enabled. The two bytes of tag 81 vary. For COS `40 30 18` require
   the 35-byte TDEA profile: tag 80 is `00` and tags 85 (10 bytes), 86 and 87 follow. Reject other
   profiles and a profile that does not belong to the ATR.
2. Send INITIALIZE UPDATE with a fresh eight-byte host challenge. Require the 28-byte reply and
   verify the card cryptogram before host authentication. The transport profile follows the
   [OpenSC ePass2003 implementation](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/card-epass2003.c).
   Its transport parameters are public. They do not establish the holder's identity.
3. For this profile the host MAC followed by eight zeros initializes the counter. Increment it
   once per command and use the same value for the reply. Authenticate the protected header and
   objects using the first eight bytes of the final AES-CBC block. Use zero IV for object encryption.
   Require protected status 99, matching outer status, valid MAC and strict padding before use.
   Reject bare status, truncation, a failed MAC or disagreement. Never reconnect or retry.
   The TDEA profile uses eight-byte blocks and padding. Two ECB blocks derive the session key and the
   cryptograms keep the last block of the full TDEA-CBC. The host MAC alone initializes the eight-byte
   counter. Protected messages use the ISO 9797-1 algorithm 3 (retail) MAC with the counter as IV.
   The outer APDU uses matching short or extended Lc/Le fields. A large expected response requires
   extended Lc even when the protected command is small; an extended command with an outer Le
   uses two bytes for it. DO97 retains the original expected length and authenticated encoding.
   The 0.2.27 macOS CLI failed before login because these length formats were mixed. The corrected
   framing passed the desktop hardware check; the published 0.2.27 downloads remain unchanged.
   [Its vectors](../spec/vectors/epass2003-tdea.json) come from an independent implementation.
4. SELECT `2003` directly, checking the DF name `ENTERSAFE-ESPK` and FCI. Read EF `6F01` (1,500
   bytes). Each 30-byte record has a little-endian FID, directory (10), filename (13), access byte
   and little-endian used and allocated lengths (2 each). Validate the whole directory before
   reading metadata. Accept up to seven complete sets of `pkcs11` objects with four-digit
   suffixes. Certificate files use `24C0–24DF`, public keys `2480–249F` and private key
   metadata `24A0–24BF`. Check FCI size and FID, bound each read to 4,096 bytes total and
   each READ BINARY chunk to `0738`. Never open a private key file.
5. Parse the little-endian PKCS#11 attributes beginning with CKA_CLASS. Match certificate,
   public key and signing key metadata by unique, nonzero CKA_ID (1–64 bytes). Verify the
   RSA-2048 modulus and exponent against the certificate. File order and numeric suffixes
   do not select keys. Require unique aligned public and private handles. For multiple
   containers, cross-check all direct handle pairs against `internal/containermap` (`2420`)
   when present. After its 32-byte header, each 24-byte record begins with a little-endian
   private and public handle. Reject duplicate, incomplete or conflicting mappings. Exclude
   non-signing keys and credentials requiring an additional login.
6. Require the selected certificate (exact DER in apps, SHA-256 in the CLI), MDQSign chain
   and validity period before login. The capture shows an eight-byte challenge then EXTERNAL AUTHENTICATE at
   reference `81`. The answer and reply are redacted. The drivers implement the
   [OpenSC external-key method](https://github.com/OpenSC/OpenSC/blob/0.27.1/src/libopensc/card-epass2003.c#L3124-L3153)
   with a conservative limit of 4–16 printable ASCII characters for the PIN.
   This profile requires a SHA-1 digest and TDEA for the single eight-byte PIN challenge.
   Only the underlying legacy primitives are shared with existing compatibility code.
   The ePass2003 protocol supplies its own key, separate from travel document BAC.
   If a provider refuses the operation, stop before sending the authentication command.
   The PIN digest and response must never be stored or logged. The secure channel stays
   on AES-128. This compatibility requirement does not apply to SafeNet signing.
   The [original OpenSC test](https://github.com/OpenSC/OpenSC/pull/3835) used COS `01 00 11`.
   The later test on `40 08 18` above reports different vendor and OpenSC PIN limits.
   Do not infer the issuer's PIN policy from the ATR.
7. After success, use MSE `22 41 B8` with algorithm `84` and the selected private handle in tag 81.
   The supported private handles run from `A020` to `A0E0` in steps of `20`.
   PSO `2A 80 86` consumes a full 256-byte EMSA-PKCS1-v1_5 block over a canonical SHA-256
   DigestInfo or the legacy SHA-1 DigestInfo used for some portal XML requests. Check the
   signature against the selected certificate before returning it. Close the token session
   before contacting the timestamp service.

## Hardware acceptance still required

On each platform, start with discovery and confirm the certificate, supported reader, issuer
and key mapping. On a dedicated unit, confirm the authentication mechanism and PIN policy with
the issuer. Check the retry counter before and after a single authorized signature. Independently
verify a fresh PAdES-T with OpenSSL and iText, confirm the timestamp imprint, reject a changed
document and test portal acceptance. Repeat with XAdES and test mobile USB compatibility and
session teardown. Confirm the renewed certificate and verify signatures from both keys on
a token with two eligible certificates. Test wrong PINs and transport failures only with the simulators.

The three test suites use [synthetic vectors](../spec/vectors/epass2003.json) and test keys.
For Swift run `swift test --filter EPass2003` in `swift/MoldSignKit` and
`scripts/test-portable-macos.sh --filter EPass2003` from the repository root. The Android
core and Windows portable test suites cover the corresponding Kotlin and C# drivers.

## Contribution and portability

The COS `40 30 18` support, synthetic TDEA vectors and certificate company display originate
from [asimionese, PR #41](https://github.com/xfreebird/smartcard/pull/41). The Kotlin and C# ports
retain the same exact ATR/profile binding, one-attempt login policy and certificate selection.
Windows 7–8.1 shares the C# transport driver but has its own certificate and bridge presentation.
The full subject organization is retained for certificate details and the bridge; only display
labels omit MDQSign's trailing 13-digit IDNO. Names never select a certificate or authorize a PIN.

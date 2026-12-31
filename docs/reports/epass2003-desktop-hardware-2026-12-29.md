# ePass2003 desktop hardware acceptance — 29 December 2026

The owner's connected COS `40 08 18` / AES token successfully signed one synthetic PDF on each of
macOS, Windows and Linux. Each platform used one PIN attempt. Independent checks accept all three
PDF signatures and their timestamp signatures and reject a changed document. No wrong-PIN,
reset-after-login, key-generation or token-writing test was performed.

## Failure found and corrected

The published 0.2.27 macOS CLI detects the `FS USB Token` reader but fails during certificate discovery
with “Card not responding.” A PIN-free, metadata-only check established that profile selection,
secure-channel setup and file selection succeed. PC/SC returns `80100016` on the first large READ BINARY.

The driver encoded a small protected command with a short Lc and a two-byte outer Le. It also appended
a one-byte outer Le to an extended RSA command. ISO 7816 requires the Lc and Le formats to agree.
[Oracle's APDU encoding reference](https://docs.oracle.com/en/java/javacard/3.1/guide/extended-apdu-format.html)
describes the rule. Matching those lengths restored certificate discovery and signing on macOS.
The released Windows CLI could already read the same certificate; its PC/SC stack accepted the earlier framing.

The correction is shared by Swift, Kotlin and C#, including the Windows 7–8.1 core. DO97 retains its
original expected length and authenticated encoding. The AES/TDEA synthetic PSO vectors now include
the two-byte outer Le. Simulators enforce matching formats, and each core has explicit 255/256-byte
read-boundary and extended RSA-command checks. The certificate binding, protected-response checks,
one-login/one-signature session and stop-on-unknown-PIN-outcome behavior are preserved.

## Physical checks

The token identifies as USB `096e:0807`; its exact ATR matches the supported AES profile. All three
systems read exactly the same eligible certificate DER. Certificates, documents and diagnostic
artifacts remain private. The PIN was supplied through hidden input and child-process stdin.

| System | Tested implementation | Result |
|---|---|---|
| macOS 27, Apple M2 | Swift CLI, native PC/SC and CommonCrypto/CryptoKit | Certificate discovery and one PDF signature pass after correction. |
| Windows 11 ARM64 VM | Release-mode C# CLI on .NET 10 ARM64, native WinSCard | Certificate discovery and one PDF signature pass after correction. The signed published x64 CLI also passes PIN-free discovery under emulation. |
| Fedora 44 ARM64 VM | Native Swift 6.4.1 CLI, pcsc-lite/libccid and OpenSSL | Certificate discovery and one PDF signature pass after correction. |

Application source was 0.2.27 (`bc2ad87c1838161ff766a0652096a7389a4d227a`) with the framing correction
and matching test/vector updates. No GUI, installed FEITIAN cryptographic library or browser was used
for signing. Windows and Fedora used the existing owner VMs with USB passthrough. macOS administrator
authorization was required for QEMU to configure this smart-card device; a normal-user attachment
exposed the USB descriptor but left the interface unconfigured. Both VMs were shut down cleanly and
the token returned to macOS.

For every output, independent pikepdf/qpdf and pypdf checks accept its structure and find one signature.
The unsigned test PDF is an exact prefix. The byte ranges start at zero, exclude exactly the signature
contents and end at the end of the file. OpenSSL accepts the detached CMS and rejects a changed byte.
It also accepts the RFC3161 token's signature; the token's SHA-256 message imprint matches the hash
of the card signature. Timestamp-chain trust and revocation were not checked. The application's offline
validation reports a valid, intact, trusted signing chain; this does not establish portal acceptance.

## Regression checks and limits

| Check | Result |
|---|---|
| Swift ePass2003 tests, Apple crypto | 43 passed |
| Swift ePass2003 tests, portable OpenSSL on macOS | 43 passed |
| Native Fedora ePass2003 tests | 12 passed; Apple Security-dependent signing simulators are unavailable there. |
| C# ePass2003 tests | 47 passed on macOS and 47 on Windows. |
| Kotlin ePass2003 tests | 27 passed |
| Windows net461 Framework smoke | x86 and x64 builds and execution passed on Windows 11/.NET 4.8. |

The original run establishes the tested single-container AES desktop PDF path. It does not establish native
Windows 7/8 execution, Linux x86-64 distribution execution, mobile USB acceptance, other token
generations, hardware multi-certificate selection or other untested formats/platforms. The later Mac
browser acceptance below establishes that additional recorded path only.
The contributor's earlier macOS TDEA evidence remains documented separately in
[the protocol guide](../epass2003.md), with credit to [asimionese](https://github.com/asimionese).

The published 0.2.27 downloads have not been replaced. The corrected implementation requires a new build/release.

## Native eSemnBun MPass acceptance

The same physical AES token subsequently completed a genuine production MPass **Semnătura
electronică** login through the macOS eSemnBun Debug 0.2.28 (1) candidate. The app executable's
SHA-256 was `823a2d549ef79c66ce1d49e6cf0a9a43c1b6ea60f410fce791db87bc0e037710`.

The normal portal certificate list displayed the expected identity and fingerprint. eSemnBun required
fresh native approval showing the MPass origin, selected identity and document summary, then one
manual ePass2003 PIN submission. The unchanged portal SHA-1, Embedded XAdES-T operation completed,
and the browser reached the expected authenticated profile. Sign-out returned to the public login
page. No account change, PIN change, automatic retry or saved-PIN lookup occurred.

The candidate used isolated preferences and the development Keychain namespace. This proves the
recorded Mac native browser path, not protected PIN saving/reuse, mobile login or live browser
acceptance on Windows/Linux. Holder/profile data, certificate material, challenge and session values
remain outside committed evidence. See the [cross-token web-login report](token-web-login-acceptance-plan-2026-12-29.md).

## Official MoldSign provider discovery

With only the ePass2003 passed through to Windows 11 ARM64, the installed MoldSign
Server 2.4.14 listed one FEITIAN identity through its local certificate endpoint.
The certificate matched the exact DER from the independent Mac read. The server
reported a trusted certificate and a private key. The FEITIAN provider's
Authenticode signature was valid. This check requested no PIN and performed no
login, signing operation or PIN change.

The owner saw only SafeNet in the Mac MoldSign Server 2.4.12 card list when both
devices were connected. The Mac FEITIAN module's public slot list did not supply
a unique reader binding. This difference does not affect the independent native
Mac ePass2003 login result above.

## Holder change and post-change acceptance

With only the selected ePass2003 in the Windows 11 guest, the owner changed its
user PIN once in MoldSign Server 2.4.14. The signed FEITIAN provider exposed
one exact reader. Its public change-required flag was set before the operation
and clear after the success dialog. No low, final-try or locked warning was
reported. The signing certificate matched byte for byte across the change.

The Mac native driver read a configured maximum of ten attempts both before
handoff and after the guest shut down. This public value gives no remaining
count. The Mac CLI then signed one synthetic PDF with the changed credential.
Independent checks accepted the expected signer, CMS, timestamp signature and
imprint, and rejected changed content. Chain trust and revocation were outside
this check.

With both devices present, the Mac candidate selected the same certificate
under **Semnătura electronică**. One manual approval reached the authenticated
MPass profile. Signing out returned to the login page. There was no saved-PIN
lookup or test of the previous value. This validates interoperability after an
official holder change. eSemnBun performed no PIN write.

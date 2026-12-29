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

This establishes the tested single-container AES desktop PDF path. It does not establish native
Windows 7/8 execution, Linux x86-64 distribution execution, mobile USB acceptance, other token
generations, hardware multi-certificate selection, XAdES/digest signing, GUI or portal behavior.
The contributor's earlier macOS TDEA evidence remains documented separately in
[the protocol guide](../epass2003.md), with credit to [asimionese](https://github.com/asimionese).

The published 0.2.27 downloads have not been replaced. The corrected implementation requires a new build/release.

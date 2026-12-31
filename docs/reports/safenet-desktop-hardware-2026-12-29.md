# SafeNet Fusion desktop hardware acceptance

Date: 2026-12-29. Work toward 0.2.28 is still in progress. This report separates physical signing, native application fixtures and the official vendor comparison.

## Device and scope

The owner connected a SafeNet eToken Fusion USB device (`08e6:34d2`), matching the supported native IDPrime `md940` profile, and authorized use of its PIN for validation. The signing certificate read on Windows matched the complete DER selected on macOS. No holder, certificate, PIN, session cookie, challenge or raw protocol trace is included here. Private evidence remains in ignored local storage.

Each signing row below used one correct PIN submission and one synthetic one-page PDF. There was no wrong-PIN result, uncertain authentication result or automatic authentication retry. No PIN change, security-mode change, key creation or key deletion was performed.

## Physical PDF results

| Execution environment | Tested binary | Result |
| --- | --- | --- |
| macOS 27, Apple silicon | Preserved released CLI, native IDPrime adapter | Certificate discovery and PAdES-T passed |
| Windows 11 ARM64 | Released x64 NativeAOT CLI under emulation | Certificate discovery and PAdES-T passed |
| Windows 11 ARM64, .NET Framework 4.8 | Windows 7–8.1 compatibility CLI, x86 | Certificate discovery and PAdES-T passed |
| Windows 11 ARM64, .NET Framework 4.8 | Windows 7–8.1 compatibility CLI, x64 | Certificate discovery and PAdES-T passed |
| Fedora 44 ARM64 | Candidate native CLI with the Linux transaction correction below | Certificate discovery and PAdES-T passed |

Independent OpenSSL verification accepted all five completed PDF signatures and rejected changed document content. The embedded RFC3161 timestamp signatures verified, and each SHA-256 message imprint matched its document signature. Separate pikepdf and pypdf checks accepted the PDF structure, the original bytes remained an unchanged prefix, exactly one signature field was present and its ByteRange covered the full signed file except its own Contents. These checks did not establish certificate-chain trust or revocation status.

### Linux reader ownership correction

Before any PIN submission, the candidate CLI's certificate command failed with a sharing violation. GNOME's standard `gsd-smartcard` monitor retained shared PC/SC connections to this recognized IDPrime. Stopping the old eSemnBun background process did not remove the conflict; the native CLI itself requested an exclusive connection.

The Linux CLI now selects a shared connection from the outset and requires a held PC/SC transaction before any native driver discovery command. There is no exclusive-to-shared fallback. A missing transaction stops before discovery/PIN; unpowering at teardown still clears token authentication. macOS retains its exclusive native CLI connection, and installed-client handoff remains separate. Certificate discovery then matched the exact baseline DER, and one authorized signature passed with `gsd-smartcard` still running. No operating-system smart-card monitor or security policy was disabled.

The compatibility executions prove the recorded x86/x64 binaries on Windows 11's installed Framework. They do not establish physical acceptance on Windows 7, Windows 8, Windows 8.1 or a native 32-bit operating system. Linux x86-64 distribution packages and physical app-vault/biometric workflows are separate acceptance items.

## Official MoldSign MPass comparison

The owner authorized testing this exact device with the vendor application. The official STISC MoldSign 2.4.14 installer was downloaded from the vendor site, checked independently and with Windows Authenticode, and installed after the owner's explicit administrator-elevation approval. Installer SHA-256: `769b9ed7593d46fd5c0ce3a46bad1e57d28e3d4b907fd30cc9a10f1da5c5f4c2`.

The vendor server alone owned the loopback signing ports during the test. Its PIN-free certificate response listed one trusted private-key identity, with the exact DER already selected for our physical PDF tests and provider `eToken.dll-0`. A temporary loopback-only SSH forward connected the Mac browser to that Windows vendor server without changing TLS validation or the portal request.

The normal production MPass **Semnătura electronică** method requested its genuine SHA-1, Embedded XAdES-T login operation. After one native vendor PIN submission identifying `https://mpass.gov.md`, the browser reached the authenticated profile. The session was then signed out and the public login page confirmed. No profile changes were made and no login output or profile data was retained as a fixture.

This establishes successful **vendor** SafeNet MPass login. Our current native IDPrime adapter accepts SHA-256 only and refuses that SHA-1 request before PIN entry. The vendor result demonstrates a compatibility gap in our implementation; it does not by itself establish a native card-command mapping. Supported-interface investigation and native login acceptance remain open. Do not describe SafeNet MPass support in eSemnBun as completed until that separate gate passes.

See the [web-login investigation](token-web-login-acceptance-plan-2026-12-29.md), [SafeNet profile guide](../safenet.md), and [PIN-change research](token-pin-change-feasibility-2026-12-29.md).

## Owner PIN change in official MoldSign Server

After the signing and login tests, the owner changed the SafeNet PIN in MoldSign Server 2.4.12 on macOS. The app reported success. A local observer bound to the previously identified physical reader and the official Thales module independently recorded one invocation of the PKCS#11 holder-change operation (`C_SetPIN`) and a successful return (`CKR_OK`). The observer issued no device commands and read neither PIN buffer. Only exchanges during that operation were counted. All 33 were opaque to the metadata filter.

This confirms the vendor workflow on this token. It leaves the native command sequence, retry policy and linked-role scope unresolved. There was no follow-up authentication after that vendor operation. The later OpenSC operation and signing test below are separate. Any previously stored copy of the old PIN must be removed before reuse.

### Independent post-change checks on macOS

A public-only query through the same Thales provider matched the original reader, token,
certificate DER and public key identifier after the owner's change. A second read using
OpenSC 0.27.1 matched the same certificate. Its public status query identified the user and
signature roles, each with more than one reported attempt left. This check supplied no PIN.
The issuer's retry maximum, linked mode and new-PIN policy remain unknown.

The original monitor had grouped nonzero class bytes together. A separate public-certificate
read classified [ISO logical channels](https://docs.oracle.com/en/java/javacard/3.1/guide/interindustry-space.html)
without reading command bodies or response bytes. Among 13 exchanges, 10 headers indicated
secure messaging, two were proprietary and one was reserved. None identified a plain
interindustry command. This was a different operation. Those categories cannot retrospectively
classify the 33 exchanges from the holder change.

### Independent holder change and signing acceptance on macOS

With the same dedicated test device connected, the owner used OpenSC 0.27.1 to
change the IDPrime MD 940 **user PIN** once. The local test first required the
same reader, exact public certificate and user profile. Both public PIN status
records showed more than one remaining attempt. The owner entered the values at
OpenSC’s private prompts. The tool returned success and the owner confirmed it.
MoldSign and the Thales module did not perform this operation. No protocol trace
was collected.

The public certificate still matched after the change and both roles still
reported more than one attempt left. The Mac eSemnBun Debug CLI then selected
the same certificate by SHA-256 and signed one synthetic PDF with the new PIN.
The CLI executable SHA-256 was
`e62058ae48e29000fa9418f3309fccc154e2f47a53063d438d3f08c6953c1ae7`.
Independent OpenSSL checks accepted the CMS signature, rejected changed content
and verified the timestamp signature and message imprint. The two PDF parsers
confirmed the structure, original prefix and complete byte coverage. Certificate
chain trust and revocation were outside these checks.

This establishes holder change with OpenSC and subsequent signing with eSemnBun
on this device. It does not establish a change inside eSemnBun, the separate
signature PIN’s value, linked mode, retry maximum, policy compliance or other
platforms. The experiment did not test the old value. See the
[policy and role limits](token-pin-change-feasibility-2026-12-29.md#safenet-role-and-policy-are-part-of-the-operation).

## Candidate application validation

The candidate adds protected, exact-certificate/family/PIN-role saved accounts, revocation of pending saves, native token preference migration and selected-device options. Tests use synthetic identities and in-memory or isolated storage; they are not physical Keychain, Windows Hello, Secret Service or Android biometric proof.

The candidate Windows snapshot built its managed CLI and WinUI Release/Debug targets plus compatibility App, CLI and Framework smoke targets for x86 and x64. Native focused tests, both Framework smoke/preview runs and fictional connected/saved-card UI journeys passed. Android's mixed-token/saved-eID carousel was checked with actual emulator gestures on phone and tablet; [before/after evidence](token-promotion-audit/after/README.md) identifies the fictional fixtures and limits. Final source CI and release/package verification remain required.

## Mac MPass authentication refusal after the OpenSC user change

The installed SafeNet Authentication Client 10.9 CryptoTokenKit extension
exposed the expected hardware key, exact certificate and requested operation.
With both tokens attached, the Mac candidate matched the chosen SafeNet
certificate at consent for the production MPass site. One fresh submission
using the credential that had worked for native PDF signing failed during
provider authentication. CryptoTokenKit reported authentication failure and
the provider reported an incorrect PIN. No login succeeded and no retry was
made. The temporary test preference was removed after quitting the app.

OpenSC read-only status showed three user attempts and two digital-signature
attempts remaining. The provider flagged a low count. The owner checked
Thales Tools on the same Fusion CC. It displayed two of three attempts for
both Token Password and Digital Signature PIN, five of five for both recovery
roles and administrator unlock. The tools disagree on the user counter.
Treat both holder roles as having reduced attempts. No immediate pre-call
snapshot establishes which role changed. No linkage between roles or mapping
from the local certificate to the provider's login credential can be inferred.
The official Windows login predates the independent holder change. Do not
try previous values, reset or initialize the token as a diagnostic step.

## Official Mac PDF comparison after the authentication refusal

The owner disconnected the other USB token. The local native certificate and
the sole signing identity advertised by official MoldSign Server 2.4.12 both
matched the baseline SafeNet certificate exactly. The owner reported trying
both known PINs in the official application and subsequently confirmed the
MoldSign PIN was correct. Record that as holder confirmation. PDF completion
remains unverified because the selected folder contained only the unsigned
original. This comparison supplies no evidence of a wrong MoldSign PIN.

The Mac application logged a Java `ClassCastException` in
`PKCS11SecurityProvider.getPrivateKey`. The key store returned an IAIK RSA
public key where the application required a private key. This happened during
key lookup. The advertised private-key flag therefore cannot establish that
the application could actually sign. This is distinct from the earlier macOS
CryptoTokenKit authentication refusal. There is no evidence of key deletion.

Afterward, public status from the installed Thales provider no longer included
the low-count warning. On the exact token, OpenSC reported two user attempts
and three signature attempts. The earlier OpenSC read was three and two.
These snapshots cannot associate either submitted value with an outcome,
establish that both roles are linked, or confirm the remaining counts that
Thales Tools would display. No automatic retry, PIN reset, PUK operation or
token initialization was performed. Do not use a recovery operation to
diagnose a key-selection error.

## Native Mac app PDF after the provider tests

The owner selected a local PDF and signed it in the eSemnBun 0.2.28 Mac
candidate with only the SafeNet Fusion attached. The manual user PIN prompt
had saving off. The signed output preserved all bytes of the original. The
independent check confirmed the PDF structure and covered byte ranges, the
exact selected certificate as the CMS signer, SHA-256 signature integrity,
rejection of a modified byte, and the timestamp signature and imprint.
Certificate-chain trust and revocation were outside the check.

After this successful operation a read-only OpenSC check matched the same
certificate and reported three remaining attempts for each role. This verifies
the native user PIN path for PDF signing. It does not establish whether the
installed Thales provider will accept the same credential for MPass.

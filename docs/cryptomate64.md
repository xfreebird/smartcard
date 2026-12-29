# ACS CryptoMate64

**Experimental. No physical CryptoMate64 or installed ACS client has been tested with eSemnBun.** A recognized token can be identified without a PIN. Signing additionally requires a compatible installed provider, a supported signing certificate and local approval. Never guess which PIN to use.

## Which token

CryptoMate64 uses ACOS5-64 v2. The [ACS product specification](https://www.acs.com.hk/en/products/18/cryptomate64-usb-cryptographic-tokens/) describes the ACOS5 Client Kit and PKCS#11 support. The [PCSC-tools ATR list](https://pcsc-tools.apdu.fr/smartcard_list.txt) and the [independent driver’s profile table](https://github.com/carblue/acos5/blob/master/acos5/src/constants_types.rs#L96-L110) distinguish v2 from CryptoMate Nano / T2 (v3) and EVO (v4). Those other devices are outside this profile.

The [CCID descriptor](https://ccid.apdu.fr/ccid/readers/ACS_CryptoMate64.txt) identifies USB `072F:90DB`. The [shared recognition table](../spec/tokens/token-families.json) covers a public T=0 answer to reset (ATR) pattern. An ACOS5-64 card can have the same ATR, and issuers can customize it. [ACS describes programmable identifiers and access conditions](https://www.acs.com.hk/download-manual/1252/FSP-ACOS5-64-1.01.pdf#page=7). The ATR is a discovery hint. It cannot authorize a login or identify the signing key.

## Availability

| Environment | What the implementation permits |
| --- | --- |
| Windows app and CLI | Optional ACS module `acospkcs11.dll` in the Windows system directory for the process architecture. |
| Native Linux app and CLI | Optional `/lib/libacospkcs11.so` or `/usr/lib/libacospkcs11.so`. The adapter refuses Flatpak and Snap. |
| Standalone macOS app and CLI | Optional `/usr/local/lib/libacos5pkcs11.dylib` only when the process architecture, dependencies and macOS library validation allow it. |
| Mac App Store, iOS and Android | Recognition and masked diagnostics only. No ACS login. |

[STISC lists a Windows download for CryptoMate64](https://semnatura.md/productsdownloads). [RENIEC’s ACOS5-64 report](https://pki.reniec.gob.pe/dcdelivery3/pdf/rpt/acos5-64.pdf) documents the Windows module. The Unix paths come from [Open-EID’s PKCS#11 mapping](https://github.com/open-eid/chrome-token-signing/blob/master/host-shared/PKCS11Path.cpp). These paths do not establish current Linux or Apple silicon compatibility. The [older Mac library examined in the project](reports/additional-signing-devices-2026-11-27.md) was Intel-only and depended on an unavailable OpenSSL library.

The adapters accept only known system paths. Unix installations also need a root-owned module and trusted directory chain. No client is bundled or installed. Keep the operating system’s library protections enabled. An incompatible or missing module stops the operation.

## First use on a test system

1. In **Diagnostics**, check that **USB tokens (experimental)** is on, then enable the separate ACS client option. Native USB support starts on. ACS access starts off and requires its own permission even if SafeNet access is enabled. Mobile devices offer identification only.
2. Alternatively, use the [CLI](../spec/cli.md#experimental-acs-cryptomate64). Run `esemnbun readers --experimental-tokens`, then `esemnbun cert --experimental-tokens --cryptomate-client --reader "<reader name>"`. Keep the certificate listing private. The `probe` command skips all card commands on a matching ATR and never loads a client. Its `token-signing unsupported` line describes the native path.
3. Compare the selected reader, holder, expiry and SHA-256 fingerprint locally with the issuer’s client. Only current certificates allowed by the existing MDQSign issuer and RSA signing policy qualify. A renewed certificate needs its own selection.
4. Confirm the issuer’s user PIN policy and recovery procedure before testing one document. Each signature requires fresh approval and manual entry or a protected lookup of the CryptoMate PIN. The application accepts 4–64 printable ASCII characters and enforces the provider’s narrower limits. Saving is optional and requires a verified signature. Stop after an uncertain or rejected login.
5. Verify the signature independently against the selected certificate and check that a changed document fails verification. Confirm any timestamp and portal acceptance separately.

The initial reader profile uses `ACS CryptoMate64` and a decimal unit number on Windows. Unix accepts the base name with or without the PC/SC reader and slot suffix. The Windows name is inferred from the [ACS reader list](https://github.com/acshk/acsccid/blob/master/README) and [Windows naming convention](https://learn.microsoft.com/en-us/windows/security/identity-protection/smart-cards/smart-card-events#smart-card-reader-name). The client must expose one matching hardware slot, ACS metadata, a stable token serial and a public session.

The reader name, ATR, certificate and serial must remain consistent through approval and login. The serial comparison stays in memory. A swap stops login even when the new device has a copy of the public certificate. The adapter checks the selected certificate again before login, finds exactly one signing key by binary ID, and signs using SHA-256 and RSA PKCS#1 v1.5. A locked or final-attempt token, protected PIN entry, a preexisting login or ambiguous binding stops the request. The core verifies the response before use. There is no automatic retry, fallback to another provider or direct PIN command.

## Outstanding hardware checks

Verify actual reader strings, slot metadata, module architecture, certificate visibility, PIN prompts and client-side caching with the issuer’s supported configuration. Check a renewal and two connected readers. Exercise wrong PINs, final attempts and lost replies only with the simulators. Record only platform, device model, client version and outcome. Keep serials, credentials, certificates, document contents and traces private.

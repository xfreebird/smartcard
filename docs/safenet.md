# Experimental SafeNet eToken signing

**No physical SafeNet token has been tested with eSemnBun yet.** The drivers and provider integrations have offline tests. A wrong PIN or an incorrect assumption about the PIN role can consume a retry. Start with certificate discovery on a test token. Confirm the issuer's PIN policy and recovery procedure before attempting a signature.

## Which path to use

| Token presented to the system | eSemnBun path | Platforms |
| --- | --- | --- |
| Fusion Type A or Type C with a supported IDPrime profile | Native USB driver, `--safenet` | macOS, Windows, Linux, iOS and Android |
| 5110 series with a supported IDPrime profile, including compatible 5110+ variants | Same native USB driver | All five |
| Original 5110 with a known eToken Java profile | Optional installed SafeNet Authentication Client (SAC), `--safenet-client` | macOS, Windows and native Linux installations |
| Other profiles or unknown PIN roles | No signing | All |

The connector alone cannot identify the applet. Thales describes the USB options and several security configurations in its [Fusion specifications](https://cpl.thalesgroup.com/sites/default/files/content/brochures/FIDO2-security-keys-specifications-br.pdf#page=9) and [5110 series comparison](https://cpl.thalesgroup.com/access-management/authenticators/pki-usb-authentication/etoken-5110-usb-token). The [original 5110 policy](https://csrc.nist.gov/CSRC/media/projects/cryptographic-module-validation-program/documents/security-policies/140sp2825.pdf#page=8) describes the Java applet. The table above gives our intended coverage for matching profiles. No model name guarantees compatibility.

Native IDPrime support is on by default. If you turn it off, the app remembers your choice. You can change **USB tokens (experimental)** in **Diagnostics** under Settings or Preferences. On a phone select **Card reader** and connect a compatible USB reader or token. The OS must expose the smart-card interface. The original Java token requires a separate opt-in to **Use SafeNet Authentication Client** on a supported desktop with SAC already installed. This setting starts off. The two paths are independent. A failed operation never switches drivers.

Select the certificate by holder, expiry and SHA-256 fingerprint. An expired predecessor is skipped. When several certificates qualify, choose one explicitly. The card shows the signing identity and the selector keeps only the fingerprint prefix after selection. Check the full fingerprint locally with [the desktop CLI](../spec/cli.md#experimental-safenet-etoken) before testing.

## Scope and credential handling

- The existing offline chain policy requires a current signing leaf issued by MDQSign under mdtrustca. The source of a driver download grants no trust to a certificate issuer. GlobalSign certificates and other chains outside this policy will not appear as eligible.
- Supported keys use RSA with exponent 65537 and a 2048, 3072 or 4096 bit modulus. The original MD 930 profile excludes 3072-bit keys. The leaf must permit digital signatures or content commitment. SafeNet signing requires SHA-256 and PKCS#1 v1.5. EC, FIDO, NFC, decryption, PIN management and protected PIN entry are outside this implementation.
- The apps keep token PINs out of the saved eID PIN vault. A browser must obtain fresh local approval. Signature PINs and the installed client require fresh entry for each document. Some multi-file requests must be split. A SHA-1 XML request is refused.
- Before submitting a PIN, the driver checks the reader, profile and exact selected certificate again. The native path also rechecks the key and PIN role. One attempt is allowed per operation. A missing reply is an uncertain outcome. Stop and check with the issuer before another attempt. Returned signatures must verify against the selected public key before use.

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

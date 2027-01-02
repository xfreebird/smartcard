# Issuing-country and card-profile contract

Status: experimental, no physical Romanian card has been used. The [implementation notes](../docs/18-romanian-cei.md) say what each platform does. Everything here is proved with simulated cards only.

## The card says which card it is

There is no country setting, no experimental switch and no country selector. A person inserts or presents a card, or picks a saved one, and the app adapts. The country is a property of a certificate (`CertificateSummary.country` and its equivalents), never of the app. Stored preferences `romanianIDEnabled` and `cardCountry` from earlier builds are ignored and not written.

**Card in a reader.** Before any authentication the core decides the profile from what the card says:

1. A USB token (known ATR) is a token, as before.
2. The answer to reset contains `WMDA_ASP` (`57 4D 44 41 5F 41 53 50`): the Moldovan card. No other question is asked; its session starts with the same first command as always.
3. Otherwise ask, read-only: SELECT the IAS application `A000000077030C60000000FE00000500`, SELECT the Generic ADF, SELECT EF `CE8E`, READ BINARY two bytes. An outer certificate tag (`30`) means a Romanian CEI. Any refusal (a status other than `9000`, or another tag) means it is not one. A lost connection is an error, not an answer.
4. Not a CEI, and the answer to reset has the CEI's fifteen historical bytes `80 73 84 21 E0 55 69 78 00 00 80 83 07 90 00`: stop with "unavailable". Never start the Moldovan mutual authentication on a card that says it is Romanian.
5. Otherwise: the Moldovan session.

The probe sends no VERIFY, MSE, GET CHALLENGE, authenticate or sign command. A positively identified CEI never receives a Moldovan authentication command, and a Moldovan card never receives a CEI PIN reference.

**Card over NFC.** Nobody chooses a country before presenting a card:

1. The person chose a saved Romanian card, or the card's historical bytes are the fifteen above: the CEI path. It needs the card access number (CAN).
2. Otherwise read the Moldovan signing certificate in clear, as before. Success: the Moldovan path.
3. The card refuses that read and its historical bytes do not say Moldova: read EF.CardAccess (`3F00`/`011C`). PACE information there means a CEI.
4. A CEI without a known CAN ends the presentation with `accessNumberRequired`, before any PIN. The app then asks for the CAN together with the signing PIN on the ordinary PIN sheet and the person presents the card once more. This is the only repeated presentation, it is started by the person, and no PIN was sent in the first one.
5. A CAN the card does not accept is `accessNumberRejected`. It spends no PIN attempt. The app forgets the kept CAN for that card and asks again.

**Saved card.** A Romanian certificate is a saved card like a Moldovan one: same list, same picker, same default-card rule, same saved-PIN record keyed by the signing certificate (SHA-1 of its DER, the existing account). A newly registered identity retains the detected profile with its public certificate. Apple, Android and Windows check the recorded profile against the key when restoring the wallet. Legacy certificates without a profile use the old P-384/RSA hint until the next registration. A key type alone establishes no issuer trust. After the first NFC signature the CAN is kept with the saved card, on this device only (Keychain / Keystore / DPAPI / libsecret, not in a backup), so the next signature asks for the PIN only, or for Face ID when the PIN is kept. The CAN is printed on the card and is not a PIN; it is still never logged.

## One flow, adjusted by the card

The Romanian card uses the screens, sheets and steps of the Moldovan card. Only these things differ:

| | Moldovan card | Romanian CEI |
| --- | --- | --- |
| PIN sheet | 4 to 8 digits | 6 to 12 characters, titled "Signing PIN": six digits as issued, letters and signs when the holder changed it; over NFC one extra row for the CAN when it is not kept |
| PDF | PAdES with timestamp, RSA, SHA-256 | PAdES without a timestamp (baseline), ECDSA P-384, SHA-384; carries the two CEI authorities when they issued the signer |
| Other files | XAdES BES / T / C | XAdES BES with `ecdsa-sha384` (r‖s, 96 bytes); the forms with time and with validation data are not offered |
| Batch | one PIN entry | one PIN entry; a reader session and VERIFY per document; over NFC one PACE channel for the batch |
| Stamp | text, coat of arms, own picture | text, own picture, and the holder's handwritten signature read from the card; no Moldovan coat of arms |
| Saved PIN | yes | yes, the signing PIN only |
| Card details | MRZ scan, photo | CAN, photo and handwritten signature, from the same badge on the card face; over NFC, and through a reader as an attempt (see below) |
| Paired phone | yes | iPhone and Android over NFC or USB for macOS, WinUI and GNOME documents and approved MCP PDFs |
| Browser bridge, PIN change | yes | unavailable for CEI |
| HUB MAI login | no | Built-in browsers on Apple, Android, Windows 10/11 and GNOME with USB, also iPhone and Android NFC, authentication PIN of four to twelve digits |

A batch may not mix formats a card cannot make: before signing, "XAdES with time" and "XAdES with validation data" become plain XAdES for a CEI, and a handwritten-signature stamp is dropped for a card that is not the one it was read from.

**No timestamp.** A Romanian signature carries none, and nothing about it is sent to a timestamp service. The Ministry names no service; the one the app uses belongs to the Moldovan authority, which Romanian and European validators do not trust, so its token would make a signature look worse there, not better; ID Signer adds none either. The signing time is the clock of the device. The core refuses the forms that need a timestamp for a CEI (`unavailable`) before the card is asked anything, and the progress has no timestamp step. The validators still read a timestamp that another program put on such a signature.

**Initial registration on a phone.** When no identity is selected, the existing scan action first looks for valid Moldovan TD1 rows. A standalone six-digit CAN in two camera frames or one user-selected photograph opens an editable review. The person starts the read. There is also a manual CAN action. The CEI read registers the public signing certificate and retains the CAN on success without sending a PIN. Saving the photo and details and saving handwriting to Custom images are separate actions. A selected identity requires an exact certificate match. Forgetting the card removes the access number, protected copies and registration.

**Photo and handwritten signature: over NFC, and through a reader as an attempt.** The card is one chip with two channels, and it decides for each channel which of its applications answer. Other programs report that the travel application, which holds the photo and the handwritten signature, answers over the contactless channel only; no card was asked by this project. So the apps read them over NFC, and with the card in a reader they ask the same way, with the CAN and no PIN: one attempt for each press of the button, nothing repeated. When the card refuses on the way to the travel application, the read ends with its own result (`contactlessOnly` in Swift): a refusal by status word of EF.CardAccess, of the PACE set-up or one of its steps, or of the travel application's SELECT. A `63xx` status is not that: it is the card's word about the access number. Nor is `61xx`: through a reader's contacts a card may keep an answer, also a protected one, and say only how many bytes wait; GET RESPONSE brings it, and what comes then is judged. Over NFC an answer comes whole and a `61xx` is not followed. On that result the app says that this card did not give them through the reader and that they are read with a phone, and does not ask again while the sheet is open; the number is not treated as refused. Over NFC a refusal is never explained this way.

**The stamp.** The standard stamp follows the card's country: the Moldovan one with its coat of arms, location and line, the Romanian one without them, each in the language chosen for the stamp. The alternative for a CEI is the holder's handwritten signature: read from the card, it can be kept as a custom stamp (bound to the signing certificate, in the platform's protected storage) and placed on a PDF instead of the standard stamp, with no card read the next time. A picture file of the person's own remains a third choice for any card.

## What the card is sent

None of this was tried on a card by this project. It is what programs that work with real cards send: ID Signer 1.6.13 (`com.graffino.id-signer`, examined on 2027-01-01 without running it against a card) and, before it, AmSemnat and ROCEIConnector (docs/18).

- **PINs.** The signing PIN (reference `05`) is six to twelve printable ASCII characters (`20`–`7E`). The card PIN (reference `03`) is four to twelve digits. Both go as `00 20 00 <reference> 0C` followed by the PIN in ASCII filled to twelve bytes with `FF`. The CAN is exactly six digits and is not a PIN.
- **Choosing the key and signing**, the same in a reader and inside the NFC channel, after the certificate was compared and the PIN accepted once. Try the next form only after an empty key-selection refusal (`6A80`, `6A86`, `6A88` or `6D00`) or an empty unsupported-instruction response (`6D00`) to the signature command. A successful status with a missing, short or oversized signature stops immediately. So do security errors, ambiguous failures and lost responses. The forms are ordered as follows.

  | | Key choice (MANAGE SECURITY ENVIRONMENT) | PIN again | Signature command |
  | --- | --- | --- | --- |
  | 1 | `00 22 41 A4 09 80 04 FF 20 08 00 84 01 8E` | no | `00 88 00 00 30 <digest> 00` |
  | 2 | `00 22 41 B6 09 80 04 FF 15 08 00 84 01 8E` | yes | `00 2A 9E 9A 30 <digest> 00` |
  | 3 | `00 22 41 B6 03 84 01 8E` | yes | `00 2A 9E 9A 30 <digest> 00` |
  | 4 | `00 22 41 B6 06 80 01 04 84 01 8E` | yes | `00 2A 9E 9A 30 <digest> 00` |

  "PIN again" is the same VERIFY once more, sent only after the card accepted that key choice: a signature key may want the PIN for every signature. Forms 1 to 3 are ID Signer's, in its order; 4 is the one this project started with (ROCEIConnector). A successful answer must contain exactly 96 bytes. They must be this certificate's signature over the digest, or the operation ends (`invalidResponse`) and no other form is tried.
- **Stop rules.** A VERIFY that is not `9000` ends the operation wherever it happens: the attempts left are reported and that PIN is not sent again. A lost connection ends it. When no form is accepted the card's last refusal is reported. The PIN is sent again only in the same session as a VERIFY the card answered with `9000`, so a wrong PIN costs one attempt and never more.
- **The authentication key** (`81`, HUB MAI login, card PIN): `00 22 41 A4` with `80 04 FF 20 08 00 84 01 81`, then `84 01 81`, `84 01 81 80 01 04`, `95 01 40 84 01 81`, `80 01 04 84 01 81`, each followed by `00 88 00 00`; last `00 22 41 B6` with `80 04 FF 15 08 00 84 01 81` followed by `00 2A 9E 9A`. The card PIN is sent once.

The bridge lists Moldovan certificates only: a CEI in a reader is never offered to a portal, and a request naming its certificate stops before a PIN (`cardChanged`).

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

Do not dispatch all eIDs to `CosmoXCard` and patch its constants. The RO driver and session policy are separate types. Recognition must use bounded public profile evidence and certificate/key metadata; a shared AID alone cannot distinguish MD from RO. Country mismatch, ambiguous role and unsupported mechanism stop before authentication/PIN rather than trying other profiles.

## Credentials and identity binding

RO signing collects the signing PIN: six to twelve printable ASCII characters (six digits as issued). RO national authentication/eDATA uses the separate card PIN of four to twelve digits. RO contactless access additionally collects the six-digit CAN. CAN is not either PIN; a contact reader must not request CAN unless its actual access profile requires it. Keep all three values out of logs and diagnostic payloads.

For NFC, offer optional on-device OCR of the six-digit CAN with editable review and manual entry. Keep the PIN separate from camera capture. Collect inputs before presentation when the card is known (for an unannounced CEI see "The card says which card it is"), establish PACE, read and compare the exact selected signing certificate, then permit one VERIFY. Binding after PACE is acceptable; binding after VERIFY is not. The ability to read the RO signing certificate before VERIFY remains a hardware gate. A different card must not receive a selected/saved card's PIN. No fallback to MD authentication, no second try of a CAN or PIN the card did not accept, and no repeated signing after a lost response. The forms of the signing command in "What the card is sent" are not retries: each is asked only when the card refused the one before it, and the PIN goes again only when the card has just accepted it.

Reader and NFC use one saved-PIN record for a RO signing certificate, keyed like a Moldovan card by the SHA-1 of the signing certificate. That record holds the signing PIN only: the authentication PIN is never saved, and the authentication certificate is another certificate with another key. Saved copies of the photo and handwritten signature keep their own accounts, named by card profile, part and certificate. The CAN is kept with the saved card after the first successful NFC signature and forgotten when the card rejects it. Save a PIN only after that exact certificate accepted it, under the existing device-owner authentication policy.

The RO image preview uses CAN/PACE independently of signing, over NFC or through a reader (an attempt: "Photo and handwritten signature" above). Verify the SOD against the embedded document signer, check the supplied DG hashes and read the signing certificate on the same connection. Keep the portrait in the preview and bind optional handwriting to the reviewed document and certificate.

Saved identity data needs country/schema metadata and a verified holder-to-certificate link. MD `MDA`/IDNP rules and saved previews must not be reused as RO `ROU`/CNP proof. eMRTD/CSCA verification and signing-certificate trust are separate checks. Preserve protection and explicit approval for stored personal data and phone transfers.

## Document and trust behavior

The document layer receives a typed request identifying the signature algorithm, hash algorithm and input encoding. Keep legacy RSA DigestInfo and ECDSA prehashed input distinct. For the candidate RO profile, support SHA-384/P-384 only after validating the actual certificate and driver contract; reject different curves/algorithms until separately supported. The signature output also declares its representation: fixed-width ECDSA `r || s` needs conversion to CMS DER, while XMLDSig uses its specified fixed-width representation.

Choose the CMS/XAdES algorithm from the bound credential. Do not append MDQSign/mdtrustca certificates to a RO signature: it carries the CEI subordinate authority and root when they issued the signer. No timestamp is requested for it. Use only anchors obtained and verified from the appropriate official source. A document-supplied root is not an anchor. Successful signature math does not grant issuer trust: a CEI signer is "chain trusted" only when the bundled CEI subordinate authority issued it and the bundled root issued that authority. Nothing here grants current revocation status, timestamp validity or qualified-signature status.

RO signatures use the standard stamp choices and a neutral reason. The text appearance uses a navy rule, has no Moldovan coat of arms and omits inferred location. Explicitly placed handwriting replaces the text appearance. Preserve explicit user choices. Validation reads each signature's algorithms and issuer and supports mixed MD/RO documents. Keep whole-file ByteRange coverage, exact Contents exclusion and append-only counter-signing behavior.

## Entry points

For the first iPhone milestone, app signing and Share/Open With use the same profile/credential decision and return to the foreground app for NFC. Shortcuts may expose only the local capabilities actually implemented. Keep both NFC and reader choices available even when a USB reader is attached; a card's country never chooses a method silently. General system authentication and other platforms are deferred. Paired iPhone access on Mac requires explicit capability negotiation.

The Apple, Android, WinUI and GNOME in-app browsers offer HUB MAI login on the official login and CEI help pages. The desktop apps also accept an eligible paired phone through the [phone link](phone-signer.md#42-optional-hub-mai-login). Windows 7 is excluded. In GNOME, a change of reader insertion, a reload or leaving the browser cancels an outstanding approval. USB and mobile NFC require exact authentication certificate binding, explicit approval and the separate authentication PIN (4 to 12 digits) for a single attempt. On iPhone and Android a first tap with the CAN identifies the authentication certificate for review. A second tap checks the same certificate before the connection and before VERIFY. The client validates the MAI chain and the server independently. Only a direct HTTPS redirect to hub.mai.gov.ro can return to the in-app browser. The PIN stays local and transient. The initiating tab accepts one result within five minutes. Navigation and dismissal end the attempt. The native client discards response cookies. Physical USB and NFC login, a signed-in HUB session and general website authentication need separate evidence. See [HUB MAI login](../docs/18-romanian-cei.md#hub-mai-login).

The CLI has no country option: `sign`, `xades`, `cert` and `readers` work with whichever identity card is in the reader. PINs and CAN are never command-line values.

MCP clients cannot choose a card profile or a method, supply CAN/PIN or approve a signature. Keep the existing contract and native review. Website signing uses a documented service protocol and existing origin restrictions; a Romanian card does not make MoldSign endpoints a Romanian integration, and the bridge never lists one.

The phone owns its card country and credentials. A computer must select a compatible advertised identity and negotiate its signature capabilities before constructing a request. The [phone protocol](phone-signer.md#romanian-cei-document-signing) uses `ceiSigning: 1` for ECDSA/SHA-384 and preserves the original RSA requests for older peers. An old peer or a mismatched capability fails before a phone approval or PIN prompt. Computer settings cannot reconfigure a paired phone or transfer its credentials. With preview support, a separate one-time approval enables [fresh CEI image reads](phone-signer.md#41a-romanian-cei-details-portrait-and-handwriting).

PIN change, unblock and card decryption are unavailable for RO until each has its own protocol and acceptance. Existing MD reader-only PIN-change rules apply only to MD; none of their three-object changes may reach a RO card.

## Acceptance

Recognition tests must cover: a Moldovan card that names itself is asked nothing new; a card that does not name itself is probed read-only and served as before; a CEI is recognised without a PIN; a card that says it is a CEI never receives a Moldovan authentication command; an unannounced CEI over NFC stops before any PIN with `accessNumberRequired`; a wrong CAN spends no PIN attempt; stored values of the removed setting change nothing. Credential tests cover country, profile, role, certificate and transport mismatch before PIN, role-separated vault entries and no MD fallback. Mixed-signature validation gives the same result whichever card is selected.

Test card failures and counters with simulators. Claim physical support only for the actual card generation, OS and reader/phone combinations exercised. Without a Romanian CEI, mark driver behavior and NFC pre-PIN certificate binding as unverified.

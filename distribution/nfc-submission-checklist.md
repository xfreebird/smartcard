# Card reading and NFC submission checklist — 24 December 2026

Review the release artifacts and the matching privacy declarations before each submission.

## Apple signing

- Main app `md.esemnbun.ios`, team `H86U5Z8HYB`: Core NFC `TAG` entitlement; NFC Tag Reading enabled on the registered identifier.
- ISO 7816 AIDs and localized NFC purpose strings are in the application Info.plist / InfoPlist.strings. This is a tag reader, not payment card emulation or an NFC & SE Platform entitlement request.
- Main-app App Store, Ad Hoc and Development match profiles were refreshed to include NFC while preserving App Groups. Existing certificates were reused. Extensions do not receive NFC.
- Check the exported release IPA's signed entitlements and embedded profile, plus share/widget profiles, before upload. A development build alone is insufficient proof of distribution signing.
- Localized descriptions, release notes and promotional copy are generated from `localization/catalog.json` by `scripts/prepare-store-metadata.py`. Mobile overrides avoid claiming NFC on desktop or iPad.
- Review instructions: `apple/ios/review-notes-nfc.txt`. Supply a camera video of a physical iPhone and real card; conceal PIN and personal data. The video is still an external submission input, not a fabricated screenshot or demo signing result.

## Google Play

- Package `md.esemnbun.app`; NFC permission with optional hardware feature. USB remains optional. NFC needs no separate runtime permission dialog, NFC payment role or host-card-emulation service. Review optional camera and Nearby devices permissions separately.
- `google/review/nfc-app-access.txt` explains device/card/PIN requirements, demo mode and real signing steps. Use the production package and release signing key for the eventual AAB; the separate NFC Test application is not the store artifact.
- RO/EN/RU full descriptions retain the independence disclosure and official service sources. Release notes cover saved cards, optional card details and PDF stamps.
- Keep the existing target audience/content-rating and browser/foreground-service declarations accurate; NFC itself does not remove those obligations.

## Privacy / data safety delta

| Data | Processing and storage | Submission consequence |
| --- | --- | --- |
| Card certificate (name, issuer, serial, validity, identity fingerprint) | Read locally over NFC or reader; included in the signed output. The app can keep a certificate or fingerprint after signing or adding a card even without a saved PIN. | Describe Settings → Saved cards, local recognition and per-card deletion. |
| Printed card scan | Optional camera or selected image for on-device recognition of the document number, dates and, where available, IDNP. Manual entry is available. | Check camera purpose strings and review the final Android OCR dependencies and data flows. |
| Chip photo and identity fields | Separate optional read via NFC or reader, without a signing PIN. May include IDNP and address. The owner chooses whether to save a protected local copy. | Verify local storage, app-switcher behavior, clipboard and export disclosures. On iOS check add-only Photos access. |
| Paired computer | Bluetooth exchanges signing metadata and hashes. A compatible computer may separately receive the full saved portrait and fields after approval on the phone. | Check prompts on both devices. Each transfer requires approval. Deleting either copy leaves the other in place. |
| Stamp image | An image may be kept in settings and included in signed PDFs. | Check file selection and export wording. |
| Card PIN | Entered on device; protected card channel; optional OS-protected local vault tied to certificate identity. | Never place a real PIN in reviewer credentials, logs, videos or metadata. |
| Private signing key | Stays inside the card. | Do not claim export or cloud custody. |
| Documents | Local signing/verification; user-controlled save/share/browser operations. | Do not claim all browser or user-initiated transfers stay on device. |
| Timestamp/status traffic | Signature hashes, certificate identifiers and ordinary network metadata to public trust services. | Preserve existing network disclosures; do not answer that every transfer is encrypted because PKI endpoints include HTTP. |
| NFC diagnostics | Debug-only metadata, no PIN/session keys/raw APDU traces. No automatic diagnostics upload. | Do not market developer diagnostic collection as production telemetry. |

A local card read does not automatically upload any card data. Review the complete app and its dependencies when answering App Privacy / Data safety; this delta does not replace the existing whole-app declarations. Do not indiscriminately mark every item “not collected” solely because NFC is local.

Inspect the release manifest and SDK configuration. Google documents possible diagnostic and usage data from ML Kit in its [Android disclosure guidance](https://developers.google.com/ml-kit/android-data-disclosure). Confirm what the shipped build sends before recording the answer in each store.

## Remaining release inputs

- Camera video showing the actual release-candidate NFC hardware flow, supplied by the card owner; no private PIN in the recording.
- Final release version/build identifiers, final production APK/AAB and IPA, refreshed store screenshots, and the usual store review submission. No build number in this preparation reserves a public release.
- Confirm that linked privacy/support pages contain the NFC wording before submission. Source policy changes are local until website deployment is explicitly requested.

## Official references checked

- [Core NFC tag-reader entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.nfc.readersession.formats)
- [Apple: information for a complete review](https://developer.apple.com/help/app-review/before-submitting-for-review/complete-review/) — required hardware video and reviewer access.
- [Android NFC basics](https://developer.android.com/develop/connectivity/nfc/nfc) — permission and optional feature declaration.
- [Google Play Data safety](https://support.google.com/googleplay/android-developer/answer/10787469) — whole-app and third-party data disclosures.

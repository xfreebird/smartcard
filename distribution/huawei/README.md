# AppGallery Connect delivery

On 3 November 2026, Android version `0.2.0` (`1793624669`) was submitted and
the portal confirmed **Reviewing**. The APK comes from successful GitHub Actions
run `41547950405`, commit `15adce05d40d6b31dda5548616e810adfdc5bd02`.
SHA-256: `e3eb8ba6696b9977e8ad8c08c55050bf26e44c7261d632c25fb99c5f1e506276`.
The submitted English listing includes the icon and four phone screenshots,
phone/tablet support, privacy links, demo-mode review instructions, and Huawei's
16+ rating for unrestricted browser access. Release is immediate upon approval.

On 7 November 2026, the owner requested replacement of that pending review.
The 0.2.0 review was canceled in AppGallery Connect and signed 0.2.5 APK
`1793624678` (SHA-256 `bdc18266b8f30f986dd5fff46bcbe5af65ec558c6499bfae2725c6bc19cd2311`)
was attached and submitted. The read-only API confirms `releaseState=4` for the
new build: reviewing, not yet publicly available.

On 16 November 2026, AppGallery Connect showed **Reviewing** for Android
0.2.12 (1793624697). The signed APK came from GitHub Actions run 43928306135.
The English, Romanian and Russian listings each have four verified screenshots,
in NFC signing, USB card reader, verification and Settings order. The existing
English screenshots were replaced. AppGallery requires an icon for each new
language when submitting, so Romanian and Russian use the approved app icon.
The reviewer remarks cover both signing methods and Demo mode.

The AppGallery Connect Android record is `119651007` for package
`md.esemnbun.app`. The iOS record is `101653523127320907` for bundle ID
`md.esemnbun.ios`; it is a Huawei developer-services record, not an iOS
marketplace listing.

## Listing and review

Edit `storeMetadata.<language>.appGallery` in `localization/catalog.json`. Run
`python3 scripts/prepare-store-metadata.py` to regenerate the files below.

| AppGallery language | Description and release notes | Reviewer instructions |
| --- | --- | --- |
| English (`en-US`) | [en.json](listings/en.json) | [en.txt](review-notes/en.txt) |
| Romanian (`ro`) | [ro.json](listings/ro.json) | [ro.txt](review-notes/ro.txt) |
| Russian (`ru-RU`) | [ru.json](listings/ru.json) | [ru.txt](review-notes/ru.txt) |

Choose **one** reviewer translation for **For reviewer → Remarks**. This
field accepts 10–300 characters. The three files are alternatives for the
same field. Keep the localized **What's new** text in the store listing.
The [Publishing API](https://developer.huawei.com/consumer/en/doc/appgallery-connect-references/agcapi-app-submit-0000001158245061/)
also accepts one optional `remark` query parameter of 10–300 characters
when submitting a release.

The developer of eSemnBun does not collect certificate data. While the browser
service is on, allowed websites and compatible apps on the device can request
public eID certificates for website sign-in or signing. The app sends each full
certificate directly to the requester, even before PIN entry. A selected saved
NFC certificate is available even without the physical card. Certificates
contain the holder’s name and may include a personal identification number
(IDNP), phone number and other fields. The response excludes the PIN and
saved chip photo. Signing requires separate approval.

**Before submitting**, check the live descriptions, release notes, reviewer
instructions and privacy tags in AppGallery Connect against the build and the
[privacy policy](https://esemnbun.md/privacy). The upload script retains the
existing listing and does not set or verify those fields. A successful upload
does not confirm the privacy declarations.

## CI route

`.github/workflows/huawei-appgallery.yml` is separate from Android compilation.
Dispatch it with the exact completed main `Android build + Play testing` run ID
that contains the `esemnbun-android-appgallery` artifact. A later Play-upload
failure does not invalidate that artifact. A run from before the AppGallery
edition existed has no such artifact and cannot be staged.
Use the signed `eSemnBun-<version>-appgallery.apk` in that artifact. Its
`assets/esemnbun-edition.txt` marker identifies the AppGallery build. Both
Android editions include the browser. The workflow validates the selected
artifact's package, version and edition, uploads the APK, waits for
parsing and attaches a draft. It does not submit or cancel reviews. An active
review defers the draft with a warning instead of failing the build. Review
replacement and submission are deliberate separate steps; the app's listing
and release settings are retained.

`scripts/appgallery.py --check` verifies authentication without mutations.
Publishing requires `--apk PATH --version-code INTEGER`. Use `--draft` to
attach the APK while reviewing the listing and privacy settings. The app ID is fixed to
`119651007`. Credentials are supplied through the repository secret
`HUAWEI_APPGALLERY_SERVICE_ACCOUNT_JSON`; a protected offline copy lives in
`Desktop/eSemnBun-secrets/huawei/HUAWEI_APPGALLERY_SERVICE_ACCOUNT_JSON.json`.
Huawei publishing endpoints require a developer-level service account: the
project-level account was rejected with HTTP 403 during live validation.
Never commit the private key or log signed JWTs and upload authorization URLs.

Official references: [AppGallery release workflow](https://developer.huawei.com/consumer/en/appgallery),
[Android package upload](https://developer.huawei.com/consumer/en/doc/appgallery-connect-Guides/agcapi-circleci-uploadfile-0000001262051553),
and [formal release requirements](https://developer.huawei.com/consumer/ru/doc/AppGallery-connect-Guides/agcapi-release_app-0000001111685460).

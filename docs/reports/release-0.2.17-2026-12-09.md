# eSemnBun 0.2.17 delivery

The owner requested an all-platform release from master, including the same vendor loopback TLS resource shipped with previous releases. The owner explicitly confirmed redistribution approval. The resource was compared byte for byte with the 0.2.16 source tag and installed as the Actions secret `RELEASE_BRIDGE_P12_BASE64`. The packaging jobs restore it into their workspaces and embed it in the applications. Source snapshots omit the runtime resource and private research captures. Earlier repository history remains as published.

The release source is `2ded98dbfa729926a16d4ae71e4cf720f7aad8f5`, tagged `v0.2.17`. Apple/Windows build number is 220. The Android version code is 1793624706.

[Release run 48282497053](https://github.com/xfreebird/smartcard/actions/runs/48282497053) was dispatched from master with `only=all`. iPhone/iPad upload to TestFlight is enabled. Play artifact upload and Microsoft Store submission are disabled. App Review and production store rollout require their own operations.

## Delivery verification

All platform jobs succeeded. Apple reports iOS build 220 as VALID. The macOS DMG and both CLI executables passed notarization. Local checks accepted the stapled DMG with Gatekeeper and verified the application signature, version 0.2.17/build 220 and the matching bundled resource.

The Android APK signature matches the existing upload certificate. Android APK, Windows MSIX and Linux CLI archive were checked for the exact approved runtime resource. Windows package checksums match. The initial MSI signature verified against the workflow's supplied self-signed certificate. The local Certum follow-up below replaced that public installer.

[The release](https://github.com/xfreebird/smartcard/releases/tag/v0.2.17) was published on 9 December 2026. All 12 payloads matched SHA256SUMS.txt and GitHub asset digests before publication. Android store submissions were completed in the follow-up below. The website and CLI package feeds were refreshed successfully.

CLI package refresh [48284568601](https://github.com/xfreebird/smartcard/actions/runs/48284568601) succeeded for the signed APT/RPM repositories and Windows Chocolatey definition/package. It reused the release binaries. The initial website run caught stale screenshot-clock provenance for six refreshed Apple browser images. Updated the records to the reviewed native captures and ran all 74 website tests successfully. Website deployment from master [48285349055](https://github.com/xfreebird/smartcard/actions/runs/48285349055) passed. The live downloads page, Mac/Windows/Linux update feeds and iPhone browser guide were checked. The Mac DMG, Android APK and Windows MSI links on the website returned HTTP 200. All 15 final release payload digests, including the feed artifacts, match the final checksum manifest.


## Local Certum signing of Windows standalone files

The owner required the established local Certum signing step for the standalone release. Preserved the exact published inputs and signed copies of the MSI and the CLI executable using SimplySign Desktop and Jsign on this Mac. The cloud certificate matched the previously used Certum publisher, SHA-256 `8D08A4CC3503AF961C09A7FCB642C50D4582E6323E026583E0016151737D6CBD`. No private signing key was exported.

Both outputs passed independent osslsigncode checks for file integrity, signature, RFC 3161 timestamp, chain and CRL using Homebrew's maintained trust store. The CLI ZIP retains the original entries and non-executable contents. The MSI container signature replaces the initial self-signed signature. This replacement leaves embedded application payloads as built. Native Windows SignTool was not rerun for this replacement.

| Signed output | SHA-256 |
| --- | --- |
| MSI | `5f3c203a766c9639cd2bd06d3014662c284ed4fb88f864571e6168ab0f58298d` |
| CLI ZIP | `b17a0fe37fcbceccb7efd83751530a1acff1fa0c12f4c136922f7c2b9045e60f` |
| CLI executable | `ded2d231a337bec0c8687215eeb3c3b862315c3333aad3c6b82d758dd303aa19` |

The public MSI/CLI files, release notes and checksum manifest were replaced. CLI package refresh [48286523822](https://github.com/xfreebird/smartcard/actions/runs/48286523822) passed. The downloaded release files, embedded Chocolatey executable and package-repository ZIP match the signed outputs exactly. All 15 final payload digests match the release checksum file. Website deployment [48286972389](https://github.com/xfreebird/smartcard/actions/runs/48286972389) succeeded from master.

Downloaded both website mirrors with cache revalidation and verified their full SHA-256 values against the signed local outputs. Canonical download URLs subsequently reported the current signed file sizes.


## Android store submissions

On 9 December 2026 the owner explicitly requested Google Play and Huawei AppGallery submissions. Before submission both stores held 0.2.15 (1793624705). Play production had a completed release and Huawei state 0 had no active review.

Reused the exact signed artifacts from Release 48282497053, source `2ded98db`, version 0.2.17/build 1793624706. The AAB SHA-256 is `bb6e2a67f0cb9065a09553ddd44d7caa2db1389efd59c7fde00b8723297c53e7`. The APK SHA-256 is `bc7e5fc8fa0b704fa605776a5457c0ec5ba3bc548dacca23e9bf795f2197dbd3`.

Executed the checked-in publishing scripts locally with the owner's existing credentials. The workflow source guards accept main builds or stable-tag push runs, while this release was dispatched from master. No rebuild or additional Android version code was needed. The 18 Play publisher tests and six Huawei guard tests passed before execution.

- Google Play returned `submitted` for production. Independent readback shows `0.2.17 (1793624706)` at status `completed`. The AAB hash was verified by the publisher. English, Romanian and Russian release notes came from the catalog. The other tracks retained their prior state. This API state confirms submission to the production track; it does not establish Google review approval or user availability.
- Huawei accepted the APK and submission. Independent readback shows build 1793624706 in state 5 (Reviewing), with 1793624705 still on shelf. The existing listing was used.

Store approval and public availability remain asynchronous.


## Apple App Review and Microsoft Store follow-up

The owner requested submission of the remaining three store apps. iOS reused the processed 0.2.17 build 220. Mac App Store build 220 was built and uploaded by [Apple TestFlight 48292186475](https://github.com/xfreebird/smartcard/actions/runs/48292186475) from master after restoring the approved bridge resource in that packaging workflow. The App Store submission guard tests passed (13 tests), as did the workflow contract tests.

iOS submission `577bf989-6cd0-496d-9df0-d27858f26c6b` was confirmed WAITING_FOR_REVIEW with build `19497d4d-fc57-403f-b190-387337b2b5fd`, version 0.2.17/build 220. Release type is AFTER_APPROVAL. What's New was set for en-US, ro and ru.

Microsoft Store reused the existing Release 48282497053 MSIX, version 1.2.220.0, SHA-256 `29f0d85c75d82d814a841767457dbccf96c58a03c6cb168b07bb71e46dd86ae2`. There was no pending submission. Created submission `1152921505702652728` by cloning the previous published submission, attached the package and updated only the release notes in ro-ro, en-us and ru-ru. The uploaded ZIP hash is `9cacc52744d5bc3280dd42164d7954954316fdbb4ea5c21002a7fb51ba53b5f6`. Readback confirmed the listing fields, free prices and existing immediate-release mode. Microsoft's [read-only pricing-model field](https://learn.microsoft.com/en-us/windows/uwp/monetize/manage-app-submissions#pricing-resource), `isAdvancedPricingModel`, normalized from true to false on round trip, with the writable pricing fields preserved. Commit was accepted and returned CommitStarted with no errors. The API warned that its sales resource is unsupported.

Mac App Review submission `efd514cc-e23e-4ea6-96f4-25a4afaf8d14` was confirmed WAITING_FOR_REVIEW with build `2f6e3170-f7c8-455b-a338-3df957bc4cf0`, version 0.2.17/build 220. Release type is AFTER_APPROVAL. What’s New was set for en-GB, en-US, ro and ru.

Independent Microsoft readback progressed to PreProcessing with no errors, with only the new package listed as Uploaded and parsed version 1.2.220.0. Certification/public availability remains subject to the store’s processing.

Continuous status monitoring requested after submission. Microsoft Store independently reported Published for 1.2.220.0 on 9 December. Both Apple apps remained WAITING_FOR_REVIEW, Huawei state 5 with the previous version on shelf, and Play production retained 0.2.17 (1793624706) completed. Play review/public availability is not exposed by the track status.

Safari Play Console verification confirmed production submission 23, version 0.2.17 (1793624706), Start full rollout, Published on 9 December 2026 at 13:48 in the console’s displayed time. This confirms Google publication beyond the track API’s completed flag. Google Play and Microsoft Store are now published. Apple and Huawei remain under monitoring.

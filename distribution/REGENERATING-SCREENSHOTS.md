# Automated screenshot pack

From the repository root:

```sh
python3 distribution/tools/create-store-screenshots.py --output "$HOME/Desktop/esemnbun-store-submission/current"
```

The entry point builds and captures isolated mock applications, sequentially runs Apple, Windows and Android capture drivers, renders localized presentations, validates the Apple upload slots and metadata, and writes `pack-manifest.json` with source revision and image hashes. It never uses physical cards or PINs. The app uses fictional demo cards without persistent banners. The capture drivers use isolated fixtures to keep personal cards and documents out of the screenshots.

Select platforms with `--platforms apple,windows,android`. Use `--dry-run` to inspect the exact argv pipeline without launching anything, or `--render-only` to reuse an existing pack's raw captures. Driver failures stop the pipeline; they are not silently replaced by old images.

Requirements: macOS with Xcode and current iOS simulator runtimes, Python/Pillow; Android SDK/JDK; configured SSH access to the MacBook Air and its running Windows test VM. Duo capture additionally needs the iOS 27 runtime, Device Hub and existing macOS Accessibility authorization for the native capture helper. Standard iPhone/iPad captures use an iOS 26 or newer runtime and the modern SDK. Platform drivers print actionable missing-prerequisite errors. They create disposable device/task instances and preserve user sessions. See each driver's help and the repository VM skill for machine provisioning. The output option is configurable and existing outputs are not recursively deleted.

Presentation policy: round inset screenshot and application-icon artwork; retain opaque rectangular store canvases with required dimensions. Actual app controls are not painted over. Microsoft native screenshots remain separate from promotional compositions. Google retains native phone/tablet upload sets. Duo compact/expanded exports use the dedicated APP_IPHONE_DUO slot (1398×2034 and 2853×2007), ten images per locale; the supplemental folder name is retained for capture-tool compatibility.

The default Apple driver covers standard iPhone, iPad and Mac. Duo orientation cannot currently be reproduced reliably without native Device Hub interaction. The delivered compact/expanded Duo sets are complete, but unattended Duo state transitions remain open in PLAN.md. For a targeted Duo rerun, manually prepare a task-owned `eSemnBun-store-*` simulator in foreground Device Hub, select its fold state/orientation, then invoke `apple_capture_all.py --output ROOT --families duo-compact --duo-device UDID` (or `duo-expanded`). Its exact source dimensions are checked. This opt-in mode leaves the caller-prepared device intact. Run the top-level `--render-only` pipeline afterward to combine those raw captures with the standard pack.

## Uploading prepared drafts

Apple listing and screenshot uploads use `bundle exec ruby distribution/tools/upload-apple-draft.rb ios|macos PACK` with `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH` from the owner's offline secrets. An app record must exist first. This uploads localized draft assets, skips duplicate images and never submits or releases. Set `REVIEW_CONTACT_PHONE` only when uploading the owner's approved review contact; do not commit the number. The separate Mac record uses `eSemnBun Desktop` to avoid localized name collisions with the iOS bundle, with English artwork also supplied for its primary en-GB locale.

Microsoft: export the current listing CSV from Partner Center, then run `python3 distribution/tools/prepare-microsoft-import.py --template EXPORTED.csv --pack PACK --output /absolute/path/microsoft`. Import the **whole output folder**, which contains the CSV and its referenced images. The selected root folder name is included in image paths as required by Partner Center. Upload the current MSIX separately and verify the portal's validation result before saving.

Android promotional compositions use 1440×2560 portrait and 2560×1440 landscape canvases for the Play Console's 9:16/16:9 slots. Actual application UI remains proportional within each composition. Native captures remain separately available.

The Android capture driver acknowledges the first-launch independence notice through its Continue button and checks the accessibility hierarchy before each screenshot. It rejects a visible notice or a mismatched navigation language. Use a dedicated emulator with Romanian as its system locale: Romanian strings are the unqualified resources, so an English system fallback can otherwise override them even with the app locale set to `ro`. Inspect every rendered image for overlays, clipping and language consistency before upload; readiness markers alone do not prove a clean screen.

The 1 November Google upload uses `PACK/promotional/android/{en,ro,ru}/{phone,seven-inch,ten-inch}`, four images per slot, plus localized `PACK/google/assets/android/{locale}/feature-graphic.png` and the shared icon. The native captures remain available for audit. Windows uploads use the native `microsoft/assets` sets.

Apple creative assets: compose `distribution/apple/creative/source/{en,ro,ru}-{header,search-results}.png` using `python3 distribution/tools/compose-apple-creative.py --raw PACK/apple/raw`, export them using `python3 distribution/tools/export-apple-creative.py --output PACK/apple/creative`, then run `bundle exec ruby distribution/tools/upload-apple-creative.rb PACK` with the same ASC credentials. This queries Apple's current reference data, uploads the correct 21:9 Header and 3:2 Search Results artwork for each locale into Asset Library, and creates/read-verifies the placements on the editable iOS draft. It does not submit assets for review. Reruns reuse identical artwork; an existing placement pointing to different artwork stops for review rather than silently replacing it. Receipts contain asset/placement IDs and states, never credentials.

The Apple renderer now requires the official licensed product PNGs, rather than constructing generic hardware outlines. Download/mount Apple’s iPhone 17 and Duo resources after accepting their license, then run `python3 distribution/tools/import-apple-product-bezels.py` once. Subsequent render-only runs use the local cache, preserving the exact real camera cutouts and device outline. See `distribution/apple/SCREENSHOTS.md` for URLs, models, native display coordinates and cache overrides. Use `--replace-changed-screenshot-sets` for selective draft updates.

The Apple Header and Search Results composer uses native iPhone Sign captures for NFC and reader signing in licensed frames, with localized copy from the catalog. It keeps the key artwork within each template’s safe area and records the source and export hashes. The pipeline puts 21:9 Header and 3:2 Search Results outputs in `PACK/apple/creative`. Use the preview in App Store Connect to review adaptive crops after an approved upload.

Apple build uploads: run the **Apple TestFlight** GitHub Action (`apple-testflight.yml`) with `platform=ios`, `macos`, or `both` and a new positive integer `build_number`. The macOS App Store action also uploads to TestFlight; the Release action uploads iOS builds. Uploads do not submit a version for review. After Apple processing, `bundle exec ruby distribution/tools/select-apple-draft-build.rb macos BUILD_NUMBER` selects the build for the editable App Store version using the existing ASC API environment.

Public Release downloads contain only macOS DMG, Android APK, Windows MSI and Linux packages. IPA, AAB, MSIX and Mac App Store PKG stay in CI artifacts/store-upload flows.

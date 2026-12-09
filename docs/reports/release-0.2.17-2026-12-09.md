# eSemnBun 0.2.17 delivery

The owner requested an all-platform release from master, including the same vendor loopback TLS resource shipped with previous releases. The owner explicitly confirmed redistribution approval. The resource was compared byte for byte with the 0.2.16 source tag and installed as the Actions secret `RELEASE_BRIDGE_P12_BASE64`. The packaging jobs restore it into their workspaces and embed it in the applications. Source snapshots omit the runtime resource and private research captures. Earlier repository history remains as published.

The release source is `2ded98dbfa729926a16d4ae71e4cf720f7aad8f5`, tagged `v0.2.17`. Apple/Windows build number is 220. The Android version code is 1793624706.

[Release run 48282497053](https://github.com/xfreebird/smartcard/actions/runs/48282497053) was dispatched from master with `only=all`. iPhone/iPad upload to TestFlight is enabled. Play artifact upload and Microsoft Store submission are disabled. App Review and production store rollout require their own operations.

## Delivery verification

All platform jobs succeeded. Apple reports iOS build 220 as VALID. The macOS DMG and both CLI executables passed notarization. Local checks accepted the stapled DMG with Gatekeeper and verified the application signature, version 0.2.17/build 220 and the matching bundled resource.

The Android APK signature matches the existing upload certificate. Android APK, Windows MSIX and Linux CLI archive were checked for the exact approved runtime resource. Windows package checksums match. The MSI signature verifies against the workflow's supplied self-signed certificate. This installer uses the self-signed workflow certificate. Earlier Certum-signed releases used a separate manual signing step.

[The release](https://github.com/xfreebird/smartcard/releases/tag/v0.2.17) was published on 9 December 2026. All 12 payloads matched SHA256SUMS.txt and GitHub asset digests before publication. Production store submission has not been performed. The website and CLI package feeds were refreshed successfully.

CLI package refresh [48284568601](https://github.com/xfreebird/smartcard/actions/runs/48284568601) succeeded for the signed APT/RPM repositories and Windows Chocolatey definition/package. It reused the release binaries. The initial website run caught stale screenshot-clock provenance for six refreshed Apple browser images. Updated the records to the reviewed native captures and ran all 74 website tests successfully. Website deployment from master [48285349055](https://github.com/xfreebird/smartcard/actions/runs/48285349055) passed. The live downloads page, Mac/Windows/Linux update feeds and iPhone browser guide were checked. The Mac DMG, Android APK and Windows MSI links on the website returned HTTP 200. All 15 final release payload digests, including the feed artifacts, match the final checksum manifest.

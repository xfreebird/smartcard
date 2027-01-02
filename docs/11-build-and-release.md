# 11 — Build, Test, Package, Sign

Per-platform commands, what each package script produces, and how signing is wired. Outputs go to
`dist/` (git-ignored). Signing material is **never** in the repo: scripts read it from the environment.
Plan items: MAC-15, IOS-10, AND-10, WIN-08, CLI-04, LNX-07, LNX-13.

The all-platform release workflow restores the distribution-approved PKCS#12 from the Actions secret `RELEASE_BRIDGE_P12_BASE64` before packaging each platform. Supply its standard single-line Base64 encoding. The value is the runtime identity delivered to recipients, not an application signing credential. Keep local development copies untracked.

Both Apple app targets copy the existing vendor `swift/MoldSignKit/Resources/localhost.p12` into the app bundle (D-03). The iOS in-app browser needs the same HTTPS bridge as desktop portals; startup fails visibly if the identity is absent or invalid. This is the vendor localhost identity already distributed with the other platforms, not a user signing key. Keep the identity out of public repositories; bundling intentionally makes it available to app recipients. WebViews use normal system TLS validation, with no certificate-error bypass.

| Platform | Build / test | Package | Output (`dist/…`) | Signing inputs |
|---|---|---|---|---|
| Swift core + CLI (macOS) | `cd swift/MoldSignKit && swift test` (`MSIGN_NETWORK_TESTS=1` for live PKI) | part of `scripts/package-macos.sh` | `macos/esemnbun-<ver>-macos-universal.tar.gz` | `MACOS_SIGN_IDENTITY` |
| Swift core, Linux code paths (on macOS) | `scripts/test-portable-macos.sh` (OpenSSL + POSIX sockets; needs `brew install openssl@3`) | — | — | — |
| macOS app | `xcodebuild -project apple/eSemnBun.xcodeproj -scheme eSemnBun-macOS build` | `bundle exec fastlane mac_signing` then `scripts/package-macos.sh` | `macos/eSemnBun-<ver>.dmg` (notarized + stapled), `eSemnBun.xcarchive` | `MACOS_SIGN_IDENTITY` (`Developer ID Application`), `MACOS_TEAM_ID`, notarization: `ASC_KEY_ID` + `ASC_ISSUER_ID` + `ASC_KEY_PATH`/`ASC_KEY_P8`, or `NOTARY_PROFILE` |
| iOS app | `xcodebuild … -scheme eSemnBun-iOS -destination 'generic/platform=iOS Simulator' build` | `bundle exec fastlane ios_release` (TestFlight + ad hoc); unsigned: `scripts/package-ios.sh` | `ios/eSemnBun-<ver>-appstore.ipa`, `-adhoc.ipa`, `eSemnBun-iOS.xcarchive` | `ASC_*`, `MATCH_PASSWORD`, `BUILD_NUMBER` (fastlane/SIGNING.md) |
| Android | `cd android && ./gradlew :core:test :transport-usb:testDebugUnitTest :app:assembleDebug` | `scripts/package-android.sh` | `android/eSemnBun-<ver>*.apk`, `*.aab`, `android/appgallery/eSemnBun-<ver>-appgallery*.apk` (Huawei APK only) | `ANDROID_KEYSTORE`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` |
| Windows (core + CLI) | `cd windows && dotnet test MoldSign.Portable.slnf` (works on macOS/Linux) | part of `windows/scripts/package-windows.ps1` **on Windows** (Native AOT) | `bin\esemnbun.exe` inside the installers | Authenticode (WIN-08) |
| Windows app + installers | Visual Studio / `dotnet build src/MoldSign.App` **on Windows** | `windows/scripts/package-windows.ps1` (CI job `windows`; `-SelfSignForTesting` for local MSIX installs) | `eSemnBun-<ver>-x64.msi` (WiX v5, per machine, `Program Files\eSemnBun`, `bin\` on PATH, optional start at sign-in), `eSemnBun-<ver>-x64.msix` (startup task), `winget/<ver>/eSemnBun.eSemnBun*.yaml`, `SHA256SUMS.txt` | certificate thumbprint or Azure Trusted Signing via env vars; unsigned otherwise (an unsigned MSIX won't install) |
| Linux CLI + GNOME app | see `linux/README.md` (Swift 6 toolchain + `libadwaita-1-dev libwebkitgtk-6.0-dev libsecret-1-dev libpcsclite-dev libssl-dev zlib1g-dev libgdk-pixbuf-2.0-0`) | `scripts/package-linux.sh` (skips formats whose tools are missing; CI job `linux`) | `esemnbun_<ver>-1_<arch>.deb` + `esemnbun-cli_…deb`, `esemnbun-<ver>-1.<arch>.rpm` + `esemnbun-cli-…rpm`, `eSemnBun-<ver>.flatpak`, `esemnbun-<ver>-linux-<arch>.tar.gz` | Flathub / GPG for repos |

Public standalone Windows MSI and CLI artifacts require the local Certum signing step in the [Certum signing skill](../.agents/skills/esemnbun-certum-sign/SKILL.md) before publishing or replacing release downloads. Workflow self-signed artifacts are inputs to that step. Refresh checksums and derived package feeds after signing.

## Release workflow (`.github/workflows/release.yml`)

Every run ends in a GitHub Release with the installers and a `SHA256SUMS.txt` over all of them:

* tag `v*` push (`git tag v0.2.0 && git push origin v0.2.0`) → release named after the tag;
* "Run workflow" on the Actions tab → release `v<MARKETING_VERSION>` (or the `tag` input), created if missing, else its
  files are replaced; `only: <platform>` rebuilds one platform and swaps just its files in (e.g. `macos` once the
  Developer ID certificate exists).

A platform that fails doesn't block the release: it is named in the release notes and can be re-run alone.

| Job | Runner | Produces | Signed with |
|---|---|---|---|
| `macos` | macos-26 | `eSemnBun-<ver>.dmg`, `esemnbun-<ver>-macos-universal.tar.gz` | Developer ID Application (match), notarized with the API key; DMG stapled |
| `ios` | macos-26 | uploads to **TestFlight** (no waiting for processing); `eSemnBun-<ver>-appstore.ipa`, `eSemnBun-<ver>-adhoc.ipa` | Apple Distribution + `match AppStore` / `match AdHoc md.esemnbun.ios` (ad hoc installs on registered devices) |
| `android` | ubuntu-24.04 | `eSemnBun-<ver>.apk`, `.aab` | upload key (`ANDROID_KEYSTORE_BASE64`) |
| `linux` | `swift:6.2-noble` container, once on `ubuntu-24.04` (x86-64) and once on `ubuntu-24.04-arm` (ARM64) | for each architecture: CLI tarball, `.deb` × 2, `.rpm` × 2, named after the release tag | unsigned in the release; the package feeds sign the RPMs and the repository metadata (`cli-packages.yml`) |
| `flatpak` | ubuntu-24.04 | `eSemnBun-<ver>.flatpak` | unsigned bundle |
| `windows` | windows-latest | `.msi`, `.msix`, winget manifests | optional (Azure Trusted Signing / thumbprint); unsigned by default |

**Package revision.** `only=linux` with `tag=v<x.y.z.r>` (for example `v0.2.28.1`) publishes new Linux packages of the `x.y.z` apps as a release of their own: nothing else is built, and a revision tag with any other `only` value, or pushed as a tag, is refused by the first job. The Linux packages take their version from the release tag, not from the newest `<release>` in the metainfo, so a rebuild for `v<x.y.z>` keeps naming its files `x.y.z`. What follows by itself and what stays `x.y.z`: [distribution/packages/README.md](../distribution/packages/README.md) "Package revisions".

For workflow choice, artifact reuse, expected review deferrals and the complete credential inventory, use [GitHub Actions and publishing operations](14-github-actions.md). The sections below describe platform build/sign details.

## Signing secrets

| Where | What |
|---|---|
| GitHub → Settings → Secrets → Actions | `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`, `APPLE_TEAM_ID`, `MATCH_PASSWORD`, `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` |
| `github.com/xfreebird/fastlanecerts` (match storage, public, encrypted) | Apple Distribution + Apple Development certificates and profiles for `md.esemnbun.ios`; Developer ID Application once imported |
| GitHub → Settings → Variables → Actions | Microsoft Store identity for the MSIX: `MOLDSIGN_MSIX_IDENTITY` = `NicolaeGhimbovschi.eSemnBun`, `MOLDSIGN_MSIX_PUBLISHER` = `CN=3AAF334E-BE21-4B3F-8FDE-FBEDDF7498EE`, `MOLDSIGN_MSIX_PUBLISHER_DISPLAY_NAME` = `Nicolae Ghimbovschi` (Partner Center → Product identity) |
| Microsoft Store upload | secrets `MSSTORE_TENANT_ID`, `MSSTORE_SELLER_ID`, `MSSTORE_CLIENT_ID`, `MSSTORE_CLIENT_SECRET` (Partner Center → Account settings → User management → Microsoft Entra applications, role Manager; Seller ID under Account settings). Dedicated tenant `esemnbun.onmicrosoft.com`, application **eSemnBun GitHub Store Publisher**. The `windows` job runs `msstore publish … --appId 9PDPR6RNT42S` only for manual Release dispatches with `submit_windows_store=true`; all four secrets must be present. Each upload requires a higher Windows package/build number. |
| Microsoft Store (Partner Center) | product **eSemnBun**, Store ID 9PDPR6RNT42S, PFN `NicolaeGhimbovschi.eSemnBun_b6ch7rvqfntkc`; free individual account. The Store signs the MSIX, so CI uploads it unsigned; `runFullTrust` (every WinUI desktop app) needs the justification in the submission |
| App Store Connect | app record **eSemnBun**, Apple ID 6826865290, SKU `esemnbun-ios`, primary language Romanian (created in the web UI: the API refuses `POST /v1/apps`) |
| The owner's offline copy (outside git; README inside it) | every value above, the `.p8`, the Android upload keystore, the exported Apple identities, the Developer ID key + CSR |

Run the **Windows Store credential check** workflow (`windows-store-credentials.yml`) to verify the repository secrets using a token request and read-only Store app lookup. It never creates, commits, cancels or publishes submissions. Local validation uses `python3 scripts/check-msstore-credentials.py` with the four `MSSTORE_*` environment variables. The local credential backup is `windows/MSSTORE_CREDENTIALS.json` inside the owner's external secrets folder, with owner-only file permissions; the administrator password is not used by CI.

Apple team `H86U5Z8HYB` (personal account), bundle IDs `md.esemnbun.ios` / `md.esemnbun.mac` (CLI identifier
`md.esemnbun.cli`), Android application ID `md.esemnbun.app`. Linux and Windows identifiers keep the codename.
Losing the Android upload key has a Play App Signing recovery process. Recover `MATCH_PASSWORD` from the authorized backup or coordinate certificate/profile recovery; never automatically revoke or nuke certificates to repair CI.

## Windows Certum signing from macOS (manual)

The public 0.2.14 Windows MSI and standalone CLI were signed with a Certum Open Source Code Signing cloud certificate. The verified manual path uses SimplySign Desktop on macOS, its PKCS#11 module and Jsign; see [the signing skill](../.agents/skills/esemnbun-certum-sign/SKILL.md) and [validation report](reports/certum-jsign-macos-2026-11-20.md). Current builds host MCP inside the Windows desktop app. Check the desktop package and the reader-only CLI executable separately.

Sign EXE/DLL payloads before creating an installer, then sign the final MSI. A signature added to an existing MSI does not change its embedded files' individual signatures. When replacing a released CLI ZIP, refresh its embedded Chocolatey payload, Scoop hash, package-repository download copy, release checksums and website mirror. `cli-packages.yml` performs the derived package refresh; it does not sign Windows binaries.

This manual cloud-signing path has not been integrated into unattended build workflows. The optional CI PFX remains self-signed, Microsoft Store signing is separate, and native macOS binaries continue to use Apple Developer ID plus notarization. Keep OTPs, activation seeds and access tokens out of git, workflow inputs and logs.

## macOS signing + notarization recipe (local)

```bash
bundle exec fastlane mac_signing                    # Developer ID identity from match into the keychain
export MACOS_SIGN_IDENTITY="Developer ID Application" MACOS_TEAM_ID=H86U5Z8HYB
export ASC_KEY_ID=… ASC_ISSUER_ID=… ASC_KEY_PATH=…/AuthKey_….p8     # or NOTARY_PROFILE=<notarytool profile>
scripts/package-macos.sh                            # signs, notarizes (DMG + CLI), staples the DMG
spctl -a -vv -t install dist/macos/eSemnBun-*.dmg   # → "accepted, source=Notarized Developer ID"
```

The standalone app needs the hardened runtime (on) and the `com.apple.security.smartcard` entitlement
(set in `apple/Apps/macOS/MoldSign.entitlements`); it is not sandboxed. The separate
`eSemnBun-macOS-AppStore` scheme enables App Sandbox and uses CryptoTokenKit for reader/card access.

### Mac App Store runtime capabilities

The released Mac App Store app detects compatible USB readers and inserted cards while running
and provides the local HTTPS bridge for both the built-in Browser and compatible external browsers.
The owner confirmed reader/card detection and external-browser operation in the installed 0.2.12
Store app on 18 November 2026; see [the acceptance record](reports/macos-app-store-owner-acceptance-2026-11-18.md).

Keep browser requests enabled and the app running on the same Mac; an external browser may request
local-network permission. The Store build still excludes arbitrary filesystem-path bridge routes
and vendor-process controls. Export signed files to a user-chosen destination. The separate helper that relaunches a fully quit app on reader/card
insertion is available in both the Store and standalone editions.

## Desktop automation and CLI acceptance

The macOS standalone and App Store apps, Linux GNOME app and Windows desktop app include the [MCP listener](../spec/mcp.md). Test each package with the app running outside demo mode. Choose a temporary PDF folder, enable local automation, add a disposable client and verify a synthetic PDF. Check that a proposed visible stamp can be changed during native review. Decline the request and revoke the client. Keep its generated token out of build logs.

The [reader-only CLI](../spec/cli.md) ships as `esemnbun` or `esemnbun.exe`. No standalone MCP executable or approval directory is needed. Run `capabilities --json` and `verify --json` against the packaged binary. Expect `signingMethods` to contain only `card-reader` and `mcpServerAvailable` to be false. The macOS/Linux `server` command belongs to the browser bridge.

## Notes

* **iOS export methods** need matching provisioning; `-allowProvisioningUpdates` lets Xcode create
  development/ad-hoc profiles for a team the logged-in Apple ID belongs to.
* **Android release** enables R8 code shrinking, optimization and obfuscation with
  `proguard-android-optimize.txt`, plus resource shrinking (AND-10). AndroidX/Compose supply their
  consumer keep rules; add app-specific rules only for demonstrated dynamic entry points. Bridge
  resources use absolute classpath paths so obfuscation cannot change their lookup package.
  The standard edition and the [AppGallery edition](../android/README.md#appgallery-edition) both include
  the in-app browser and eID login. Packaging checks the edition marker and browser resources
  before and after signing. Retain each build’s `outputs/mapping/release/mapping.txt` for crash
  retracing under `android/app/build/` (standard) or `android/app/build/appgallery/` (Huawei).
  Validate the optimized Release APK as well as Debug before publishing. Check the new AAB’s
  DEX metrics in Play Console to confirm that the bundle meets each threshold.
* **Windows Native AOT** cannot cross-compile: build `win-x64` / `win-arm64` on Windows (or CI). A
  non-AOT single-file exe can be produced anywhere with `--self-contained -p:PublishSingleFile=true`.
* **Linux**: build on Linux (or CI in the `swift:6.x` image). On macOS, `scripts/test-portable-macos.sh`
  exercises the Linux code paths: OpenSSL AES/CMAC/SHA/RSA, POSIX HTTP client, POSIX + OpenSSL TLS bridge.

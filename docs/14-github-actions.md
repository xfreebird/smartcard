# GitHub Actions and publishing operations

This is the decision guide for `xfreebird/smartcard`. Workflow files and scripts are authoritative. Store state, highest uploaded build numbers, credential availability and pending reviews must be read live. A green build, an uploaded artifact, a review submission and availability to users are different outcomes.

The Apple validation jobs share the Xcode 27 runner pool. When iOS is selected, CI requests
separate iPhone and iPad runners together after the macOS job finishes or is skipped. This keeps
the mobile jobs from queuing behind a long Mac UI run. A macOS failure still allows both mobile
jobs to run unless the workflow was cancelled. Actual overlap depends on runner availability.

GitHub manages CodeQL through default setup. Its Swift autobuilder discovers the [certificate probe workspace](../probes/ios-certificate/README.md#unsigned-analysis-builds) and builds the shared scheme. The unsigned build also compiles the Apple policy package for macOS because CodeQL stops after the first successful Xcode build. Check the Swift autobuild log for both the probe and the Mac package. A successful analysis alone can hide an Xcode failure followed by a successful SwiftPM fallback.

## Choose the smallest operation

| Need | Workflow and inputs | What changes externally |
| --- | --- | --- |
| Validate code or a pull request | `ci.yml`; automatic PR/main push, or manual dispatch for a full run | No signing, stores or releases. Produces validation/package artifacts. |
| Change guides or the landing page | Push website/guide sources; `website.yml` | Validates all locales and deploys Pages from main. Downloads/package feeds are refreshed from the current GitHub release. |
| Build a new Android binary (manual only) | `android-build.yml`, optional `build_number`; leave `upload_play=false` | Reserves an Android version code and produces signed APK/AAB Actions artifacts. No track change. |
| Upload an existing Android bundle only | `android-play-publish.yml`: exact `android_run_id`, `operation=artifact_only` | Uploads the AAB without changing any track or submitting a rollout. Same SHA-256 is a no-op. |
| Publish to closed Android testing | Same workflow, `operation=closed_testing`, `closed_track=alpha` or `beta` | Submits only the selected existing closed track. Production/internal and tester lists are preserved. Review is not approval. |
| Roll out Android to production | Same workflow, `operation=production`, `expected_version=x.y.z` | Assigns the exact bundle to production at 100% with the catalog notes. Refuses a versionName mismatch, a downgrade, or a production track that holds a staged, halted or draft release; other tracks are preserved. Google review still applies. |
| Build and immediately upload a new Play artifact | `android-build.yml`, explicit `upload_play=true` | Legacy convenience path: builds/signs and runs `android_artifact`. Upload only; no closed-track promotion. Prefer build once, then publish the exact artifact. |
| Check Android phone/tablet runtime | `android-runtime.yml` manually | Debug mock screenshots on x86-64 emulator, no reader/PIN or publishing. |
| Upload iOS, macOS or both to TestFlight | `apple-testflight.yml`, `platform=ios|macos|both`, required `build_number` | Selected uploads only; no App Review selection/submission. Only selected runner jobs are allocated. |
| Existing macOS-only upload shortcut | `macos-app-store.yml`, required `build_number` | Same sandboxed macOS TestFlight route. Prefer Apple TestFlight with `platform=macos`; retained for existing callers. |
| Inspect or submit Apple App Review | `apple-app-review.yml`, `platform=ios|macos|both`, `version`, `build_number`, `operation=status|prepare|submit` | `status` is read-only. `prepare` creates or reuses the editable App Store version (release type inherited from the previous version), sets What's New for every existing locale from `distribution/apple/<platform>/<locale>/release_notes.txt` and attaches the processed build. `submit` then submits it for App Review. It never replaces an active review, another unfinished version or a version in review with another build. |
| Produce Windows installer inputs | `windows-build.yml`, required `build_number` | MSI/MSIX/CLI/checksums/winget artifacts; no Partner Center submission. Signing is optional when configured. |
| Validate Windows 7 SP1/8/8.1 compatibility builds | `ci.yml`, selected Windows jobs | Separate `windows-legacy` job builds net461 x86/x64, exercises synthetic signing and packages unsigned MSIs. No bridge identity, signing or publication. |
| Validate Windows Store access | `windows-store-credentials.yml` | OAuth and read-only app lookup, no submission. |
| Publish GitHub installers | `release.yml`, `only=all|desktop|macos|ios|android|linux|flatpak|windows`, optional `tag`, explicit store-safe build numbers | Creates/replaces selected public release assets and checksums. A first `tag` job creates or checks the release tag before any build starts. A `v*` tag builds all platforms. Store actions are opt-in; see below. |
| Publish signed package feeds | `cli-packages.yml`; after successful Release, weekly, or manual | Builds APT/RPM repositories (desktop app and CLI, x86-64 and ARM64) and brew/Chocolatey definitions from a complete existing release, installs from them on both architectures, then uploads feed/definition assets and a tested `.nupkg` to GitHub. It does not submit to Chocolatey Community or winget upstream. |
| New Linux packages of the current apps | `release.yml` with `only=linux` and `tag=v<x.y.z.r>` (a package revision, 0.2.28.1) | Builds the `.deb`, `.rpm` and CLI archive for x86-64 and ARM64 and publishes them as a release of their own. The package feeds and the website follow by themselves. Definitions, the Chocolatey package and the apps' update channel stay those of `x.y.z`: [distribution/packages/README.md](../distribution/packages/README.md) "Package revisions". |
| Stage a Huawei APK draft | `huawei-appgallery.yml`, exact completed main `android_run_id` | Draft only, from the run's `esemnbun-android-appgallery` artifact (the signed APK marked `appgallery`). An active review defers the upload. The workflow never cancels or submits production review. |

**Desktop previews for testers.** Add `<!-- desktop-preview -->` to a same-repository PR description before pushing its next commit. Editing the description alone does not start CI. The next PR run selects all three desktop jobs in addition to normal validation. It keeps the Windows x64, Linux x86-64 and universal macOS app and CLI packages for seven days. Remove the marker after the run starts to restore normal routing for subsequent pushes. Link the exact run’s downloads in the PR and include the expiry date. GitHub requires sign-in and repository read access.

Windows builds have no publisher signature. Use the MSI for the desktop app or the separate CLI ZIP. The Linux packages install the app and CLI separately. The Mac archive contains an ad hoc signed app without iCloud bookmarks and a CLI tarball. These builds have no Apple notarization. The OS may block the previews, and installing them can replace an existing version. Use an isolated test environment.

**Holding downloads for local signing.** For a release requiring Certum, dispatch Release with `hold_publication=true`. The workflow reserves the tag and builds the selected artifacts. This skips only the GitHub Release job. Store uploads requested in the same dispatch still run. Download the artifacts from that run, sign the Windows MSI and the executable in the CLI ZIP, and verify them before creating the public release against the reserved tag. Include checksums, the standard Android APK and public desktop packages. Keep the AppGallery APK, AAB, IPA, PKG, MSIX and test certificate out of the public files. The automatic CLI package job leaves the previous release alone when publication is held. Run CLI package repositories manually after publication, then verify the website feeds against the final assets.

**Release store flags:** `upload_ios_testflight=true`, `upload_android_play=true`, and `submit_windows_store=true` are separate manual choices. All default false; tag pushes do not activate them. The first uploads a signed IPA to TestFlight, the second uploads an AAB artifact without changing tracks, and the third starts a Microsoft Store submission. IPA/AAB/MSIX/PKG store inputs remain Actions artifacts, not public installer assets. The standalone macOS DMG/CLI use Developer ID/notarization; Mac App Store/TestFlight use the separate sandboxed target.

App Review submission is its own workflow (`apple-app-review.yml`) and Play production its own publisher operation. Microsoft manual release after certification, Huawei cancellation/resubmission and Play listing changes remain explicit store operations in the [store skill reference](../.agents/skills/esemnbun-release-stores/references/stores.md). None of them is implied by uploading a build. A skill documents a flow; it does not grant authorization to publish or replace a review.

## CI selection and cost

### Windows 7, 8 and 8.1 build inputs

The separate `windows-legacy` CI job follows the existing Windows routing and participates in `CI result`. It leaves the modern WinUI/.NET 10 job intact. It runs on the supported x64 `windows-2022` hosted image with the SDK selected by `windows/global.json`, Python 3.12 and the image's installed .NET Framework runtime. The target assemblies are net461. Microsoft’s SDK restores `Microsoft.NETFramework.ReferenceAssemblies` 1.0.3 automatically when the corresponding targeting pack is absent; installing an old Framework runtime on the build host or changing the app target to 4.6.2 is unnecessary. [GitHub supported runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners), [SDK targeting-pack resolution](https://github.com/dotnet/sdk/blob/v10.0.100/src/Tasks/Microsoft.NET.Build.Tasks/targets/Microsoft.NET.Sdk.FrameworkReferenceResolution.targets), [SDK reference-package defaults](https://github.com/dotnet/sdk/blob/v10.0.100/src/Tasks/Microsoft.NET.Build.Tasks/targets/Microsoft.NET.Sdk.props)

`windows/legacy/package.ps1` runs the net10 offline tests once, builds the net461 WPF app, core, CLI and Framework smoke harness for x86 and x64, then runs each architecture's synthetic signing, PDFium preview, missing Bluetooth-client and CLI startup checks. Process checks have fixed deadlines and failure stops packaging. PDFium archives, DLLs and notices and the WiX 3.14.1 ZIP remain pinned. MSI database checks inspect both architectures and the Windows 7/8/8.1-only launch conditions without installing the packages on the hosted server.

The job has read-only permissions and no distribution secrets. Its unsigned MSI/ZIP and prepared kit are Actions artifacts for one day, or seven with the desktop preview marker; synthetic evidence and `build-provenance.json` remain for seven days, including on failure. These downloads follow the repository's Actions access rules and are not GitHub Release assets. CI never adds a bridge PKCS#12 identity. Provenance records the source commit, tracked-change flag, version, SDK, build configuration, architectures, runner image/OS, installed Framework Release value, completed checks and package hashes. A hosted pass proves compilation and fixture behavior on that recorded host; Windows 7 SP1, Windows 8, Windows 8.1, 32-bit Windows and physical hardware acceptance remain separate results.

For an authorized local Certum build, run the driver with `-PrepareOnly` into a fresh ignored directory. An approved bridge identity can be supplied explicitly with `-BridgeIdentity`; kits containing it must stay private. Preparation compiles the embedded cleanup actions and records the exact payload. Sign the EXE/DLL payloads and cleanup helpers on local copies, preserving valid third-party signatures where applicable. Run `-PreparedKit <kit> -ExpectedSignerSha256 <publisher-certificate-SHA256> -Output <fresh-directory>` on a supported Windows host. It checks the original manifest, permits only Authenticode changes to executable bytes, requires valid timestamped signatures on every shipped EXE/DLL and binds product/cleanup signatures to the selected publisher certificate before linking. This produces an MSI with signed embedded binaries; the final MSI still needs local Certum signing and independent verification. Recalculate hashes after that last signature. [Installer handoff](../windows/legacy/Installer/README.md), [Certum signing](../.agents/skills/esemnbun-certum-sign/SKILL.md)

The generic Release workflow does not build or collect the legacy kit. No CI job publishes these unsigned packages or submits them to a Store. Publication of the final Certum-signed, verified Windows 7/8/8.1-only MSI is a separate authorized operation against its exact source and final bytes.

### Selected native validation

Android CI checks three identity flows with fictional data. The `identity-portrait` suite
validates portrait conversion, `identity-scan` verifies OCR and both dates, and
`identity-rotation` keeps manual entry and the detail sheet open after a rotation.
Each suite must return its own completion marker.

Android's required native batch also runs `edge-to-edge`: light/dark icon appearance, full-window
content and safe navigation/title bounds, plus the production PIN dialog's actions above a real
emulator keyboard. A suite-specific completion marker is required; an adb shell success alone
does not establish a pass. The separate local `android/scripts/test-edge-to-edge.py` matrix adds
phone/tablet size, both navigation modes, real rotation assertions and an emulated phone cutout.

`Select affected platforms` computes a NUL-delimited Git diff. It starts from the newest earlier head of the same PR or branch whose CI run passed, when the new head contains it (read with the job's `actions: read` token), so a push re-runs only the platforms changed since then, including any a cancelled run left unchecked. Without such a run a PR uses its merge base and a main push its before/after SHAs. Reports, guides and website changes skip native builds. Android/Windows/Linux edits run the corresponding native job plus localization. Swift core changes run Swift, macOS, iOS and Linux. Under `apple/`, iOS-only code (`Apps/iOS`, the share extension, iOS runners) runs only the iOS jobs and macOS-only code (`Apps/macOS`, the reader watcher, the package tests and macOS scripts) only the macOS job; shared app code, the project and the UI tests run both. CI tool tests and Sonar-only scripts run no native job; a CI script used by one platform runs that platform. A `ci.yml` change runs only the jobs whose blocks changed; a change to its header, to an unknown job or an unreadable revision runs full CI. Shared specs/catalog or unknown changes run full CI. Missing history or the first push also falls back to full CI. Manual CI dispatch always selects all native jobs.

Selected native jobs run the Debug mock UI suites on macOS, iPhone and iPad simulators, an Android emulator, Linux GTK under Xvfb/D-Bus, and Windows UIAutomation. Set the repository variable `APPLE_UI_TESTS` to `true` to run the Apple UI journeys. Set `IOS_UI_TESTS` to `false` to pause only the iPhone and iPad mock journeys while keeping macOS UI tests enabled. Set `IOS_UI_TESTS` back to `true` to resume mobile UI tests. The Apple jobs always build every app variant and run the unit tests: the macOS job runs the app policy package tests and integration suites, and the iPhone job runs the Swift core and app policy unit tests on its simulator (`apple/scripts/run-ios-unit-tests.sh`). Apple/Linux application integration suites and Android application unit tests run alongside core tests. UI failures fail the same platform job and `CI result`; missing automation authorization, missing devices and incomplete XCTest completion are errors, never successful skips. UI result bundles/logs are retained for seven days, including on failure. These are injected-service tests, not physical-card or live-PKI evidence. Android uses the API36 AOSP image on the constrained hosted runner; Google-service startup is outside these native mock journeys. Before installing the app, CI checks launcher readiness. The fresh API 36 image opens Home without an injected key. CI can choose Wait once on a system startup dialog for System UI, the system process or the Quickstep launcher. It requires three consecutive healthy launcher observations. Recurrent failures, a second system error or any other app error stop setup. A failed pre-install accessibility dump resets the healthy count and has at most three attempts within the readiness deadline. Readiness trees and boot logs are retained with test evidence. The Android batch requires the saved-identity regression to pass on the same dedicated Debug emulator. It exercises a remembered card without a PIN, clears the NFC and browser choices, then checks reader rediscovery and a fresh model. A separate required browser-authentication UI phase supplies one fictional active certificate plus duplicate remembered metadata, requires one visible identity row with its serial number, and exercises switching to the reader and dismissing the sheet without NFC or PIN entry. Verify journeys also require Clear results beside the top-bar title and retain the document-picker action after clearing.

The iOS batch also requires native carousel gestures, demo/share/restart tests, and a Files-picker protection round trip with byte/permission readback on both device families. Prepared local reruns install the supplied app unless the outer batch explicitly marks it already installed, so app fixes cannot be checked against a stale binary. Android runs crypto/storage and two separate persistence phases after its UI journeys. Windows additionally requires ordinary first launch, a browser bookmark journey, isolated demo transitions, card scrolling and synthetic reader-helper activation. The bookmark script runs against the x64 Debug app with `-WebView`, starts the HTTPS signing service, navigates to a local fixture in WebView2 and checks that the page can be bookmarked. It writes its evidence under `windows-ui-bookmarks`. These checks use separate profiles/processes and do not modify developer data.

The iOS matrix runs up to two jobs in parallel (`max-parallel: 2`). Each runner builds the app. The iPhone job also runs the Swift core and app policy unit tests on its simulator. The iPad job does not since 31 December 2026: the tests and the code they cover are the same on both, and the iPad simulator was too slow for the hosted runner (4 of 8 recent jobs ended in a timeout or lost the simulator or the machine). A fault that appears only on iPadOS is left to the iPad UI journeys. `run-ios-unit-tests.sh iPad FRESH_OUTPUT_DIR` still runs them locally. The combined unit step has a 40-minute deadline: it compiles both test schemes before booting the selected simulator, allows at most 300 seconds for startup, then runs each scheme serially with `test-without-building`. A failed or incomplete result remains a failure. Phase timestamps, simulator inventories and build/test results are retained. The job timeout is 90 minutes per device, including compilation. The 60-minute UI step includes cold simulator startup and permits one recovery on an erased simulator if XCTest loses the app process. The combined results must account for every required case. Both the protection and Documents postchecks must pass. Evidence artifacts include the family name.

The iOS CI wrapper requires an explicit `iPhone` or `iPad` argument and boots only that family's selected simulator. Within the newest eligible runtime, prefer iPhone Duo and iPad mini (falling back to another available tablet). The smaller tablet framebuffer reduces pressure on the 7 GB hosted machine while retaining regular-width tablet navigation, both orientations and all 64 cases. Never select an older runtime solely to obtain a smaller device. Both device families still run every suite. Separate jobs avoid loading the Duo-only 27.1 runtime and the iPad 27.0 runtime together; a simultaneous run encountered an app-launch timeout while both runtimes were active. `MSIGN_UI_FAIL_FAST=1` stops the worker and its child processes after a failed suite or result/postcheck, then shuts down the simulator. Cancellation follows the same cleanup path. Matrix fail-fast is disabled so one device can finish if the other fails. The aggregate requires both families to pass. Rerunning only failed jobs preserves the passing result. Direct local `run-mock-ui-tests.sh` calls keep collecting all suites unless that flag is explicitly set. Incomplete results, assertion failures and timeouts remain failures. Native XCTest runners use `-collect-test-diagnostics never` to avoid Xcode spending up to ten additional minutes collecting a whole-simulator sysdiagnose after a failed test. Normal XCTest logs, screenshots, recordings and result bundles are retained.

The iOS evidence artifact retains each protection suite's `roundtrip.json` alongside XCTest bundles,
test logs and simulator inventories, so restored-byte hashes and private output permissions remain reviewable.

Branch commits cannot create application releases, reserve Android version codes or upload Store versions. The signed Android builder is manual-only; Release remains an explicit `v*` tag or manual action. Website source pushes can still deploy documentation, and scheduled CLI feed refreshes reuse an existing release. No CI completion triggers a publisher.

The generated macOS UI-test runner is built separately and re-signed locally with its existing testing entitlements except App Sandbox. Xcode's copied runner template adds this entitlement independently of `ENABLE_APP_SANDBOX`; a sandboxed runner drops the native fixture launch settings through NSWorkspace. The helper asserts the QA-only bundle identifier before signing and verifies its signature and debugging entitlement. The application under test and host authorization settings are preserved. `MSIGN_UI_BUILD_ONLY=1` validates this harness without closing or launching a developer's running app.

The Apple CI entry point discovers available iPhone/iPad simulators and uses an ad-hoc signed Debug macOS app without distribution credentials. It requires the runner image's existing XCTest authorization and never changes host security settings. GitHub documents this preauthorization in its [macOS image configuration](https://github.com/actions/runner-images/blob/main/images/macos/scripts/build/configure-machine.sh); Windows UI tests use a [hosted graphical runner](https://learn.microsoft.com/en-us/windows/apps/develop/ai-assisted/testing#run-tests-in-ci).

Simulator selection uses runtime version metadata and the selected `iphonesimulator` SDK. Each family uses its newest available runtime in the SDK's major release, without advancing beyond the SDK's minor version; patch runtimes remain eligible. A phone-only runtime can therefore pair with the previous minor tablet runtime. iPhone Duo is preferred when available at the selected version. Missing either family fails setup, and the device/runtime inventories and selected targets are retained with UI evidence. Newer-runtime compatibility checks use explicit simulator IDs through the native test runners; their failures must remain documented separately, rather than being counted as fixed by SDK-line CI.

Routing and publisher guard tests always run, even for docs-only changes. The parallel `Automation and publishing tools` job installs the hash-pinned script requirements and runs the `scripts`, `scripts/agents` and `scripts/tests` suites on every run. `CI result` is the stable aggregate status: selected failures/cancellations fail it; intentionally skipped jobs are accepted. Use this aggregate if configuring a required branch check rather than requiring every platform to run on every commit. CI has read-only repository permissions and no signing/Store secrets.

The iOS mock batch includes `NFCSigningChoiceUITests`: selecting NFC with synthetic reader cards,
returning to the reader, and NFC demo signing without a reader. It never opens a real NFC session
or collects a real PIN. `PINActionsUITests` checks visible, reachable PIN actions in portrait/landscape using a synthetic PIN with hardware disabled. `SharedCardPINUITests` checks shared reader/NFC PIN management, another-card selection and disconnected accounts using only an in-memory fixture vault. Physical acceptance is tracked in [the NFC guide](16-ios-nfc.md).

Design-system boundary tests also run on every commit. They reject signing-core and application
dependencies in the reusable UI folders on Apple, Android, Windows and Linux. Selected Apple and
Linux jobs additionally compile those components independently of the application and signing core;
native mock journeys exercise the presentation adapters in the complete apps. See the
[architecture contract](09-architecture.md) for the component boundaries and mapping responsibilities.

Superseded CI runs are cancelled per PR/branch. Store/release/version-counter jobs use non-cancelling concurrency groups: cancelling an upload can leave an uncertain outcome or consume a build number. Apple Store jobs serialize per platform across both TestFlight entry points and Release's optional iOS upload. GitHub's normal concurrency queue retains one pending run, not an unlimited FIFO; dispatch publishing operations deliberately instead of enqueueing many replacements.

Gradle and NuGet caches contain dependency downloads only. NuGet keys include project/SDK inputs. Ruby uses Bundler's dependency cache; the website caches npm downloads. Recurring validation/intermediate artifacts are retained for seven days, signed build/publishing-result artifacts for 30 days. GitHub Release assets are independent of Actions artifact retention. Android runtime smoke uploads its phone/tablet captures for inspection. Do not cache signing keychains, temporary keys, credentials, mutable store edits or signed output as validation results. SDK guards require the supported Siri/iPhone Duo toolchains before Apple builds. `scripts/gradle-ci.sh` allows up to three attempts for dependency transport failures. When Gradle hides the transport cause behind a missing managed plugin, the wrapper checks its implementation POM at the official repository. A published POM or a temporary repository outage allows a retry with refreshed dependency metadata. Missing versions, permission errors and compiler/test failures remain failures. The Windows compiler download similarly has bounded retries and a mandatory digest check.

## Android: build once, publish exactly that artifact

1. Inspect Publishing overview for unrelated pending app changes; Play commit/review operates at app scope, so resolve those within the intended authorization before submitting another rollout. Confirm CI for the intended source. Dispatch `android-build.yml` and use its successful manual run. Its `esemnbun-android` artifact must contain one signed APK and one AAB. The separate `esemnbun-android-appgallery` artifact holds one signed Huawei APK with the same version code and key. Both editions support in-app eID login. Keep the source run ID.
2. Check the highest uploaded Play version code and the reserved `android-play-vc-*` tags. `scripts/ci/reserve-android-version.sh` is shared by Android build and Release; both serialize through `android-play-version-code`. An explicit reserved code can be reused only for the identical source SHA. Failed builds may leave harmless gaps. Build numbers are integers, not marketing versions.
3. Dispatch the new publisher with the exact source run. It accepts the main Android workflow or a completed Release run from main/a stable version tag, verifies package identity and the pinned public upload-certificate fingerprint, and checks the AAB signature. A completed source run with a later upload failure is usable only if its already packaged artifact passes these checks.
4. Select `artifact_only` for an inactive bundle, `closed_testing` and the intended existing closed track for submission, or `production` with `expected_version` set to the artifact's marketing version for a full production rollout. Review EN/RO/RU notes in `localization/catalog.json` first; `notes_json` can explicitly supply a releaseNotes array. No listing images, descriptions, testers or other tracks are edited.
5. The publisher verifies Google's returned version code/hash, validates the edit, commits with `ERROR_IF_IN_REVIEW`, then performs an independent read to verify the bundle and unchanged tracks. A byte-identical bundle is reused. It refuses a selected-track downgrade.
6. Read the workflow result artifact and Play Console **Publishing overview**. `submitted` means submitted for Google review; `completed` on a track does not prove tester availability. Managed publishing and approval may still delay availability.

Examples (owner's main Mac):

```sh
GH_HOST=github.com gh workflow run android-build.yml -R xfreebird/smartcard -f upload_play=false
GH_HOST=github.com gh workflow run android-play-publish.yml -R xfreebird/smartcard \
  -f android_run_id=EXACT_RUN_ID -f operation=closed_testing -f closed_track=alpha
GH_HOST=github.com gh workflow run android-play-publish.yml -R xfreebird/smartcard \
  -f android_run_id=EXACT_RUN_ID -f operation=production -f expected_version=X.Y.Z
```

Replace `EXACT_RUN_ID` with the numeric run you inspected. The publisher accepts the Android build workflow on main, or Release on main/a stable version tag. It does not build again or consume another version code. Legacy `bundle exec fastlane android_testing` changes **both internal and closed** tracks and is guarded by `PLAY_ALLOW_INTERNAL_AND_CLOSED=true`; it is not the one-track flow.

## Apple: submit an uploaded build for review

1. Upload with `apple-testflight.yml` and wait until App Store Connect shows the build as processed (VALID) with its export-compliance answer.
2. Commit the What's New text in `distribution/apple/<platform>/<locale>/release_notes.txt` (generated from `localization/catalog.json` by `scripts/prepare-store-metadata.py`). Every locale the App Store version has needs a file; a missing one stops before any change.
3. Run `operation=status`, then `submit` (or `prepare` to stop before the review submission). The job waits for the TestFlight upload concurrency of the same platform.
4. `submitted` means waiting for review, not approval. The release type (manual or after approval) comes from the previous version; App Store Connect shows the review result.

```sh
GH_HOST=github.com gh workflow run apple-app-review.yml -R xfreebird/smartcard \
  -f platform=both -f version=X.Y.Z -f build_number=EXACT_BUILD -f operation=status
# The same with -f operation=submit after checking the status output.
```

The owner can run the same script locally with the secrets folder's App Store Connect key (`ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_PATH`): `python3 scripts/app_store_submit.py --platform ios --version X.Y.Z --build EXACT_BUILD --operation status`.

## Expected cases and recovery

The Linux integration and coverage jobs run their GNOME tests under Xvfb with line-buffered output. The 12-minute command deadline leaves time for the runner to upload the last test name if a dialog never closes. A timeout fails the check. Reproduce it using the same Swift image and libadwaita version, then rerun the full suite after the fix.


| Result/case | Meaning and next action |
| --- | --- |
| `already_uploaded` / `already_configured` | Hash/release already matches; no upload or commit was repeated. |
| `deferred_review` | Existing review preserved. A warning and result artifact explain that nothing was submitted; rerun the same exact artifact after review completes, or handle replacement separately when authorized. |
| Unknown/expired/missing Actions artifact | Stop. Identify the intended binary again; rebuild only when necessary with a new unused code. Never silently pick “latest”. |
| Wrong signature, hash, source workflow, package, version or downgrade | Hard failure. Correct the artifact/configuration; do not retry to bypass validation. |
| `outcome_unknown` after upload/commit timeout | Inspect the result checkpoint, live bundles/tracks and review state before retrying. Do not automatically repeat a store mutation. |
| App is still a Play draft | A completed closed rollout may be rejected. Finish the app setup or explicitly stage a draft through the intended flow; never describe a draft as published. |
| API cannot edit listings (403) | Use Console for an authorized listing update. Setting `PLAY_UPLOAD_METADATA=true` does not grant permissions. |
| Play rejects an existing halted-track state | Inspect/resolve only within separately authorized track changes, or use Console's artifact-only upload. Do not resume another track to make an artifact-only edit succeed. |
| Play: `Production has a staged, halted or draft release` | The publisher will not supersede a partial rollout or discard a draft. Complete, halt or remove it in Play Console as authorized, then rerun. |
| Apple App Review `already_submitted` | The version already holds this build in review, approved or live; nothing changed. |
| Apple App Review `outcome_unknown` | The submit request was sent, or timed out, and App Store Connect did not confirm the review state. Run `operation=status` before anything else; never resubmit blindly. A `stopped` result with `changesMade: true` means What's New or the build changed but nothing was submitted. |
| Release `tag` job: tag points elsewhere and has no release | A stale tag from an earlier failed run. Delete it with the owner's account or pass another `tag`; the job refuses to publish a build under a tag on a different commit. |
| Apple build already used / missing profile | Read App Store Connect's actual maximum, select a larger build, or obtain an authorized profile refresh. Build/signature success is not TestFlight processing success. |
| Windows submission in certification / Huawei review active | Preserve it until replacement is authorized. Credential checks and draft uploads are not publication. |
| Partial GitHub release | Inspect per-platform job results and assets; rebuild only the missing/broken platform using `only`, preserve other assets, then verify checksums/feeds/Pages. |
| CLI feed workflow says “waiting” | Required release assets are incomplete. Complete the release and rerun; this is not a published feed. |

## Secrets, identities and storage

Configured values are managed under [repository Actions secrets](https://github.com/xfreebird/smartcard/settings/secrets/actions); public configuration is under the adjacent Variables tab. Verified configured repository secret **names** on 8 November 2026. Values were not read from GitHub (GitHub cannot return them) or written into this guide. The configured owner's backup is **`~/Desktop/eSemnBun-secrets/` on the main Mac**, outside this repository, with its own README and `secrets.env`; the MacBook Air holds an identical copy (release credentials compared by hash on 27 November 2026) and is also an approved publishing host. Other developers use their own approved secret source; do not assume the same path or transfer this folder to test hosts. The backup is an owner-managed external copy, not a repository file or an assertion that cloud backup/offline protection is configured.

| Repository secret(s) | Consumer / purpose | Owner backup location relative to external folder |
| --- | --- | --- |
| `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` | Apple TestFlight, Mac Store, Apple App Review, Release: App Store Connect auth, match, notarization, review submission. Download statistics: sales reports (read-only) | `secrets.env`; `apple/AuthKey_<KEY_ID>.p8` (`ASC_KEY_PATH` is the local file alternative) |
| `ASC_VENDOR_NUMBER` | Download statistics: the account number App Store Connect asks for with its sales reports (Payments and Financial Reports shows it) | `secrets.env` |
| `APPLE_TEAM_ID` | Release macOS signing identity/team | `secrets.env`; public team identifier, stored as a secret for existing workflow compatibility |
| `MATCH_PASSWORD` | Decrypt Apple signing storage | `secrets.env`; Apple certificates/profiles are encrypted in `github.com/xfreebird/fastlanecerts`, branch `master` |
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | Android build/Release: sign upload APK/AAB | `android/esemnbun-upload.jks` and `secrets.env` |
| `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON` | Play artifact, closed-track and production submission (production permission granted 27 November 2026); no use in normal CI. Download statistics: the install reports in Google's bucket (read-only; needs the account permission "View app information and download bulk reports") | `google/GOOGLE_PLAY_SERVICE_ACCOUNT_JSON.json` |
| `HUAWEI_APPGALLERY_SERVICE_ACCOUNT_JSON` | Huawei draft API. Download statistics: the download report (read-only) | `huawei/HUAWEI_APPGALLERY_SERVICE_ACCOUNT_JSON.json` |
| `MSSTORE_TENANT_ID`, `MSSTORE_CLIENT_ID`, `MSSTORE_CLIENT_SECRET`, `MSSTORE_SELLER_ID` | Windows credential check; explicitly opted-in Store submission. Client ID also supplies package identity integration. Download statistics: the acquisitions report (read-only, without the seller ID) | `windows/MSSTORE_CREDENTIALS.json` (legacy notes in `windows/secrets.txt`) |
| `WINDOWS_MSI_CERTIFICATE_PFX_BASE64`, `WINDOWS_MSI_CERTIFICATE_PASSWORD` | Windows build/Release: current optional self-signed MSI signing | `windows/esemnbun-msi-self-signed.pfx`, `windows/esemnbun-msi-password.txt`; `.cer` is the public certificate |
| `RELEASE_BRIDGE_P12_BASE64` | Release packaging restores the PKCS#12 approved for distribution with the browser bridge | Maintainer-provisioned runtime resource |
| `PACKAGE_SIGNING_KEY` | CLI package repositories: sign APT metadata/RPM packages | `packages/signing-private.asc`; revocation certificate beside it |

Optional Azure Artifact Signing variables are referenced but **not configured as repository secrets** in this snapshot: `MOLDSIGN_TS_ENDPOINT`, `MOLDSIGN_TS_ACCOUNT`, `MOLDSIGN_TS_PROFILE`, `AZURE_TENANT_ID`, `AZURE_CLIENT_ID`, `AZURE_CLIENT_SECRET`. They are only for Windows signing jobs, not validation CI. `MOLDSIGN_TS_DLIB` is a temporary runner path to the downloaded signing client, not a credential. The workflow's self-signed MSI certificate is not public CA trust; Microsoft separately signs Store-distributed MSIX packages. The public 0.2.14 MSI and standalone CLI were separately signed with Certum using the [manual macOS signing skill](../.agents/skills/esemnbun-certum-sign/SKILL.md); the cloud private key is not an exportable PFX or a configured CI credential.

The owner's manual GitHub CLI session is authenticated as `xfreebird` using the main Mac's macOS keychain/keyring. Use `gh auth status --hostname github.com` to inspect account/storage status without printing its token, and `GH_HOST=github.com` on commands so the separate employer host session remains untouched. This local CLI credential is not a repository Actions secret.

GitHub **variables** are public configuration: `ENABLE_PAGES_DEPLOYMENT`, `MOLDSIGN_MSIX_IDENTITY`, `MOLDSIGN_MSIX_PUBLISHER`, `MOLDSIGN_MSIX_PUBLISHER_DISPLAY_NAME` are configured. `ANDROID_UPLOAD_CERT_SHA256` optionally overrides the public upload-key fingerprint (default pinned in the publisher). Legacy `PLAY_CLOSED_TRACK` / `PLAY_CLOSED_RELEASE_STATUS` affect only the explicitly enabled legacy lane; the new publisher takes its closed-track input. `GITHUB_TOKEN` (`github.token`, passed as `GH_TOKEN`) is short-lived and generated per job; there is no owner backup of it.

Local Apple certificate/profile administration can additionally use `MATCH_GIT_BASIC_AUTHORIZATION` for write access to encrypted match storage and optional `MATCH_KEYCHAIN_NAME`, `MATCH_KEYCHAIN_PASSWORD`, `ESEMNBUN_SIGNING_KEYCHAIN`. Routine CI reads match without changing it; certificate regeneration/nuking is a separate owner operation. Exported Apple identities are backed up under `apple/`, while active signing identities live in authorized macOS keychains.

Jobs decode signing files only into runner-temporary storage and remove them after use; Fastlane CI uses a temporary keychain. Never print tokens/key JSON/passwords, upload them as artifacts, or put secret values in workflow inputs, commands, reports or git. Runtime card PINs and MCP credential providers (Keychain, Credential Manager, Secret Service, 1Password, environment) are separate from distribution credentials; **do not add a user's card PIN to Actions secrets**. The bundled vendor `localhost.p12` is a shipped bridge identity, not a user's PIN or signing key; follow the project's private vendor-material rules.

To audit configuration without reading values:

```sh
GH_HOST=github.com gh secret list -R xfreebird/smartcard
GH_HOST=github.com gh variable list -R xfreebird/smartcard
```

For rotation, provision the replacement with the relevant store/provider, update only its GitHub secret and the authorized external backup, then run the narrow credential check or build validation before publishing. Don't rotate the Android upload key, certificates or Store applications merely to repair a pipeline failure.

References: [GitHub concurrency](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency), [GitHub secret use](https://docs.github.com/en/actions/security-for-github-actions/security-guides/using-secrets-in-github-actions), [Play commit/review behavior](https://developers.google.com/android-publisher/api-ref/rest/v3/edits/commit), [release skill](../.agents/skills/esemnbun-release-stores/SKILL.md), [signing details](../fastlane/SIGNING.md).

### Website downloads

The Downloads page links every file to the release file on GitHub, `https://github.com/xfreebird/smartcard/releases/download/v<version>/<name>`, in English, Romanian and Russian. GitHub redirects that address to the file: no token, no address that expires and no script are involved. The website carries no copy of an installer, and the Website workflow downloads none. With its read-only token it reads release descriptions only (`website/scripts/generate-downloads.py`) and writes name, address, size and SHA-256 into `website/src/data/release.json`.

What the generator refuses: a release that is a draft, a pre-release, not tagged `vX.Y.Z` or of another repository; a file whose listed address is not exactly the one built from repository, tag and name; a name that carries another version than its tag; a size that is missing or impossible; a missing SHA-256 digest. When a release omits a platform, that platform's file is kept from the checked-in `release.json` with its own version, and only after the release it names (`gh api …/releases/tags/<tag>`) still lists that file with the same size and digest. If the build stops with "Checked-in size or SHA-256 differs", a file of an earlier release was replaced after the snapshot: refresh the snapshot as in the developer handbook, do not edit the numbers by hand.

**Do not remove the files of a release that the page still offers.** A link to a deleted release file is a dead link at once, where the copy on the site used to live until the next deployment. Before pruning release assets, read `website/src/data/release.json`: every address in it must stay. The next website build stops when one is gone.

What stays on the website under `/packages/`, staged once for the three languages by `scripts/packages/fetch-site-repositories.py` after the signature checks:

| Path | Why it is on the site |
| --- | --- |
| `apt/`, `rpm/<architecture>/`, `signing-key.asc`, `signing-key.gpg`, `esemnbun.repo` | The signed APT and RPM repositories that installed systems read: the desktop app and the CLI, x86-64 and ARM64. The RPM in the repository is signed and so differs from the release file. The signature of each architecture's RPM repository is checked before staging. |
| `version.json`, `downloads/<tag>/esemnbun-package-definitions.zip` | The Homebrew and Scoop updater (`xfreebird/homebrew-utils`) reads the version and the digest, then this archive of text definitions. The Scoop manifest's `checkver` reads `version.json` too. For a package revision `x.y.z.r`, `version` and `<tag>` stay `x.y.z` and `packages` names the revision. |
| `downloads/<tag>/` with the three CLI archives and `LICENSE`, for the current packaged release and the two before it | The published Homebrew formula, Scoop manifest and Arch `PKGBUILD` download from these addresses (`scripts/packages/generate.py` writes them). They go when the definitions name GitHub instead: PLAN.md X-19. |
| `PKGBUILD`, `mcp.md`, `index.html` | Text the Downloads page and the documentation link to. |

The Chocolatey `.nupkg` is not among them: the page links to the release file, and the site keeps no copy. `website/static/downloads/esemnbun-agent-integrations.zip` is not a release file (agent configurations and skills from this repository) and stays a site file; Docusaurus writes it under `/ro/` and `/ru/` as well.

Addresses that stop answering: `/release-downloads/<tag>/<file>` and `/packages/downloads/<tag>/esemnbun-cli.<version>.nupkg`. GitHub Pages serves files only and cannot redirect an address to another host; a page with a redirect in place of a binary would hand HTML to whatever asked for an installer, so none is published and these addresses answer 404. They were never stable: every deployment rebuilt `/release-downloads/` with only the files offered at that moment. The installed apps are not affected: `/updates/{macos,windows,linux}.json` still name the page `https://esemnbun.md/downloads/`, not a file.

**After a release with new Linux files, the website build stops on purpose** until the release evidence is checked in: `website/tests/downloadComponents.test.mjs` lists the reviewed Linux files with their SHA-256 and the version whose package and library minimums were checked. Refresh `website/src/data/release.json` and `package-release.json` with the two generators, check the minimums of the new files (`rpm -qpR`, `dpkg-deb -f`), then update that list, `reviewedVersion` and the `linuxMinimumScope` text. The same holds for a package revision.

After the build, `npm run verify:downloads` (`website/scripts/verify-downloads.mjs`) reads the built pages in the three languages: every offered file must be a link to its release file on GitHub, no link may point at a copy on the site, and no installer may be in the output outside the table above.

### Download counts on the website

`download-stats.yml` counts downloads per platform about every third day (and on a manual run from `main`) and the Website workflow builds the site again when it completes. `scripts/download_stats.py` asks five sources, each for totals only, and changes nothing in any store:

| Source | What is counted | Platforms |
| --- | --- | --- |
| GitHub releases | The download count of every installer and CLI archive (`.dmg`, `.msi`, `.msix`, `.apk`, `.deb`, `.rpm`, `.flatpak`, the CLI archives and the Chocolatey package). Checksums, the certificate and the package feeds are left out. | macOS, Windows, Linux, Android |
| App Store Connect sales reports | First downloads (product types `1`, `1F`, `1T`, `F1`); updates and downloads again are not counted. One daily report per day, up to two days back. | iOS, macOS |
| Microsoft Store analytics | Acquisitions | Windows |
| AppGallery Connect | New downloads | Android |
| Google Play install reports | `Daily User Installs` from the monthly overview files in Google's bucket | Android |

APT, RPM, Homebrew, Scoop and Arch installs are not counted: those feeds report no numbers.

The run keeps two files on the `stats` branch, one commit per run and nothing else on it: `state.json` (what was learned: the last count of every release file, the last day read from Apple, each source's last answer) and `downloads.json` (what the site shows). The rules:

- **A platform is published only when every source of it has a count.** A count that leaves a store out would be read as the whole. A source that cannot be asked yet starts from `BASELINE` in the script: Google Play counts with the 217 installs its public store page reported on 24 December 2026, until Google lets the service account read the install reports. The first real answer replaces that value once it is higher.
- **A source that fails keeps its last count, and no count goes down.** GitHub forgets a deleted release file's downloads, so a file's last known count stays in the state. Run the workflow by hand before deleting release files, so the last downloads are counted.
- **The run fails when a source that answered before stops answering** (the counts stay published from its last answer). A source still on its starting value is a warning. The run's summary lists every source.
- **Only checked numbers reach the site.** The website build takes `downloads.json` with `gh api` and passes it through `download_stats.py site`, which lets through a date and positive whole numbers for known platforms and nothing else. `website/src/data/download-stats.json` in the repository holds the starting counts of 24 December 2026 (a local run of the collector, with Google Play's public figure); a pull request build and a build before the first run show those.

A look before publishing: `python3 scripts/download_stats.py collect --state <file> --output <file>` with the same variables as the workflow writes local files and touches nothing on GitHub (`ASC_KEY_PATH` works in place of `ASC_KEY_P8`). The failure texts are status codes and fixed words only: an answer's own text can carry account names.

### Temporary website runner recovery

If a hosted Actions spending limit blocks Pages deployment, the Website manual dispatch accepts `runner=esemnbun-recovery`. Automatic pushes and pull requests still use `ubuntu-latest`. Start a repository-scoped ephemeral runner with that label on an owner-controlled Mac; register a fresh ephemeral runner for each of the build and deployment jobs, then remove its local workspace and credentials. Do not install a persistent service or use this label for untrusted pull requests. The workflow retains its Pages environment and OIDC permissions. No signing or Store secrets are needed. Verify the final Pages job and live routes; successful local rendering alone is not publication.

The recovery host needs `uv` with an existing managed Python3.12 (`uv python find 3.12`), Node tooling prerequisites, `gh`, `gpg`, `gpgv` and GNU tar (`gtar` on macOS). Hosted runners use `setup-python`; recovery selects the existing managed interpreter without creating a system-wide hosted tool cache.

CI Linux/Windows package artifacts expire after one day; signed Release artifacts keep their separate release retention. CI packages are reproducible validation output. Preserve current release inputs, store-upload artifacts and diagnostic evidence when clearing obsolete CI packages. Hosted storage enforcement may take hours to reflect deletions.


## Scanner hardening and dependency verification (uncommitted acceptance)

Actions are pinned to full SHAs with their version comments retained. Workflow permissions default to read-only; release/feed publishers and Android counter reservation declare their needed write permission at job scope. Windows Release build-number overrides are environment data validated as positive bounded integers before packaging. Updating an action pin or dependency never authorizes a publishing smoke test.

Website CI installs the locked npm graph with `--ignore-scripts`; recheck lifecycle requirements when adding build dependencies.

Play/AppGallery uploader installs use `scripts/requirements/store-publish.txt` with wheel-only, hash-checked dependencies for CPython 3.12 on Ubuntu 24.04 x86_64. To refresh deliberately, resolve `store-publish.in` into a fresh ignored wheel directory with the target Python/platform, then run `scripts/ci/lock-publisher-wheels.py` against it. Review the changed packages and hashes before accepting the lock. Never copy credentials into package metadata or logs.

Android builds enforce `android/gradle/verification-metadata.xml`. To refresh after a reviewed dependency change:

```sh
android/gradlew -p android --write-verification-metadata sha256 resolveDependencyVerification
android/gradlew -p android resolveDependencyVerification
```

This task resolves external artifacts, including the AGP-matched lint tools and AAPT2 host classifiers, without app compilation/tests/signing or version reservation. Do not run `--write-verification-metadata` as an automatic fallback in CI: it would trust the changed bytes that verification was meant to reject. Update the explicit tooling coordinates when changing AGP. Review checksum additions and validate clean-cache builds on the intended hosts.

### SonarQube Cloud coverage

`sonar-coverage.yml` generates coverage independently of required app validation. Its manual run generates reports with the repository variable `SONAR_CI_ENABLED` unset. Set the variable to `reports` to validate report generation on main and same-repository pull requests without contacting SonarQube Cloud. Set it to `true` after switching analysis methods to enable imports on those refs. Fork and Dependabot pull requests continue to use the existing secret-free CI checks.

| Test suite | Coverage imported |
| --- | --- |
| SwiftPM core and Apple application policies | LLVM line coverage in Sonar generic XML |
| Linux GNOME integration | LLVM line coverage in Sonar generic XML |
| Android core, app and USB unit tests | JaCoCo XML from each module, enabled with `-PsonarCoverage=true` |
| Modern Windows portable tests, legacy net10 tests and net461 x86/x64 synthetic signing/preview/CLI | One merged Microsoft `dotnet-coverage` XML report, with source paths rebased and checksums checked on the Linux scanner host. |
| Website Node tests | LCOV for `website/src` components, hooks and pages (JSX loaded through the Babel test hook in `website/tests/support`) |

Each report is measured only when its files changed. `scripts/ci/sonar_reports.py` names a report after the files it is measured from: every tracked path and the id of its contents that the CI routing (`select_jobs.py`) sends to that platform, plus the measuring tools (`scripts/ci/sonar-*`), which count for every report, and from the coverage workflow its header and the job that measures that report. A change to the jobs that select, keep or analyze renames no report, so nothing is measured again to change how reports are stored. A path the routing does not know also counts for every report. The `select` job looks each name up in the Actions cache and starts a measuring job only for a name that is not there, so a website change measures the website report alone (the Website Node tests have a job of their own, apart from Android) and a documentation change measures nothing. `Keep the measured reports` stores what the run measured, and `analyze` takes all five reports from the cache, so every analysis still has the complete coverage. A pull request that changes nothing the scanner reads (no report's files and not `.sonarcloud.properties`, compared with its target) is not analyzed; `main` is analyzed on every push from the kept reports. A manual run measures every report again. Reports are kept and taken on Linux jobs only: a cache written on macOS, on Windows or inside a container is not always found on Linux. GitHub removes a cache nobody read for seven days and keeps a pull request's caches for that pull request alone, so the first run after a quiet week, and the first run on `main` after a merge, measure what they do not find. When `analyze` fails with a report missing from the cache, re-run all jobs, not only the failed one: only `select` decides again what to measure.

The reports measure the listed suites. Native UI journeys, physical card operations and other language/tooling tests still have their own validation. The Bluetooth radio adapters of the phone signer (BlueZ, CoreBluetooth, WinRT and Android's GATT server) are listed in `sonar.coverage.exclusions`, with the Android phone's Keystore-backed seal and camera adapter: no runner has a Bluetooth stack, an Android Keystore or a camera, so they stay analyzed for issues but do not count as uncovered. The rules above them are tested against in-memory links, a key held by the test and drawn camera frames. SonarQube Cloud computes project and new-code measurements over the analyzed source scope, including uncovered lines. The workflow supplies no coverage threshold. The project quality gate remains the authority.

The Windows report remains a single cached report. Its `windows-2022` job merges the modern portable tests, legacy net10 tests, and both net461 architectures' synthetic Framework smoke, native PDF preview and CLI help runs. Microsoft supports managed dynamic instrumentation on Windows x86/x64 and documents verifiable probes for Framework's Code Access Security checks. The collector uses dynamic managed instrumentation with verifiable probes and disables native instrumentation; PDFium's own native implementation is not measured. Every part must contain executed product code, legacy unit tests must cover both Core and CLI sources, and each preview run must cover original `windows/legacy/App/Preview` source lines and emit its completion marker. Missing Framework collection fails the job; a net10-only report is not substituted. [Microsoft coverage collection](https://learn.microsoft.com/en-us/dotnet/core/additional-tools/dotnet-coverage), [Framework instrumentation and verifiable probes](https://github.com/microsoft/codecoverage/blob/main/docs/instrumentation.md)

Legacy App, Core and CLI runtime sources participate in analysis and coverage. Tests, FrameworkSmoke and Installer sources stay outside analysis. The smoke harness compiles linked App sources, so their original PDB paths contribute real coverage while the harness's own files remain excluded. This measures the exercised preview and shared helpers; it does not constitute full WPF page, navigation, consent/PIN-dialog or document-queue UI coverage. Those shipped paths remain eligible and uncovered where no test executes them. Raising their measured coverage requires an automated synthetic UI journey with injected services; the interactive `--desktop` and `--browser` checks are separate evidence. No legacy coverage exclusions or quality-gate threshold changes are applied. The detailed per-run XML/logs are retained for seven days under `windows-coverage-evidence-<commit>`.

First inspect the workflow's generated reports in `reports` mode, or from a manual run with `SONAR_CI_ENABLED` unset. Configure a SonarQube Cloud token with analysis access to `xfreebird_smartcard` as the repository Actions secret `SONAR_TOKEN`. Turn off the project's automatic analysis in **Administration → Analysis Method**. Set `SONAR_CI_ENABLED` to `true` and run CI through a trusted PR or on `main` once the workflow is there. Verify coverage in the SonarQube Cloud analysis and the GitHub check. If the migration fails, unset `SONAR_CI_ENABLED` before restoring automatic analysis. The two analysis modes cannot run concurrently. [SonarQube Cloud coverage documentation](https://docs.sonarsource.com/sonarqube-cloud/analyzing-source-code/test-coverage/overview)

The combined scanner runs on Linux because SonarQube's Swift analyzer does not run on Windows. It builds the portable .NET solution and production legacy App/Core/CLI net461 projects for compiler-based analysis, and indexes the WinUI source files. The SDK restores Framework reference assemblies for these builds; it does not run WPF on Linux. Full WinUI compilation and UI validation run in the native Windows CI job. The scanner takes its scope from `.sonarcloud.properties`: only shipped runtime code is analyzed (the native apps with their extensions and helpers, the Swift core with its CLI and MCP server, the Windows projects and the website's pages). Tests, fixtures, build, CI, release and documentation scripts, packaging tools and debug-only Android sources are outside it, and the CI automation suites validate the scripts instead. The coverage workflow uses read-only GitHub permissions and requires neither Store credentials nor signing. The Sonar token is scoped to scanner steps. Android dependency verification remains strict, including the additional test-only JaCoCo graph.

The Android build policy command emits JSON to stdout. CI and packaging select their own fixed output files for the toolchain and bundle reports.

The uncommitted changes and complete automated/real integration acceptance matrix are recorded in [the hardening handoff](reports/scanner-hardening-integration-2026-11-22.md). A successful dependency-resolution task is not a passing application build or test run.


Android optimization follow-up: the local toolchain is AGP 9.5.3 / Gradle 9.9.2 / Kotlin 2.4.21 (compileSdk 37.2, targetSdk 36), with built-in Kotlin for Android modules and an explicit optimized-resource policy. Update matched lint/AAPT2 verification coordinates with AGP; preserve the checked Gradle distribution checksum. Dependency resolution does not validate the optimized output: require clean Release APK/AAB, lint and real resource-sensitive integration before an authorized upload. Existing Play notices remain tied to their uploaded bundle.


### Actions enforcement of the Android R8 toolchain

All four Android build entry points (`ci.yml`, `android-runtime.yml`, `android-build.yml` and Release's Android job) run `scripts/ci/android_build_policy.py --verify-wrapper` after JDK setup and before building or reserving a version. It checks the selected AGP/Kotlin/Gradle policy, distribution checksum, explicit optimized resource shrinking and actual wrapper/daemon-JDK selection. Cache inputs include the version catalog, daemon criteria, wrapper JAR/properties and dependency-verification metadata; no workflow substitutes a system Gradle installation.

Secret-free CI additionally compiles an unsigned optimized Release APK/AAB and runs Release lint. It rejects the AAB unless embedded AGP/R8 metadata confirms the selected plugin, shrinking/optimization/obfuscation, full non-Debug mode and optimized resource shrinking. This creates no signing material, version reservation or store upload. Its report and mapping are retained with CI evidence.

Both signed workflows use `scripts/package-android.sh`, which applies the same preflight, validates the actual AAB before signing, and validates/hashes the final AAB. Their existing Android Actions artifact also retains `optimization/` with mapping, configuration and a build-policy report. The public Release file filter continues to publish only its existing installer asset types; optimization evidence is not added to public release downloads.

The same script builds the [AppGallery edition](../android/README.md#appgallery-edition) with `-PappGallery=true`. Both workflows retain the Huawei APK and its R8 mapping in `esemnbun-android-appgallery`. The Release job excludes this artifact from public downloads.

Both editions support in-app browsing and eID login. Before and after signing, `scripts/android_edition.py` checks the packaged edition marker, a `WebView.loadUrl` reference and the eID bridge resources. CI runs the browser and MPass login tests for AppGallery and applies the same package checks to the unsigned Huawei APK, standard APK and standard AAB. The Huawei draft workflow verifies the APK signature, application ID, version code and `appgallery` marker before upload.

Artifact-only publishers continue to reuse the explicitly selected source artifact. They do not rebuild an older bundle with the new toolchain; choose the new successful source build after testing and an authorized commit/push. The workflow changes here are local until that push and do not establish a hosted CI pass.

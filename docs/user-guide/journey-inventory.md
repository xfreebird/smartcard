# Illustrated user guide: feature and journey inventory

These journeys describe the instructions to cover and the evidence to collect. Native screenshots must use isolated fictional data. Capture fixtures demonstrate the interface. Check hardware, credentials and live services separately.

## macOS signing refresh — 12 November 2026

Refresh Sign, progress, per-file error and PDF stamp screenshots in EN/RO/RU after moving Sign to the trailing bottom safe area. Capture the production main window and native stamp sheet with isolated fictional data. Check the action stays readable with the complete batch count, the busy state remains disabled, and localized step markers match the new placement. Native XCTest execution is recorded separately from these visual captures.

## Deliverables and languages

Publish English (`en`), Romanian (`ro`) and Russian (`ru`) guides. The website already declares those three locales in `website/docusaurus.config.js`; all three native interfaces are localized. Capture each language natively: translated prose around an English screenshot is insufficient.

| Guide | Devices / presentation | Existing destination |
| --- | --- | --- |
| macOS desktop | Native Mac window; distinguish standalone and Mac App Store | `website/docs/platforms/macos.md` |
| iPhone | Phone portrait plus landscape workflow where it changes layout | `website/docs/platforms/ios.md` or a linked iPhone guide |
| iPad | Tablet portrait/landscape and constrained multitasking | Separate linked iPad guide; do not reuse phone captures |
| Android phone | Native phone compact navigation | `website/docs/platforms/android.md` or linked phone guide |
| Android tablet | Native expanded tablet navigation; constrained window behavior | Separate linked tablet guide |
| Linux desktop | Native GTK/libadwaita; Ubuntu/Fedora package differences | `website/docs/platforms/linux.md` |
| Windows desktop | Native Windows app, including the tray and Settings | `website/docs/platforms/windows.md` |
| macOS CLI | Terminal commands, installation, USB reader signing | `website/docs/platforms/macos-cli.md` |
| Linux CLI | Terminal commands, PC/SC reader service | `website/docs/platforms/linux-cli.md` |
| Windows CLI | PowerShell commands, USB reader signing | `website/docs/platforms/windows-cli.md` |

Localized copies belong under `website/i18n/{ro,ru}/docusaurus-plugin-content-docs/current/platforms/`. Windows desktop and CLI are covered in all three languages. Desktop tasks use fresh native numbered captures; CLI tasks use explicitly instructional terminal panels.

Use `GuideScreenshot` with screenshot-native numbered callouts and a matching step list. One goal per journey. Each numbered action must point at an actually visible control, not a hidden action or an inferred gesture. For dialogs, output states or another tab, use a subsequent image. Keep original clean PNGs available as the source for overlays. Every image needs useful localized alternative text.

## Core GUI journey coverage matrix

Each row is required on every applicable GUI form above, in each language. An image may support several tightly related steps; do not attempt to fit every journey into one overview screenshot.

| ID | User goal and numbered actions | Screenshot sequence / required visible evidence | Applies |
| --- | --- | --- | --- |
| G01 | Install and open: choose correct app package/channel, install, open, locate primary navigation | Download/install illustration where practicable, first native window/screen; link canonical Downloads rather than private GitHub assets | All |
| G02 | Connect reader: attach compatible USB/adapter, grant access if asked, insert card, wait, confirm holder/expiry | No reader → empty reader → loaded card; Android USB access state | All; Android permission is specific |
| G03 | Select the signer and check the certificate. Add a card without signing, read optional chip details without a PIN, preview a saved copy, then check the effect of deleting a copy or removing the whole card. | Saved cards, identity preview and certificate. Check the default card where supported. | All |
| G04 | Add signing documents: open Sign, choose/drop/import files, inspect names, remove unintended inputs | Empty Sign; populated PDF and mixed batch; file controls visible | All; mobile picker/share integration; desktop drop |
| G05 | Choose signature format: inspect default PDF PAdES-T / other-file XAdES-T, choose requested format, understand detached originals | File format chooser and selected format | All; document only formats actually offered |
| G06 | Add a visible stamp to a PDF. Choose the image, reason and pages. Move or resize the stamp and check it on mixed page layouts. | Stamp settings, editor, queued PDF | All GUI implementations |
| G07 | Sign a document/batch: review selected certificate and whole list, press Sign, enter correct PIN or saved-PIN authorization, wait | Ready queue → authorization/PIN dialog → progress → completed result | All |
| G08 | Save/share/open output: activate completed result, export/save/share to destination, confirm output name | Completion actions and destination picker where useful | All; platform-specific action names/output rules |
| G09 | Handle failed item: inspect item error, keep successful outputs, fix input/connection before a new deliberate attempt | Mixed/failed result and human-readable message | All; do not document a nonexistent Retry button |
| G10 | Verify PDF: open Verify, add signed file, expand signature, inspect integrity/chain/time/certificate | Empty Verify → populated valid result → expanded certificate details | All; no reader/PIN required |
| G11 | Verify detached XML: add XML, supply unchanged original via supported picker/directory mechanism, recheck result | Missing-original state and original selection; completed state | All, tailored to actual UI |
| G12 | Interpret verification: distinguish invalid/modified, unconfirmed chain, unsigned/unrecognized, multiple signatures | Separate invalid, untrusted, unsigned and multi-signature examples where supported | All; explain offline revocation limit |
| G13 | Find saved documents: open Documents/Activity, select document, review signing details modal, open/share/reveal | Populated Documents → details modal; optional unavailable file | All; Linux Activity contains Documents/History modes |
| G14 | Clean history: select History, clear list, confirm; return to Documents | History and clear confirmation; retained Documents list | All; clearing history must not claim to delete output files or signed-document collection |
| G15 | Use a website: open Browser/service/bookmark or enable external bridge, navigate to card login/sign, inspect origin/request, authorize | Browser start/navigation; consent; completion. Use safe local mock website for capture | Apple, Android and Windows embedded browser; GNOME system browser |
| G16 | Manage website bookmarks and data: choose a built-in tile, save an open page, edit title/URL/icon in a separate form, confirm removal, clear supported browsing data | Bookmark controls/dialog; clear-data controls | Bookmark management on all five platforms. GNOME opens sites externally. Browser cleanup on supported platforms |
| G17 | Save the existing PIN only when asked, unlock it using device authentication, and remove the saved PIN separately from the card. | PIN controls in Saved cards, sign request and removal action | All platforms with protected storage available |
| G18 | Set language and appearance: open Settings/Preferences or OS app settings, choose supported options | Native preferences for Apple/Linux/Android | In-app language/theme selectors; Android also offers browser stamps, PIN removal, Demo/About |
| G19 | Explore demo mode, find help and version information, update through the installed channel. | Settings, About and Help where available | All |
| G20 | Recover reader/browser problems: distinguish permission/no reader/empty/read error/port busy, correct cause | Relevant native state plus recovery control | All; never retry incorrect PIN automatically |
| G21 | Pair a phone with a computer, confirm the code and respond to a separate card-details request | Pairing, computer name, approval and decline, disconnect | Desktop and compatible phones |
| G22 | Choose NFC with a reader attached and sign a batch without reading a portrait | Method choice, PIN confirmation, card presentation and result | NFC-capable iPhone and Android devices |
| G23 | Enable the diagnostic log, inspect a sanitized export, clear it and turn logging off | Diagnostics settings, export and deletion | All |
| G24 | Inspect a device report without entering a PIN | Reader and device status, report preview and export | Compatible readers, including experimental devices where supported |
| G25 | Add a card, save optional details, unlock a preview and forget one of two cards | Saved cards, consent, protected preview and removal confirmation | All |
| G26 | Set separate stamp positions on portrait, landscape and rotated pages | Two distinct page placements and the rendered result | All GUI apps |
| G27 | Apply a stamp to all queued PDFs and compare a shorter document | Queue switch, target previews and retained pages | All GUI apps |

## Platform-specific journeys

| ID | Platform | Goal / evidence |
| --- | --- | --- |
| M01 | macOS standalone | Menu-bar reopen/main window, Settings/About/Quit; closing window may leave process active. |
| M02 | macOS standalone | Enable start at login and reader/card insertion helper, approve Login Items when required, configure open-window-on-insertion. App Store capability differs: photograph only available controls. |
| M03 | macOS | Browser Settings: response toggle, PDF stamp preference, recognized MoldSign conflict/reconnect; distinguish legacy desktop access toggle and Store in-app workflow. |
| M04 | macOS | Enable MCP in the Mac app, select the folder, add a client, preview an editable PDF stamp, approve or cancel the request, and check the output. |
| A01 | iPhone/iPad | Share extension / Files import; export signed output via system share sheet. Use actual picker path, not just file presence in sandbox. |
| A02 | iPad / iPhone Duo | Card+files in wide/landscape space, compact navigation in narrow split window; distinguish visible adaptation from untested drag/drop. |
| A03 | Apple | Shortcuts: Open Documents, Prepare PDF for Signing, Verify PDF. Prepare stages a PDF and requires foreground signing approval; verification returns offline outcome and opens results. Input capped at 32 MiB. No silent Siri signing. |
| A04 | Apple | Enable document discovery, search/open signed documents through Spotlight, optionally search via system intent. Only readable app-owned signed PDF/XML metadata is discoverable; filenames are indexed, not document bodies/PIN/certificate identity. Latest search-in-app schema is SDK/compiler and iOS/macOS27 gated. |
| A05 | Apple | Handoff resumes Documents navigation; does not transfer document contents, pending signature, selected certificate or PIN. Do not illustrate file continuity that is not implemented. |
| D01 | Android | Check USB permissions, switch the default NFC or reader method, start the external-browser signing service and return to the app for consent. |
| D02 | Android tablet | Navigation rail/expanded window and landscape card+files workflow; compact split-window behavior. |
| L01 | Linux | Install GUI DEB/RPM/Flatpak; prepare local PC/SC and CCID, distinguish desktop/session access from SSH. |
| L02 | Linux | Preferences startup and background browser connection; system browser instead of an in-app browser. |
| L03 | Linux | Optional replacement localhost HTTPS identity import; this is bridge identity, not personal signing certificate. Native data/Flatpak location differences; normal package already bundles identity. |
| L04 | Linux | Saved PIN uses Secret Service/keyring; locked/unavailable keyring is distinct from incorrect card PIN. |

## CLI and agent integration journeys

Use terminal screenshots with fictional filenames, reader/certificate examples and no real secrets. Commands themselves remain untranslated; translate explanations/annotations and capture locale-specific guide context. Label any composed/mock terminal transcript outside the image; do not imply a physical-card operation was performed. Prefer real read-only `capabilities` and fixture verification output, with signing examples clearly instructional.

| ID | Goal / steps | macOS | Linux | Windows |
| --- | --- | --- | --- | --- |
| C01 | Install from Downloads/platform package manager, locate executable, run help and `capabilities --json` | Homebrew/universal tar.gz | APT/RPM/archive; Arch recipe where appropriate | Scoop/Chocolatey/ZIP |
| C02 | List `readers`, select an exact `--reader` and inspect `cert --out leaf.der`. Read optional chip details with `card` and export the portrait to a new file. No PIN required. | Yes | PC/SC socket + CCID first | Yes |
| C03 | Sign a PDF, check the new output and optional stamp. Try mixed page sizes and per-page placement. | Yes | Yes | Yes |
| C04 | Create detached or enveloping XAdES BES, T or C. Keep the original for detached XML. | Yes | Yes | Yes |
| C05 | Check PIN precedence, hidden input, wrong PIN handling and certificate binding before PIN entry. | Yes | Yes | Yes |
| C06 | Verify PDF or XML offline, supply an originals directory and check text, JSON and exit status. | Yes | Yes | Yes |
| C07 | Start the local browser `server` on 18480/18443. Stop with Ctrl+C. | Yes | Yes | Desktop app only |
| C08 | Configure MCP **in the desktop app only**. Choose the PDF folder, add a local client, copy its private configuration and verify a fixture. | Mac app | GNOME app | Windows app |
| C09 | Review an MCP request, edit the proposed stamp and approve or decline. Check the resulting PDF next to its original. | Mac app | GNOME app | Windows app |
| C10 | Run scripts with `--silent` and private input. Check `--signing-certificate` and exit codes. Never retry PIN failures automatically. | Yes | Yes | Yes |
| C11 | Diagnose usage (1), verification (2), wrong or blocked PIN (3/4), reader (5) and network (6) errors with `--verbose`. | Yes | Yes | Yes |
| C12 | Advanced commands for raw signatures and detached CMS, `sign-hex` and `cms-for-hash`. | Yes | Yes | Yes |

The CLI uses a local card reader for card operations. Verification works without a card. Check `esemnbun capabilities --json` and `spec/cli.md` for command support. MCP is built into the desktop apps and runs while the app is open. The app controls the signing method and approval, including a paired phone. Clients never supply a PIN. See `spec/mcp.md`.

## Capture hooks for platform agents

### 2026-11-12 signing-action refresh

Refresh G03/G04/G06/G07/G08/G09 signing-flow images for native iPhone and iPad in English,
Romanian and Russian. The primary Sign action now floats above the bottom safe area; updated
callouts must point to that visible action and retain the complete viewport on iPad. Include
card selection, stamp, consent/PIN, progress, completion and failed-item screens that show the
signing workspace or its native actions. Use the validated Debug build, isolated fictional fixtures
and per-asset capture provenance; these images do not establish real-card signing.

### Apple

Authoritative capture driver: `apple/scripts/capture-screenshots.sh macos|ios APP_PATH OUTPUT_DIR [SIMULATOR_UDID]`. It requires Debug binary. Set `MSIGN_CAPTURE_LANGUAGE=en|ro|ru` and optionally `MSIGN_CAPTURE_THEMES=light` for localized documentation captures. Keep dedicated simulator IDs/preferences suites.

Required isolation flags: `MSIGN_DEMO_CARDS=1` (3 for multiple), `MSIGN_SCREENSHOT_CAPTURE=1`, `MSIGN_QA_NO_HARDWARE=1`, `MSIGN_DEMO_PREFERENCES_SUITE=md.esemnbun.qa.<run>`. Set `MSIGN_DEMO_SCENARIO`, `MSIGN_DEMO_FILES`, `MSIGN_DEMO_SELECTED`, theme and `-appLanguage en|ro|ru -AppleLanguages '(en)'`. iOS environment uses `SIMCTL_CHILD_` prefixes and `MSIGN_DEMO_TAB=sign|verify|documents|browser|card`. Mac uses `-mainSection sign|verify|browser|card|activity`. Ready marker: `MSIGN_DEMO_READY`.

Baseline scenarios: `no-reader`, `empty-reader`, `unavailable`, `reading`, `ready`, `multiple`, `error`, `signing`, `success`, `pin`, `sign-failure`. `AppModel.applyDemoScenario` additionally supports prefix fixtures: `verify-empty`, `verify-loading`, `verify-valid`, `verify-invalid`, `verify-untrusted`, `verify-unsigned`, `verify-incomplete`, `verify-multiple`; `documents-empty`, `documents-populated`, `documents-unavailable`, `documents-details-valid`, `documents-details-incomplete`, `history-populated`. Reports derive meaning from substring; verify exact visible state after launch. `MSIGN_CAPTURE_SHEET=settings` autoopens Card settings on Apple; macOS also has `MSIGN_DEMO_SETTINGS=1`. Stamp editor, bookmark dialogs, certificate expansion and OS Shortcuts/Spotlight/Handoff may need UI interaction rather than a scenario hook.

Sources: `apple/Apps/Shared/Model/AppModel.swift`, `Services/Demo/ScreenshotFixtures.swift`, `Screens/{SignScreen,VerifyScreen,PDFStampEditor,SavedDocumentDetails,AuthSheets}.swift`, `AppIntents/{ESemnBunShortcuts,DocumentDiscovery}.swift`, platform shells/settings.

### Android

Use Debug APK and explicit emulator serial only. Existing driver `android/scripts/capture-screenshots.sh APK OUTPUT_DIR SERIAL` loops theme/pages/scenarios but omits `store_capture`; add `--ez store_capture true` on the isolated capture launch to suppress banner. Launch component is `md.esemnbun.app/md.moldsign.app.MainActivity`. Intent extras: `--es demo SCENARIO --es demo_page sign|verify|browser|activity|card --ez store_capture true`; optional `--ez stamp_preview true`. Ready log tag `MoldSignDemo`, message `ready:PAGE`. Each new screenshot intent resets navigation/scroll/dialog state.

Exact Debug scenarios in `android/app/src/debug/kotlin/md/moldsign/app/DemoMode.kt`: `one`, `cards`, `reading`, `error`, `empty`, `permission`, `noreader`, `documents`, `batch`, `results`, `sign-failure`, `pin`, `pin-warning`, `activity-empty`, `verify-valid`, `verify-invalid`, `verify-unconfirmed`, `verify-none`, `verify-xml-missing`, `verify-xml-complete`. Activity is seeded by default. Documents detail modal, format picker, settings, browser and certificates may require interaction. Set native app locale/preferences before capture and verify the visible labels.

Sources: `ui/screens/SignScreen.kt`, `VerifyScreen.kt`, `ActivityScreen.kt`, `ui/components/Documents.kt`, `presentation/MainViewModel.kt`, `MainActivity.kt` and Debug DemoMode. Do not use release APK fake extras or a physical device for the isolated scenario workflow.

### Linux

Read environment/VM skills before remote work. Existing owner drivers: `linux/scripts/capture-{mocks,scenarios,desktop,ubuntu}-air.sh`. Scenarios in `Presentation/Preview/DemoScenario.swift`: `documents`, `signing`, `pin`, `pin-error`, `success`, `signing-error`, `verify-checking`, `verify-valid`, `verify-invalid`, `verify-unknown`, `verify-unsigned`, `activity`, `settings`.

Flags: Debug `MOLDSIGN_DEMO` binary, `MSIGN_SCREENSHOT_CAPTURE=1`, `MSIGN_DEMO_LANGUAGE=en|ro|ru`, `MSIGN_DEMO_DARK=0|1`, `MSIGN_DEMO_CARDS`, `MSIGN_DEMO_SELECTED`, `MSIGN_DEMO_PAGE=sign|verify|card|activity`, `MSIGN_DEMO_SCENARIO`, isolated `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `MSIGN_DEMO_WORK_DIR`, `MSIGN_DEMO_RUN_ID` and `MSIGN_DEMO_READY_FILE`. Validate ready JSON fields for scenario/run/page/language before taking screenshot. Set desktop session variables for local Wayland/DBus as the environment requires. Normal demo data may contain explicit sample-document text; the screenshot-specific naming/visual path suppresses app banner. Inspect actual visible contents.

## Accuracy and completeness gates

- Use version-neutral instructions where possible. Verify target requirements before changing OS compatibility claims.
- Do not present generated signing fixtures as cryptographically signed outputs. A native UI scenario confirms appearance only. Reader transport, PIN correctness, live portal, drag/drop and OS integrations each need their own runtime evidence.
- Describe how to correct an error and start a new request without resubmitting successful items.
- Explain the eID requirement for signing, available NFC or reader methods, USB adapters, PIN secrecy and lockout risks. The private key stays on the card. Keep detached originals unchanged. Offline verification does not check current revocation.
- Record asset provenance (commit/build or binary hash, form/size, locale/theme, mock scenario, readiness marker). Never reuse one device screenshot as another device or add localized labels to an untranslated native screen.
- All journey callouts must remain legible on a phone, avoid obscuring filenames/status/primary buttons and retain matching step order. Publish functional screenshot links and inspect rendered pages in every language.
- Coverage is complete only when every applicable matrix row has illustrated steps or an explicit reason it cannot be illustrated. A screenshot gallery without goal-based action steps is insufficient.

## Source corrections for platform authors

Android users can choose the signing method and default card from Settings. Browser and Sign share that choice. A protected saved PIN is optional. Demonstrate the PIN option separately from reading photo and details.

Windows CLI supports signing with a reader and offline verification. Windows MCP requests go through the desktop app. Both the folder and individual clients are managed from Settings.

## File protection

Show password and RSA certificate options for encryption and decryption. Check the recipient’s certificate and whether the card supports decryption. Use fictional files and state whether the app saves the result automatically or asks for a destination. Desktop apps and CLIs also offer local file removal. Keep native callouts in the outside gutters and record which steps were simulated.

## Test traceability

The [test catalog](../../tests/journeys/catalog.json) maps each journey to acceptance criteria, edge cases, test suites and remaining runtime checks. It identifies the CI steps that select each suite. Apple UI journeys depend on `APPLE_UI_TESTS`. Setting `IOS_UI_TESTS=false` pauses only the iPhone and iPad mock journeys. The optional Apple screenshot matrix runs separately. See [test commands and coverage limits](../testing/README.md) and inspect the results for the exact commit before reporting a pass. Fixture captures do not establish end-to-end or hardware coverage.

# Illustrated user documentation

The public entry point is the website's `/docs/platforms/` route, available in English, Romanian and Russian. Canonical authoring sources live in `docs/user-guide/content/<locale>/`. `scripts/docs/organize-user-guides.py` generates short device overviews and focused task pages in `website/docs/platforms/` and the corresponding locale directories. Edit the canonical sources and regenerate the task pages. Use `overview-metadata.json` for translated device descriptions and `legacy-anchors.json` for bookmarks to renamed sections. Documentation images live under `website/static/img/guide/<platform>/<locale>/`.

## Editorial and capture rules

- Start with a user goal, state prerequisites and the expected result, then show the numbered actions on the native screen.
- Use `GuideScreenshot` for both numbered markers and the matching accessible ordered list. Coordinates identify the target in percentages of the original image; never use them as the badge position. Numbers are automatically packed in outside gutters, with thin pointers to the target, so opaque labels never cover app content. Inspect them in the rendered page. Tapping a screenshot opens an enlarged view with its callouts.
- Capture native translated interfaces, including actual phone and tablet layouts. Do not stretch a phone screen to represent a tablet.
- Use only fictional identities, filenames and sample documents. Run the isolated capture fixtures without hardware, personal data or account access. Use native capture mode and keep callouts outside the screenshot.
- Record provenance, binary identity, locale, device form and capture limitations in each platform evidence manifest. A mock successful screen does not establish physical-card signing, saved-credential access or system-service behavior.
- Terminal examples are instructional illustrations, labelled in adjacent prose, with copyable commands. Do not imply they show an operation that was not exercised. Never include PIN values in a command, screenshot, guide or log.
- Document the signing method available on each device. Phone and desktop apps support saved cards. Registering a card by signing does not require a photo. Reading optional details does not require the signing PIN. Show the separate actions for saving a card, managing the PIN and removing it.
- The macOS, Windows and Linux CLIs use a local reader for card operations. They can verify signatures offline without a reader. The desktop apps host MCP and ask the user to review signing requests. Both Mac distribution channels include this feature. Keep the [desktop setup](content/en/macos.md#approve-a-local-automation-request) separate from [CLI commands](content/en/macos-cli.md).

## Refresh and validation

1. Audit the source and update `journey-inventory.md` before refreshing screenshots.
2. Capture from a recorded build into the correct platform and locale directory.
3. Update the localized goal steps and callout positions together. For Android, run `python3 scripts/docs/write-android-guides.py` after capturing the native layouts. Review changes in `.local/guide-drafts/android/` and copy the relevant coordinates into the canonical guides.
4. Run `python3 scripts/docs/organize-user-guides.py`, then `python3 scripts/docs/organize-user-guides.py --check` and `python3 scripts/docs/validate-user-guides.py` to check localized coverage, native-locale asset paths and references.
5. Build all Docusaurus locales and visually inspect representative desktop and phone pages, including enlarged screenshots. The Website workflow runs the coverage validation before publication.

Per-platform evidence files distinguish actual native captures, live read-only CLI evidence and explicitly instructional terminal examples. Keep technical evidence outside the public how-to prose unless it helps a user make a meaningful choice.

Windows desktop captures are recorded in `windows-evidence.json`; `windows-panel-targets.json` maps capture names to public assets. Every Windows desktop and CLI task must contain numbered `GuideScreenshot` instructions. The validator and navigation tests reject legacy unannotated panels and missing visual steps.

## Current coverage

The guides cover seven app layouts and three command-line tools in English, Romanian and Russian. [Navigation coverage](navigation-coverage.json) records 30 overviews, 351 localized task pages and 861 illustrated panels. The [validation report](validation.json) checks that each panel references a native-language asset. Native captures demonstrate the interface with fictional data. They do not demonstrate hardware signing, protected credential access or live requests.

The file protection guides cover password and RSA certificate workflows. Verify that the recipient has a matching private key that supports decryption. Selecting a card’s public certificate does not establish that the card can decrypt the file. See [the capture checklist](file-protection-refresh.md) for the protection screens.

## Earlier captures

Keep dated records for the specific builds they describe. Their counts, hashes and layouts may differ from the latest pages. See the [file protection captures](file-protection-evidence.json), [iPhone and iPad signing actions](ios-signing-refresh-evidence.json), [mobile actions and RSA forms](ui-controls-refresh-2026-11-19.json), and [Apple browser start pages](browser-refresh-2026-12-09.json).

# eSemnBun USB token design audit

**Post-fix result:** the Android pager now remains available through native forward and reverse swipes on phone/dark and tablet/light layouts. Existing eID PIN change is grouped under the selected card's options, and the token PIN heading is corrected. See the [post-fix walkthrough and limits](after/README.md).

Baseline captured 2026-12-29 from `e6b85987` before implementation changes. The reported Android carousel failure reproduces on both a phone in dark appearance and a tablet layout in light appearance. Keep the current card/token artwork, palette and document-review structure; correct selection continuity and the signing-method language.

This is a native Android flow audit with fictional Debug data. It does not establish hardware, PIN-storage, biometric or release acceptance. The temporary baseline fixture exists only in a sibling detached worktree; [its patch](baseline-fixture.patch) adds fictional SafeNet metadata, a saved eID and generated documents. The production UI remains the baseline commit. [Capture metadata](capture-metadata.json) records builds, device, sizes and actions.

## Captured steps

| Step | Observed state | Health | Evidence |
| --- | --- | --- | --- |
| 1 | Reader Sign entry with a connected eID and saved eIDs | Clear primary document action; PIN-change placement needs adjustment | [Phone](baseline/01-reader-with-saved-eids.png) |
| 2 | A generated document is queued, SafeNet selected, saved eID visible beside it | Token name, holder, issuer and readiness are clear | [Phone](baseline/02-safenet-document-review.png) |
| 3 | A native left swipe selects the saved eID | **Broken continuity:** the whole pager disappears | [Phone](baseline/03-saved-eid-carousel-disappeared.png) |
| 4 | Signing-method menu opened from that state | Reader-only wording omits a supported token method | [Phone](baseline/04-method-menu-excludes-tokens.png) |
| 5 | Isolated fictional SafeNet user-PIN request, field empty | Role/range and Cancel are clear; saving is absent; heading is too generic to eID | [Phone](baseline/05-token-pin-no-save.png) |
| 6 | SafeNet document-review state in tablet/light layout | Layout fits; method wording still omits tokens | [Tablet](baseline/06-tablet-safenet-light.png) |
| 7 | Native left swipe to saved eID in that layout | **Broken continuity:** same disappearance | [Tablet](baseline/07-tablet-carousel-disappeared-light.png) |

### 1. Reader entry

[<img src="baseline/01-reader-with-saved-eids.png" width="300" alt="Baseline reader Sign entry with fictional ION POPESCU card and prominent Change card PIN button">](baseline/01-reader-with-saved-eids.png)

The card face and the visible edge of the next card make selection discoverable. “Choose a document” remains the main action. The large standalone “Change card PIN” button immediately below the pager competes with signing. The owner clarified that PIN change belongs in the selected card/device options menu, alongside its other actions; Settings/details are also suitable. Keep the existing local-reader eID eligibility rules. USB-token PIN change remains exploration only.

### 2–3. SafeNet to saved-card selection

[<img src="baseline/02-safenet-document-review.png" width="300" alt="Before swipe: fictional SafeNet eToken, adjacent saved card and pagination remain visible with a queued PDF">](baseline/02-safenet-document-review.png)
[<img src="baseline/03-saved-eid-carousel-disappeared.png" width="300" alt="After native swipe: the whole pager disappears and a compact ANA RUSU saved-card row replaces it">](baseline/03-saved-eid-carousel-disappeared.png)

The token face already distinguishes USB hardware from an eID without introducing a different selection system. After the native swipe, the document remains queued and Continue correctly becomes unavailable because the selected saved card is disconnected. However, the pager and both pagination targets disappear, preventing the same swipe gesture from returning to the still-connected token. The current state instead exposes a secondary Saved card row.

Keep one mounted reader/token pager throughout document review. A saved page should remain visibly selected, show insertion guidance, and retain neighboring live tokens/cards. Do not substitute a compact row merely because the selected page is no longer a USB token. When a token exposes several signing certificates, keep its certificate chooser below that selected token rather than making each certificate a separate reader page.

### 4. Method language

[<img src="baseline/04-method-menu-excludes-tokens.png" width="300" alt="Signing method menu lists With your phone NFC and With a card reader, omitting USB tokens">](baseline/04-method-menu-excludes-tokens.png)

The visible row and menu both say “With a card reader” even though the preceding selection was a SafeNet USB token. Use the same common method name in Sign, Browser authentication and signing preferences. Preserve card-only language in NFC, identity/photo reading, card-insertion states and eID PIN-change instructions.

| Use | English | Romanian | Russian |
| --- | --- | --- | --- |
| Method | Card reader or USB token | Cititor de carduri sau token USB | Картридер или USB-токен |
| Unconnected guidance | Connect a USB token, or connect a reader and insert your card. | Conectează un token USB sau conectează un cititor și introdu cardul. | Подключите USB-токен или картридер и вставьте карту. |
| Selection | Choose a card or USB token | Alege un card sau un token USB | Выберите карту или USB-токен |
| Swipe help | Swipe to choose a card or USB token. | Glisează pentru a alege un card sau un token USB. | Смахните, чтобы выбрать карту или USB-токен. |
| Device destination | Cards, readers and USB tokens | Carduri, cititoare și tokenuri USB | Карты, считыватели и USB-токены |

The existing signing keys are `guided_reader`, `guided_reader_card`, `guided_reader_wait`, `guided_reader_swipe`, `settings_card_reader`, `signing_method_reader`, `sign_reader`, `browser_nfc_reader` and desktop source-method equivalents. Keep product-family display names **SafeNet eToken** and **ePass2003**. Supported native families should no longer need an experimental opt-in. If an optional provider remains, describe that provider separately from native support.

### 5. PIN entry and saving

[<img src="baseline/05-token-pin-no-save.png" width="300" alt="Empty SafeNet user PIN sheet with numeric keyboard, visible Cancel and Sign, and no Remember PIN control">](baseline/05-token-pin-no-save.png)

The empty field correctly names the SafeNet user PIN and its 4–16 digit range. The keyboard leaves Cancel and Sign visible. Reuse the existing opt-in Remember PIN and platform unlock treatment for supported token credentials. Keep SafeNet user PIN and signature PIN distinct in request labels and saved entries; a remembered token must not become an NFC card. A token-specific request should use a generic “PIN” heading or its exact role instead of inheriting “QSCD PIN”. No PIN was typed in this audit.

### 6–7. Tablet and light appearance

[<img src="baseline/06-tablet-safenet-light.png" width="720" alt="Tablet baseline showing a queued document and SafeNet pager in light appearance">](baseline/06-tablet-safenet-light.png)
[<img src="baseline/07-tablet-carousel-disappeared-light.png" width="720" alt="Tablet after native swipe, with missing pager and a saved-card row">](baseline/07-tablet-carousel-disappeared-light.png)

The centered content fits the wider viewport and preserves a single prominent Continue action. The same pager removal occurs after selecting the saved card, so the continuity fix must cover compact review on both viewport classes.

## Acceptance for the implementation pass

- In document review, swipe from SafeNet/ePass to a saved eID and back without losing the pager or queued document. Also check a live eID and a token requiring certificate choice.
- A disconnected saved eID keeps insertion guidance and disabled Continue; reconnecting must still bind to the selected identity.
- Use common reader/token wording in method choices, with full labels available in narrow layouts.
- Place existing eID PIN change inside the selected card's options menu. Do not add token PIN change as a shipped action.
- Show opt-in token PIN saving through the existing vault/unlock UI, with explicit SafeNet roles.
- Supported insertion launch should foreground the existing Sign workspace without starting signing or prompting for a PIN. Preserve queued files, explicit selection and active consent/session state.

## Evidence limits

The screenshots and native hierarchy establish visible content and pager removal, not accessibility conformance. The missing pager also removes its native selection targets from the captured hierarchy. TalkBack announcements, focus continuity, contrast measurements and enlarged text still need verification. This run used a dedicated emulator with fictional public metadata and generated files; it did not access any physical token/card, enter or save a PIN, sign a document, exercise biometrics or prove device-triggered launch. Desktop/iOS recommendations apply the shared product pattern and owner direction; those surfaces were not visually audited in this run.

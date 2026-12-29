# USB token PIN experience audit

## Follow-up review · 29 December 2026

[The current settings and PIN review](review/README.md) supersedes the earlier Mac navigation,
centered PIN prompts and save forms below. The earlier evidence remains available for comparison.

## Initial review

The audited direction is **Settings → Cards and devices → USB tokens**, with one stable support switch, role-specific saved PIN entries and separate optional installed-client software. Accepted final Apple/Android fixtures show clear role input, explicit saving consent and token-only management. Owners have corrected the confirmed baseline issues; final GNOME English/light+dark captures and partial Windows settings pages are also accepted. Windows PIN-form/review/high-DPI capture acceptance remains pending. Keep the existing eID Change PIN action inside the selected device's options. The native-token scope is now secondary issuer-guidance help; eSemnBun does not perform a USB token PIN change.

This report combines current-run native Android evidence, inspected fictional GNOME captures, readable offscreen AppKit/UIKit fixtures, five partial Windows settings captures and current code review for modern/legacy Windows. It does **not** claim a complete visual audit of surfaces whose fixtures remain pending. [Annotated before/after accessibility evidence](annotations.html) documents the affected Android controls; these report overlays are not native focus rings. [Evidence manifest](evidence.json) identifies the exact copied images and their runtime limits. No production source or resources were edited for this report.

## Flow and observed health

| Step | User task | Evidence and health |
| --- | --- | --- |
| 1 | Find USB token controls | GNOME/Android baselines expose support under Diagnostics. New AppKit/UIKit and Compose hosted page content separates support from saved PINs; AppKit also separates installed clients. Final GNOME and partial Windows settings captures establish the page contents; tests cover the intended hierarchy. Windows full forms/review remain pending. |
| 2 | Choose device and signing certificate | Existing Android native review and GNOME wallet keep token family, holder, issuer and certificate choice visible. Android's previously captured forward/reverse carousel flow passes. |
| 3 | Enter the correct PIN role | Native GNOME ePass/user/signature fields identify their policies and fit. Android native user-PIN keyboard/actions fit. Its before synthetic signature-role label overflows the default field; final EN411dp and RU320dp role-label captures fit. The baseline bare-purpose GNOME fixture omitted holder context; production callers already included it. Final renderer fixtures now guarantee holder/reference. |
| 4 | Choose whether to remember it | Native GNOME exposes a labeled row. New credentials should start off. Android final merged row and off/on semantics are accepted; AppKit/UIKit show the new credential choice off. Modern Windows source is corrected, with native fixture acceptance pending. |
| 5 | Save a PIN manually where supported | AppKit hosted fixtures show two secure fields, explicit role/context and an unverified saved state. Manual token setup is not offered on Android/GNOME/Windows; they save after successful signing. UIKit hosted manual-save context is accepted; actual keyboard acceptance is pending. |
| 6 | Reuse a saved PIN and approve a website | Role-bound accounts and revocation guards are visible in code. Installed clients remain fresh manual entry. Protected OS prompts, actual biometric reuse and fresh website approval have not been visually exercised by this audit. |
| 7 | Delete a saved PIN or cancel a pending prompt | GNOME's disconnected saved entry retains role, fingerprint and delete. Its baseline shared dialog exposed unrelated eID photo-unlock preferences; the accepted final token page omits them. Pending-save/load revocation is code/test evidence, not an observed OS prompt. |
| 8 | Find PIN-change guidance | Existing eID options placement is captured on Android. Native token actions are guidance-only: selected-device “How to change the PIN” plus a secondary USB settings help entry. Android viewport/interaction-test and AppKit static-content fixtures are accepted; other native help capture/interaction gaps remain. |

## 1. Entry point and page structure

[<img src="assets/gnome-usb-support-light.png" width="720" alt="GNOME baseline support switch lives below diagnostic controls, with installed client software separately labeled experimental">](assets/gnome-usb-support-light.png)

Use **Cards and devices** for the existing cards category, with **USB tokens** as a visible row. Its concise detail is “Manage USB token support and saved PINs.” The destination should contain:

- **USB token support:** one stable native switch, default on while preserving an explicit saved off choice. Do not duplicate that switch in Diagnostics.
- **Saved PINs:** disconnected entries grouped by family, holder and user/signature role, with certificate reference/fingerprint and Remove saved PIN.
- **Installed client software:** desktop-only optional provider controls. Keep genuinely experimental client/profile gates separate from supported native token support.

Keep identity-photo scanning, NFC choices, preferred-eID actions and photo unlock-duration controls outside the token destination. Turning native support off should explain unavailable token operations without deleting saved values silently. Deletion should remain available for a disconnected or disabled token. An unsupported or disabled profile should stop before collecting a PIN and explain which state applies; do not present a PIN failure for a profile the app cannot use. Supported native families must not be labeled experimental merely because optional installed providers have separate gates.

[<img src="assets/macos-final-hosted-usb-settings-disconnected-unverified-fixture.png" width="500" alt="Readable offscreen AppKit fixture shows separate USB support, saved token PIN and installed-client sections">](assets/macos-final-hosted-usb-settings-disconnected-unverified-fixture.png)

The new AppKit page content follows this structure. This is an offscreen `NSHostingView` with actual resources, synthetic certificate and `MemoryPinVault`; inactive tint is expected. It establishes content/wrapping, not navigation, interactive focus or OS vault behavior.

[<img src="assets/gnome-final-stable-usb-preferences-light.png" width="540" alt="Final native GNOME token-only page separates native support, saved PINs and optional installed clients">](assets/gnome-final-stable-usb-preferences-light.png)

The final GNOME X11/Cairo fixture confirms the same separation in both themes. Its native PIN fixtures explicitly select Remember on before capture; that prepared state does not change the factory default off. Initial black unforced-backend exports were rejected and are not audit evidence.

[<img src="assets/windows-modern-cards-devices-empty.png" width="440" alt="Actual WinUI Cards and devices settings hierarchy exposes USB tokens">](assets/windows-modern-cards-devices-empty.png)
[<img src="assets/windows-modern-usb-tokens-empty.png" width="440" alt="Actual WinUI empty USB token page has demo-disabled native support, useful empty state and separate installed client disclosure">](assets/windows-modern-usb-tokens-empty.png)

[<img src="assets/windows-legacy-cards-devices.png" width="300" alt="WPF own-visual fixture Cards and devices hierarchy exposes USB tokens">](assets/windows-legacy-cards-devices.png)
[<img src="assets/windows-legacy-usb-tokens.png" width="300" alt="WPF token page top viewport shows stable native control, storage explanation and disconnected role entries">](assets/windows-legacy-usb-tokens.png)
[<img src="assets/windows-legacy-usb-clients.png" width="300" alt="WPF token page lower viewport shows separate optional installed client controls">](assets/windows-legacy-usb-clients.png)

These Windows images establish partial settings content, not PIN-form or protected-storage acceptance. The WPF fixture uses synthetic metadata/random opaque blobs, forbids protector calls, and captures the app visual without OS chrome. Its two scroll viewports together show three native roles and the separate client section. WinUI uses an empty demo profile with native switch disabled; that fixture state is not evidence of the production default. The inherited modern window header still says “Connect the reader” (`Status_NoReader`), a minor remaining copy inconsistency with the broader token scope.

[<img src="assets/android-before-native-support.png" width="280" alt="Android rendered before fixture places the USB token switch under Diagnostics">](assets/android-before-native-support.png)
[<img src="assets/android-after-native-support.png" width="280" alt="Android rendered after fixture has a dedicated USB tokens destination with support and saved PIN sections">](assets/android-after-native-support.png)

The rendered Android page moves the control to its dedicated destination and gives the empty state an accurate sign-time saving instruction. Its merged semantics expose one labeled **Switch, On, clickable** target containing the support title and explanation. The old switch was a separate unlabeled interactive node. These are Compose/Robolectric semantics, not measured TalkBack speech.

## 2–3. Identity, role and exact input

[<img src="assets/gnome-final-native-pin-ePass2003-light.png" width="540" alt="Fictional ePass2003 PIN form with 4–16 printable ASCII policy and visible Cancel and Sign">](assets/gnome-final-native-pin-ePass2003-light.png)
[<img src="assets/gnome-final-native-pin-safeNetUser-dark.png" width="540" alt="Fictional SafeNet user PIN form with 4–16 digit policy and visible actions">](assets/gnome-final-native-pin-safeNetUser-dark.png)
[<img src="assets/gnome-final-native-pin-safeNetSignature-light.png" width="540" alt="Fictional SafeNet signature PIN form explicitly says this certificate has a separate signing PIN">](assets/gnome-final-native-pin-safeNetSignature-light.png)

The visible role labels, policy help and stable Cancel/Sign actions are strengths. The original GNOME prompt body uses `request.purpose` while the holder is a separate property. The provided fixture constructs a bare filename purpose and therefore omits the holder. The owner subsequently verified that production signing/agent/bridge callers already prepend the holder/certificate label: the screenshot does **not** prove production loses that context. Having the renderer guarantee holder and a short certificate reference is a consistency improvement that reduces caller dependence. The final renderer adds it without duplicating purpose. Fresh English/light+dark captures confirm holder, short reference, policy, Remember wording and fixed actions; Romanian/Russian and short-window fit remain unverified.

[<img src="assets/macos-final-hosted-pin-input-ePass2003-fixture.png" width="280" alt="AppKit hosted ePass input fixture with unchecked Remember">](assets/macos-final-hosted-pin-input-ePass2003-fixture.png)
[<img src="assets/macos-final-hosted-pin-input-safeNetUser-fixture.png" width="280" alt="AppKit hosted SafeNet user-role input fixture with unchecked Remember">](assets/macos-final-hosted-pin-input-safeNetUser-fixture.png)
[<img src="assets/macos-final-hosted-pin-input-safeNetSignature-fixture.png" width="280" alt="AppKit hosted SafeNet signature-role input fixture with unchecked Remember">](assets/macos-final-hosted-pin-input-safeNetSignature-fixture.png)

The three readable AppKit hosted forms preserve separate role headings, holder/document context, empty secure inputs, unchecked Remember and visible Cancel/Sign actions. They use in-memory fixtures, not active OS prompts.

[<img src="assets/ios-hosted-pin-input-safeNetUser-fixture.png" width="250" alt="Hosted UIKit SafeNet user PIN form with range help, empty secure field, saving off, Cancel and disabled Sign">](assets/ios-hosted-pin-input-safeNetUser-fixture.png)
[<img src="assets/ios-hosted-pin-input-safeNetSignature-fixture.png" width="250" alt="Hosted UIKit SafeNet signature PIN form with separate-role explanation and saving off">](assets/ios-hosted-pin-input-safeNetSignature-fixture.png)

These readable UIKit forms preserve the role, holder, document and full policy help at the fixture width. They are 390×620pt hosted views with no keyboard, not screenshots of a completed OS signing flow. The initial compact ePass export clipped its decorative top icon and was rejected; the following full natural-viewport replacement closes that capture gap.

[<img src="assets/ios-hosted-pin-input-ePass2003-full-height-fixture.png" width="270" alt="Full natural-viewport iOS ePass2003 fixture shows complete lock and heading, empty field, policy help, Save off and fixed Cancel and disabled Sign">](assets/ios-hosted-pin-input-ePass2003-full-height-fixture.png)

The dedicated QA app renders the unchanged production `PinEntryView` prefix plus actual dependencies at 402×874pt on an iPhone 17 Pro simulator/iOS 27.2. [Source provenance](assets/ios-epass-full-height-provenance.json) records the exact prefix hash. It loads no signing model, vault or provider; the helper dismisses the keyboard without entry/submit. The app is terminated and the simulator restored to shutdown. This validates the full static viewport, not keyboard or Keychain behavior.

| Credential | Existing accepted input | Appropriate mobile keyboard | Saving/reuse scope |
| --- | --- | --- | --- |
| Native ePass2003 user PIN | 4–16 printable ASCII characters | Password/ASCII, autocorrection and capitalization off | Exact native family, certificate and user role |
| Native SafeNet user PIN | 4–16 ASCII digits | Numeric password | Exact native family, certificate and user role |
| Native SafeNet signature PIN | 4–16 ASCII digits | Numeric password | Separate signature-role account; preserve its explicit operation approval |
| Optional original SafeNet Java-profile / CryptoMate installed client | 4–64 printable ASCII characters | Desktop password field | Fresh manual entry; no native/eID vault account reuse |
| macOS SAC-MPass credential, supported IDPrime route | Current form allows 4–16 digits; client PIN may differ from PDF-signing PIN | Desktop password field | Confirm required client PIN, manual per operation; no saving, saved reuse or website trust |

These are the current reviewed profile/input rules, not a promise about every vendor model. The separate Windows md940 SAC-MPass route still needs its final source/runtime acceptance; no new input range is inferred from the shared vendor name.

All reviewed token forms use secure/password controls. Apple disables autocorrection/capitalization and chooses ASCII or numeric input by the native profile; Android configures Password/NumberPassword and Done; GNOME uses PasswordEntry; Windows uses PasswordBox with the token role in its accessible name/help. Source submit handlers recheck format before returning a value; Enter/Done follows that same guard, and Cancel/Escape has a separate path. This establishes component configuration, not actual keyboard, assistive speech, reveal-control behavior or secret-memory erasure. The empty fixtures cannot prove masking after typing; no PIN was entered.

Keep the PIN private by default. If a platform offers reveal, it must require an explicit user action and return to concealed state with the prompt lifecycle. Test pasted spaces, Unicode digits, overlength input, mismatch, Back/Escape and short keyboard viewports against the exact policy; these invalid-entry/focus states remain a named interactive-evidence gap. Keep token input exact: reject invalid length/characters without filtering, trimming, truncating or silently changing a pasted value. Do not infer a new PIN policy from a family name when implementing change.

[<img src="assets/macos-final-hosted-pin-input-safeNetClient-fixture.png" width="280" alt="AppKit hosted optional SafeNet-client form shows 4–64 printable ASCII help and no Save control">](assets/macos-final-hosted-pin-input-safeNetClient-fixture.png)
[<img src="assets/macos-final-hosted-pin-input-cryptoMateClient-fixture.png" width="280" alt="Final AppKit optional CryptoMate-client form shows issuer PIN, 4–64 ASCII range and per-document no-save explanation">](assets/macos-final-hosted-pin-input-cryptoMateClient-fixture.png)

Both optional-client forms deliberately omit Save. The original CryptoMate capture omitted the app-enforced 4–64 ASCII rule. The final capture now shows that range, issuer user-PIN context and the client-only per-document/no-save sentence. Neither hosted fixture loads or invokes a provider. GNOME has now added the same client-only sentence in source, with tests for presence on clients and absence on native prompts; its refreshed capture remains pending.

[<img src="assets/android-before-token-pin-remember.png" width="300" alt="Robolectric before fixture: the full SafeNet signature PIN label extends outside the default field, with an independent Remember switch below">](assets/android-before-token-pin-remember.png)

The Android before fixture renders the long signature-role label beyond the right field border at 411dp. Its semantics bounds corroborate that overflow. Let the token field fill the existing bounded dialog width; preserve readable role text and move range information to help if it cannot fit at narrow Russian widths. The final correction uses a full-width field and concise role label, retaining full policy help and accessibility description. This image is a Robolectric rendering with fictional certificate and synthetic biometric availability, without a native keyboard or actual vault.

[<img src="assets/android-final-token-pin-remember.png" width="280" alt="Final English Android signature PIN label stays within the full-width field and Remember starts off">](assets/android-final-token-pin-remember.png)
[<img src="assets/android-final-token-pin-remember-ru-320.png" width="220" alt="Final narrow Russian signature PIN label stays within the field, preserving policy help and visible actions">](assets/android-final-token-pin-remember-ru-320.png)

Final measurements report actual glyph excess **0px** for English 411dp and all three Russian 320dp roles, with no ellipsis or vertical overflow. The floating label's allocated paragraph width differs from its wrap-content semantics box, so `hasVisualOverflow` was discarded as an unsuitable width comparison. Per-line glyph extents, full field containment and the inspected screenshots establish the correction; no clipping tolerance was consumed. [Measured label layout](assets/android-final-token-pin-remember.label-layout.json).

The reviewed Windows baseline blocked paste for all fields. For printable token credentials, exact paste reduces transcription friction; retain the eID policy separately. Both owners have now allowed exact printable-token paste in source. The modern baseline also measured a full fixed-width PIN form while only the document list scrolled. Its owner has added a work-area cap, scrollable body and fixed actions. Cancel/Submit reachability at high DPI and short work areas still needs a native capture; code inspection alone does not establish either the original clipping or final fit.

The modern baseline PasswordBox started with a bullet placeholder and an AutomationId but no explicit role-based accessible Name. Empty bullets can look like a prefilled saved PIN. The owner has now added an empty token placeholder plus a role/range Name and help in source. This was a code-based risk; no native screen-reader announcement was measured.

## 4. Remember consent

Saving a new token credential must be a deliberate choice for that PIN role. Android and GNOME initialize a new Remember choice off; legacy Windows checks it only for an already saved credential. Apple's native token prompt previously initialized it on and now initializes new USB requests off in source. Modern Windows initially inherited a global Remember setting; its owner has now limited a preselected token choice to that exact usable stored family/role account. The final AppKit/UIKit fixtures visibly show a new token Remember choice off. Windows native fixture acceptance remains pending.

Android's original form has a Text sibling and an unlabeled Switch, with only the switch interactive. Use one labeled toggle row with a passive switch, exposing the label and checked state together. Apply the same treatment to the new native-support control. This is a code-confirmed accessibility risk. The new support row has accepted merged fixture semantics; the corrected Remember row exposes one labeled Switch with Off/On state and a single action in the final coherent artifacts. Neither establishes a TalkBack announcement result.

GNOME's captured baseline token Remember subtitle says “only for this card.” The accepted final captures use token/certificate/PIN-role language and explain sign-time saving after a successful signature. Do not promise biometric protection on platforms where only the system account/keyring or an explicitly accepted fallback is available. The captured Remember-on state is a prepared fixture state, not proof that the control defaults on.

## 5. Manual saving and the meaning of “verified”

Apple's manual save code collects the existing PIN twice, clears confirmation when the first value changes, rejects mismatch, and labels a manually saved token PIN as **not yet checked by the token**. Preserve that distinction. Saving locally must not perform an undocumented PIN verification merely to make the row look verified. A later successful matching signature can update the status.

The manual-save header should identify family and exact user/signature role beside holder and certificate reference before either secure field. Its original mobile header showed the holder and an eID-style short reference, with the role only in the field hint. The Apple owner has now added family, role and SHA-256 display fingerprint in source. Cancel, scene lock, deletion and certificate changes must close/revoke the save authority and clear the fields. The code contains these guards, but hosted screenshots and actual OS acceptance are separate verification tasks.

[<img src="assets/macos-final-hosted-manual-save-signature-confirmation-fixture.png" width="440" alt="Offscreen AppKit manual-save fixture shows family, signature PIN role, short SHA256 reference, existing PIN and confirmation, Cancel and Save">](assets/macos-final-hosted-manual-save-signature-confirmation-fixture.png)

[<img src="assets/ios-hosted-manual-save-signature-confirmation-fixture.png" width="300" alt="Hosted UIKit manual-save form identifies SafeNet signature role, SHA256 reference, existing PIN and confirmation, with Cancel and disabled local Save">](assets/ios-hosted-manual-save-signature-confirmation-fixture.png)

The readable AppKit and UIKit fixtures confirm those header fields, confirmation and reachable static actions. The earlier field label broke the `4–16` range across lines; the final concise role-only label fixes that wrapping while retaining the policy in help. This does not establish actual keyboard or Keychain acceptance.

Android, GNOME and Windows currently save native-token PINs as an explicit sign-time choice after successful signing. Do not add an apparently equivalent manual Save action unless it has the same clear unverified status and lifecycle handling. Optional installed clients should state why Remember is unavailable rather than silently looking broken.

## 6. Protected reuse and website approval

Native token accounts encode family, full certificate digest and user/signature role, apart from eID/NFC accounts. Current Apple/Android/Windows/GNOME code captures authority before a prompt/await and checks it again before delivery/save. Those are implementation observations, not proof that Touch ID, Face ID, Android biometrics, Windows Hello, DPAPI or Secret Service work on the intended user's device.

Saved PIN access must not become website authorization. Outside an explicitly valid, bounded website-trust grant, show origin, document and selected credential before using a saved value. Keep any ten-minute authorization exact to its origin/credential and do not extend it merely because a PIN was reused. Modern Windows now has an explicit native-token review before protected lookup in source. Cancelling an OS unlock must release no PIN and must not silently weaken protection or launch an unexpected second prompt. An app may leave an already-visible manual sheet for another explicit action; an automatic saved-PIN path should cancel its request. Legacy Windows' explicit account-only fallback must remain distinct from Remember and website trust.

The [native Android token PIN capture from this run](../token-promotion-audit/after/09-phone-token-pin-demo.png) establishes role/keyboard/action layout only. Its Debug demo deliberately disables the vault. It cannot demonstrate native Remember, saved retrieval or biometrics; the isolation was preserved.

[<img src="assets/android-before-token-pin-reuse.png" width="300" alt="Robolectric fixture shows a role-specific empty PIN field and Use saved PIN action; no OS protected lookup was performed">](assets/android-before-token-pin-reuse.png)

The separate synthetic rendered fixture can show **Use saved PIN** and Remember controls, but it does not prove an OS prompt, a credential lookup or actual reuse.

The macOS **Use SafeNet Authentication Client for MPass** option is independent/default off and also requires native USB support, separate from the optional Java-profile/experimental gates. Opt-in alone does not establish installed/ready. The request must identify origin, document, certificate and SAC, with fresh manual entry and no saved reuse/Remember/website trust or silent retry/fallback.

[<img src="assets/macos-mpass-warning-compact-mpass-pin-top.png" width="380" alt="Current compact SAC PIN form warns the client PIN may differ from PDF-signing PIN; cancel if unsure; one attempt; no saving">](assets/macos-mpass-warning-compact-mpass-pin-top.png)
[<img src="assets/macos-mpass-warning-full-mpass-pin.png" width="280" alt="Current full static SAC PIN form uses generic provider PIN label and shows empty input, warnings and actions">](assets/macos-mpass-warning-full-mpass-pin.png)
[<img src="assets/macos-mpass-warning-mpass-consent.png" width="320" alt="Current consent asks the user to confirm which PIN SAC requires and states manual entry, no saving/reuse or website trust">](assets/macos-mpass-warning-mpass-consent.png)

These current warning frames supersede the earlier SAC PIN/consent images that called the credential a definite SafeNet user PIN. The form now says **SafeNet Authentication Client PIN** and warns that it may differ from the PDF-signing PIN: cancel if unsure, and an incorrect PIN costs one attempt. Consent asks the person to confirm which PIN the client requires, without implying that a known PDF PIN is interchangeable. The field remains empty, Cancel/Sign are visible, and no Remember/saved-use action appears.

[Current warning provenance](assets/macos-mpass-warning-provenance.json) records eight production hashes and the temporary pure-component harness hash, independently matched at inspection. The compact 380×440pt host measures 415pt content; all warning/input/action content fits, and top/bottom exports are intentionally identical. The offscreen AX API exposed only the hosting root, so labels/hints/identifiers are source checks only; speech, focus and accessible actions are unverified. No provider/model/vault is constructed by the component fixture; no PIN, browser, keyboard, Keychain or hardware acceptance is implied.

**Historical settings frames below: their old caption text is superseded; only the earlier switch-position observations are retained.**

[<img src="assets/macos-mpass-hosted-mpass-settings-default-off-fixture.png" width="480" alt="Historical isolated SAC-MPass component with default-off switch; caption text has since changed">](assets/macos-mpass-hosted-mpass-settings-default-off-fixture.png)
[<img src="assets/macos-mpass-hosted-mpass-settings-native-usb-off-fixture.png" width="480" alt="Historical component configured native USB off retains stored right-positioned SAC preference">](assets/macos-mpass-hosted-mpass-settings-native-usb-off-fixture.png)
[<img src="assets/macos-mpass-hosted-mpass-settings-opted-in-fixture.png" width="480" alt="Historical opted-in SAC component shows right-positioned ON switch">](assets/macos-mpass-hosted-mpass-settings-opted-in-fixture.png)

The earlier settings frames retain **historical switch-position evidence only**: default off, stored on with native USB off, and opted-in on. Their caption is not current. The current source detail names supported IDPrime MD940, issuer-recommended SAC installation, manual client PIN at each sign-in, and native PDF signing; that new settings copy has not been re-captured. [Original settings provenance](assets/macos-mpass-provenance.json) preserves the earlier snapshot and corrected opt-in interpretation, without a product/animation-defect claim. No additional app launch/build is requested by this audit.

Windows now has a separately scoped md940 User-PIN-only installed-SAC MPass opt-in in progress. Its copy requires compatible issuer-approved software matching the app architecture, native USB support, and fresh manual per-request approval without saved reuse/trust. “No PIN attempt” is appropriate only for proven pre-PIN refusal; an ambiguous provider result must instead say the token may have received the PIN and stop before another attempt. Windows source/capture/runtime acceptance for this delta remains pending.

## 7. Offline deletion and pending prompts

[<img src="assets/gnome-saved-token-light.png" width="720" alt="Disconnected fictional saved SafeNet signature PIN retains holder, role, fingerprint and delete, but the shared dialog also shows unrelated photo unlock preferences">](assets/gnome-saved-token-light.png)

The stored role, holder, expiry, full fingerprint and per-entry delete are clear even without the token. The old shared dialog's **Keep unlocked 15 min** and photo/details footer can make a person think that preference controls PIN reuse. The accepted final USB page omits both while retaining offline removal with native support off.

[<img src="assets/macos-final-hosted-usb-settings-after-remove-fixture.png" width="500" alt="AppKit MemoryPinVault fixture after removal shows the empty saved-token state while keeping support and provider controls">](assets/macos-final-hosted-usb-settings-after-remove-fixture.png)

[<img src="assets/gnome-final-usb-token-settings-disconnected-light.png" width="540" alt="Final GNOME USB page retains disconnected signature PIN role, full fingerprint and removal with native support off, without identity-photo controls">](assets/gnome-final-usb-token-settings-disconnected-light.png)

The final GNOME disconnected fixture confirms the correction in light/dark: token role, full certificate fingerprint and removal remain available with native support off, and no photo-unlock controls appear. This is an in-memory fixture; its lower client controls continue below the scroll viewport and are fully shown in the separate empty settings capture.

The AppKit before/after fixture shows the token row's unverified status and its removal into a useful empty state. This is an in-memory fixture result; it does not prove deleting an actual protected item or cancelling an OS unlock prompt.

[<img src="assets/android-after-token-management.png" width="400" alt="Android rendered root page shows separate saved SafeNet signature and user PIN rows">](assets/android-after-token-management.png)
[<img src="assets/android-after-token-remove-confirmation.png" width="400" alt="Android rendered removal confirmation identifies the token family, holder, signature role and short certificate reference">](assets/android-after-token-remove-confirmation.png)

The new Android confirmation makes the selected role and local-only removal scope clear. The first after-fixture semantics label both trash buttons **Remove card**, which misstates scope and fails to distinguish roles. Final semantics now identify **Remove saved PIN · family · holder · User/Signature PIN · certificate reference**, and final confirmation explains that only the local saved PIN is removed while the token PIN remains unchanged. Original first-after captures are preserved as the before evidence for this correction.

[<img src="assets/android-final-token-remove-confirmation.png" width="400" alt="Final Android confirmation states only local saved PIN is removed and token PIN remains unchanged">](assets/android-final-token-remove-confirmation.png)

Windows currently binds removal to an immutable account and labels its selected row/delete button with family, role and certificate context. The earlier source confirmation text was generic, without repeating that identity. Current frozen source now repeats holder/family/role/short certificate reference above the consequence text. This corrects a confirmation-context usability gap; immutable-account binding was already present. Native confirmation capture remains pending.

Deletion text should consistently say **Remove saved PIN**, identify the role and explain that the physical token's PIN is unchanged. A delete action must revoke older manual forms, pending protected loads and staged sign-time remembers before removing storage. Delete all must also revoke pending accounts that have not yet created a stored row. The reviewed implementations contain explicit authority/revision checks, but the audit has no captured before/after OS unlock race. Do not show a success message if vault deletion failed; retain an unavailable/error state rather than making a retained value appear usable.

## 8. Selected-device PIN guidance

The current native-token scope is **How to change the PIN**, an informational help flow. It does not collect a current/new PIN or run a change command. Existing eID Change PIN stays inside the selected card's options as shown in the [captured eID menu](../token-promotion-audit/after/05-phone-eid-options.png).

Use one secondary action inside the selected native device's options and one secondary help row on **Settings → Cards and devices → USB tokens**. Keep the settings help available while native support is off or the token is disconnected. Avoid adding another identity chooser, disclosure or per-saved-row menu merely to access guidance.

A selected-device sheet should show family, exact User/Signature PIN role, holder and short certificate reference. The settings version should provide general issuer guidance without inventing a live role or certificate. Use concise role labels; current signing-input ranges are not established manager PIN-change policies.

The common text directs the person to issuer-approved desktop software and the issuer's instructions/PIN policy. It clearly says eSemnBun does not change USB token PINs and preserves supported eID in-app change. SafeNet's possible linked user/signature roles must remain a conditional issuer configuration, not a detected state. Confirm with the issuer which PINs will change. Do not guess a manager action name, command, external URL or software launch.

After an issuer-managed change, explain that affected saved PIN entries must be removed explicitly on this and every other device where they were saved. The next signing attempt uses the new PIN, with saving optional again. **Manage saved token PINs** from selected help navigates to the canonical USB page and retains each row's explicit removal confirmation. Help already opened on that page should dismiss/focus the saved section rather than navigate back into the same page. Opening help, closing it or following the management link must not delete a credential.

Use a scrollable body and a fixed reachable Close/Done action. Context and role need readable/accessibility labels, the management action must describe navigation, and long/localized copy must keep Close reachable. The Apple source now implements the native-only context, scrollable help, fixed management action and secondary entry points; source review found no new mutation surface. The selected-sheet Manage→USB-page closure/Back interaction still needs fixture verification. Android source follows the same structure and final fixtures now show the explicit SHA-256 display label; its focused tests cover management navigation and cancelling removal without deletion. GNOME source also follows this contract: selected native context, a single generic settings row, scrolling content/fixed Close and management navigation after closing help. Windows implementation/capture work remains coordinated with its native pass. The following partial help evidence is now accepted. Native token mutation remains absent and must not be advertised as completed.

[<img src="assets/android-help-final-safenet-signature-help.png" width="260" alt="Android selected SafeNet signature PIN help shows exact context, issuer guidance, possible linked-role warning and fixed Manage action">](assets/android-help-final-safenet-signature-help.png)
[<img src="assets/android-help-final-epass-user-help-ru-320.png" width="220" alt="Narrow Russian ePass help at1.5x font keeps Close and wrapped Manage action fixed while body scrolls">](assets/android-help-final-epass-user-help-ru-320.png)
[<img src="assets/android-help-final-generic-usb-help.png" width="260" alt="Generic Android settings help has no invented identity or redundant Manage action">](assets/android-help-final-generic-usb-help.png)

These Robolectric initial viewports show readable role context, generic guidance and reachable fixed Close/Manage at the measured sizes. Selected long copy continues below the scroll viewport. Reviewed tests navigate Manage to the canonical page, retain the account, cancel an explicit removal without deletion, and open generic help with support off/no connected token. They make no token/PIN-change call. The final fixtures now identify the short reference explicitly as a SHA-256 fingerprint, closing the earlier small context-label issue. Earlier raw-suffix captures are retained as historical evidence; credential binding was already exact. Actual native speech, scroll gestures and OS interactions were not measured.

[<img src="assets/macos-help-hosted-pin-change-help-safeNetSignature-fixture.png" width="340" alt="AppKit static selected SafeNet signature help content includes role, SHA256, possible-link warning and fixed Manage">](assets/macos-help-hosted-pin-change-help-safeNetSignature-fixture.png)
[<img src="assets/macos-help-hosted-pin-change-help-ePass2003-fixture.png" width="340" alt="AppKit static ePass help identifies user instructions and omits SafeNet linked warning">](assets/macos-help-hosted-pin-change-help-ePass2003-fixture.png)
[<img src="assets/macos-help-hosted-pin-change-help-settings-fixture.png" width="340" alt="AppKit static generic settings help has general family guidance without selected metadata or Manage">](assets/macos-help-hosted-pin-change-help-settings-fixture.png)

The three AppKit frames establish static component content only. [Provenance](assets/macos-pin-help-provenance.json) source hashes match at inspection. The offscreen host does not render the native window title/toolbar/Done; Manage→Back/Done was not exercised. Those remain named interaction/native-shell gaps, not proof that the production sheet lacks Close. No PIN, provider or protected-vault acceptance is implied.

## Remaining evidence needed

- Apple: final AppKit and UIKit fixtures are accepted for role fields, manual save, unverified page and row removal. Full natural-viewport ePass replaces the rejected compact image; optional-client final range/no-save copy is accepted. These hosts do not prove actual keyboard, focus, OS unlock or Keychain behavior.
- Android: final labeled support/Remember semantics, role labels and contextual delete correction are accepted. Native OS save/reuse/delete still needs separate acceptance; current native demo captures cannot enter the vault.
- GNOME: final primary English/light+dark holder/reference, token-specific Remember and token-only settings captures are accepted. Romanian/Russian fit, optional-client PIN-modal no-save copy, screenreader speech and actual protected reuse/deletion remain unverified.
- Modern/legacy Windows: partial settings hierarchy/empty/disconnected-role/client captures are accepted. A later owner-run UIA pass reports form coverage, but modern signature PNG was blank and optional-client text used a raw localization key pending compositor/PRI correction; those states are not accepted visual evidence. Full five-role PIN forms, saved-use/fallback/fresh review, high-DPI/short-work-area reachability and current deletion-modal capture remain incomplete. Final host backend tests pass, but latest authority corrections still need root-owned native validation. No real Hello/credential reuse acceptance is claimed.
- Help: Android initial viewport/geometry and interaction tests plus AppKit static content are accepted. AppKit native shell/Manage navigation, other platform help captures remain pending. Android digest-label polish is accepted. Current macOS SAC-MPass warning components have limited acceptance; earlier PIN/consent wording is superseded and old settings frames establish historical switch positions only. Current settings-copy layout and actual provider/browser/navigation/AX states remain pending.
- All platforms: remaining native PIN-help management-navigation/Close interactions need acceptance where not covered above. Native token mutation is outside this guidance-only scope. Invalid-entry/focus/reveal behavior, deletion during an OS prompt and actual protected reuse remain separate acceptance tests.

Screenshots alone do not prove accessibility conformance, secret-memory erasure, device storage protection, PIN correctness or retry safety. This audit entered no PIN and performed no physical device operation.

## Reviewed code anchors

| Surface | Input/save/reuse sources |
| --- | --- |
| Apple | [PIN form](../../../apple/Apps/Shared/Screens/AuthSheets.swift), [manual save](../../../apple/Apps/iOS/MobileSavePINSheet.swift), [request coordinator](../../../apple/Apps/Shared/Model/PINCoordinator.swift), [saved token rows](../../../apple/Apps/Shared/Screens/Components/SavedTokenPINRows.swift), [authority](../../../apple/Apps/Shared/Services/PINPersistenceAuthority.swift), [help view](../../../apple/Apps/Shared/Screens/TokenPINHelpView.swift), [public help context](../../../apple/Apps/Shared/Presentation/TokenPINHelpContext.swift) |
| Android | [PIN form](../../../android/app/src/main/kotlin/md/moldsign/app/ui/components/PinSheet.kt), [consent/save staging](../../../android/app/src/main/kotlin/md/moldsign/app/application/ConsentBroker.kt), [vault lifecycle](../../../android/app/src/main/kotlin/md/moldsign/app/pin/PinVault.kt), [role account](../../../android/app/src/main/kotlin/md/moldsign/app/pin/PinCredential.kt) |
| GNOME | [native dialogs](../../../linux/Sources/MoldSignGnome/Presentation/Views/Dialogs.swift), [saved rows](../../../linux/Sources/MoldSignGnome/Presentation/Views/SavedCards.swift), [request policy](../../../linux/Sources/MoldSignGnome/Domain/PinRequest.swift), [callers/reuse](../../../linux/Sources/MoldSignGnome/Application/AppController.swift), [PIN help](../../../linux/Sources/MoldSignGnome/Presentation/Views/TokenPINHelp.swift) |
| Windows | [modern PIN form](../../../windows/src/MoldSign.App/Services/PinWindow.cs), [modern consent](../../../windows/src/MoldSign.App/Services/ConsentCoordinator.cs), [role account/revocation](../../../windows/src/MoldSign.Desktop/TokenPinIdentity.cs), [legacy approval](../../../windows/legacy/App/ApprovalWindow.cs) |

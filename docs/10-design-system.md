# 10 — Design System and Screens

## Guided mobile signing (16 November 2026)

The owner requested a fluid, uncluttered iOS-like journey on both mobile platforms. These
rules supersede the older mobile configuration layout and floating-action guidance below:

- One prominent action for the current stage: Choose a document, then Continue to the PIN.
  The selected file becomes the focus after import; the large illustration collapses away.
- NFC is the default where supported. On Sign, swipe to a saved identity or the blue
  illustration for another card. Choosing a document keeps the selection in the compact
  review controls. Selecting **Card reader or USB token** reveals the connected devices and saved cards with inline
  guidance for the selected card. Both methods remain available with a reader attached.
- Both methods share neutral surfaces, rounded rows and spacing. Android uses the brand
  palette by default. The Continue hint reflects a missing reader or card.
- How it works explains the three steps on demand. Card management does not repeat a signing
  stepper. Certificate details and saved PINs open as secondary destinations.
- The primary action remains above the bottom navigation, including larger text sizes.
  Transitions respect reduced-motion preferences. Do not change authentication/PIN policy
  to implement a presentation change.

## Native USB signing tokens

Supported ePass2003 and SafeNet IDPrime profiles are part of the normal signing method, labelled
**Card reader or USB token**. The separate stable **USB tokens** setting defaults on and preserves
an earlier explicit off choice on upgrade. It is independent of experimental recognition and optional
installed-client settings. Unknown profiles remain unavailable.

Use the ID card's day, month and year format for USB certificate expiry, for example **29 12 2027**.
Keep the status dot with its label. Give the holder and the number of connected devices separate
space in a narrow sidebar. Count connected devices once per slot, even with multiple certificates.
A mixed list must not describe all devices as ID cards.

On desktops, let users open the SafeNet download page and CryptoMate64 resources without granting
client access. macOS and Linux distinguish permission to use external signing software from the
individual client choices. Windows exposes the choices directly. These controls are independent
of built-in USB support and the separate SafeNet MPass option, which is on by default and needs no other software. Opening a link changes no settings.
The original eToken 5110 Java uses the SafeNet client option. Supported IDPrime profiles sign PDFs
directly. The ACS page describes the client kit. Only point Windows users to the STISC download
for CryptoMate64.
On Android, **Settings → Cards and devices → USB tokens** contains the support switch and
**Saved token PINs**. Disconnected entries remain removable when token support is off.

Keep Sign as a stable pager containing the connected devices and saved eIDs. Preserve the selection
as documents are added, the layout resizes or reader status changes. A saved eID outside a reader
shows its own connection/insertion guidance; it does not become a different signer when a token
arrives. Token cards show family, holder, certificate expiry and the selected certificate, with an
explicit certificate choice when several qualify. User and dedicated signature PIN roles must be
distinguishable in PIN prompts and saved entries.

Put secondary actions in the selected device's **…** options menu. For a USB token the order is
**Change USB token PIN**, **New PIN with PUK** (disabled, not implemented), **Save PIN** or **Change saved PIN** and **Delete saved PIN**, then
**PIN help**. The first name is the same in every app, so it is not taken for the saved PIN.
**Change USB token PIN** remains tied to the selected insertion and certificate and does not appear as a standalone Sign
action. ID cards keep their working **Change PIN** and show the same disabled PUK entry. Existing details and
Settings entry points may remain. The change screen follows [the token PIN contract](../spec/token-pin-change.md#app-screens).

Every PIN prompt names the device and the PIN role first, then the site or documents, and has a Show/Hide control,
the attempts left when they are known, and the error beside the field. The saved-token list shows one row per
token certificate with its artwork, holder, expiry, PIN role and status. Connected tokens come first. Fingerprint
and storage details stay behind a disclosure. A certificate fingerprint shown to a person is complete, in groups of
eight; only native menus, which cut long items, use a short one. On Apple each token is a section of its own with its
actions as full rows, each with one line saying what it changes.

The card area on Home reserves the height of the card strip, its page dots and one row under them. Inserting, removing
or swiping a card moves nothing below. Saved cards in Settings lists ID cards only: tokens have their own page. A saved card shows its photo and document fields on the card once they are unlocked.

**Existing signatures of a selected document** come after the choices for the new signature, under a divider and in the
row's full width: "Already signed" with the count, then one row per signature with its status, name, company and time (the
verified timestamp if there is one). A row opens that signature's details. With more than three, every one with a problem and the
newest are shown, then "Show all signatures". "You have already signed this document" compares the personal number or the
certificate, never the name.

Offer **Remember PIN** on supported signing and browser PIN prompts. Save only after the selected
certificate verifies the signature. Where an explicit **Save PIN** action exists, it accepts a repeated value through the
existing protected-vault policy without testing the token. Do not label that local save as verified.
Show saved native token entries separately from eID photos/details and NFC choices, including when
disconnected. Keep deletion available. Native token entries retain family, role and public certificate
metadata; they do not become default NFC cards or acquire an eID portrait.

Use the platform's existing protected lookup and confirmation controls. Apple, Android and modern
Windows retain their current authentication flows. Windows compatibility uses DPAPI with confirmation;
Linux uses Secret Service with confirmation. Browser approval remains explicit before a token's
protected lookup. A dedicated signature PIN still requires a separate approval and lookup for every
document. A rejected, blocked or uncertain authentication removes the exact saved credential and
ends the operation without retry.

Token insertion uses the existing desktop reader-monitor and startup/background preferences.
Android can offer the app in the OS USB-device choice where supported, retaining permission and
busy-state checks. Attachment never approves or starts a signature. Do not promise automatic launch
on iOS.

## Previous adjustments (12 November 2026)

These decisions supersede earlier vertical expand/collapse wallet descriptions below:

- Use a horizontal carousel; the selected card stays centered on swipe, arrow selection, resize and wallet changes.
- Draw the stylized card at width/height = 1.618034. The avatar frame uses width:height =
  3:5 (latest owner amendment); the head remains circular and shoulders retain their own proportions.
- Place the contact chip at the right edge, vertically centered. Reserve field width so text never crosses it.
  Draw eight contacts: three left, three right, two central pads; avoid an additional center island that creates extra regions.
- Draw a compact head-and-shoulders bust inside the 3:5 portrait frame, without long vertical torso sides.
  Put the signer and document above the PIN field. Keep its role and accepted format visible while
  the user types. Align context and field labels to the leading edge.
- Keep nonzero native content gutters and intercomponent spacing throughout; backgrounds may extend to window edges. Windows Sign stacks the card above the document drop zone.
- Keep one hierarchy across platforms with native controls: card selection, document workspace, primary action,
  then outcomes/history. Desktop preferences expose language, appearance, stored PIN management and optional
  reader/card-insertion activation. Non-store macOS and Windows have a separately running helper that can open
  a closed app; startup/background permissions remain visible and configurable. First launch shows the main
  window on macOS, Windows and Linux, including the initial background-start case.
- Android tablets use the desktop vertical hierarchy: centered card, documents/picker below, then a compact
  centered signing action. From 600dp window width, keep the native navigation rail and bounded 680dp content
  with 24dp gutters; narrower multitasking windows use the compact layout.
- iOS and macOS use one floating Sign action at the trailing bottom safe area. At wide iOS widths (iPad and expanded iPhone Duo),
  signing/card controls sit left and document browsing/selection/operations sit right. Adapt to available width,
  including rotation and window resizing. Wide pane contents use symmetric 24pt inner/outer gutters; the primary
  action stays outside the scrolling content. macOS and Windows reader-empty states use one dotted rectangle without an
  additional titled panel; Windows keeps the document drop area below it. Signed results expose native sharing/export.
- iOS browser has address entry, navigation and share controls. Connectivity guidance refers only to mobile
  readers/adapters. Browser requests still require the normal origin and consent checks.

Translations are maintained in `localization/catalog.json` with stable semantic IDs; `scripts/localize.py`
exports native resources and typed Apple/Linux key APIs. Display wording is not a lookup key.
Debug mock scenarios use fictional cardholders and isolate hardware operations. Screenshots from older designs
remain historical evidence; dated captures live under the owner's Desktop screenshot directory.


Visual mock-ups of every screen below (all platforms, light/dark): **[eSemn UI concepts](https://claude.ai/artifact/5LZRjfVTDrQ9TKnscfWTyi)**
(private artifact; "eSemn" is a placeholder product name, see D-07).

Replaces the vendor suite's tabbed Swing window (four big icon tabs, file tables, empty
fieldsets, three dropdowns before the first click) with a **status-first, drop-first** design:
the app tells you what state the card is in and takes documents with one gesture.

Plan items: F-11, F-15, MAC-01…10, IOS-03…06, AND-*, WIN-04.

## 0. Design v2 (2026-10-25): status light, card wallet, native guidelines

v2 supersedes the per-screen details below wherever they disagree. Plan items: UX-01…UX-08.

### 0.1 Status light (tray / menu bar / notification)

The one glance that answers "can I sign?". It uses the same semantics everywhere:

| State | Light | Meaning | Tooltip / accessibility label |
|---|---|---|---|
| `ready` | **green** dot | at least one card read and ready | "Card pregătit · {holder}" (+ "· N carduri") |
| `reader` | **amber** dot | reader(s) connected, no card (or card being read) | "Cititor conectat · introdu cardul" |
| `busy` | **blue** dot (pulses where the platform allows) | signing / bridge request in progress | "Se semnează…" |
| `error` | **red** dot | mute card, card stuck, PIN blocked, PC/SC service down | the error's one-line recovery |
| `idle` | no dot, glyph dimmed | nothing connected | "Conectează cititorul" |

The dot sits on the bottom-right of the app glyph and is never the only signal: tooltip/label text always
says the same thing (WCAG, color blindness). The glyph stays monochrome/template so it fits the system bar;
only the dot carries color.

* **macOS:** `MenuBarExtra` label = template SF Symbol drawn in `labelColor` plus a `systemGreen/Orange/Blue/Red` dot
  (an `NSImage` drawing handler, so it adapts to light/dark/tinted menu bars).
* **Windows:** tray icon variants (glyph + colored dot) generated at runtime; tooltip = label.
* **Android:** the foreground-service notification uses a small icon + colored `setColor`, status text as content;
  a Quick Settings tile is optional (later).
* **GNOME:** no tray (GNOME HIG). Status goes to the Background portal (`SetStatus`, shown under Quick Settings →
  Background Apps) and to the window's status banner/card wallet.
* **iOS:** no tray; the wallet header carries the light.

### 0.2 Card wallet (card switching *is* the card illustration)

Every inserted card is drawn as an ID-card illustration and the illustrations are the selector. There is no separate
picker anywhere.

* **Card face:** rounded rect (ISO ID-1 ratio 85.6 × 54 → 1.585:1), brand gradient with a hue nudged per card
  (from the certificate SHA-1, ±25°) so two cards are told apart at a glance; gold chip; holder name (headline,
  1–2 lines, never truncated to "…" when short); "MDQSign · valabil până la MM/AAAA"; reader name (caption);
  state badge top-right (✓ ready, spinner reading, ⚠ error).
* **Selection:** the selected card is front-and-center at full scale with a "Folosit pentru semnare" (Used for signing)
  check badge and a focus ring. Other cards sit beside it slightly smaller (0.92) and dimmed (0.6); tap/click one to
  select it (spring animation, haptic on iOS/Android). Keyboard: ←/→ moves selection, Space/Enter selects. Paging
  dots when > 1 card.
* **Empty states are cards too:** dashed outline card "Introdu cardul" (reader connected), connector illustration
  "Conectează cititorul" (no reader), red-tinted card with the recovery text on error.
* **Re-read** ("Recitește cardul") is a context-menu / long-press action on a card plus a small toolbar button,
  not a separate panel.
* **Sizes:** popover/flyout compact (≈ 260 × 164), window large (≈ 340 × 214), phone full width minus 2 × 24 pt.
* **Accessibility:** each card is a button: "{holder}, card MDQSign, valabil până la …, {selected|neselectat}";
  selection is announced.

| Platform | Component |
|---|---|
| macOS / iOS | `ScrollView(.horizontal)` + `scrollTargetBehavior(.viewAligned)`, `matchedGeometryEffect`, `sensoryFeedback` (iOS) |
| Android | Material 3 `HorizontalMultiBrowseCarousel` (or `HorizontalPager`) with cards as `ElevatedCard`, haptic `LongPress` |
| Windows | `FlipView` / horizontal `ItemsView` of card templates (Fluent elevation, Mica), arrow-key selection |
| GNOME | `AdwCarousel` + `AdwCarouselIndicatorDots`, cards as `.card` styled boxes |

### 0.2b v3: national-ID card face, card and selector as ONE component, two-state tray (UX-09…UX-11)

Supersedes the card face in §0.2 and the tray colors in §0.1.

**Card face (UX-09).** The card is drawn as a stylized illustration of the Moldovan identity card (2025 design):
light pastel paper with guilloche lines, bilingual headings, a portrait frame and labelled fields. It is an
illustration with fixed colors, a hairline border and a shadow. The face uses the signing certificate for the name,
issuer and initial validity. It omits the state coat of arms, document number, MRZ and IDNP.

On macOS, the large reader card on Sign and Card has a labelled button beside the signing status.
**Read details** with a scan symbol opens setup. **Unlock & read** applies only to cards with three fields
saved by an earlier review build. **Unlock details** opens a saved copy. Protected actions use the Touch ID symbol when available
and a lock otherwise. **View details** with an information symbol returns to the current preview.
The Card tab repeats the same action below the card. Narrow cards use a shorter verb before falling back
to the symbol alone. VoiceOver keeps the full label. The compact menu keeps its read-only card.

The optional sheet illustrates the three lines on the back for photo import or camera scanning.
The user may remove the card to show it to the camera. The preview keeps printed text readable. The camera stops once the rows pass the checks and
match the original holder, then the sheet shows all three fields for review. Capture remains available.
The same certificate must return to the same reader before the read can start. The manual form
numbers the document number, birth date and expiry date on a schematic of the front. Each marker focuses
its matching field. **Read card** starts the first chip read. A failed read keeps the
fields available for correction. After a successful read, the sheet shows the portrait and available document
details until Done. Reopening the sheet offers a clear action. The face, including the menu
bar version, switches from the silhouette and Certificate expiry to the chip portrait and Document expiry.
A green status confirms a successful chip read. The blue **Saved copy** label identifies a restored preview.
The signing certificate expiry has its own row below the document fields. A four-digit birth year from the chip
takes precedence. The two-digit year on the back is shown as the most recent matching date that is not in the
future. Each row uses the signing certificate’s neutral two-sheet copy icon, a brief checkmark and spoken
confirmation of the field name. **Export photo** opens a save dialog for a full-resolution PNG.

After a successful read, **Save photo and details** keeps one optional copy on this Mac for that card.
**Unlock details** requests Touch ID or the Mac password for a locked copy. **Read from chip** lets the
user request a fresh read of the same card using the document number, birth date and expiry date from
the unlocked copy. Inserting a card alone never requests authentication. If only the three fields were
saved, the user can still unlock them for a new read. Saving a photo always requires an explicit choice.

In Phone mode, the paired phone must be connected and report the matching signing certificate before
the user can unlock a copy saved on the Mac with Touch ID or the Mac password. Requesting a copy from
an iPhone is a separate action. The iPhone names the receiving Mac and requires approval and authentication
for each transfer. Closing the connection or changing the certificate clears the phone preview.
Saving the copy on this Mac is optional.

Under **Settings → Cards & tokens**, **Keep details unlocked** offers **Ask every time**,
1, 5, 15, 30 or 60 minutes, or **Until Mac locks**. The default is 15 minutes from each card's first
unlock. Reinserting the card or reconnecting a phone with the same signing certificate can reopen the
local copy without another prompt. **Lock now** ends access for all cards. **Clear preview** ends
access for the displayed card.

Switching to Phone hides the reader preview. Switching back restores it for the same uninterrupted insertion and
certificate. A card change, removal, screen lock or sleep clears the open result. **Clear preview** leaves
the Keychain copy intact. **Delete saved copy** closes any view restored from that copy and removes
the photo, document fields and any older access details for that card.
**Settings → Cards & tokens** lists registered cards even without a saved PIN or a connected reader.
Keep this tab inside Settings. The main sidebar retains its existing **Card** destination.
**Connected devices** opens the live card, USB token or paired phone. **USB tokens** manages
support and saved token PINs, including disconnected tokens. Keep signing method selection on Sign
and in the live device view. General has no second device picker.
Place **Add ID card** above **Saved ID cards**. Give the title and **Card reader / Phone**
selector their own rows. Show only identity cards eligible for the requested read. If only a USB
token is selected, offer **View USB token** and explain that registering an ID is optional.
Show the unlock timer when a registered card exists. Expand one card at a time to show its reference, photo and details,
signing PIN and available certificate. **Preview** opens a local copy without reading the chip or
changing the signer. Show a short reference when no certificate name is available. If the app has no certificate
metadata, authenticate the local copy for Settings only. Offer **Add details** when there is no copy,
and **Save PIN** when there is no saved PIN. The **…** menu next to the name contains the applicable
actions to delete the PIN, delete the copy or forget the entire card. Offer **Delete saved details**
only for a card with the three fields saved separately and no copy.

On the Mac Card tab, the reader card sits above two action rows. The document row and card button share a sheet
that stays open while the user shows the card to the camera. The PIN row pairs storage status with **Save PIN**
or **Delete saved PIN**. Setup asks for a second entry for confirmation. The certificate and help expand
underneath. **Forget card** sits apart from daily actions and removes the local registration, saved PIN,
access details and copy for that eID. Signed documents and exports stay in place. The Card tab confirms
PIN deletion and forgetting a card against the selected insertion.

The main window keeps its portrait while an eSemnBun sheet or the menu bar popover has focus. The portrait
hides when another app takes focus or the system requests privacy redaction. Returning to the app reveals
it only for the same insertion or the same connected phone session and matching certificate.

Normalized layout (W = card width, H = W / 1.586, corner radius 0.045 W, origin top-left):

| Element | Position | Style |
|---|---|---|
| Paper | full card | linear gradient TL→BR `#F4EAF0` → `#ECEFF7` → `#F6F0E1` |
| Guilloche | full card, behind everything | 12 sine waves across the width (amplitude 0.04 H, period ≈ 0.55 W, phase step 0.35 rad), 0.5–0.8 px, alternating rose `#C6A3BC` / blue `#A7B6DA` at 35 % opacity; a rosette of 8 ellipses centred (0.78 W, 0.62 H), radius ≤ 0.22 W, gold `#C9B48A` at 25 %. Per card the guilloche hue is rotated ±20° from the first byte of the certificate SHA-1, so two cards differ at a glance |
| "REPUBLICA MOLDOVA" / "REPUBLIC OF MOLDOVA" | top-left, x 0.045 W, y 0.06 H | navy `#283A8C`; 1st line bold, 0.036 W, letter-spaced; 2nd line regular 0.026 W; a 1 px navy rule under each |
| Emblem | centred between the headings, ≈ 0.07 W tall | **neutral shield outline** (bronze `#8C6A3A` stroke, `#E9D9B4` fill 60 %). Never the state coat of arms |
| "CARTE DE IDENTITATE" / "IDENTITY CARD" | top, right of the emblem | burgundy `#9E2A3F`; same sizes as the left heading |
| Contact chip | top-right corner, 0.10 W × 0.075 W | the gold chip from v2 |
| Portrait frame | x 0.045–0.285 W, y 0.30–0.90 H, radius 0.02 W | vertical gradient `#D9DCE3` → `#BFC4CF`, neutral grey silhouette (head + shoulders, `#8E95A3`) |
| Fields | x from 0.32 W; rows at y 0.30, 0.47, 0.64 H | label 0.024 W `#5A6070` "Numele/Surname", "Prenumele/Given name(s)", "Valabil până la/Valid until" (+ a second column at x 0.66 W on row 3: "Emitent/Issuer"); value 0.046 W semibold `#1E2230`, UPPERCASE with diacritics kept (MÎNDRU). Surname/given names come from the certificate's SN/GN; fallback: split the holder name at the first space. Date as `dd MM yyyy` (certificate `notAfter` until macOS reads the document expiry from DG1) |
| Status strip | x from 0.32 W, y 0.80–0.95 H | dot + one line: green "Pregătit pentru semnare", amber "Se citește cardul…" (with placeholder bars instead of field values), red problem text; reader name as a caption on large sizes |
| Disclosure (only with > 1 card) | right edge, vertically centred: centre (0.935 W, 0.50 H), diameter 0.085 W | round button, 85 % white fill + hairline, chevron pointing right (collapsed) that turns to point down (expanded), see below. Field values stop at 0.88 W so they never run under it |

Typography: the system font everywhere (SF / Roboto / Segoe UI Variable / Cantarell–Inter); sizes are relative to W so the
face scales from the popover (W ≈ 288) to phone width. Text uses fixed dark colors, never the theme's label color.

**Sign carousel (UX-10).** Keep the current card centered and show a narrow slice of each
available neighbor. Swipe horizontally to move one place. Dots show position and provide direct
selection. Wider layouts include previous and next arrows. Keep the first and last cards centered
with no wraparound. A single card uses its full width without navigation controls.

| State on Sign | What the user sees | What selection does |
| --- | --- | --- |
| Card or USB token in a reader | Live device status, including reading or failure | A ready device can sign. A registered eID appears once when connected. |
| Saved card outside the reader | A saved label and an instruction to connect or insert the card | The user can prepare a document. Signing waits for the matching card. |
| NFC on mobile | Registered signing cards and an option to use another card | Select a certificate for document signing or require a new presentation. Swiping never starts a scan. |

Only public certificate metadata or the existing account reference belongs on a locked card.
A saved photo still follows the platform's unlock rules. The Linux directory keeps account references,
so a locked copy can show its short reference. Selecting a saved card does not expose a PIN, change
a default in Settings, or give a browser or automation client permission to sign. Keep the local eID's
**Change PIN** inside the selected device's options menu and tied to the current insertion. A paired
phone remains a separate signing method.

**Tray / menu bar (UX-11).** The glyph follows the menu-bar convention (GitHub's, for one): a **solid disc with the
signature cut out**, so the bar shows through the signature; macOS draws it in `labelColor` with SF Symbol
`signature` punched out (`StatusIcon.swift`), Windows renders `windows/design/icons/tray.svg` per taskbar theme, the
Android notification icon is the same disc without the dot (`android/design/ic_stat.svg`). Two states only, on the
bottom-right badge of the glyph:

| Badge | When | Tooltip |
|---|---|---|
| **green** | at least one card is inserted (reading, ready or signing) | "eSemnBun · Card conectat · {holder}" |
| **gray** | no card (no reader, empty reader, or only cards in error) | "eSemnBun · Niciun card conectat" (or the error's one-liner) |

**The badge's shape is the signing source (PS-13).** A dot: the card is in a reader on this computer. An upright
handset: "Phone" is chosen (spec/phone-signer.md), and the badge is green only while that phone is connected and has
announced its card. The tooltip then names the phone first: "eSemnBun · Card pe telefon · {holder}" on macOS,
"eSemnBun · Telefon · {the phone's status}" otherwise. On Windows and GNOME nothing looks for the phone while the
window is closed, so the hint to open the app on the phone is left out there and only "Telefon" is said.

The richer five-state light (§0.1) stays inside the popover/flyout/window header. GNOME has no tray: the Background
portal status text carries the same wording. Android: the bridge notification's accent color is green/gray the same way.

**The source is visible wherever a card is used (macOS, PS-13).** The "Card reader or USB token | Phone" switch sits in the toolbar
of Sign and of Card and in the popover's header; the foot of the sidebar and the Browser toolbar carry the same
choice as a pull-down that always names the source in use. With "Phone" chosen, Card and the popover show the phone's
card and its status line instead of the readers' cards, and Card says that the PIN is typed on the phone.

**Windows (PS-13).** The switch itself stays on the Sign page. With "Phone" chosen the tray flyout and the Card page
(Settings › "Carduri și cititoare") show the phone panel where the card wallet is: its card, or the reason there is
none, and one status line under it, so the status pill beside the title is left out. What belongs to a reader is
hidden: "Recitește cardul", the saved-PIN button and the re-insert advice. Beside a card, Card says that the PIN is
typed on the phone, and the "Cititor" row reads "Telefon". The flyout's Sign button follows the phone's card and the
flyout takes the panel's height in each state. Connecting a phone from the flyout opens the Sign page; from Card,
the cards dialog closes and the connection dialog opens (one dialog at a time).

**A local agent's request follows the same choice (PS-13, spec/phone-signer.md "Local agents").** The document is
still shown and approved on the computer, and the approval says that the confirmation and the PIN follow on the phone.

**App icon (UX-13).** Same motif as the tray glyph: a white disc with the signature cut out (the plate shows through)
on the brand-blue gradient plate (`#3F6EF5` → `#1A39A6`), finer signature strokes than the 16 px tray version. One
generator, `scripts/make-app-icons.py`, writes every platform from the constants at its top (masters in
`design/app-icon/`): iOS 1024 px full bleed and opaque, macOS 16…1024 px on Apple's grid (824 px body + shadow),
Android adaptive icon (gradient background vector + foreground/monochrome PNGs inside the 66 dp safe circle) and the
512 px Play listing icon, Windows `app.svg` → `AppIcon.ico` + MSIX tiles, GNOME 128 px SVG (112 px body).

**Name (UX-12, D-07 decided).** The public product name is **eSemnBun** (exactly this casing) on every platform: app and
window titles, menu-bar/tray tooltips, About, installers, package and file names. The CLI command is `esemnbun`.
The codename `MoldSign` stays in code (modules, namespaces, bundle/application IDs `md.moldsign.*`, storage paths,
keychain/credential service names, `MSIGN_PIN`). Vendor references stay "MoldSign" (the STISC suite, the bridge
protocol, `/Reason(MoldSign Signature)` in PDFs, "Porturi ocupate de MoldSign (Java)").

### 0.3 Native guidelines per platform

| | Do | Avoid |
|---|---|---|
| macOS (HIG) | `MenuBarExtra(.window)`, sidebar `NavigationSplitView`, `Form(.grouped)`, `.borderedProminent` default action, toolbar items, SF Symbols, materials (`.regularMaterial`), Settings scene | custom-drawn buttons, colored menu-bar glyphs (only the dot is colored) |
| iOS (HIG) | `NavigationStack` large titles, `List(.insetGrouped)`, bottom prominent action, sheets with detents, Dynamic Type, haptics | dense desktop layouts |
| Android (Material 3) | shared brand color, `TopAppBar` + `NavigationBar`, bottom primary action for Sign, `ModalBottomSheet`, edge-to-edge | dense setup forms, custom toggles |
| Windows (Fluent 2) | `NavigationView`, Mica, `InfoBar` for status/errors, accent `Button` style, `TeachingTip` for first run, tray flyout with acrylic | custom title bars without Snap support |
| GNOME (HIG) | `AdwApplicationWindow`, `AdwHeaderBar` + `AdwViewSwitcher`, `AdwStatusPage` empty states, `AdwPreferencesDialog`, `AdwToast`, suggested-action pill, background portal | tray icons, custom chrome |

## 1. Principles

1. **Status first.** The top of every surface answers "can I sign right now?" (reader, card, holder).
2. **Drop to act.** Files dropped on the window or the Dock icon start the flow (not on the menu-bar popover or tray flyout: they close when a drag starts elsewhere). The format is chosen automatically.
3. **One primary button.** It's filled and in the brand color. Everything else is plain or secondary.
4. **Explain consent.** Signing always shows *what*, *for whom*, *with which certificate*, and a biometric confirm.
5. **Calm errors.** Say what happened and what to do next, plus one recovery action. Never show raw status words. The SW goes in the technical details.
6. **Platform-native.** Same structure, native controls: SwiftUI materials on Apple, Material 3 on Android, Fluent / Mica on Windows.

## 2. Tokens

Colors are semantic. Each platform maps them onto its own system palette where one exists.

| Token | Light | Dark | Use |
|---|---|---|---|
| `brand` | `#2350D8` | `#7C9BFF` | primary buttons, selection, links |
| `brandSoft` | `#E8EEFF` | `#1C2547` | drop-zone fill on hover, selected rows |
| `accent` | `#F5B700` | `#FFCD3C` | card-chip illustration, small highlights only (flag yellow) |
| `success` | `#15803D` | `#4ADE80` | valid signature, done steps |
| `warning` | `#B45309` | `#FBBF24` | indeterminate validation, low PIN attempts |
| `danger` | `#C62828` | `#F87171` | invalid signature, blocked PIN, destructive |
| `onBrand` | `#FFFFFF` | `#0B1230` | text/icons on `brand` fills (white on `#7C9BFF` is only 2.6:1) |
| `successSoft` / `warningSoft` / `dangerSoft` | `#EDF7F0` / `#FEF5E7` / `#FDECEC` | `#12291B` / `#2E2410` / `#331616` | status fills; status text on them stays ≥ 4.5:1 |
| `surface` | system window bg | system window bg | |
| `surfaceRaised` | `#FFFFFF` | `#1E1F24` | cards, sheets (or platform material) |
| `textPrimary` / `textSecondary` | system label / secondary label | | |

Both Windows apps use a darker set, because they draw much of their text at 12 px: `success` `#11662F`, `warning` `#8F4005`,
`danger` `#B01F1F` / `#FF8A8A` and secondary text `#454952` / `#D0D2D8`. Text keeps at least 4.5:1 on every surface, secondary
text 7:1, and the edge of a field 3:1; the Windows 7 app's `foundations` check measures its palette.

Contrast notes from the mock-up review (F-15): `warning` text reaches 4.5:1 only on raised (white) surfaces or
its soft fill, so never put it on the grey window background. Light-mode secondary text is `#5F636B` (6:1)
where the platform grey is too light. `accent` (1.8:1 on white) is decoration only, never text.

Android: the shared `brand` scheme is the default on all supported versions. Dynamic color is opt-in; it must not recolor NFC independently of card-reader UI.
Windows: the system accent color for selection, `brand` for the primary button. Mica backdrop.

| Token | Value |
|---|---|
| Spacing scale | 4, 8, 12, 16, 20, 24, 32 |
| Radius | control 8 (Win) / 10 (Apple) / 12 (M3 small); card 14; sheet 18 |
| Popover / flyout width | 360 pt (macOS), 360 epx (Windows) |
| Main window | min 860 × 580 |
| Type | SF Pro / Roboto (or the system font) / Segoe UI Variable. Title 22 semibold, headline 15 semibold, body 13 (mac) / 17 (iOS) / 14 (Win), caption 11–12 |
| Icons | SF Symbols / Material Symbols Rounded / Fluent System Icons |
| Motion | 200–250 ms ease-out; card slides in on insert; check-mark draws on success. All motion off with Reduce Motion |

## 3. Core components

| Component | Description |
|---|---|
| **StatusCard** | Card-art thumbnail (yellow chip on a blue card) + holder name + status line + validity. States: `noReader` (outline card, "Conectează cititorul"), `empty` ("Introdu cardul"), `reading` (shimmer), `ready` (name + "Card pregătit" + green dot), `busy` (progress), `error` (danger icon + one-line fix) |
| **DropZone** | Dashed 1.5 pt border, radius 14, icon + "Trage documentele aici" + format hint + an "Alege fișiere…" button inside. Large (~170–190 pt) while the list is empty, one compact line under the list once files are added. Drag-over: `brandSoft` fill, solid `brand` border. Window only, never in the popover/flyout |
| **FileRow** | Doc icon, name (middle-truncated), size, **format chip** (`PAdES-T`, `XAdES-T`…) and a remove button |
| **FormatChip** | Per-file format menu. PDF: PAdES-T (default, inside the PDF) or XAdES-BES/T/C (detached `.xml`); other files: XAdES-BES/T/C |
| **StepProgress** | Horizontal steps on desktop, vertical on phones: Card → PIN → Semnătură → Marcă temporală → Salvare. Each step is pending, active (spinner) or done (check) |
| **PinField** | 4–8 boxed secure digits, numeric keyboard on mobile, paste disabled. Under it: remaining-attempts line (`warning` at ≤ 2) |
| **ConsentSheet** | Requester (origin or "Tu"), document row(s), certificate row, "Ai încredere în site 10 minute" checkbox, buttons **Refuză** / **Semnează** (with the biometric glyph) |
| **VerdictBadge** | Large icon + title: ✓ *Semnătură validă* (success), ✕ *Semnătură invalidă* (danger), ! *Nu poate fi confirmată* (warning) |
| **SignatureCard** | Signer name, signing time, TSA time, level; check chips for Integritate / Semnătură / Lanț de încredere; "Detalii tehnice" disclosure |
| **ActivityRow** | Status icon, file name, action ("Semnat" / "Verificat" / "Cerere msign.gov.md"), relative time, reveal action |
| **ConnectionGuide** (mobile) | Three adapter tiles: USB-C → USB-A (iPhone 15+, iPad, Android) · Lightning → USB 3 Camera Adapter (iPhone ≤ 14, power recommended) · direct USB-A (computers) |

## 4. Screens

### 4.1 macOS menu-bar popover (MAC-01) / Windows tray flyout

Menu-bar / tray glyph: monochrome `signature` glyph with the two-state badge (§0.2b UX-11: green = card inserted,
gray = none; a dot for a reader, a handset for a paired phone). No drop target on the popover/flyout: it closes as soon as Finder/Explorer takes focus, so a drag can
never reach it. Files go to the main window or the Dock icon. Every action (Semnează…/Verifică…, Settings, open
window, a recent document) closes the popover/flyout first. While the main window or Settings is open the macOS app
is a regular app (Dock icon, Cmd-Tab); with only the menu-bar item it is an agent again.

```
┌──────────────────────────────────────────┐
│  eSemnBun      [Cititor | Telefon]    ⚙︎  │  macOS: the signing source (PS-13)
│ ╭──────────────────────────────────────╮ │
│ │ REPUBLICA MOLDOVA ⛉ CARTE DE IDENT. ▦│ │  CardSelector (§0.2b): the card
│ │ ┌───┐ Numele/Surname                 │ │  is the status and the switcher
│ │ │ ◯ │ POPESCU                        │ │
│ │ │╱ ╲│ Prenumele/Given name(s)  ION   │ │
│ │ └───┘ ● Pregătit pentru semnare [1/2]│ │
│ ╰──────────────────────────────────────╯ │
│  [ Semnează… ]        [ Verifică… ]      │
│  Documente recente             Golește   │  files that still exist, no timestamps;
│  ✓ contract-semnat.pdf                   │  click = reveal in Finder/Explorer;
│  ✓ factura-semnat.xml                    │  "Golește" hides them, Activity keeps its log
│ ──────────────────────────────────────── │
│  ● Conexiune browser activă         ⏻   │  switch on the trailing edge
│ ──────────────────────────────────────── │
│  Deschide eSemnBun                       │  one menu-style row each
│  Ieșire                             ⌘Q   │
└──────────────────────────────────────────┘
```

### 4.2 macOS / Windows main window (MAC-03, MAC-06, WIN-04)

Sidebar: **Semnează**, **Verifică**, **Activitate**, **Card**. Settings via ⌘, (mac) or the gear (Win).

*Semnează*: title, DropZone (collapses to a compact bar once files exist), FileRows with
auto FormatChips, disclosure **Opțiuni avansate** (format per type: PDF → PAdES-T;
others → XAdES-BES/T/C; tip Detașat/Încorporat; algorithm SHA-256 shown read-only;
output: "Lângă original" / "Alege dosar…"). Footer: StatusCard (compact) on the left,
primary **Semnează 3 documente** (⌘↩) on the right.

*Verifică*: DropZone → VerdictBadge + SignatureCards. Actions: **Contrasemnează** (counter-sign),
**Arată în Finder**. For a detached `.xml` signature, ask for the signed file(s) with an inline picker row.

*Card*: large card art, holder, issuer (MDQSign), validity, serial, reader name. Toggles: **Ține minte
PIN-ul** (Touch ID / Windows Hello) and **Șterge PIN-ul salvat**. Card troubleshooting tips.

*Settings* has General, Cards & tokens, Stamp, Browser connection and About eSemnBun.

### 4.3 PIN and consent sheets (MAC-04, MAC-07)

Show the selected certificate holder, expiry and short reference together. Use the certificate
fields directly. Show one filename without a count and make the full list available for a batch.
Keep the origin and provider visible for web requests. Consent remains an explicit step.

Give each secure input one persistent label. A SafeNet user PIN, a separate signature PIN and
a provider PIN have different purposes. Explain any separate role and keep format guidance
visible during editing. Preserve typed or pasted input exactly, including valid ePass2003 spaces.
If the format is invalid, keep the input masked, show the correction and prevent submission.
Keep the eID digit boxes and never silently truncate a long entry.

Size the Mac panel to the content. Keep Cancel and Sign outside scrolling content and label
optional storage **Save PIN on this Mac**. Manual saving requires matching entries. Show a
saved value as unverified until signing succeeds. The SafeNet MPass prompt offers saving in a dedicated
provider account. Require explicit approval and device authentication for every saved-PIN lookup. A failed attempt must never cause an automatic retry.

### 4.4 iOS (IOS-03…06)

Tab bar: **Semnează · Verifică · Browser · Card**. A *connection banner* sits at the top of Semnează /
Verifică and follows the StatusCard states. In the `noReader` state, tapping it opens the
ConnectionGuide sheet with the adapter tiles.

*Semnează*: big **Alege document** button (Files), then the document preview (QuickLook thumbnail),
an automatic FormatChip, and **Semnează cu Face ID**. Ends with a success screen offering
**Partajează** / **Salvează în Fișiere**.
*Browser*: show Favorites as a grid of square website icons with labels underneath. On iPhone, keep the compact address field above the app tabs on the start page and while browsing. On iPad and unfolded Duo, place the address field in the top browser toolbar. The top navigation bar shows the selected authentication method beside Bookmarks. On ordinary iPhone the selected site opens in WKWebView. On iPad and unfolded iPhone Duo, keep both actions visible even when the system tab bar moves into the title area. The [browser contract](../spec/browser/README.md) describes the compact destination picker and platform differences.

On macOS, the window toolbar carries Back and Forward, a centered address field and Bookmarks. An open page shows its host until the user edits the address. Reload sits inside the field. Browser home uses a centered group of square website icons with labels beneath them. Keep the launch destination beside the bookmarks heading. Windows keeps address entry, navigation and Bookmarks together in its WinUI browser toolbar.

### 4.5 Android (AND-*)

Material 3 with bottom NavigationBar (same four destinations), a top app bar with the reader status
chip, and a FAB **Semnează** on the Semnează screen. The ongoing notification reads
"MoldSign · conexiune browser activă" with a **Oprește** action. A signing request from Chrome arrives as a
heads-up notification **Semnează contract.pdf pentru msign.gov.md?** and tapping it opens the ConsentSheet.
USB permission explainer: "Permite accesul la cititor" before the system dialog.

### 4.6 Windows (WIN-04)

The tray flyout mirrors 4.1 with Fluent styling (Acrylic flyout, Segoe Fluent Icons). The main window
uses NavigationView (left) and Mica. Toasts on reader connect/disconnect (can be turned off) and on
completed bridge requests.

### 4.7 First run (all platforms)

Three steps, skippable: **1** Conectează cititorul (live detection) → **2** Introdu cardul (holder name appears)
→ **3** Preferințe: Ține minte PIN-ul · Conexiune browser · Pornește la autentificare (desktop).

## 5. Copy (ro → en reference)

| Key | Română | English |
|---|---|---|
| status.noReader | Conectează cititorul | Connect the reader |
| status.empty | Introdu cardul în cititor | Insert the card |
| status.ready | Card pregătit | Card ready |
| drop.title | Trage documentele aici | Drop documents here |
| drop.subtitle | sau alege fișiere | or choose files |
| action.sign | Semnează | Sign |
| action.verify | Verifică | Verify |
| action.countersign | Contrasemnează | Counter-sign |
| pin.title | PIN QSCD | QSCD PIN |
| pin.remember | Ține minte PIN-ul | Remember PIN |
| pin.attempts | Încercări rămase: %d | Attempts left: %d |
| consent.title | %@ solicită o semnătură | %@ requests a signature |
| consent.trust | Ai încredere în site 10 minute | Trust this site for 10 minutes |
| verdict.valid | Semnătură validă | Valid signature |
| verdict.invalid | Semnătură invalidă | Invalid signature |
| verdict.unknown | Nu poate fi confirmată | Cannot be confirmed |
| bridge.on | Conexiune browser activă | Browser connection on |
| error.cardStuck | Scoate și reintrodu cardul | Remove and re-insert the card |
| error.pinBlocked | PIN blocat. Deblochează-l la CEV | PIN blocked. Unblock it at CEV |

Russian (`ru`) ships in MAC-16 / equivalents.

## 6. Accessibility

Full keyboard paths (⌘O open, ⌘↩ sign, ⌘⇧V verify; Esc cancels sheets), VoiceOver/TalkBack/Narrator
labels on every icon-only control, Dynamic Type / font scaling up to XXL without truncating primary
actions, WCAG AA contrast (tokens above pass on both themes), and no information carried by color alone
(icons accompany every status color).

### Native iOS action styling

Use `NativeButtonStyle` for standalone actions. On iOS 26 and later it delegates to SwiftUI's
[`glass`](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glass) or
[`glassProminent`](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glassprominent)
style; older iOS and macOS retain the specified native fallback. Do not paint another fill or border
behind the button, or switch styles when disabling it. The system owns disabled/pressed appearance.
Toolbar, alert and menu-item styling is supplied by their native context; content rows remain full-row
interactions rather than floating action surfaces.

Use `nativeButtonIconFrame` inside icon-only action labels. Glass supplies native padding; the
fallback keeps an explicit 44-point target for older borderless controls. The share extension uses
UIKit's [`prominentGlass()`](https://developer.apple.com/documentation/UIKit/UIButton/Configuration-swift.struct/prominentGlass%28%29)
configuration on supported versions.

The iOS Sign action sits at the trailing bottom safe area, above tab navigation. Reserve its space
with a safe-area inset so documents remain scrollable and unobscured. Keep a single action in all
window widths and orientations, with a capsule shape and a 44-point minimum touch target.

On macOS, use the native prominent capsule at large control size, with a minimum 120-point label
width and 44-point control height. Reserve 24-point side and 16-point bottom gutters. Keep ⌘Return,
the document count and the existing readiness rules. Hide the action only when the queue is empty;
keep the same native style while disabled. Scrolling and window resizing must preserve its placement.


### Settings and the document workspace in 0.2.21

Mobile navigation is Sign, Verify, Documents, Browser and Settings. In Settings, group saved cards and tokens with the signing method. Changing the method or default eID in Browser also updates the signing preference. Use an icon for the selected method in compact space and pair icons with labels in the menu. Keep the default indicator in a stable position beside the card name. Put stamp options together and optional installed-token clients with Diagnostics. Native ePass2003 and supported IDPrime use the separate stable **USB tokens** setting, enabled by default with earlier explicit opt-outs preserved.

**Add a card** opens the same flow from Saved cards and the computer connection settings. Keep one entry per eID when its records can be matched. A saved document can exist without a signing certificate. Let the owner link it later. Save the first card as the default. A card used for signing needs no photo scan, and reading a portrait needs no signing PIN. Deleting a PIN keeps the card. Removing a card removes its linked items and leaves signed documents alone.

On phones and tablets, empty Sign reserves the same area for NFC artwork and the reader’s connect, insert and ready states. Keep the method selector and document action in place during a change of method. Reader cards remain pageable. Open details from the card face. Put troubleshooting in **How it works**. Use a centered column on larger displays.

Desktop Settings lists saved cards. Give the user a clear action to unlock a saved document and a separate action for setting a PIN. A paired phone may send a saved portrait and details only after a specific request and approval. Show the receiving computer and the scope of disclosure on the phone. Keep this permission separate from permission to sign.

Demo mode uses fictional identities and documents. Expose the mode in Settings. Keep the normal workspace free of demo banners. Never present a simulated output as a valid signature.

On iOS, the card uses the available content width, up to 400 points. Phone headings and spacing leave Help visible above the fixed document action. Once documents are selected, Add another document belongs in the existing ellipsis menu, for both a single document and a batch.

Use centered readable content on tablets/foldable windows and native tab/rail adaptation. Sign and Verify have matching mobile backgrounds and persistent document actions. Their external-file drop handlers remain on the content areas; imported provider data must be copied before temporary access expires. File protection is offered only in Documents and per-file actions. Apple exposes a direct shield action; on macOS it sits beside the Saved documents/History selector, followed by a direct trash action. Clearing or deleting still requires confirmation.

Desktop Sign retains its original layout. macOS offers Card in the main sidebar as well as card management in Settings. Linux and Windows expose Cards and readers through Settings/Preferences. macOS retains its native Settings tabs; Linux retains its Preferences dialog; Windows uses full-width category rows for General, Browser and Advanced, with fixed Back/title navigation; focused card, saved-PIN and About tasks use dialogs. Demo mode is first. Linux opens an isolated, clearly labelled preview window, with in-memory settings/activity/PIN storage and no real card, bridge or automation access.

On macOS, use expandable rows in **Settings → Cards & tokens**. Keep the card artwork and troubleshooting help on the **Card** tab.

### iPhone and iPad card photo and details

The card viewer opens from Saved cards or the card face. Its method selector applies to this read only. A diagram highlights the three rows on the back for scanning. Manual entry shows numbered positions on the front, with the matching hint when a field receives focus. A scan returns to review and only an explicit tap starts a chip read.

The result uses the same card face as the desktop viewer. The source line distinguishes a chip read from a saved copy. The displayed expiry is the document expiry. Save is optional. A card without a certificate can show the name from its protected copy while unlocked. Show one progress indicator for the active chip read, even if the reader is also checking the certificate. A connected reader may show the portrait only for a matching holder. Keep the signing selection, PIN and signing flow independent of the preview.

On the empty Sign screen, keep the action in the lower right of the card, next to the status as on Mac. Wait for the saved-copy index before offering setup. A registered signing certificate or a saved PIN alone still shows **Read card**. On the tilted blue illustration, put the title below the contactless circle. The circle and title form one button. In reader mode, keep the empty card focused on connection or insertion guidance. Show the card action once the reader identifies the selected eID. An empty reader never triggers authentication for a saved copy. A matching unlocked document offers **View details**. An eID without a saved match offers **Read card** for that reader and the option to save after reading. A single saved copy can unlock automatically. Cancelling leaves **Unlock details** with the device’s biometric symbol or a lock. With multiple saved copies, NFC offers **Choose a card**. Reader mode checks the selected holder before displaying a saved document. Once open, the same spot shows **View details** with the information symbol. Shorten the label where needed and retain the full VoiceOver label and a 44-point touch target.

Keep the app’s appearance throughout setup, camera presentation and review. **Scan back of card** is the primary action. **Choose photo…** and **Enter details manually** use matching secondary controls. Unchanged scanned fields can follow the user between NFC and a connected reader while the sheet is open. Clear them on a holder mismatch. Manually entered or edited fields reset on a method change. Starting a chip read always requires a separate tap.

For a new card, show **Save card** and **Close** in a fixed vertical footer. Bring copy, export and PIN controls into the saved view.

Document details and Signing certificate share the same grouped layout. Labels sit on the left, values wrap against the right edge, and a copy control stays in its own column. A checkmark and a VoiceOver announcement confirm the copy. **Export photo** offers the full portrait as a PNG in Files or Photos. Closing the viewer discards its form and any unsaved result. On return from the background, restore the current step and require another unlock for a protected copy. The already visible NFC card face and portrait can remain in the app switcher.

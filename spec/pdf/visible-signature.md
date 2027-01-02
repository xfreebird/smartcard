# PDF-STAMP-01: optional visible signatures

Status: implemented in source; macOS Debug arm64 builds and launches with development signing and verified entitlements. Other platform builds, tests, rendering and viewer interoperability are pending.

## User flow

Stamps are optional. Existing signing stays invisible unless explicitly enabled.

- A file row’s options menu contains signing type and Add/Edit stamp. The row summarizes the current format and stamp state (off, page number, or all pages) as compact, colored icon tags left-aligned below the filename, on one line when space permits. Each file row has a subtle border. The stamp menu action opens a native preview. The stamp is enabled when explicitly opened with Add stamp; choose the page, drag to move it, resize with the four corner handles and optionally repeat it on every page.
- “Apply to all queued PDFs” copies the position to the current queue with one action. Individual documents can still be edited. This deliberately applies a template without previewing every input. The copy is fitted to each document (`fitted(pageCount:)` in every core): pages a document does not have are left out, a stamp left without a page goes to that document's last page, and “all pages” stays all pages. A two-page file in a queue stamped on pages 5-7 is therefore signed and stamped on page 2, not refused.
- Website signing has a separate, persisted preference, off by default. When enabled, show the placement editor once per origin/card/batch. Reuse its position (including the user's decision to sign invisibly) for later documents. Reopen placement if a chosen page does not exist in a later PDF; a stamp on all pages fits every PDF and never reopens it (see "A place of its own on each page", Websites).
- Cached batch positions are memory-only and expire after five minutes without use. A different site, certificate or batch gets a separate decision. Stopping/restarting the bridge must not reuse a prior batch's position.
- Cancelling placement cancels the request. It must not fall back to signing invisibly. Placement does not replace the existing site consent or PIN authorization.

Website requests carrying PDF bytes open placement before PIN authorization. Native Desktop Suite path routes retain their existing rule: authorize access before reading local paths, then preview. The CLI has no interactive PDF preview: its signature is invisible unless `--stamp` names the pages, and the place comes from `--stamp-at` or the default (`spec/cli.md`). The shared signing APIs accept an optional placement.

## Romanian CEI appearance

In the Apple, Android, WinUI and GNOME apps, a user can place the CEI's handwritten signature on a single PDF. The image comes from DG7 through the [CEI image reader](../../docs/18-romanian-cei.md#portrait-and-handwritten-signature). It is drawn as a transparent navy image without the usual text, emblem or location. Moving the image preserves its signing-certificate binding. The editor binds the placement to the exact PDF bytes. A changed PDF or certificate must stop signing before VERIFY. The image stays out of preferences, templates, website sessions and other documents. The separate RO text artwork uses a navy rule and omits the Moldovan location and emblem.

## Reason, pages, picture (2026-12)

- **Reason.** `standard` writes `MoldSign Signature` (what the vendor suite writes, unchanged in every language);
  `approved` and `endorsed` write `Aprobat` / `Avizat` (`Approved` / `Endorsed`, `Утверждено` / `Согласовано`) in
  the stamp's language; a custom text of at most 80 characters is written as typed. The same text goes to the
  signature's `/Reason` and to the stamp's reason line. A signature without a stamp takes the reason from the
  app's setting; website requests keep `standard` unless the person sets another in the placement editor.
  The editor of a website request opens with the picture and the app line chosen last and with no reason of
  its own: the reason kept for the app's documents (it can be the person's own words) is not shown there, and
  Apply leaves it and the look as they were unless the person changed them.
  Non-ASCII reasons are written as UTF-16BE hex strings.
- **Pages.** One page, all pages, or a list written like a print dialog takes it: `1, 3, 5-7` (`PDFStampPages`).
  The field's widget is on the page being edited when it is in the list, else on the first; the other pages
  get the `/Stamp` + `/Link` pair described below.
- **Picture.** The right side of the stamp (64 × 82 points at 174,12 of the 240 × 96 form) holds the coat of
  arms of Moldova by default, nothing, or an SVG file of the person's own. The SVG is converted to PDF path
  operators (`SVGEmblem`): shapes, paths, groups, transforms, solid fills and strokes, opacity as a constant;
  no text, images, gradients, patterns, filters, scripts or external references; at most 512 KiB in, 2 MiB of
  operators out. A file outside these limits is refused before the card is used. With a picture the text has
  168 points; without one, 228.
- **The coat of arms is a line drawing in one ink** (`Resources/PDFStamp/coat-of-arms.svg`, the one file
  every core, preview and signature reads; how it was made is in `coat-of-arms.txt` beside it). Black
  strokes with round ends and joins and nothing filled, so the page shows through it like the print of a
  rubber stamp: 4 units wide for the eagle's outline and the shield, 2.8 for the rest, which is 0.52 and
  0.36 points at the stamp's own size. Its box is 492 × 606 units with 8 units (about a point) clear on every
  side, so the form's `/BBox` cuts no line. Each core has a test that refuses a fill, a second ink or a line
  nearer the edge. A person's own SVG keeps its colours and fills, and "none" still leaves the picture out.
- **App line.** "Semnat cu eSemnBun" can be left out (`showsAppName`).
- The last reason, picture and app-line choice are remembered as preferences; a new stamp starts from them.
- CLI: `sign --reason … --stamp … --stamp-at … --stamp-emblem … --stamp-language … --stamp-no-app-name`
  (`spec/cli.md`). Vectors every core reproduces: `spec/pdf/stamp-vectors.json`.

## A place of its own on each page (2026-12)

Within one PDF the stamp can stand somewhere else on each page that shows it: top left on page 1 and bottom
right on page 3, with page 2 left without a stamp. It is still one signature.

- **Model.** The placement keeps its one rectangle (`x`, `y`, `width`, `height`): the shared place. `pagePlaces`
  (Swift `[Int: PDFStampRect]`, Kotlin `Map<Int, PdfStampRect>`, C# `IReadOnlyDictionary<int, PdfStampRect>`)
  gives single pages a rectangle of their own, by zero-based page. A stamped page without an entry stands at
  the shared place, so an empty map is the placement as it always was, and the same place on every page stays
  the default. Entries are rectangles of the same kind as the shared one and must fit their page; an entry for
  a page that shows no stamp is not used, but an entry that does not fit a page refuses the placement.
- **Operations** (the same names in the three cores, in each language's spelling): `place(on:)` is where the
  stamp stands on a page; `placing(_:on:)` moves one page's stamp and leaves every other page as it is;
  `sharingPlace(of:)` gives every page the place one page has now and empties the map. `selecting` drops the
  places of pages that are no longer chosen, and a stamp left on one page has one place, that page's.
  `fitted(pageCount:)` keeps the places of the pages a document has; a stamp that goes to the last page,
  because the document has none of the chosen pages, stands where it stood on the page it was made on.
  Two placements are equal when their pages have the same places, compared as they are.
- **In the PDF** nothing new: the field's widget on its page, a `/Stamp` and a `/Link` on every other page.
  Each annotation's `/Rect` is computed from the place of its own page (the link covers the stamp of its
  page), and every link's `/Dest` is the widget's rectangle on the field's page. The appearance stream is the
  same on every page.
- **Editors.** While the stamp is on more than one page the editor shows the switch "Same place on every
  page", on at first. Off: moving, resizing or tapping changes the page being worked on and no other; a page
  that was never moved shows the shared place. On again: every page takes the place of the page worked on
  (the page in view; in an editor that shows every page at once, the page touched last), or of the first
  listed page when that one shows no stamp. The desktop editors (Mac, Windows, GNOME) show every page in
  one scroll, so the page touched last can be out of sight: while the switch is off they name that page
  under it, before it is turned on ("Turn this on to use the place the stamp has on page 3."), the first
  listed page included. Scrolling does not change the page worked on. The phones show one page at a time
  and keep the one short hint. The switch is on when an editor opens a placement without `pagePlaces` and
  off when it has them. Choosing "one page" is a choice of its own: the stamp has one place, the one it has
  on that page, with its size, and the switch is on again when all pages or a list are chosen afterwards.
  A list that names one page while it is being typed is not that choice: a page that leaves the list keeps
  its place, and Save drops it (`selecting`).
- **Websites.** The placement kept for a batch carries its places, and is kept as the person gave it. Every
  later PDF of the batch gets a copy made for its own pages (`reusable` in `StampPDF` / `StampPdf`,
  `ReusedFor` in C#), bound to its bytes:
  - **All pages** fits every PDF, and the editor is not opened again. The copy is fitted to the page count
    (`fitted`): the field stays on the page worked on when the PDF has it and goes to the last page when it
    does not, and the places of pages a shorter PDF lacks are left out of the copy only. Five pages with
    places on pages 1 and 5, then two pages, then six: one editor, the two-page file has page 1's place and
    its field on page 2, and the six-page file has both places and its field on page 5 again.
  - **Chosen pages or one page**: a later PDF that lacks one of them opens the editor again, and its answer
    is what the batch keeps from then on.
  - A file whose pages cannot be read opens the editor, which refuses it as before. Origin, certificate,
    batch, the five minutes, cancelling and signing without a stamp are as they were.
- **Queue.** "Apply to all queued PDFs" copies the places too, fitted to each document.
- **CLI.** One place, as before (`--stamp-at`).
- **Vectors.** `placements` in `spec/pdf/stamp-vectors.json`: five pages of different sizes and rotations,
  and for each case the pages stamped, the `/Rect` written on each of them, and the results of `selecting`
  and `fitted`. The numbers were computed outside the cores.

## Coordinates and identity

Swift `PDFStampPlacement`, Kotlin/C# `PdfStampPlacement` use zero-based page numbers and a normalized rectangle `(x, y, width, height)`, measured from the top-left of the displayed CropBox, including page rotation. Each target page maps its rectangle independently (the shared one, or its own: see above); mixed page sizes keep the same relative location. Crop offsets and rotations 0/90/180/270 are accounted for in the widget rectangle and appearance matrix.

The Apple editor sets `preservesArtworkAspectRatio` for new and reopened stamps. It resolves the width and top-left position against each displayed CropBox after rotation. The height in page fractions is `width × displayedPageWidth / displayedPageHeight × 96 / 240`. At an edge the rectangle moves just far enough to fit. Only an image taller than the page loses width. The editor, gesture handles, signature widget, copies and navigation links use this same rectangle. Queue and website reuse repeat the calculation on the destination pages. Explicit fixed rectangles in the core API and the placement vectors retain both dimensions.

A single-document editor binds placement to SHA-256 of the bytes it previewed. A changed input is rejected. Explicit queue templates omit this binding for the other documents, retaining it for the previewed source. Bridge reuse binds the template to each newly received PDF's bytes.

The placement carries a closed stamp language (`ro`, `en`, `ru`). Native editors capture the app's selected language (including the resolved system language) when opened; queue templates and website batch reuse preserve it. Unsupported languages fall back to Romanian. Shared signing APIs allow an explicit language; no arbitrary label strings come from website requests. The CLI takes the language from `--stamp-language`, else the system's.

The PDF appearance and native preview reuse the same core text renderer. The six lines localize the signer/date/reason/location labels, European Moldova badge and eSemnBun footer. Certificate names, product names and the signature reason value `MoldSign Signature` remain unchanged; the date retains the unambiguous `yyyy.MM.dd HH:mm:ss` pattern and timezone. The localized badge fits inside its outline, and long lines scale to fit.

Final text comes from the certificate actually used to sign: common name, signing date with timezone, reason `MoldSign Signature`, location `Moldova`, the outlined European Moldova label, and a smaller left-aligned eSemnBun footer, localized as described above. The appearance, PDF signature dictionary and CMS use one captured signing time. Preview time is illustrative; the actual time is chosen when signing starts. The appearance paints no background fill, so existing page content remains visible underneath. Selection outlines and corner handles exist only in the editor. There is no handwritten autograph, copied government emblem or external tracking URL.

Liberation Serif Regular is embedded with an Identity-H CID font, explicit widths and a ToUnicode map, preserving Romanian/Cyrillic names and text extraction. The authoritative font, SIL Open Font License and derived metrics live in `swift/MoldSignKit/Sources/MoldSignKit/Resources/PDFStamp/`; Gradle and MSBuild package those same files. Unsupported characters cause an explicit failure rather than replacing the signer's name.

## PDF structure

All appearance objects are appended before hashing the signature ByteRange. Original bytes remain untouched. Existing page annotations and AcroForm fields are retained.

A signature field has **one** widget, on the chosen page. Its `/V` references the cryptographic signature and its `/AP /N` provides the visible stamp. Other pages get `/Stamp` appearances plus ordinary `/Link` annotations whose `/Dest` navigates to that signature widget's page/rectangle. No JavaScript is used. Signature-details behavior depends on the viewer; viewers supporting signature widgets can open the actual signature, while ordinary GoTo links navigate to it.

This follows the one-annotation restriction in [ISO 32000-2, signature fields](https://developer.adobe.com/document-services/docs/assets/5b15559b96303194340b99820d3a70fa/PDF_ISO_32000-2.pdf). Repeating a signature field's widget across pages is intentionally avoided.

Signing and stamping read the file through one structure reader (`PDFStructure`): classic cross-reference
tables, cross-reference streams, object streams, hybrid files, linearized files (whose last trailer does not name
the catalog), incremental chains, bytes before the header, and files whose cross-reference data is damaged (read
once from start to end, as viewers do). The update is written in the form the file already uses: a classic
table, or a cross-reference stream for a file that has one. Refused with a sentence that says why: encrypted
PDFs (a password or restrictions; the vendor suite refuses them too), files whose catalog or page tree cannot
be read, rotations that are not a multiple of 90, certified PDFs with `/Perms`.

`spec/pdf/corpus/manifest.json` holds 44 synthetic PDFs. Each entry stores the original bytes in
`pdfBase64`, their SHA-256 digest in `sha256` and the expected result. All three cores verify the bytes
before testing signing, counter-signing, stamping or rejection.

Use `python3 scripts/pdf-corpus.py --export DIR` to extract the exact inputs into a fresh directory.
This works with the Python standard library. Running the generator without arguments can change the
encrypted samples. Use `--check` with pikepdf to check the stored cases without regenerating them.
Keep signed outputs in a separate directory using `MSIGN_PDF_CORPUS_OUT`. The independent checker
`scripts/pdf-corpus-verify.py` reads those outputs with qpdf, pypdf, OpenSSL and an optional viewer.

**What a file is not believed about** (the same in the three cores; `PDFHostileInputTests`, the `limit-*` corpus
files):

- An object number above 2,147,483,647 (`objectNumberLimit`): such a start or count in a cross-reference section
  makes that section unusable (the file is then read by scanning), such a `/Size` is ignored, such a number in a
  scanned object header is skipped, and no object of the update gets a number above it (the file is refused as
  damaged when its numbers leave no room).
- More objects than `min(8,388,608, 65,536 + file size in bytes)` (`entryLimit`): a cross-reference stream of
  compressed zeros can list millions of objects in a few kilobytes. Such a table is not believed and the file is
  read by scanning.
- Object streams that unpack, in all, to more than `8 MiB + 64 × file size` (`unpackedLimit`); one stream never
  to more than 128 MiB. The file is refused as damaged.
- PNG predictor sizes outside 1…32 colors, 1…16 bits, or a row longer than the data; a `/Filter` or
  `/DecodeParms` that can only be read through the stream it describes; a `/Length` past the end of the file.
- A name or a literal string with bytes above `0x7F` is written back byte for byte, never as UTF-8 text.
- An SVG arc whose angles cannot be computed (coordinates near the range of a double) makes the picture unusable.

## Platform routes

- Apple: PDFKit preview; shared Swift signing core; iOS sheet / macOS authorization panel for website requests.
- Android: PdfRenderer on private temporary copies; JVM signing core; foreground placement dialog or a signing notification when a site requests signing while the app is backgrounded.
- Windows: Windows.Data.Pdf preview; .NET signing core; dispatcher-owned dialog, including browser requests.
- Linux: Poppler GLib/Cairo preview; Swift signing core; GTK placement window. Build dependency `poppler-glib` is included in the distro/CI recipes; font assets are installed under `share/moldsign/PDFStamp`.

## Validation to run

Native Debug builds and screenshots are authorized by the owner’s cross-platform UI review request. Unit/regression suites and real-card signing have not been run in this revision. Native builds: macOS, iOS Simulator, Android emulator, Windows x64 on ARM64, Fedora aarch64. Capture evidence lives outside version control in `dist/stamp-review/`.

1. Run Swift, Android Core and Windows Core suites, including the new PDFStamp tests and visible-counter-signature tests. Check ByteRange integrity, original-byte preservation, xref offsets and both signature revisions.
2. Build all five apps. Exercise light/dark, RO/EN/RU, phone/tablet, small desktop windows, cancellation and keyboard access.
3. Use unsigned and already-signed PDFs, inherited crop boxes, all four rotations, nonzero origins, reordered/nested page trees, indirect annotation arrays, existing forms, mixed page sizes, long Romanian/Cyrillic names and unsupported/encrypted inputs.
4. Render actual stamped outputs with Poppler and native viewers. Check text, border, orientation, bounding boxes, clipping and non-overlap at each chosen position. Open primary-widget signature details in Acrobat and follow duplicate-page links.
5. Exercise a multi-document msign.gov.md batch: disabled preference adds no prompts; enabled preference asks placement once, retains one PIN session, and reopens placement only if the chosen page is absent. Cancel and stop/restart while placement is open.
6. Verify the Windows/Linux installed packages include their preview dependencies and font resources, including Flatpak. Verify no private PDFs or certificate data remain in tracked files or logs.

The supplied personal PDF is a read-only reference; it is not a test fixture and must not be committed.

## Native editor refinement (2026-11-06)

- Explicit Add stamp/Edit stamp text replaces icon-only entry points; Apple places the format and stamp action together beneath the filename.
- All editors expose four corner handles instead of a size slider. Resizing keeps the opposite corner fixed, retains proportions, and clamps to page bounds. Apple supports accessibility adjustment; Windows supports keyboard arrows on the handles; Linux supports +/- on the focused preview.
- macOS uses a 820×620 print-style sheet with a scrollable page column, grouped settings, native page-scope radio controls, and a fixed action footer; iPhone and Android use vertically swipeable, paged previews above a fixed bottom panel with 48-point page navigation, a page counter, a single Off/One page/All pages segmented mode control, and batch reuse. Stamp movement consumes drags only on the stamp; the rest of the preview remains available for page scrolling. Windows uses a large resizable owned editor window with a continuous page column that scales to approximately 90% visible page height (bounded by available width), grouped scope radio controls, native Thumb controls, and a fixed inspector footer. GNOME uses the same page-column/inspector structure with inset AdwSwitchRow groups and fixed trailing action buttons. Selecting or resizing a stamp on a page makes that page the selected-page target; all-pages mode updates every preview.
- Website preview remains opt-in and once per supported site/card/batch; the editor itself does not introduce additional approval prompts.
- Debug-only capture entry points open the real editor with synthetic documents and fictional identities; they do not sign documents.

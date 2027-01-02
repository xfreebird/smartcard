# Romanian CEI on macOS and iOS

The target is the same set of everyday tasks on both devices. Nobody chooses a country: the app recognises a CEI in a reader, over NFC or among the saved cards and uses the ordinary screens for it ([contract](../spec/country-profiles.md)). A user can identify their CEI, sign and verify documents, manage saved cards and sign in to HUB MAI. The Mac uses a USB reader or a paired iPhone. The iPhone uses NFC or a USB reader. The [current implementation](18-romanian-cei.md) includes automatic card selection, local USB signing and experimental HUB MAI login on both platforms. iPhone also has NFC signing with camera or manual CAN entry. The matrix describes the parity target. Both apps offer an experimental chip image preview and handwritten PDF placement. Paired signing uses the phone’s selected CEI and its local credentials. Physical CEI testing and eDATA remain open.

## Feature parity

| Task | iOS | macOS | Acceptance |
| --- | --- | --- | --- |
| Which card | The card decides: its historical bytes over NFC, a read-only probe in a reader, its key among saved cards. No setting. | The same, for readers and saved cards. | A Moldovan card is asked nothing new. A card that says it is a CEI never gets the Moldovan authentication. Done in the core and both apps with simulated cards. |
| Choose a CEI | Offer **NFC** and **Cititor USB**. Keep the user's choice while a reader is attached. | Offer **Cititor USB** and **Telefon**. Use PC/SC for local readers. Show which iPhone will approve a paired operation. | A card with the wrong profile or a different certificate stops before PIN verification. |
| Enter details | The ordinary PIN sheet: **PIN de semnare**, six boxes that grow to twelve for a PIN the holder changed (letters allowed). Over NFC one more row for the CAN, with the camera scan, until the saved card keeps it. | The same PIN sheet. No CAN in a reader. | A CAN the card rejects spends no PIN attempt and is forgotten. Done. |
| Read CEI images | Use CAN on NFC, or with a USB reader as an attempt. Preview the photo and handwritten signature. | Enter the CAN for a local reader or approve a fresh read on the paired phone. | Check the SOD and bind the image to the signing certificate. Offer placement on one PDF with explicit approval. |
| Sign a PDF | The standard batch: one PIN entry, one NFC presentation, no timestamp (docs/18 "What ID Signer does"), standard stamp editor plus the card's handwritten signature. | A local reader or paired phone. Over the paired link, approve the batch once and present the NFC card for each document. | Done with simulated cards; not yet signed with a physical CEI. |
| Verify | Show integrity, signer, issuer trust and timestamp status per signature. | Use the same validator and results in the app and Finder. | Mixed MD/RO signatures validate independently of the selected country. |
| Sign XML and other files | Plain XAdES (BES) with `ecdsa-sha384` through the shared pipeline. The forms with time and with validation data are not offered for a CEI. | The same. | Verified by our validator only; an independent XML verifier and a receiving service are still to check. |
| View and save a CEI | Read authorized chip fields and offer an optional protected copy. | Read locally or request a fresh CEI read on the paired phone. Signing never requests images. | Display Romanian labels such as **CNP** and **Domiciliu** only when supported by the data source. Link the holder to the certificate before saving. |
| Saved credentials | A CEI is a saved card like a Moldovan one. Face ID releases the kept signing PIN; the CAN is kept with the card. | Touch ID or Mac authentication for the kept signing PIN. | One record per signing certificate. The authentication PIN is never kept. Deleting a saved PIN removes it for every local method. |
| HUB MAI | Start from Browser → HUB MAI. Verify the experimental USB path and establish NFC commands separately. | Add the same native approval to the Mac browser. Extend the dedicated HUB client to macOS for USB. Evaluate paired authentication separately. | The initiating tab reaches the account, survives reload and logs out. Follow the [HUB action matrix](19-hub-mai-iphone-plan.md). |
| PIN management | Offer each supported CEI PIN action on an eligible local reader. | Use the same role-specific rules for local readers. | Require separate evidence for each operation. Keep the MD PIN-change sequence out of the RO driver. |

## What the user enters

| Operation | Card details | Approval |
| --- | --- | --- |
| NFC document signing | Scan or type the six-digit CAN. | **PIN de semnare** · 6 digits |
| NFC HUB login | Scan or type the six-digit CAN once the NFC authentication path is verified. | **PIN de autentificare** · 4 digits |
| USB signing or HUB login | Read the appropriate certificate from the inserted CEI. | Show only the PIN for the requested role. |
| Paired iPhone | Show the task and destination on Mac. Collect the required values on the phone. | Approve on the phone. |
| Document verification | No card details. | No PIN. |

The printed CAN sits on the front of the CEI, at the lower right below the expiry date. The scanner needs only that corner. Name, CNP, document number and dates stay outside this flow. The two PINs are entered separately from the camera. [Official CEI code guide](https://carteadeidentitate.gov.ro/coduri/)

## CAN capture

1. **Start in context.** Show the filename or HUB destination. For NFC, offer **Scanează codul CAN** and **Introdu manual**. Explain the location with “Pe fața CEI, în dreapta jos, sub data expirării.”
2. **Frame the digits.** Request camera access on tap. Show a narrow guide with the instruction “Încadrează cele 6 cifre.” Offer a torch where available. Use the existing camera session and on-device Vision recognition on the highlighted region.
3. **Review.** Show six editable digits with **Scanează din nou** and **Continuă**. Preserve leading zeroes. Require a single unambiguous reading across consecutive frames. If the code is unclear, offer another scan or manual entry. Never silently replace letters with lookalike digits.
4. **Approve.** The scan fills the CAN row of the ordinary PIN sheet; the camera is closed before the PIN is typed. Collect credentials before NFC presentation. Bind the certificate inside the protected session before VERIFY. A successful scan alone never starts a card operation.
5. **Finish.** The crop lives in memory for the review only. The code is kept with the saved card after the card accepted it and the signature was made, and forgotten when the card rejects it. A failed scan never spends a PIN attempt.

The existing `IdentityDocumentScan` reads checked TD1 rows. Reuse its bounded Vision processing and cancellation, with a separate CAN recognizer. Keep the existing identity-reading workflow distinct. In a future Mac workflow that actually requires a printed code, use `IdentityCamera` with the same crop and review rules. A USB reader alone needs no scan.

## Implementation and acceptance sequence

1. **Recognition and USB.** Done: the core recognises the card and both apps route discovery, signing and verification through the ordinary calls. Test both apps with synthetic identities and an attached-reader change.
2. **Capture and review.** The ordinary PIN sheet offers the camera scan and typing. Exercise leading zeroes, glare, rotation, nearby dates, multiple candidates, camera denial, large type and VoiceOver. Use fictional crops and confirm no frame or value reaches logs or storage.
3. **Paired phone.** Use the [versioned CEI signing extension](../spec/phone-signer.md#romanian-cei-document-signing) and the announced P-384 certificate. Preserve the existing RSA path for older peers. Verify that mismatches stop before a credential prompt.
4. **HUB and saved identities.** Prove the browser session with a local TLS fixture on both platforms. Add role-specific vault entries and chip data only after holder binding. Verify where each credential lives and how to delete it.
5. **Hardware acceptance.** Check the 2025 CEI separately on Mac USB, iPhone USB, iPhone NFC and Mac with a paired iPhone. Record the device, OS, reader and operation. Expand the enabled features only as each path passes.

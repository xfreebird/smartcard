# Romanian CEI on macOS and iOS

The target is the same set of everyday tasks on both devices. A user can choose Romania, identify their CEI, sign and verify documents, manage saved cards and sign in to HUB MAI. The Mac uses a USB reader or a paired iPhone. The iPhone uses NFC or a USB reader. The [current implementation](18-romanian-cei.md) includes shared country settings, local USB signing and experimental HUB MAI login on both platforms. iPhone also has NFC signing with camera or manual CAN entry. The matrix describes the parity target. Paired iPhone access, saved CEI credentials and chip identity reading are still planned.

## Feature parity

| Task | iOS | macOS | Acceptance |
| --- | --- | --- | --- |
| Country and language | Keep the experimental switch in Settings and show **Țara cărții de identitate** when enabled. | Add the same controls to Settings → General. Move the shared country state out of the iOS-only block in `AppModel`. | The default is MD. Switching clears the active selection and pending approvals. Existing saved records survive. Language and country are independent. |
| Choose a CEI | Offer **NFC** and **Cititor USB**. Keep the user's choice while a reader is attached. | Offer **Cititor USB** and **Telefon**. Use PC/SC for local readers. Show which iPhone will approve a paired operation. | A card with the wrong profile or a different certificate stops before PIN verification. |
| Enter details | Offer a camera scan of the CAN for NFC and a manual alternative. | Skip CAN for USB. For a paired NFC operation, show **Continuă pe iPhone** and let the phone handle the scan and PIN. | USB opens without camera permission. A paired request carries neither CAN nor PIN. |
| Sign a PDF | Use the shared RO signer and retain one NFC presentation for a batch once supported. | Use the same signer for USB and the paired iPhone. Route Finder and drag-and-drop through the same approval. | Both apps write independently verifiable signatures. Keep user stamp choices. Use neutral RO defaults and show the actual timestamp status. |
| Verify | Show integrity, signer, issuer trust and timestamp status per signature. | Use the same validator and results in the app and Finder. | Mixed MD/RO signatures validate independently of the selected country. |
| Sign XML and other files | Extend the shared XAdES pipeline once the receiving format and algorithm are verified. | Use that pipeline for files selected in the app or Finder. | Check with an independent XML verifier and a receiving service before enabling each format. |
| View and save a CEI | Read authorized chip fields and offer an optional protected copy. | Show the same verified fields from the reader or paired phone. | Display Romanian labels such as **CNP** and **Domiciliu** only when supported by the data source. Link the holder to the certificate before saving. |
| Saved credentials | Offer Face ID or device authentication after successful use. | Offer Touch ID or Mac authentication for a local reader. A paired phone manages its own credentials. | Separate identity, signing and authentication records by country and certificate. Deleting a saved PIN removes access through every local method using that record. |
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
4. **Approve.** Stop the camera before showing the role-specific PIN. Collect credentials before NFC presentation. Bind the certificate inside the protected session before VERIFY. A successful scan alone never starts a card operation.
5. **Finish.** Keep the crop and code in memory only for the active request. Clear them on completion, cancellation, backgrounding or method change. A failed scan never spends a PIN attempt.

The existing `IdentityDocumentScan` reads checked TD1 rows. Reuse its bounded Vision processing and cancellation, with a separate CAN recognizer. Keep the existing identity-reading workflow distinct. In a future Mac workflow that actually requires a printed code, use `IdentityCamera` with the same crop and review rules. A USB reader alone needs no scan.

## Implementation and acceptance sequence

1. **Shared settings and USB.** Extend the profile switch to Mac. Route discovery, signing and verification through the shared Swift core. Test both apps with synthetic identities and an attached-reader change.
2. **Capture and review.** The iPhone signing sheet offers scanning, manual entry and review. Exercise leading zeroes, glare, rotation, nearby dates, multiple candidates, camera denial, large type and VoiceOver. Use fictional crops and confirm no frame or value reaches logs or storage.
3. **Paired phone.** Add explicit country, role and ECDSA/SHA-384 capability negotiation to the [phone protocol](../spec/phone-signer.md). Preserve the existing RSA path for older peers. Verify that mismatches stop before a credential prompt.
4. **HUB and saved identities.** Prove the browser session with a local TLS fixture on both platforms. Add role-specific vault entries and chip data only after holder binding. Verify where each credential lives and how to delete it.
5. **Hardware acceptance.** Check the 2025 CEI separately on Mac USB, iPhone USB, iPhone NFC and Mac with a paired iPhone. Record the device, OS, reader and operation. Expand the enabled features only as each path passes.

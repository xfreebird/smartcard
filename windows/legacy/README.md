# eSemnBun for Windows 7 SP1, 8 and 8.1

This build of eSemnBun uses WPF on .NET Framework. It shares the [Windows app](../README.md)'s card drivers, signature formats, verifier, file protection, phone protocol, desktop MCP service, translations and artwork. The [WinUI project](../src/MoldSign.App/MoldSign.App.csproj) still targets Windows 10 build 17763 or later. Its .NET 10 runtime excludes these older desktops. [Microsoft .NET Windows requirements](https://learn.microsoft.com/en-us/dotnet/core/install/windows)

The expanded build has passed native Windows 7 SP1 checks with Framework 4.6.1 and 4.8, plus separate x86/x64 MSI exercises. See [verification status](#verification-status), [installer instructions](Installer/README.md) and [CLI usage](cli.md) for the reader-only command line.

## Desktop requirements

| Windows desktop | Required version and updates | .NET Framework runtime |
| --- | --- | --- |
| Windows 7 | SP1, build 7601. Reader access and PDF preview require KB2533623 or a superseding update providing restricted DLL loading. Windows 7 RTM is excluded. [Microsoft LoadLibraryExW](https://learn.microsoft.com/en-us/windows/win32/api/libloaderapi/nf-libloaderapi-loadlibraryexw) | 4.6.1 minimum, prefer 4.8 |
| Windows 8 (8.0) | Build 9200. No service pack. | 4.6.1, the last version Microsoft lists for Windows 8.0 |
| Windows 8.1 | Build 9600 with Windows 8.1 Update (KB2919355 or superseding updates). No service pack. [Microsoft KB2919355 prerequisite](https://learn.microsoft.com/en-us/dotnet/framework/install/troubleshoot-blocked-installations-and-uninstallations) | 4.6.1 minimum, prefer 4.8 |

Choose **x86** for 32-bit Windows or for 32-bit middleware under WOW64. Choose **x64** for 64-bit Windows with 64-bit middleware. Windows RT, ARM and ARM64 are outside these targets. Reading a card requires a compatible PC/SC driver and the Windows Smart Card service. The app runs as the current user.

Signed distributions use SHA-256 Authenticode and RFC 3161 timestamps. Verification needs a correct clock and trusted publisher and timestamp-authority certificate chains. Offline installations may need administrator-managed root and intermediate certificate updates; embedded certificates alone do not establish trust. This applies to Windows 8 and 8.1 too. [Microsoft signing guidance](https://learn.microsoft.com/en-us/windows/win32/seccrypto/time-stamping-authenticode-signatures), [Certum certificate repository](https://www.certum.eu/en/cert_expertise_root_certificates/)

Check the `Release` DWORD under `HKLM\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full` for **394271 or higher** on these systems. Framework 4.x upgrades are in place. Keep an existing compatible newer version. [Framework 4.6.1 offline installer](https://www.microsoft.com/en-us/download/details.aspx?id=49982), [Microsoft version table](https://learn.microsoft.com/en-us/dotnet/framework/install/versions-and-dependencies) and [system requirements](https://learn.microsoft.com/en-us/dotnet/framework/get-started/system-requirements)

When upgrading Framework, follow its installer's prerequisites. If it reports a missing D3DCompiler update on Windows 7, use [Microsoft's KB4019990 guidance](https://support.microsoft.com/en-us/topic/the-net-framework-4-7-installation-is-blocked-on-windows-7-windows-server-2008-r2-and-windows-server-2012-because-of-a-missing-d3dcompiler-update-0869046a-0972-7824-1bb8-5d89bf99e112). That runtime-upgrade condition does not change this app's Framework 4.6.1 minimum.

These are compatibility targets. Microsoft support has ended for [Windows 7](https://learn.microsoft.com/en-us/lifecycle/products/windows-7), [Windows 8](https://learn.microsoft.com/en-us/lifecycle/products/windows-8), [Windows 8.1](https://learn.microsoft.com/en-us/lifecycle/products/windows-81) and [Framework 4.6.1](https://learn.microsoft.com/en-us/lifecycle/products/microsoft-net-framework).

## First start and devices

On its first start the app asks whether to start when you sign in to Windows and whether to open when a card or token is connected. Both can be changed in **Settings**.

- **A reader connected with the card already in it.** Windows 7's own reader driver (`WUDFUsbccidDriver.dll` 6.1.7600.16385) can report the slot as empty until the card is taken out and put back. No program can correct that. eSemnBun opens and asks you to insert the card again. A card inserted after the reader is found at once.
- **SafeNet tokens.** They need the SafeNet driver. When a token is connected without it, the app says so and links to the download.

## Sign documents

1. Open **Sign** and choose **Card reader** or [**Phone**](#sign-with-a-phone). In reader mode, eSemnBun monitors presence and reads public certificates when it detects a card. Discovery requires no PIN. Select the reader and certificate, then check the holder, issuer, validity dates and full SHA-256 fingerprint. Use refresh to request another read.
2. Drop files into the queue or press **Ctrl+O**. Each local input can be up to 64 MiB. PDFs default to PAdES-T and other files to XAdES-T. Use the file's options to change format, packaging, reason or stamp.
3. Start signing with **Ctrl+Enter** or the signing button. For a reader, check the requester, files, output folder and selected certificate in the separate approval window. Enter the PIN for the role shown or authorize an eligible saved PIN. In phone mode, approve on the phone and enter the card PIN there.
4. Find your copies under **Documents**. The default folder is `%LOCALAPPDATA%\MoldSign\Documents`. The Sign page shows this folder before signing and the exact saved path afterwards. Change it there or under **Settings → General**. Names end in `-semnat.pdf` or `-semnat.xml`, with a number added on collision. Existing files stay intact. Open, Verify and Show in Explorer use the displayed path; a missing file is reported separately from a Windows launch failure.

Before the first approval, the app captures the SHA-256 digest and options for each readable file in order. Unreadable files stay marked as failed. It checks each file again against that digest and signs the checked bytes. A changed file cannot use the earlier approval. An ordinary reader PIN can cover the approved batch. Dedicated IDPrime signature PINs and installed clients require separate approval and manual input for each document. Card and PIN failures stop the batch. With a reader-connected eID, a file or timestamp error can leave that item marked as failed while the next proceeds. Cancellation cannot undo a command already sent or a file already saved.

### Devices and permissions

| Device | Settings → Diagnostics | Manual input |
| --- | --- | --- |
| Moldovan eID, CosmoX ID-A with the known contact ATR | Enabled by default | QSCD PIN, 4–8 ASCII digits |
| Feitian ePass2003, new COS only | Experimental USB | 4–16 printable ASCII characters |
| SafeNet IDPrime 930, 930 Plus and supported 940 profiles | Experimental USB | User or signature PIN for the selected key, 4–16 ASCII digits |
| SafeNet eToken 5110 Java | Experimental USB and SafeNet client | Token password, 4–64 printable ASCII characters |
| ACS CryptoMate64 | Experimental USB and ACS client | User PIN, 4–64 printable ASCII characters |

The app enables native USB profiles by default. You can turn them off in **Settings → Diagnostics** and the app remembers your choice after an update. The two installed clients start disabled and each needs separate permission. Turning off experimental USB clears both client permissions. The last two rows need separately installed OS-compatible PKCS#11 middleware matching the process architecture. Only `eTPKCS11.dll` and `acospkcs11.dll`, respectively, from the process's Windows system directory are accepted. The enabled client receives the PIN. No vendor DLL or driver is bundled. See the [token profiles](../../spec/tokens/token-families.json).

Before PIN submission the service checks the live reader, ATR, exact certificate bytes and applicable key, PIN role or client binding. It checks the reader and protocol on the current connection with [SCardStatusW](https://learn.microsoft.com/en-us/windows/win32/api/winscard/nf-winscard-scardstatusw). It never switches reader or signing method on failure, automatically repeats authentication or retries a PIN. An interrupted PIN command may have consumed an attempt.

### Saved PINs and ten-minute authorization

Saving is optional for eID, ePass2003 and IDPrime **user** PINs. Dedicated signature PINs, installed client credentials, recipient decryption and phone PINs are excluded. A verified card signature confirms the choice. The vault binds each record to the complete certificate and PIN role and encrypts it with [Windows DPAPI for the current account](https://learn.microsoft.com/en-us/windows/win32/api/dpapi/nf-dpapi-cryptprotectdata). In **Settings → Saved PINs**, review or forget a PIN even when the card is absent.

- **Unlock a saved PIN.** With a compatible fingerprint reader and enrollment for the current account, the app requests one foreground [Windows Biometric Framework verification](https://learn.microsoft.com/en-us/windows/win32/api/winbio/nf-winbio-winbioverifywithcallback). Windows manages the fingerprint. This is an app authorization check; DPAPI protects the record through the Windows account rather than a biometric-bound key. This build has no Windows Hello integration.
- **Without a device or enrollment**, explicitly select the account-only option in the approval window to unlock through DPAPI, or enter the PIN manually. Account-only use adds no fingerprint check to the signed-in Windows session. A failed fingerprint match, disabled policy, remote session or service error cannot trigger an account-only fallback.
- **Authorize PIN reuse for this source for 10 minutes** is an independent, optional in-memory choice. It applies to one certificate and role within local signing, one web origin or one MCP client. Reuse leaves the original expiry unchanged. Document approval is still required. Refreshing reader discovery, changing signing source, locking or disconnecting the Windows session, forgetting the PIN or quitting clears the corresponding authorization. A failed or uncertain PIN command invalidates the saved value.

Changing an eID PIN through the current desktop or compatibility CLI revokes its saved PIN, ten-minute authorization and cached local/MCP batch PIN in the same Windows account. A storage failure stops the change before any PIN command. Older copies and changes made through other software do not share that coordination.

### Read an eID portrait and document details

On **Sign → Card reader**, select the connected Moldovan eID and open **Certificate details**. Enter its printed document number, date of birth and **document expiry date**, then press **Read card**. The certificate expiry date is a separate value. Opening the window, choosing a photo or entering text never starts a chip read.

This separate, one-attempt operation uses an exclusive reader connection, verifies the live signing certificate against the selection and checks the chip's document data before display. When the chip's data group 11 (DG11) supplies a holder number, the app cross-checks it against the signing certificate. These consistency checks do not establish trust in the national issuer. The app sends no signing PIN and performs no automatic retry. The portrait and additional fields stay in memory until the window closes, the selected card changes, the card is removed or the Windows session locks. Saved certificates and USB tokens offer certificate details only. The independent CLI `card` command supports the same reader checks; see [CLI usage](cli.md).

Manual entry is available on all three target systems. **Choose photo** opens a local JPEG or PNG as a temporary reference for transcription, up to 16 MiB and 50 megapixels. It does not perform OCR. Microsoft's [Windows OCR engine](https://learn.microsoft.com/en-us/uwp/api/windows.media.ocr.ocrengine?view=winrt-26100) requires Windows 10. Camera capture is not implemented in this build.

### Sign with a phone

Keep eSemnBun open on the phone. Choose the adapter under **Settings → Phone for signing**. The adapter selection lasts for the current app session.

| System | Bluetooth Low Energy connection |
| --- | --- |
| Windows 7 SP1 | Select **Broadcom · WIDCOMM Bluetooth LE** for an ordinary adapter supported by the installed Broadcom Windows 7 BLE profile pack (BTW 6.5.1, `BtwLeApi.dll`). Associate the phone through Broadcom with eSemnBun open. The stack must expose the app's service as a present `BTHENUM` device. Alternatively select **BLED112**, with BGAPI 1.x firmware and a compatible signed virtual COM driver, and enter `COM1` through `COM256`. Neither route has physical hardware validation. |
| Windows 8 and 8.1 | The native [Windows GATT API](https://learn.microsoft.com/en-us/windows/win32/api/bluetoothleapis/nf-bluetoothleapis-bluetoothgattgetservices) requires a Windows association that exposes the phone's eSemnBun BLE service. Pair in Windows first. Classic Bluetooth pairing alone may leave that service invisible. The BLED112 can also be selected explicitly. |

**Ordinary adapter requirements.** Broadcom's vendor API provides the BLE functions missing from the Windows 7 Microsoft stack. Broadcom documents the Windows 7 [BTW 6.5.1 BLE profile pack and `BtwLeApi.dll`](https://community.infineon.com/t5/Smart-Bluetooth/Starting-a-C-BLE-project/td-p/156852) and its use with [BCM20702-based adapters](https://community.infineon.com/t5/Smart-Bluetooth/Interested-in-using-Broadcom-s-Windows-stack-for-Windows-7/td-p/158141). Use the adapter manufacturer's licensed, signed Windows 7 driver and the app architecture matching its BLE DLL. An ordinary Bluetooth 4.x or 5.x radio works through this route only if that particular adapter has a compatible vendor driver and BLE profile pack. No arbitrary 5.x chipset or adapter has been validated. The product label alone cannot establish compatibility. The older WIDCOMM classic SDK is insufficient.

The application loads only the separately installed Broadcom client from its protected installation directory. It installs no stack or driver, replaces no Windows components, and never changes Bluetooth stacks automatically. A missing or incompatible selected client stops that connection; it cannot switch to BLED112 or another signing source. Restart eSemnBun after installing or replacing the vendor stack. Device discovery uses the vendor's existing associations; it does not perform an unpaired advertisement scan. Association grants no signing permission and does not replace eSemnBun pairing. This API ends the application's GATT registrations on stop; Broadcom owns the physical Bluetooth connection. Each asynchronous operation has a bounded wait and is never replayed. The API cannot cancel an accepted driver operation. An unfinished operation's buffer stays in bounded process storage until the driver completes it; a hung driver can exhaust that storage and require an app restart.

BlueSoleil and Toshiba routes are not implemented. The available BlueSoleil GATT guide does not establish the native packing and callback ABI needed for safe x86 interop; a matching SDK is required before adding that route. BLED112 remains an optional route for existing equipment; Silicon Labs has [discontinued it](https://www.silabs.com/documents/public/pcns/2411061577-BLED112-EOL.pdf).

The TP-Link UB500/Realtek adapter used in the Windows 11 test VM is a different chipset. TP-Link lists a [Windows 7 driver for UB500 V1](https://www.tp-link.com/us/support/download/ub500/v1/), but a documented Windows 7 custom-GATT client API was not found in that package. This build does not implement a Realtek route. Its Windows 11 operation is separate from this Windows 7 limitation.

1. Start pairing in eSemnBun. Scan the computer's QR code with the phone and type the six digits shown on the computer **on the phone**. Windows association alone grants no eSemnBun access.
2. In **Sign → Phone**, choose the signing card on the phone and check its announced certificate on the computer. A remembered certificate is display information. Signing requires the same live session and exact certificate.
3. Approve on the phone. The computer prepares the document and sends the digest, certificate fingerprint, document names and any requesting origin over the encrypted link. The document stays on the computer. The PIN stays on the phone. The computer verifies the returned signature before using it. Local queues longer than 50 documents need another approval for each group. An interrupted batch stops without switching to a card reader.

The pairing identity and paired phones are protected with current-user DPAPI. Use **Phone for signing** to forget a pairing. On a compatible phone, the certificate details window can separately request a temporary preview of saved identity details and portrait. It requires phone approval and stays outside the saved card list. See the [phone protocol](../../spec/phone-signer.md) and [shared vectors](../../spec/vectors/phone-signer.json).

### Formats, stamps and connectivity

- **PAdES-T** adds a PDF signature incrementally. Choose the standard, approved, endorsed or custom reason. A visible stamp can cover one page, a list of pages or all pages, with shared or individual positions. Select a language, optional app line, coat of arms, no emblem or a supported SVG, PNG or JPEG. See the [stamp specification](../../spec/pdf/visible-signature.md).
- **Preview and placement** use a separate, time- and memory-limited PDFium process. A placement made in the editor is bound to the PDF's SHA-256 digest. If rendering or geometry checks fail, the editor cannot apply a visible stamp. Turn off the stamp to apply the other options. Signing without preview and offline verification use the managed PDF reader.
- **XAdES-BES, XAdES-T and XAdES-C** support detached and enveloping XML. Keep detached signatures with their original files. Local XML includes the input path in the signed metadata for MoldSign compatibility. XAdES-BES can be created offline.
- **PAdES-T, XAdES-T and XAdES-C** require an RFC 3161 timestamp. eSemnBun verifies the card's RSA signature locally and sends a SHA-256 imprint to `http://tsp.pki.gov.md/moldsign2/`. The document and PIN stay out of that request. XAdES-C also fetches CRL and OCSP data for its references. A required request failure or timestamp imprint mismatch prevents saving that item, even if the card already signed.

## Verify offline

Open or drop PDFs and XML signatures in **Verify**. For detached XAdES, select the original files explicitly. The verifier matches unique basenames and never opens paths or URLs supplied by XML. The XML and all supplied originals share a 64 MiB limit.

Each report shows content integrity, RSA signature, signer certificate details and the path through the embedded MDQSign and mdtrustca certificates. PDF byte ranges must start at byte zero, exclude exactly the signature's own `/Contents` and stay within the file. The final signed revision must reach the end, including any trailing whitespace.

An invalid signature, changed content or mismatched timestamp imprint yields **Invalid**. An intact signature whose pinned path cannot be confirmed yields **Indeterminate**. **Valid** covers these offline checks only. The verifier checks a timestamp's imprint when present. It does **not** verify the timestamp authority's signature or trust path, or establish revocation status from CRLs or OCSP, even for XAdES-C. See [offline validation](../../docs/05-offline-validation.md).

## Documents and file protection

**Documents** separates saved outputs from recent activity. Clearing history leaves signed files in place. Removing an entry from the saved list also leaves the file intact. Deletion requires confirmation and a matching recorded local output.

Open **Documents → Protect files** to choose a local file or start from a document row. Save results to a new file.

- Password encryption writes AES-128, AES-192 or AES-256 `.symmetric.p7m` files. Decryption also reads older DES, Triple DES and RC2 envelopes.
- Recipient encryption writes RSA/AES-128 `.asymmetric.p7m` files. Import a DER certificate or read and export a public encryption certificate from a selected eID. Key encipherment usage is required by default. The card public-key compatibility option must be selected explicitly.
- Recipient decryption requires a matching eID with a supported decipher key and a separate manual PIN. The card's key role and certificate fingerprint are checked again before VERIFY. USB signing clients cannot decrypt files.

**These CBC formats do not authenticate the plaintext.** Some changes and wrong passwords can go undetected. Check decrypted data independently, for example by verifying its signature. [Shared encryption fixtures](../../spec/vectors/encryption/README.md)

## Browser and local applications

**Browser** opens addresses and bookmarks in the default Windows browser. Bookmarking a site grants no signing permission. The connection that lets a site use the card or token starts with the app, as on the other desktops. **Settings → Browser connection** or the notification area turns it off, and that choice is kept. When it is off or could not start, the **Browser** page says so and has a **Start** button. Each signature still needs approval, in a window that comes in front of the browser. **Settings → Stamp → Show stamp when signing on websites** (off at first) asks where the stamp goes on a PDF from a site before the PIN, once per batch.

The connection needs both loopback ports, HTTP on `127.0.0.1:18480` and TLS 1.2 on `localhost.cts.md:18443`. The browser must resolve that name to loopback and trust the HTTPS chain. **Check DNS** tests Windows name resolution. The browser may use different DNS settings. Sites requiring an embedded browser may be incompatible.

The managed HTTPS server requires `TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256` or `TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384`. The browser or local client must provide one of those suites independently of the older Windows TLS implementation. Microsoft's Schannel lists for [Windows 7](https://learn.microsoft.com/en-us/windows/win32/secauthn/tls-cipher-suites-in-windows-7), [8](https://learn.microsoft.com/en-us/windows/win32/secauthn/tls-cipher-suites-in-windows-8) and [8.1](https://learn.microsoft.com/en-us/windows/win32/secauthn/tls-cipher-suites-in-windows-8-1) contain neither suite. Built-in Internet Explorer and clients relying only on that documented Schannel configuration cannot connect. No browser version or live portal flow has been validated for this build.

Default builds omit the bridge HTTPS identity. With the connection stopped, use **Import .p12** for the MoldSign `localhost.p12` only. Keep your personal signing certificate separate. The app checks `MSIGN_TLS_P12`, then `%LOCALAPPDATA%\MoldSign\Legacy\localhost.p12`, then `%LOCALAPPDATA%\MoldSign\localhost.p12`, then `localhost.p12` beside the executable. An explicit environment override blocks import. A missing, expired or invalid selected identity prevents startup of both listeners. Other local workflows remain available.

**Website signing.** The bridge enforces the [origin policy](../../spec/bridge/allowed-origins.properties). `GET /certificates` offers certificates from the chosen signing source. `POST /sign/data` supplies document bytes and receives an absolute polling URL. Selectors must identify exactly one offered certificate by full DER or SHA-256. The vendor SHA-1 identifier alone is insufficient. Review the requesting origin, format, byte count and digest for each signature. A phone request also needs approval on the phone. Signed bytes return to the requester without a local copy. Caller-supplied PINs grant no authority. Explicit SHA-1 XAdES requests are supported for eID and phone. USB signatures and all PAdES signatures use SHA-256.

**Local application file requests.** While the bridge is running, grant a dedicated folder under **Browser connection** to enable `/sign/file` and `/sign/pdf` for local applications. Websites cannot use these path-based routes. The app cannot establish the calling program's identity. Accept only requests you initiated. Each request covers one file and requires separate confirmation to read it and to sign it. The output gets a new name in the granted folder. Stopping the connection ends the grant. This folder permission is separate from MCP.

## Local automation (MCP)

1. Open **Settings → Local automation**. Choose a dedicated local PDF folder, enable MCP and add a named client. The app must be running. Its [MCP server](../../spec/mcp.md) listens only on `http://127.0.0.1:18481/mcp`.
2. Copy the setup for that client and treat its bearer token as a secret. The app keeps a token hash and attempts to clear the unchanged clipboard after one minute. A client can obtain the folder path and verify known PDF filenames without a signing prompt. Verification can disclose signer names and certificate details. Give access only to clients that should see this information.
3. To request signing, supply one visible PDF basename or a batch of 2–10 PDFs totaling at most 32 MiB. Subfolders, links and caller-selected output paths are excluded. Supply `expected_sha256` for each file when matching an attachment. The client can propose a stamp. Review every PDF in eSemnBun and confirm or remove proposed stamps. This workflow requires working PDFium preview.
4. Approve the review and complete signing with the selected reader or phone. The client cannot choose the signer, supply a PIN or grant approval. Each PAdES-T output gets a unique name in the folder. Check job status and existing outputs before requesting a replacement.

Revoke a client individually or disable the listener in **Local automation**. Replacing or forgetting the folder disables MCP and revokes all client grants. Existing files remain in place.

## Windows integration and local data

**Settings → General** includes Romanian, English and Russian, system/light/dark themes, an output folder and XML defaults. Stamp defaults have their own settings page.

- **Sign-in startup** can open the app window or leave it in the notification area. **Open app when a card is inserted** separately registers a per-user helper at sign-in. The helper watches PC/SC presence only. After the window opens, normal reader discovery can read public certificates.
- With the tray icon available, closing the window hides it. The tray menu opens the main pages, controls the browser connection and opens MCP settings. **Quit** exits the app and stops the monitor for this session. Disable the sign-in options to prevent future starts.
- **Windows Explorer commands** adds per-user **Sign** and **Verify** actions to the file context menu. They open the relevant workflow for review. The taskbar Jump List provides fixed shortcuts to Sign, Verify, Documents, Browser and Settings where Windows policy permits. The app adds no document history to that list.

Preferences, history, saved eID public certificates, phone pairings and optional PIN records use current-user data protection under `%LOCALAPPDATA%\MoldSign\Legacy`. History contains paths and outcomes. A successful local eID signature saves the public certificate for later viewing. A saved certificate cannot authorize signing. Bookmarks are stored separately as JSON. Diagnostic logs exclude document contents, holder names and PINs.

## Command line

The [legacy CLI](cli.md) runs independently in its own `cli` directory. Keep it separate from the desktop executable because the two filenames differ only by case. From the installed application directory, these examples inspect capabilities, list readers, read an eID signing certificate and verify an existing PDF.

```bat
cli\esemnbun.exe capabilities --json
cli\esemnbun.exe readers
cli\esemnbun.exe cert --reader "Reader name"
cli\esemnbun.exe verify --json "signed.pdf"
```

Use `sign` for PDF and `xades` for XML. For USB signing, use `--experimental-tokens`, one explicit family flag, the exact `--reader` name and the full `--signing-certificate` SHA-256 returned by `cert`. The installed clients require explicit authorization even for certificate discovery. Use the hidden prompt or redirected `--pin-stdin`. Only eID accepts `MSIGN_PIN`. Never put a PIN on the command line. Phone, saved PINs, MCP and the browser connection are desktop features.

## Build and offline checks

Run from `windows/` on a supported build host. [global.json](../global.json) selects .NET SDK 10. NuGet restores Framework reference assemblies. The Windows desktop executable targets `net461`. These projects are outside the WinUI installer and release jobs.

For PDF preview, first run `python3 legacy/fetch-pdfium.py`. This optional download verifies the pinned x86 and x64 archives and DLLs, then stages the libraries and notices under `.local/pdfium/`. The build and app never download a renderer. Keep `native/pdfium.dll`, `licenses/`, `eSemnBun.exe.config` and the managed dependencies with the executable in the matching `legacy/App/bin/<arch>/Release/net461/` directory.

```sh
dotnet build legacy/App -c Release -p:Platform=x86
dotnet build legacy/App -c Release -p:Platform=x64
dotnet build legacy/Cli -c Release -f net461 -p:Platform=x86
dotnet build legacy/Cli -c Release -f net461 -p:Platform=x64
dotnet test legacy/Tests -c Release
dotnet test MoldSign.Portable.slnf
dotnet build legacy/FrameworkSmoke -c Release -p:Platform=x86
dotnet build legacy/FrameworkSmoke -c Release -p:Platform=x64
```

On macOS use `TMPDIR="$(realpath "$TMPDIR")/" dotnet test MoldSign.Portable.slnf` to avoid a symlinked temporary directory.

The .NET 10 tests use simulated cards, synthetic certificates, local PKI responses and private loopback ports. They cover selection and swaps, batch consent, the [PDF corpus](../../spec/pdf/corpus/manifest.json), stamps, XML, validation, protection, bridge requests, phone sessions and MCP. The CLR 4 executable `MoldSign.Legacy.FrameworkSmoke.exe` includes checks for card vectors, protected PIN storage, a simulated phone, local MCP, file protection, a fake Java token client, a simulated timestamp and PDF tamper rejection. Pass `--out synthetic.pdf` with a new path to keep the result. Its separate `--preview` check renders the two-page object-stream fixture through the bounded native worker and verifies its page count and geometry.

### Compile inside an isolated Windows 7 SP1 guest

Stage both PDFium architectures first. On the build host use Python 3.9 or later and a fresh output directory.

```sh
python3 legacy/fetch-pdfium.py
python3 legacy/prepare-guest.py ../.local/legacy-build
```

Mount the resulting directory as a private read-only data disc. Keep USB and networking disconnected. The [desktop Roslyn compiler](https://www.nuget.org/packages/Microsoft.Net.Compilers.Toolset/5.6.0) uses [Framework 4.8](https://dotnet.microsoft.com/en-us/download/dotnet-framework/net48) in this build guest. Run `check.cmd x64` or `check.cmd x86` from the disc. Each invocation compiles the core, app, smoke program and CLI sequentially in a fresh temporary folder, disables compiler parallelism and runs the smoke, native rendering and CLI startup checks.

For an interactive check run `MoldSign.Legacy.FrameworkSmoke.exe --desktop` in the output directory. In **Settings → Diagnostics** check that experimental USB is on, then enable the SafeNet client. Return to **Sign**, select the fixture signer, sign the preloaded PDF using only the displayed test word and close the window after saving. The harness checks the unchanged original, detached signature and tamper rejection. Only the smoke executable contains this fixture.

## Verification status

### Signed-file and identity follow-up (0.2.23)

All 692 compatibility tests, 285 shared PDF/identity tests and six installer tests passed on the host. The reported signed PDF passed independent OpenSSL integrity/signature checks and the rebuilt host verifier, including the pinned certificate path and timestamp imprint. Changed content and an appended byte were rejected. The old Windows 7 verifier hit its processing limit while scanning the binary data; the signature itself was intact. The revised scanner keeps the same resource limits. When a limit interrupts verification, the desktop **Verify** page reports an incomplete check. The CLI still reports `invalid` and exits with code 2.

The manual reader-details window, optional photo reference, exact output paths and CLI identity binding compile for net461 on both architectures. In the Windows 7 SP1 / Framework 4.8 guest, the x64 source build displayed the exact signed file as valid with complete metadata, and its folder action opened Explorer with that file selected. One explicitly requested physical read, using the supplied printed document fields, displayed the portrait and available document details on its first attempt. No signing PIN was used.

The core, WPF app, CLI and smoke harness compiled from source inside Windows 7 SP1 with Framework 4.8 for x86 and x64. Both architectures passed the full synthetic signing/protection/DPAPI/phone/MCP smoke and verified the exact reported PDF, including content integrity, RSA, pinned path and timestamp imprint. The x64 preview check passed; x86 reproduced the existing worker startup failure. That issue remains open. This revision has not been rerun on the Framework 4.6.1 snapshot; the preceding revision's minimum-runtime results remain listed below.

Built and checked both private unsigned 0.2.23 MSIs in Windows 7 from those native app and CLI binaries. Packaging reused the previously validated native x64 removal helper after a byte-for-byte comparison of its unchanged source. Both MSI databases passed architecture, identity, embedded-cabinet and file-table checks, and their transferred SHA-256 digests matched. The actual x64 0.2.22-to-0.2.23 upgrade returned success; installed app/core/CLI hashes matched the guest outputs, and the installed CLI verified the reported PDF as valid. The installed desktop also showed the valid result and full path, and its folder button opened Explorer with the exact file selected. The local combined ZIP includes both packages and their requirements. Native Windows 8/8.1, a 32-bit OS and the remaining hardware acceptance gaps are unchanged.

### Broadcom adapter revision (0.2.22)

All **613 compatibility tests** passed with no failures or skips on the .NET 10 host, including the new vendor ABI, service filtering, notification limits, rejected writes, cancellation, late callbacks and explicit-selection checks. A focused run passed all 35 radio tests. The core, WPF app, CLI and smoke harness also compiled from source inside Windows 7 SP1 with Framework 4.8, separately for x86 and x64. Both native architectures passed the expanded signing/protection/DPAPI/phone/MCP smoke, Broadcom ABI checks and the missing-vendor-client stop check. Both CLI binaries reported 0.2.22.0.

The actual WPF settings showed no adapter selected by default on Windows 7, the native Windows 8 option disabled, and an explicitly selected Broadcom option with its prerequisites. Starting pairing without the profile pack displayed **Adapter unavailable**; it did not pair or fall back. These checks used an isolated test account without a radio, reader, token, phone or network.

The first x86 PDF preview after the source build failed with the existing generic preview error. An explicit repeat of the same executable rendered successfully. A private synthetic probe then passed both the same guarded worker boundary and direct rendering, near 2.1 and 1.6 seconds. After a VM reboot the worker probe passed in 2.7 seconds. The original failure stage remains unconfirmed. No renderer policy or automatic retry was added in this revision; the finite 45-second deadline is unchanged. This remains a known verification limitation.

The exact native binaries also passed the full signing/protection/DPAPI/phone/MCP smoke, Broadcom ABI, missing-client stop and CLI checks on Framework 4.6.1, Release 394271, for both architectures. The first x86 preview passed there. The first x64 preview failed; a guarded probe reproduced a worker exit code of 1 before image output, after roughly 0.3 seconds, ruling out the deadline for that occurrence. A private exception-observation wrapper then rendered successfully without recording a managed exception, and an explicit repeat of the ordinary preview passed. The direct worker exit remains unexplained. All four exported synthetic PDFs passed independent qpdf/pypdf structure, OpenSSL CMS signature, tamper, timestamp-signature and SHA-256 imprint checks.

Both unsigned 0.2.22 MSIs were built in Windows 7 and passed upgrade from the actual earlier 0.2.21 packages, repair, newer-version downgrade rejection, installed CLI startup and removal with synthetic data and unrelated registration retention. The modern Windows product/version is unchanged. The VM is shut down with separate Framework 4.8 packaging and 4.6.1 test snapshots. Hardware acceptance, including the actual installed Broadcom profile pack, remains open.

### Expanded build (0.2.21)

All 596 expanded compatibility tests passed on the .NET 10 host. The 1,146 shared Windows tests passed across the full run and a targeted rerun of nine path-sensitive tests with a resolved macOS temporary directory. The net461 Core, WPF app, CLI and smoke harness compiled with no warnings. Source compilation inside Windows 7 Enterprise SP1 x64 with Framework 4.8 also completed for x86 and x64. The final desktop rebuild reused byte-identical, previously verified native Core and CLI inputs.

Both architectures passed native card vectors, DPAPI PIN storage and ACLs, encrypted phone protocol and signature binding, local MCP, file protection and synthetic PDF signing. Additional native probes passed TLS 1.2 with exact synthetic leaf pinning, denied origins, CLI verification and tamper rejection, and WIC PNG/JPEG normalization. Fingerprint availability reported **NoDevice**; no verification or enrollment was attempted. Independent qpdf/pypdf and OpenSSL checks accepted both synthetic PDFs and timestamps and rejected altered content.

The initial expanded x86 preview check failed with a generic error; the same executable rendered on a separate warm run. The original failure stage remains unconfirmed. The final desktop code keeps a finite 45-second worker deadline without an automatic restart. Both rebuilt architectures passed native worker and preview checks, with responses near 1.5 and 2 seconds. Native UI testing also found a monitor startup taking 4.2 seconds beyond its original three-second wait. The final bounded wait is 15 seconds, with stop-on-failure and no automatic relaunch. The ordinary startup, running, stop and restoration paths passed for both architectures.

Native MSI exercises passed first install, repair, upgrade preserving data and registrations, downgrade rejection and removal for x86 and x64. Uninstall removed only the owned startup, monitor and Explorer entries, leaving a synthetic user-data marker and an unrelated Run entry intact. Windows Installer emitted its expected ICE91 advisory for the deliberately per-user directories; the launch condition rejects an ALLUSERS installation. Final local packages contain the guest-built app and CLI, matching net461 dependencies, pinned PDFium, license notices and the authorized existing vendor HTTPS runtime identity. They are unsigned and remain private; no publishing occurred.

The same final executables passed the full expanded smoke, renderer, CLI, WIC, synthetic TLS and monitor checks on Framework 4.6.1, Release 394271, for both x86 under WOW64 and x64. The final x86 MSI also installed for the current account on this minimum runtime; its CLI ran and the production desktop opened with no readers. Both exported minimum-runtime PDFs passed independent structure, CMS signature, timestamp/imprint and tamper checks. Test TLS clients and the launched app used an explicit synthetic identity override. No physical card, user PIN or biometric verification was used.

Native captures cover the five main pages, phone setup, saved PINs, general settings, MCP, taskbar tasks, tray menu and the installed minimum-runtime desktop. A separate display-only consent preview shows optional PIN saving and ten-minute authorization with a marked fictional eID; input and submission were disabled. The earlier gallery retains the synthetic signing, stamp editor, file protection and dark-theme journey. The test VM is shut down with separate minimum-runtime and final build snapshots preserved.

Windows 8, Windows 8.1 and a 32-bit Windows installation have not been tested natively. There is no physical hardware validation for these builds. Reader and card combinations, installed vendor clients, fingerprint sensors, BLE associations, Broadcom adapters/profile packs, BLED112 adapters and actual phone links remain unverified. Live PKI services and portal acceptance also remain unverified.

### Earlier Windows 7 signing and preview build

The [WIN-17 record](../../PLAN.md) documents earlier native checks on Windows 7 Enterprise SP1 x64, build 7601. The preceding signing interface and smoke tests ran with Framework 4.6.1 (Release 394271) and 4.8 (Release 528049). Both x86 under WOW64 and x64 ran on that guest. WinSCard returned an empty reader list without attached hardware. Independent checks accepted the synthetic signed PDFs and rejected altered content.

The WPF interface ran on Windows 7 SP1 with Framework 4.8. The synthetic desktop flow completed token selection, actual two-page PDF rendering, stamp placement, separate consent, manual test input, saving and offline verification. The fictional issuer remained untrusted as expected. The exported stamped PDF passed qpdf through pikepdf and pypdf checks. OpenSSL verified its detached signature, simulated timestamp signature and SHA-256 imprint, and rejected changed content. Native captures cover the main pages, editor, consent, certificate details, file protection, settings and the English dark theme.

For that earlier build, 254 compatibility tests and 1,146 shared Windows core tests passed on the host, with no failures or skips. All four Framework App and smoke builds for x86 and x64 completed with zero warnings and errors.

That source also compiled inside Windows 7 SP1 using Framework 4.8 and desktop Roslyn, separately for x86 and x64. Both native smoke and PDF rendering checks passed. The exported PDFs passed independent structure, signature, simulated timestamp and tamper checks. Those same guest-built binaries then passed both checks on Framework 4.6.1, Release 394271. The production x86 application also opened, enumerated no readers and rendered the synthetic PDF in its stamp editor on that minimum runtime. Both architectures were tested on a 64-bit Windows installation, with x86 running under WOW64.

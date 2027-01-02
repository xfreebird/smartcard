# `esemnbun` CLI contract

The macOS, Linux and Windows command is **`esemnbun`**. Card operations use a locally attached PC/SC reader. The CLI never uses a paired phone, NFC, the desktop app’s saved PIN or its saved card details. Signing does not read the portrait. Verification and password-based file protection work without hardware.

For agent requests use [the desktop MCP server](mcp.md). The desktop app owns that listener and the approval window. There is no MCP command in the CLI.

An agent that can run commands may use this CLI through the skill in
[`distribution/agents/skills/esemnbun-cli`](../distribution/agents/skills/esemnbun-cli/SKILL.md). Its helper asks for the PIN in a
window of its own, so the agent never receives it.

| OS | Implementation | Build |
|---|---|---|
| macOS | Swift: `swift/MoldSignKit/Sources/moldsign` (SwiftPM product `esemnbun`, also the Xcode target `esemnbun-cli`) | `swift build -c release --product esemnbun` or Xcode |
| Linux | Swift: the same sources (product `esemnbun`), built with the Swift toolchain for Linux | `swift build -c release --static-swift-stdlib` |
| Windows | .NET: `windows/src/MoldSign.Cli` over `MoldSign.Core` (Native AOT) | `dotnet publish -r win-x64 -p:PublishAot=true` |

## Commands

```
esemnbun capabilities [--json]                    Discover supported commands and formats without card/PIN access
esemnbun readers                                   List PC/SC readers and card presence
esemnbun cert [--out <file.der>]                   Read the signing certificate (no PIN); print holder, issuer, validity, SHA-1 and SHA-256
esemnbun cert --epass2003 --reader NAME
esemnbun cert --safenet --reader NAME
esemnbun cert --experimental-tokens --safenet-client --reader NAME
esemnbun cert --experimental-tokens --cryptomate-client --reader NAME
         [--signing-certificate SHA256] [--out NEW.der]
esemnbun card (--can-prompt | --can-stdin) [--photo-out NEW_FILE] [--handwriting-out NEW_FILE]
esemnbun card [--mrz-stdin] [--photo-out NEW_FILE] Read private chip details and optionally export the portrait
esemnbun pin status                                Attempts left on the card's PIN and unblocking code (no PIN is sent, no attempt is spent)
esemnbun pin change                                Change the card's PIN; see "PIN change"
esemnbun sign <in.pdf> [<out.pdf>]                 PAdES-T (default output: <name>-semnat.pdf next to the input, never overwrite)
         [--reason standard|approved|endorsed|<text>]            the signature reason
         [--stamp <pages|all|last>] [--stamp-at x,y[,width]]     visible stamp; pages like 1,3,5-7
         [--stamp-at-page page,x,y[,width]]                     repeat for selected pages
         [--signing-certificate SHA256]
         [--stamp-emblem coat-of-arms|none|<image>] [--stamp-language ro|en|ru] [--stamp-no-app-name]
esemnbun probe [--out <file>]                      Read-only report about the device in the reader (spec/diagnostics.md §2); no PIN
esemnbun xades <XAdES-BES|XAdES-T|XAdES-C> <in> <out.xml> [--enveloping] [--digest SHA-1|SHA-256]
                                                   [--signing-certificate SHA256]
                                                   XAdES signature (detached, SHA-256 by default; SHA-1 only where a
                                                   relying party asks for it, like the portal's Xml/Text contents)
esemnbun verify [--json] <file.pdf|sig.xml> [<docs_dir>]    Offline validation report
esemnbun server [<port> [<https_port>]]            Browser bridge on macOS/Linux only (HTTP 18480, HTTPS 18443)
esemnbun server --unattended [<port> [<https_port>]] [--silent]
                                                   Linux only, local clients with systemd credentials
esemnbun sign-hex <digestinfo_hex>                 Developer: raw card signature over a DigestInfo
esemnbun cms-for-hash <sha256_hex>                 Developer: detached CMS for an external content digest

esemnbun version                                  Report version or build information
esemnbun help                                     Show available commands

Legacy form (kept for scripts): esemnbun <in.pdf> <out.pdf>   ==  esemnbun sign <in.pdf> <out.pdf>
```

## Global options and private input

| Option | Effect |
| --- | --- |
| `--reader NAME` | Choose a local reader. Use `readers` for the names. |
| `--pin-stdin` | Read the PIN from the first line of stdin. For `pin change`, read the new PIN from the second line. |
| `--verbose`, `--debug`, `-v` | Report the command, transport, available progress steps and exit status to stderr. No raw protocol traces are printed. |
| `--silent`, `--quiet`, `-q` | Suppress progress and interactive prompts. Preserve requested output, errors, safety warnings and exit codes. |
| `--diagnostic-log FILE` | Append the structured [diagnostic report](diagnostics.md) without names, PINs, file paths or raw command payloads. |
| `--experimental-tokens` | Enable additional token-family recognition. `MSIGN_EXPERIMENTAL_TOKENS=1` also enables recognition. The flag remains accepted for native ePass2003 and IDPrime but is not required for them. Installed-client selectors still require the explicit flag. |
| `--epass2003` | Select the supported native [STISC ePass2003 profile](../docs/epass2003.md) on a named reader. Use with `cert`, `sign`, `xades`, `sign-hex` or `cms-for-hash`; no experimental flag is required. |
| `--safenet` | Select a supported native [IDPrime](../docs/safenet.md) USB profile for certificate discovery or signing; no experimental flag is required. |
| `--safenet-client` | Select the installed SafeNet Authentication Client for the original 5110 Java profile. Requires explicit `--experimental-tokens` even for certificate discovery. |
| `--cryptomate-client` | Select a compatible installed [ACS client](../docs/cryptomate64.md) for CryptoMate64 v2 only. Requires explicit `--experimental-tokens` even for certificate discovery. |

Use at most one output mode, including aliases. In silent mode, redirect input using `--pin-stdin`, `--mrz-stdin`, `--can-stdin` or `--password-stdin`. A terminal is rejected for these inputs in silent mode. An existing `MSIGN_PIN` can also supply an eID PIN. No interactive prompt is attempted when input is missing. Results may still be private, especially the output of `card` and `cert`.

<a id="experimental-feitian-epass2003"></a>

### Feitian ePass2003

Use `readers` to find the exact reader name. Supported native profiles are available independently of the experimental flag. For ePass2003, `cert` lists all eligible signing certificates on the token without a PIN. It rejects `--pin-stdin`. Check the holder, validity and SHA-256 fingerprint locally before signing.

```sh
esemnbun cert --epass2003 --reader "<reader name>"
esemnbun cert --epass2003 --reader "<reader name>" \
  --signing-certificate "<64 hexadecimal digits from cert>" --out selected.der
esemnbun sign input.pdf signed.pdf --epass2003 --reader "<reader name>" \
  --signing-certificate "<64 hexadecimal digits from cert>"
```

Add `--signing-certificate SHA256` to `cert` to display one certificate. The fingerprint must match exactly one eligible certificate, ignoring hexadecimal letter case. With `--out`, the CLI saves that certificate in DER format to a new file. Export without a fingerprint works only when the token has one eligible certificate.

For **each** token signing command, supply the token selector, exact reader and full certificate fingerprint shown with `sign`. The reader and certificate must match before login. Use the hidden prompt or redirect the token PIN through `--pin-stdin`. Silent mode requires redirected input. The CLI ignores `MSIGN_PIN` for this token and never reads the desktop saved-PIN vault. A failed login may cost a PIN attempt. Stop if the result is uncertain.

The same options apply to `xades`, `sign-hex` and `cms-for-hash`. The ePass2003 variant of `sign-hex` accepts a complete DER DigestInfo for SHA-256 or SHA-1. Bare hashes, arbitrary RSA blocks and unknown digest encodings fail before login. For `cms-for-hash` supply the 32-byte SHA-256 content digest as 64 hexadecimal digits. Use explicit `sign` for PDF files. The legacy two-path form is for the eID.

<a id="experimental-safenet-etoken"></a>

### Native SafeNet eToken

Choose exactly one USB token selector and specify the exact reader. For compatible Fusion Type A, Type C and 5110 series IDPrime devices, use the native driver.

```sh
esemnbun readers
esemnbun cert --safenet --reader "<reader name>"
esemnbun sign input.pdf signed.pdf --safenet --reader "<reader name>" \
  --signing-certificate "<64 hexadecimal digits from cert>"
```

For an original Java 5110 with the [installed desktop client](../docs/safenet.md#optional-installed-client), substitute `--safenet-client` and add `--experimental-tokens` to both commands. The CLI never switches providers automatically. The environment opt-in alone cannot load an installed client. Its certificate reads and signatures require the explicit experimental flag; native IDPrime discovery and signing do not.

The same certificate listing, exact fingerprint, export, hidden prompt and redirected input rules apply as for ePass2003. Do not pass a PIN to `cert`. Before signing, check whether the selected certificate needs the user PIN or a dedicated signature PIN. Native IDPrime accepts 4–16 ASCII digits. The installed client takes the user PIN (Token Password) with 4–64 printable ASCII characters. Follow the issuer's policy. A wrong entry may consume a retry.

Both SafeNet paths support `sign`, `xades`, `sign-hex` and `cms-for-hash` with SHA-256 only. Supply a canonical SHA-256 DigestInfo to `sign-hex` and a 32-byte SHA-256 content digest to `cms-for-hash`. An unrecognized profile, a certificate outside the existing issuer policy or an ambiguous identity stops the operation.

### Experimental ACS CryptoMate64

The desktop CLIs can use an installed ACS PKCS#11 client for [CryptoMate64](../docs/cryptomate64.md) on compatible systems. Run `readers --experimental-tokens` first. Select the exact reader and use the SHA-256 fingerprint from the certificate listing.

```sh
esemnbun cert --experimental-tokens --cryptomate-client --reader "<reader name>"
esemnbun sign input.pdf signed.pdf --experimental-tokens --cryptomate-client --reader "<reader name>" \
  --signing-certificate "<SHA-256 fingerprint>"
```

Use a single selector and the explicit opt-in for each invocation. The environment switch alone cannot load a client. Listing certificates needs no PIN. Use the fingerprint to choose a certificate for export when several are present. For `sign`, `xades`, `sign-hex` and `cms-for-hash`, only SHA-256 is supported. Each signature requires a fresh user PIN via the hidden prompt or redirected `--pin-stdin`. The app accepts 4–64 printable ASCII characters subject to the token's own bounds. Never use an eID PIN or try an alternative PIN after an uncertain result.

### Browser bridge on macOS and Linux

Run `esemnbun server` with a connected reader. It works with or without an interactive terminal.
Only one listener can use a given pair of ports. Use Ctrl+C to stop a foreground instance.

For a new signature the browser server uses a PIN sent by the portal first, then `MSIGN_PIN`.
If both are missing, macOS can show a password dialog. Linux and silent mode (`--silent`,
`--quiet`, `-q`) decline the request when neither PIN is available. The server does not read
`--pin-stdin` or require a separate confirmation. Portals may retain a successful batch for
five minutes on the same origin and card.

**Setting `MSIGN_PIN` lets matching requests sign automatically.** A local program can claim a
website origin. Use the app for a consent dialog or the Linux service below for per-client access.

The browser command exposes certificate listing and document bytes through `/sign/data`.
Native desktop access and filesystem routes are disabled. Use `esemnbun verify` for local
verification. See [website and Host checks](../docs/04-server-replica.md#request-origin-and-cors).

### Unattended service on Linux

Use [the Linux setup instructions](../linux/README.md#unattended-signing-for-local-clients) to
configure a signing certificate, PIN and authorized client token hashes. This separate mode signs
automatically for an authorized client with the configured card. Every operation, including a
result poll, requires a client token. The service rejects browsers, file paths and PINs supplied
by callers. After a failed card preparation or PIN check, investigate before restarting manually.

### Identity details

For a **Romanian CEI** use `card --can-prompt` to enter the six printed digits without echo, or `card --can-stdin` to supply one line. Both preserve leading zeros. The command displays the chip identity fields. Use `--photo-out` and `--handwriting-out` with distinct new files for the original images. The reader must expose the travel application. The CLI checks chip integrity and the selected signing certificate before export. It never requests a signing PIN for this operation. An unavailable requested image fails the command.

```sh
esemnbun card --can-prompt --photo-out portrait.bin --handwriting-out handwriting.bin
esemnbun cert --out signer.der
esemnbun xades XAdES-BES contract.txt contract.xml
```

The current macOS, Linux and Windows CLIs select the card profile from the reader for `cert` and `xades`. A Romanian CEI uses its signing PIN and plain XAdES-BES with automatic ECDSA/SHA-384. Omit digest overrides. XAdES-T and XAdES-C are unavailable for CEI.

For **Moldova**, `card` asks for the document number, date of birth and **document** expiry using hidden input. With `--mrz-stdin` supply those three values on separate lines in that order. Each date uses `DD MM YYYY` with spaces. Use the dates printed on the card. The signing certificate can expire earlier. No PIN is required. Neither the document number nor the dates belong on the command line.

`--photo-out NEW_FILE` creates a new file with the original chip image bytes. It does not convert the image based on the extension. Keep the output and terminal history private. Use `cert` instead when you only need the public signing certificate or its fingerprints.

### Signing options

For `sign` and `xades`, `--signing-certificate SHA256` requires the exact signing certificate identified by the 64 hexadecimal digits reported by `cert`. Check it before providing a PIN. Use a fresh output path for each document.

For a two-page PDF with different page layouts, give each page an appropriate placement while keeping a single signature.

```sh
esemnbun sign input.pdf signed.pdf --reason approved --stamp 1,2 \
  --stamp-at 0.08,0.60,0.34 --stamp-at-page 2,0.52,0.10,0.30 \
  --stamp-emblem emblem.png --stamp-language en
```

| Option | Meaning |
|---|---|
| `--reason standard\|approved\|endorsed\|<text>` | `/Reason` of the signature and the stamp's reason line. `standard` is `MoldSign Signature` (what the vendor writes); `approved` and `endorsed` are `Aprobat` / `Avizat` in the stamp's language; any other text of at most 80 characters is used as written. |
| `--stamp <pages>` | A visible stamp on these pages: `all`, `last`, or a list like `1,3,5-7`. Without it the signature is invisible. |
| `--stamp-at x,y[,width]` | The stamp's top-left corner and its width as fractions of the page between 0 and 1, measured from the page's top left as a viewer shows it (`0.5,0.1,0.3`: starts at half the width, a tenth down, 30 % of the page wide). The height follows from the stamp's shape (240 : 96). Every field is a number; a stamp that does not fit on the page is refused. Without the option: `0.06,0.72` and width `0.40`, the lower left of an upright page; on a page where that would pass the bottom edge (a 16:9 slide) the stamp is moved up until it fits. |
| `--stamp-at-page page,x,y[,width]` | Override one selected page using its one-based number. Repeat once per page that needs a different placement. The height adapts to the displayed page size and rotation. |
| `--stamp-emblem coat-of-arms\|none\|<image>` | The picture at the right of the stamp. Use a simple SVG, PNG or JPEG. Default: the coat of arms of Moldova, a line drawing in one ink. An SVG file keeps its colours and must use plain shapes, paths and solid fills (`spec/pdf/visible-signature.md`). |
| `--stamp-language ro\|en\|ru` | Language of the stamp's fixed words. Default: the system's. |
| `--stamp-no-app-name` | Leaves out the "Semnat cu eSemnBun" line. |

A PDF protected with a password or restrictions is refused (the vendor suite refuses it too); so is a file whose
structure cannot be read. Both are exit 1 with a sentence that says which.

## Capability discovery and structured output

`capabilities` is read-only and does not enumerate readers, open a card, access saved credentials,
read stdin, inspect `MSIGN_PIN`, or contact a network service. It reports support in the executable,
not connected hardware, entitlement readiness, certificate availability, or a guarantee that a
future operation succeeds. A single output mode is also accepted. Other options
or positional arguments are rejected.

`capabilities --json` writes exactly one compact UTF-8 JSON object followed by a newline to stdout.
Success exits 0. Verbose mode writes diagnostic metadata to stderr. Schema version 1 has this envelope and data shape:

```json
{
  "schemaVersion": 1,
  "ok": true,
  "data": {
    "product": "eSemnBun",
    "interface": "cli",
    "platform": "windows",
    "commands": ["capabilities", "help", "version", "readers", "cert", "card", "pin", "sign", "xades", "verify", "sign-hex", "cms-for-hash", "encrypt", "decrypt", "encryption-certs", "remove-file", "probe"],
    "signingMethods": ["card-reader"],
    "cardDetails": {"requiresPIN": false, "photoExport": true},
    "structuredOutputCommands": ["capabilities", "verify"],
    "documentSigning": {"available": true, "formats": ["PAdES-T", "XAdES-BES", "XAdES-T", "XAdES-C"]},
    "verification": {"available": true, "formats": ["PDF", "XAdES"], "requiresCard": false, "json": true},
    "mcpServerAvailable": false,
    "desktopApprovalBrokerAvailable": false
  }
}
```

`platform` is `macos`, `linux` or `windows`, identifying the implementation. Swift on macOS and Linux additionally advertises `server` for the MoldSign browser bridge. All three support structured output for `capabilities` and `verify`. A CLI capability of `mcpServerAvailable:false` describes this executable only. Desktop MCP availability is independent.

An exact `--json` flag on another command is rejected before card/PIN access. The result is an `UNSUPPORTED` error envelope on stdout, a diagnostic on stderr and exit 1. Conflicting output modes or malformed discovery arguments use `INVALID_ARGUMENT`.

### Structured offline verification

`verify --json <file.pdf|signature.xml> [documents_directory]` reads one explicit regular PDF/XML
file. Symlink and special-file inputs are rejected; detached references are confined beneath the
explicit documents directory (or the current working directory if omitted). Neither reader/card
access nor PIN/environment lookup is needed. This operation is offline and does not check current
certificate revocation status.

A successful verification execution emits one object:

```json
{"schemaVersion":1,"ok":true,"data":{"status":"incomplete","mode":"offline","revocationChecked":false,"signatureCount":1,"signatures":[{"index":1,"kind":"XAdES","level":"XAdES-BES","contentIntact":false,"signatureValid":true,"chainTrusted":false,"missingDocumentCount":1}]}}
```

`ok:true` means verification executed, not that the signature is valid. Status values are:

| Status | Meaning | Exit |
| --- | --- | --- |
| `valid` | Integrity, cryptographic signature and embedded chain checks pass | 0 |
| `unconfirmed` | Integrity and signature pass but trust is unconfirmed. Swift also uses this for legacy XAdES with `usesLegacySHA1: true` even if `chainTrusted` is true. | 0 |
| `incomplete` | Original document references are unavailable, without another established signature failure | 2 |
| `invalid` | Cryptographic signature fails or supplied content does not match | 2 |
| `no_recognized_signature` | No supported signature was recognized; this does not distinguish every unsupported representation from unsigned input | 2 |

The existing vendor-oriented XML validator does not implement general XML canonicalization for
every equivalent representation; unsupported spellings may fail verification. This interface
does not expand the underlying validator's standards coverage.

Signature data contains only index, kind, level, integrity/signature/chain booleans and missing
reference count. It omits document paths/names, signer identity, certificate contents and PINs.
Missing originals alone do not establish modification. An independent cryptographic failure takes
priority over incomplete status. Revocation is always reported as unchecked.

Input/usage failures emit `ok:false`, `schemaVersion:1` and `error:{code,retryable:false,message}`;
fixed error codes are `INVALID_ARGUMENT`, `UNSUPPORTED` or `INPUT_UNREADABLE`, with exit 1.
Diagnostics go to stderr. The verifier does not return raw filesystem errors or supplied paths.
Use `--json` once with at most one output mode. Reader and PIN options are rejected for JSON verification.

## PIN

The eID uses `--pin-stdin`, then `MSIGN_PIN`, then an interactive prompt **without echo**. USB tokens use redirected `--pin-stdin` or the hidden prompt and ignore `MSIGN_PIN`.
The [browser bridge](#browser-bridge-on-macos-and-linux) handles PINs per web request.
The PIN is never accepted as a command-line argument (it would land in shell history and `ps`).
Never retry automatically after a wrong PIN.

### PIN change

The CLI changes the PIN of the eID and the user PIN of two USB tokens: SafeNet IDPrime MD 940 and
ePass2003 (COS `40 08 18` and `40 30 18`). Other tokens and PIN roles are refused. The token contract is in
[token-pin-change.md](token-pin-change.md). For tokens:

```text
esemnbun pin status --safenet --reader NAME --signing-certificate SHA256
esemnbun pin change --safenet --reader NAME --signing-certificate SHA256
esemnbun pin status --epass2003 --reader NAME --signing-certificate SHA256
esemnbun pin change --epass2003 --reader NAME --signing-certificate SHA256
```

`pin status --safenet` is a public non-consuming read of the user role's remaining attempts.
`pin status --epass2003` reads the configured maximum from EF `9F00`; the remaining count is not
disclosed by that read. Neither accepts `--pin-stdin`. The new PIN is 8–16 digits inside the issuer envelope; the SafeNet current PIN keeps
its 4–16 digit rule and the ePass current PIN its 4–16 printable-ASCII rule; the confirmation must
match. With `--pin-stdin` the first three lines are current, new and confirmation; otherwise hidden
prompts ask for them, after an interactive consent confirmation. `MSIGN_PIN`/`MSIGN_NEW_PIN` are
never used for token PINs. Exactly one change command is dispatched; there is no retry, no role
fallback and no probing with candidate values. Exit codes: 0 changed (a failed public postcheck is
noted, not a failure), 3 wrong current PIN with nothing changed, 4 blocked, 7 dispatched-but-unknown
outcome, 1 for every stop before dispatch.

`pin status` and `pin change` use a locally attached reader. Use `esemnbun readers` to find the full
name for `--reader`. An explicit name must match exactly, including on Windows. With no name the CLI
uses the first reader with a card. Neither command is exposed by a service or the browser bridge.

`pin change` takes the current PIN and a new PIN of exactly eight digits. A current PIN that is not eight
characters long is refused: the card stores eight bytes, and how a shorter one has to be sent in a change is
not established. Both are checked before a reader is opened.

Where the two PINs come from, in this order:

1. `--pin-stdin`: the first line of stdin is the current PIN, the second line the new PIN.
2. `MSIGN_PIN` (current) and `MSIGN_NEW_PIN` (new). Silent mode requires both variables when stdin is not selected.
3. Prompts without echo: the current PIN, the new PIN, the new PIN again.

Neither PIN is ever a command-line argument. The command changes the card's three PIN objects in the
vendor software's order (signature, encryption, main), stops at the first step that is not a plain success
and never repeats a command. A change that stopped part-way is finished by running the same command again
with the same current and new PIN. `pin status` reads the counters before and after without spending an
attempt.

## Output

* Human-readable lines on stdout. Errors go to stderr, prefixed with `error:`.
* `verify` prints one line per signature: `<name>: VALID|INVALID|INCOMPLETE — <signer>, <level>, signed <time>[, tst <time>], chain trusted|untrusted[, content modified!][, bad signature!][ (<details>)]`.
  The details say why the content is not intact (for a PDF: bytes of the file the signature does not cover) or,
  for an earlier signature of a counter-signed PDF, which part of the file it covers. `VALID` is about content and
  signature; the chain is on the same line and does not change the exit code.
* `sign-hex` prints the signature hex. `cms-for-hash` prints `CMS_CERT:<hex>` and `CMS_HEX:<hex>` (consumed by scripts).

## Exit codes

| Code | Meaning |
|---|---|
| 0 | success (verify: every signature valid) |
| 1 | usage or unexpected error |
| 2 | verify: at least one signature invalid/incomplete, or none recognized |
| 3 | wrong PIN (stderr shows remaining attempts); for `pin change`, nothing was changed |
| 4 | PIN blocked; for `pin change`, nothing was changed |
| 5 | no reader / no card |
| 6 | network (TSA / OCSP / CRL) failure |
| 7 | `pin change`: the card accepted the current PIN and the change did not go through whole (stderr names the PINs already changed, and says when the outcome of a step is unknown) |

## PC/SC notes per OS

| OS | Library | Swift / .NET binding |
|---|---|---|
| macOS | `PCSC.framework` (32-bit `DWORD`) | `CPCSC` C shim (`swift/MoldSignKit/Sources/CPCSC`) |
| Linux | `libpcsclite.so.1` from pcsc-lite + the `libccid` driver (`unsigned long` DWORD, 64-bit on x64/arm64) | the same `CPCSC` shim compiled against `<PCSC/winscard.h>` (LNX-02) |
| Windows | `winscard.dll` (32-bit `DWORD`) | `WinSCardTransport` P/Invoke |

Linux prerequisites: `pcscd` running (`systemctl enable --now pcscd.socket`) and the `libccid` driver
package. The bit4id miniLector is a standard CCID reader.

## File protection

Available in the Swift CLI (macOS/Linux) and Windows CLI:

```text
esemnbun encrypt INPUT NEW-OUTPUT [--password-stdin | --certificate RECIPIENT.der | --card SHA256] [--card-public-key]
esemnbun decrypt INPUT NEW-OUTPUT [--password-stdin | --card SHA256] [--card-public-key]
esemnbun encryption-certs [--reader NAME] [--card-public-key]
esemnbun encryption-certs [--reader NAME] --card SHA256 --out recipient.cer [--card-public-key]
esemnbun remove-file PATH --confirm-removal
```

In interactive mode without a method flag, encryption/decryption prompts for a password without echo; interactive encryption asks for confirmation. `--password-stdin` reads one line for automation. Passwords are never command-line arguments. Card decryption uses the existing `--pin-stdin`, `MSIGN_PIN`, or hidden PIN prompt. Certificate encryption needs no private key/PIN. `--card` identifies the selected public certificate by its full SHA-256 fingerprint from `encryption-certs`, using the same compatibility option during listing, export and decryption.

`--card-public-key` explicitly selects public-key compatibility: the certificate is an RSA key container rather than an assertion of encryption-purpose approval. Default mode still requires X.509 keyEncipherment. The flag requires `--certificate` or `--card` for file operations; it is also valid on `encryption-certs`. It is rejected for password operations and file removal. Senders and recipients must select the flag explicitly; it is never inferred from the encrypted file.

The source is preserved and output creation is exclusive: existing destinations, including the source itself, are refused. Inputs are bounded to approximately 64 MiB. New password files use MoldSign-compatible AES-256; old AES-128/192/256, 3DES, DES and RC2 password files can be read. New certificate files use CMS AES-128 with RSA key transport. CBC compatibility provides no content authentication: successful padding does not prove a correct password or untampered content. Check decrypted content before use.

Card discovery requires a unique PKCS#15 key/certificate/PIN association, advertised decipher usage, matching RSA size and supported numeric PIN metadata (ASCII-numeric or UTF-8). Default mode additionally requires a key-encipherment certificate; compatibility may use a signing-purpose certificate only when its associated card key declares decipher capability. Signing-only keys remain excluded. The selected identity, including policy, is read again before PIN verification; PIN failures are never automatically retried. A card without a supported decipher key cannot decrypt certificate files.

Removal is a separate destructive operation on one regular local file. It attempts a random overwrite, flush and removal, and rejects links and unsupported volumes. It cannot erase SSD remnants, copy-on-write snapshots, backups or other copies. Never use it as a physical-erasure guarantee. Mobile Files/document providers do not expose this overwrite operation.

### Share a public encryption certificate

Connect the card and run `esemnbun encryption-certs` to list supported identities. Export the selected full fingerprint with `esemnbun encryption-certs --card SHA256 --out recipient.cer`. This saves the exact public DER certificate, refuses existing destinations, and never requests a PIN or exports a private key. Both --card and --out are required for export. The recipient imports this file using encrypt --certificate recipient.cer. Confirm the fingerprint with its owner through a trusted channel.

In native apps, open Documents → Protect files → Certificate/card → Read card, select an identity, then Export encryption certificate. No input document is required. Save the .cer file and share it. Apple, Android and Windows use native save pickers; Linux and CLI exports refuse existing destinations.

For public-key compatibility, enable **Card public key compatibility** before reading/importing a certificate in any native app. Export is then labelled **Export public certificate**. The equivalent CLI sequence on macOS, Linux and Windows is:

```sh
esemnbun encryption-certs --card-public-key
esemnbun encryption-certs --card-public-key --card SHA256 --out recipient.cer
# Sender, with only the public certificate:
esemnbun encrypt document.pdf document.pdf.asymmetric.p7m --certificate recipient.cer --card-public-key
# Recipient, with the matching card/reader; PIN is entered through stdin or the hidden prompt:
esemnbun decrypt document.pdf.asymmetric.p7m restored.pdf --card SHA256 --card-public-key --pin-stdin
```

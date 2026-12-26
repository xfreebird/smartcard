# eSemnBun CLI on Windows 7 SP1, 8 and 8.1

This is the .NET Framework build of `esemnbun`, following [the CLI contract](../../spec/cli.md). It targets Framework 4.6.1 and runs as the current user. Prefer Framework 4.8 on Windows 7 and 8.1. Windows 8.0 ends at 4.6.1. See [the desktop requirements](README.md) for service packs, system updates and reader/client requirements.

The CLI lives in its own `cli` directory. Keep its dependencies and configuration alongside `esemnbun.exe`. The GUI's `eSemnBun.exe` has the same filename on Windows and must remain in a different directory.

## Commands

```text
esemnbun capabilities [--json]
esemnbun help
esemnbun version
esemnbun readers [--experimental-tokens]
esemnbun cert [--reader NAME] [--out NEW.der]
esemnbun pin status [--reader EXACT_NAME]
esemnbun pin change [--reader EXACT_NAME] [--pin-stdin]
esemnbun sign INPUT.pdf [NEW.pdf] [--reason REASON] [--stamp PAGES] [stamp options]
esemnbun xades XAdES-BES|XAdES-T|XAdES-C INPUT NEW.xml [--enveloping] [--digest SHA-1|SHA-256]
esemnbun verify [--json] INPUT.pdf|SIGNATURE.xml [DOCUMENTS_DIRECTORY]
esemnbun sign-hex DIGESTINFO_HEX
esemnbun cms-for-hash SHA256_HEX
esemnbun probe [--reader NAME] [--out NEW.txt]
esemnbun card [--reader EXACT_NAME] [--signing-certificate SHA256] [--mrz-stdin] [--photo-out NEW_FILE]
esemnbun encrypt INPUT NEW-OUTPUT [--password-stdin | --certificate RECIPIENT.der | --card SHA256]
esemnbun decrypt INPUT NEW-OUTPUT [--password-stdin | --card SHA256]
esemnbun encryption-certs [--reader NAME] [--card SHA256 --out NEW.cer] [--card-public-key]
esemnbun remove-file PATH --confirm-removal
```

The two-path form `esemnbun INPUT.pdf NEW.pdf` remains an alias for eID PDF signing. A default PDF output is `<name>-semnat.pdf` beside its input. Outputs are created exclusively. Existing files, including the input, are never replaced.

The CLI uses local PC/SC only. As in the current CLI contract, it does not use the desktop app's paired phone, saved PINs, saved cards or MCP listener. Browser signing and MCP belong to the desktop app on Windows. `phone`, `mcp` and `server` are not advertised CLI commands.

## Selection and private input

For eID signing, `--reader NAME` selects a unique exact name or substring. With no selector, the first reader reporting an inserted card is selected. The signing service rechecks that reader, ATR and exact certificate DER before PIN verification. `--signing-certificate SHA256` on signing requires the full 64-digit fingerprint.

USB commands require a named reader and exactly one explicit family selector. Installed clients also require their own opt-in.

```text
--experimental-tokens --epass2003 --reader EXACT_NAME
--experimental-tokens --safenet --reader EXACT_NAME
--experimental-tokens --safenet-client --reader EXACT_NAME
--experimental-tokens --cryptomate-client --reader EXACT_NAME
```

For every USB signature also supply `--signing-certificate SHA256` from `cert`. Environment recognition alone cannot authorize signing or load a vendor client. The CLI never changes provider after an error. This compatibility target requires SHA-256 for all USB signatures. Explicit SHA-1 XAdES is available only for the eID. Unsupported digest selections fail before PIN use.

PIN input comes from redirected `--pin-stdin`, then `MSIGN_PIN` for the eID, then a terminal prompt without echo. USB tokens ignore `MSIGN_PIN`. `--pin` and desktop saved-PIN flags are rejected. `--pin-stdin` requires redirected input to prevent terminal echo. No authentication or PIN failure is retried automatically. Signature PINs remain distinct from user PINs.

`--silent`, `--quiet` and `-q` disable prompts and progress. Pipe required secrets explicitly. `--verbose`, `--debug` and `-v` report only the command, progress step and exit status on stderr. Use one output mode.

## PIN status and change

`pin status` reads the main PIN and available unblocking-code attempt counters without sending a PIN or spending an attempt. It does not read stdin, prompt for a PIN or use saved credentials. `--pin-stdin` is rejected for this command.

Both commands use a locally attached PC/SC reader and a known Moldovan eID. An explicit `--reader` must match its full name exactly. Without it, the first reader reporting a card is used. The shared PIN service reads the live public certificate before authentication and binds its exact DER to the protected read on that same exclusive connection. There is no preliminary discovery connection. USB selectors, paired phones, NFC, saved PINs, browser requests and MCP do not provide this operation.

For `pin change`, the current PIN must contain exactly eight printable ASCII characters and the new PIN must contain exactly eight ASCII digits, different from the current PIN. Both values are checked before reader enumeration. A shorter existing PIN can still sign, but its representation for this change is not established and is refused here.

With redirected `--pin-stdin`, supply the current and new PIN on the first two lines. Otherwise the CLI checks `MSIGN_PIN` and `MSIGN_NEW_PIN`; missing values require terminal prompts without echo, with the new PIN entered twice. Silent mode needs the two redirected lines or both environment variables. Neither PIN is accepted as an argument or loaded from the desktop vault.

The Windows compatibility CLI revokes the selected card’s saved desktop PIN and cached authorization before its first PIN command. It never decrypts or saves a PIN for this operation. Unavailable storage stops the change. Current desktop and CLI builds under the same Windows account share this revocation; close older copies before changing a PIN. Changes made by unrelated software are outside that coordination.

The command reuses the shared card implementation: signature, encryption, then main PIN, stopping at the first non-success without automatic retry. Exit 3 means a wrong current PIN before a change; exit 4 means blocked with no PIN changed. Exit 7 means a partial change or an unknown outcome. Its fixed error text names completed PIN roles and states when a step's outcome is unknown, without printing either PIN or a raw exception. An explicit repeat with the same current and new values can finish a partial change according to the shared protocol; the CLI never runs that repeat automatically.

## Stamps, XML and offline verification

The stamp options match the current CLI: `--stamp all|last|1,3,5-7`, `--stamp-at x,y[,width]`, repeated `--stamp-at-page page,x,y[,width]`, `--stamp-emblem coat-of-arms|none|FILE`, `--stamp-language ro|en|ru` and `--stamp-no-app-name`. PNG and JPEG use the built-in Windows codecs with bounded dimensions and JPEG orientation; simple SVG is also accepted. Stamp geometry and the queued input's SHA-256 are captured before reader access. The service signs that same snapshot or refuses the changed file.

PAdES-T, XAdES-T and XAdES-C require their network services. Failure does not silently produce an untimestamped result. XAdES defaults to detached SHA-256; `--enveloping` embeds the source. SHA-1 is only used after an explicit eID request.

Verification is offline and needs no reader or PIN. Inputs must be regular files. Windows input directories are held open and reparse points are refused. XML does not select filesystem paths or network resources. Missing originals are looked up only as safe basenames beneath the explicit documents directory, or the current directory when omitted. The input and supplied originals share a 64 MiB bound.

`verify --json` uses schema 1 and omits paths, signer identity, certificate contents and PINs. An unconfirmed trust path is reported separately from content/signature failure. Revocation is unchecked. Timestamp imprint verification does not establish the timestamp authority's signature or trust.

## Private chip data and file protection

`card` reads the travel-document application on a Moldovan eID. If several cards are inserted, supply the exact reader name from `readers`. The legacy Windows build also accepts `--signing-certificate SHA256` for this command. It checks the full 64-digit fingerprint of the live public signing certificate before using the printed details. Without a fingerprint, the certificate on the selected card supplies the holder check.

Enter the printed document number, date of birth and **document expiry** at the hidden prompts. Use `DD MM YYYY` for each date. With `--mrz-stdin`, redirect these three values on separate lines in that order. Keep them off the command line. The signing certificate can have a different expiry date.

The chip uses two-digit years for access. The CLI displays the chip’s expiry date as `YYMMDD` and uses that format for birth dates unless the chip also supplies a full birth date. Only then does it display the birth date as `DD MM YYYY`.

The command holds one exclusive connection, checks the eID type and public certificate, then makes one access attempt using the printed fields. It checks the chip files against the embedded document signer, requires a Moldovan issuer and compares the holder number with the certificate when the chip supplies it. These checks do not establish national issuer trust. There is no signing PIN, saved credential or automatic retry. The terminal displays private details on success. Only `--photo-out NEW_FILE` saves the portrait, in its original chip format, to a new file. Keep both outputs private.

File protection reuses the existing compatible password and recipient envelopes. Certificate/card public-key compatibility requires explicit `--card-public-key`. Decryption checks the chosen decipher certificate, key role and PIN metadata again before its one PIN command. USB signing profiles do not become decryption providers.

These CBC formats do not authenticate content. Some wrong passwords and modifications can remain undetected. Check restored content independently. `remove-file` is a separate confirmed, best-effort overwrite/removal of one regular local file. It cannot erase SSD remnants, snapshots, backups or other copies.

`probe` runs the shared bounded read-only discovery plan and masks personal values. It never sends authentication or PIN commands. This target does not power-cycle a card at the end of a probe. `--diagnostic-log FILE` writes schema-1 JSON Lines with closed command/progress/exit fields. It does not enable raw card traces or record input paths, identity, PINs, keys or document bytes.

## Build

Run on the supported build host from `windows/`.

```sh
dotnet build legacy/Cli -c Release -f net461 -p:Platform=x86
dotnet build legacy/Cli -c Release -f net461 -p:Platform=x64
```

The `net10.0` target is a portable offline test host, not the Windows 7 executable. The desktop source-kit workflow must compile this project into `out/cli/` and copy its managed dependencies there, keeping the console and GUI executable names separate.

Exit codes remain 0 success, 1 usage/input/unexpected failure, 2 invalid or incomplete verification, 3 wrong PIN, 4 blocked PIN, 5 no reader/card and 6 required network failure. Exit 7 is an incomplete PIN change or unknown change outcome. Verification can return 0 with unconfirmed certificate trust; inspect its report.

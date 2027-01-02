# Diagnostics: the log a person can send, the device probe, card recovery

Three things every platform does the same way. Vectors: [`diagnostics/vectors.json`](diagnostics/vectors.json)
(recorded from the Swift core with `MSIGN_RECORD_VECTORS=1 swift test --filter DiagnosticsTests`). Swift:
`Diagnostics/DiagnosticLog.swift`, `Diagnostics/DeviceProbe.swift`, `CardRecovery` in `Card/Card.swift`; Kotlin:
`diagnostics/DiagnosticLog.kt`, `diagnostics/DeviceProbe.kt`, `card/CardRecovery.kt`; C#: `Diagnostics/DiagnosticLog.cs`,
`Diagnostics/DeviceProbe.cs`, `Card/CardRecovery.cs`.

## 1. Diagnostic log

Off by default. A person turns it on in Settings, repeats what went wrong, and shares the file by any means they
choose (e-mail, a message). The app sends nothing by itself.

**What it may hold** is decided by the type of a field, not by care at the call site. A field is one of:

| Type | Written as | Rule |
|------|-----------|------|
| int  | JSON number | |
| bool | `true` / `false` | |
| hex  | upper-case hex string | card bytes that describe no person (ATR, status word, application id); cut to 64 bytes |
| code | string | letters, digits and `._:+-`, 1…64 characters; anything else is written as `invalid` |

Event names and field names obey the code rule too. There is no text field: a holder's name, a file name, a path,
a web address or an error description cannot be logged. Errors are logged as codes (`card.sw.6985`,
`card.wrong-pin.2`, `card.wrong-pin.unknown` without a count, `pdf.encrypted`, `net.http.503`, `other.<TypeName>`). A reader's product name becomes a code
with every character outside `A-Za-z0-9._` replaced by `-`, cut to 48.

**Never logged:** PIN, keys, session keys, command or response data of the card, certificates and anything from
them (holder, IDNP, serial), document bytes, file names and paths, signature values, NFC tag identifiers, web
addresses visited in the built-in browser, account names.

**File:** JSON Lines, UTF-8, one event per line, `t` first, then `e`, then the fields in the order given:

```
{"t":"2026-12-23T19:58:48.337Z","e":"log.start","schema":1,"app":"eSemnBun","version":"0.2.21","platform":"macOS-27.2.1","language":"ro"}
{"t":"…","e":"card.session","reader":"bit4id-miniLector-POCKET-EVO","atr":"3BDF96…0F78"}
{"t":"…","e":"card.exchange","cla":12,"ins":32,"p1":0,"p2":3,"tx":29,"rx":16,"sw":"9000","ms":41}
```

`t` is UTC with milliseconds. Each start of the app (with the log on) writes `log.start`. At 1 MiB the newest half
stays (from a line start) behind one `log.trimmed` line. Deleting the log in Settings removes the file.

**Events of the cores** (apps add their own under the same rules, e.g. `nfc.*`, `ui.sign.*`):

| Event | Fields |
|-------|--------|
| `card.session` | `reader` code, `atr` hex |
| `card.exchange` | `cla`, `ins`, `p1`, `p2`, `tx` (command length), `rx` (answer length), `sw` hex, `ms`; on a transport failure `ins`, `tx`, `error`, `ms` |
| `card.authenticated`, `card.authentication` (+`error`) | |
| `card.profile` | `profile` = `ro-cei`: the card in the reader was recognised as a Romanian CEI by the read-only probe (nothing is logged for a Moldovan card) |
| `card.recovery` | `power-cycle` bool, or `error` when the second authentication failed; `card.recovered` |
| `card.pin` | `result` = `accepted` / `wrong` (+`left`) / `blocked` |
| `card.session.done`, `card.session.failed` | `ms`, `error` |
| `token.sign.failed` (Android) | `stage` (`prepare`, `challenge`, `pin`, `key`, `signature`, `check`), `error` |
| `token.pin.unknown` (Android) | `error`: how the token refused a PIN when the answer names no attempts |
| `reader.power-off.unconfirmed` (Android) | `type`, `status`, `error`, `bytes` of the reader's answer |
| `pdf.sign` | `bytes`, `xref` = `table`/`stream`, `rebuilt`, `before-header`, `stamp` |
| `net.request` | `service` = `timestamp`/`ocsp`/`crl`/`other`, `bytes` or `error`, `ms` |
| `bridge.request` | `method`, `route` (first two path parts joined by `.`), `body` (length) |

**Events of the apps** so far: `ui.error` (`error` code of what the person was shown); iOS `nfc.connected`,
`nfc.connect-failed` (`code`), `nfc.ended` (`code` = the system's reason for closing the sheet, `card` = a card
had been reached, `ours` = the app closed it); Android `nfc.session` (`result`, and `error` on a failure, once
per scan) and `probe.failed` (`error`).

**Where:** Settings has "Diagnostic log" (switch), "Share log…" / "Save log…", "Delete log", with one sentence saying
what the file holds and what it never holds. The switch shows whether the log is being written: when its file
cannot be created or opened, the Apple and Android apps leave the switch off and say so; nothing is removed. CLI: `--diagnostic-log <file>` appends this run's events.

## 2. Device probe

For a USB token or reader, Settings → Diagnostics → "Device report…" or
`esemnbun probe [--out <file>]` produces a text report the owner can review before sharing.

**Read-only by construction.** Every command passes one function (`DeviceProbe.allows`): `00 A4` SELECT with
P1 `00` or `04` and P2 `00` or `0C`, `00 B0` READ BINARY, `00 C0` GET RESPONSE, `00 CA` / `80 CA` GET DATA, the
last three without a data field. Nothing of the PIN family, no authentication, no security environment, no
signature, no write reaches a device; a test sends the whole plan through the rule. No PIN is asked for. At most
120 commands. A device that stops answering ends the probe (`! no answer`). After the probe the reader power-cycles
the device where it can.

**Plan**, in this order:

1. `atr`, and `family` from `spec/tokens/token-families.json`. For a recognized IDPrime or CryptoMate64 ATR the probe and structured log clear all variable bits in the matching pattern, including possible chip serial bytes. Recognition uses the original in memory. On a [CryptoMate64](../docs/cryptomate64.md) match the probe goes straight to the summary, with no APDUs, client calls or power cycle. It reports `atr-match masked`, `token-signing unsupported`, `applications -`, `result complete`, `commands 0` and `power-cycle no`.
2. `# data objects`: GET DATA `00CA0186`, `80CA0186`, `00CA9F7F`, `80CA9F7F`, `00CA0066`, `00CADF30` (Le `00`).
3. `# files`: SELECT `3F00`; SELECT `2F00` and read it; SELECT `3F00`, `5015`, `5031` (object directory) and read
   it; SELECT `3F00`, `5015`, `5032` (token information) and read it; then each path the object directory names
   (every OCTET STRING of 2, 4, 6 or 8 bytes in it, at most 12, absolute when it starts with `3F00`, else under
   `3F00 5015`), walked from `3F00` one identifier at a time, and read. Certificates, keys and data objects are
   not read: only the directories that say where they are.
   SELECT is `00 A4 00 00 02 <id> 00`; when the device refuses that with anything but `6A82`, once more as
   `00 A4 00 0C 02 <id>`. READ BINARY asks 128 bytes at a time, up to 1024, while the answer is `9000` or `62xx`
   and full.
4. `# applications`: SELECT by name (`00 A4 04 00 Lc <name> 00`) for the list in `DeviceProbe.applications`
   (PKCS#15, PIV, OpenPGP, GIDS, IDPrime, the GlobalPlatform manager, IAS-ECC, and four owners' prefixes).
5. `# summary` lists the ATR match, token signing status, application statuses and probe result.
   `atr-match` describes the family table pattern. A masked family match can still be the exact
   [STISC ePass2003](../docs/epass2003.md) ATR. The exact supported AES and TDEA ePass2003 ATRs and
   eligible native [SafeNet IDPrime](../docs/safenet.md) profiles report `token-signing supported`,
   independently of the experimental-token setting. A family-only match is not sufficient.
   Other recognized profiles report `unsupported`, including the original eToken Java profile and CryptoMate64.
   This field describes native drivers only. The probe never loads an installed client.
   Other devices report `not-tested`.
   The probe never tests login, certificate eligibility or signing.
6. `# end`, `commands <n>`, `power-cycle yes|no`.

`6Cxx` is answered with the same command and that length, `61xx` with GET RESPONSE (at most 8 in a row).

**Report lines:** `> <command hex>`, `< <status> [<data length>]`, `= <masked data>` once per answer or file,
`# <part>`, `! <why the probe stopped>`. Apps put `app <name> <version>` and `reader <code>` lines before it.

**Mask.** Data is read as BER-TLV (tags of 1…3 bytes, lengths `00…7F`, `81 xx`, `82 xx xx`, depth 8, filler of only
`00` or only `FF` at the end of the whole). `tag[length]=HEX` is a kept value, `tag[length]*` a hidden one,
`tag[length]{…}` a constructed one, `pad[n]` the filler.

- An application's name (`4F`, `84`) of at most 16 bytes is always kept.
- In a file's content (`content`): BOOLEAN, INTEGER, BIT STRING, NULL, ENUMERATED of at most 4 bytes; OBJECT
  IDENTIFIER of at most 32; OCTET STRING and `51` of at most 8 (paths); context-class single-byte tags of at
  most 2 (a PIN reference). Everything else is hidden: all text, serial numbers, labels, key identifiers.
- In a description (`control`, what SELECT and GET DATA return): the universal types above up to 16 bytes, `51`
  up to 8, context-class tags up to 16 (file descriptors), private-class tags up to 8 (versions). Application-class
  tags, where ISO 7816-6 puts a holder's name, dates and numbers, are hidden.
- A kept value (other than an object identifier or an application's name) that has letters or spaces in a row,
  3 in content and 5 in a description, is hidden as well.
- Data that is not BER-TLV: `opaque[n]` for a file; for a description `raw[n]=` with at most 64 bytes (`+` when cut),
  or `raw[n]*` when it has 5 letters or spaces in a row.

The report can still identify a device model and firmware. It is shown to the person before they share it.

## 3. Card recovery (X-06)

A reader keeps the card powered between sessions, so the card keeps what the last program left. Mutual
authentication is then refused (`6985`, sometimes `6988`) until the card loses power; before this, the person had
to take the card out.

- **One program at a time.** On PC/SC a card session runs inside `SCardBeginTransaction` … `SCardEndTransaction`
  (shared mode): another program's command (the system's own token probing is enough) cannot land between
  GET CHALLENGE and EXTERNAL AUTHENTICATE. macOS and Linux hold the transaction for the whole session. Windows
  resets a card whose transaction sits idle for five seconds, and its session waits for the PIN dialog, so there
  the transaction covers mutual authentication only (`ICardTransport.BeginExclusive` / `EndExclusive`). Android's
  USB reader is claimed by the app and powers the card off and on for every session.
- **One recovery.** When mutual authentication fails with `6985`, `6988` or a response that fails its MAC, the
  transport power-cycles the card (`SCardReconnect` with `SCARD_UNPOWER_CARD`, warm reset as the fallback; CCID
  IccPowerOff + IccPowerOn; CryptoTokenKit: end a `sensitive` session and begin another) and authentication runs
  once more. No PIN has been sent at that point. The second answer is final and is reported as before.
- **Never** for `63xx` (a wrong cryptogram costs the key's counter), for a transport failure, for anything after
  VERIFY, or over NFC (no power switch; the person presents the card again).
- **At most one recovery per reader in 30 seconds**: a power cycle makes a reader monitor read the card again,
  and that read must not power-cycle a card that stays refused.

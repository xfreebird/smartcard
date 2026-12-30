# SafeNet md940 vendor PIN-change capture

Date: 2026-12-30. Owner-operated change in the official MoldSign Desktop UI; the
portable **MoldSign Server 2.4.12** ran under the `re/pcsc_trace.dylib` PC/SC
interposer on macOS 27.2.1 (Apple silicon, x86_64 JRE under Rosetta). Provider:
`libeToken.dylib` from the portable suite. Device: SafeNet eToken Fusion
(`08e6:34d2`), native **md940** profile, ATR
`3BFF9600008131FE4380318065B0855956FB12017882900088`. A second USB token
(ePass2003) was attached; only the Fusion exchanges (`hCard=0x8`) are analysed.

Private evidence (git-ignored, owner-only): the masked trace
`.local/captures/safenet-pin-change-20261230-000139.log`, the baseline certificate
DER `.local/captures/safenet-baseline-cert.der` and the session runner
`.local/captures/run-safenet-capture.sh`. No PIN, holder identity or raw trace is
reproduced here.

Baseline before the change (public, non-consuming OpenSC 0.27.1 reads): user PIN
reference `0x11` and digital-signature PIN reference `0x83`, **3 tries left each**;
signing certificate SHA-256
(value kept with the private evidence).

The owner performed two attempts. The first reported failure in the UI; the
second succeeded. Both are captured.

## Captured sequence (PIN data fields masked)

Attempt 1 (t≈191 s):

| # | Command | Response | Meaning |
|---|---|---|---|
| 1 | `00 A6 00 00 15` | serial + AID `A000000018800000000662` + `40 51` + `9000` | provider discovery |
| 2 | `00 A4 00 00 02 00 28 00` | `6A82` | optional file absent |
| 3 | `00 CB 00 FF 05 A0 03 83 01 11 00` | `A0{83=11, 8C/9C=F0000000, DF21=03FFA540, DF27=FFFF, DF28=10}` + `9000` | PIN info, user role |
| 4 | `00 24 00 11 20` + old(16)‖new(16) | `9000` | **user PIN changed** |
| 5 | GET DATA as #3 | `DF21=03…` unchanged | counter not spent by success |
| 6 | `00 21 00 11 10` + new(16) | `9000` | provider verifies the new PIN (INS `21`) |
| 7 | SELECT `0202` + `00 D6 00 00 06` + 6 B; SELECT `0012` + `00 D6 00 03 03` + 3 B; SELECT `0021` + `00 D6 00 04 01` + 1 B | `9000` each | vendor cache writes (PIN-dependent bytes) |
| 8 | `00 21 FF 11` / re-verify | `9000` | logout / re-login (case-1 INS `21`, P1=`FF`) |
| 9 | `00 24 00 83 20` + same old(16)‖new(16) | **`63C2`** | **signature role refused the user's values; 2 tries left** |
| 10 | GET DATA `…83 01 83…` | `DF21=02FFA504` | remaining decremented |

Attempt 2 (t≈262 s) — the provider probed both entered values across both roles
before changing (categorical; values never logged):

1. VERIFY `0x83` with the entered current value → `63C1` (signature: 1 try left)
2. VERIFY `0x83` with the entered new value → `9000`
3. VERIFY `0x11` with the entered new value → `63C2` (user: 2 tries left)
4. VERIFY `0x11` with the entered current value → `9000` (**counter reset to 3**)
5. `00 24 00 11 20` + old(16)‖new(16) → `9000` (user PIN changed again)
6. GET DATA user info → `DF21=03…`; VERIFY `0x11` new value → `9000`
7. Cache writes: `0202` 6 B @0 (different bytes than attempt 1), `0012` 1 B @5,
   `0021` 5 B @2 (zeros, then `02 02 01 04 01`)
8. Logout both roles (`00 21 FF 11`, `00 21 FF 83`), final VERIFY both → `9000`

Post-check (public OpenSC reads): **both roles 3 tries left**; certificate SHA-256
**identical to baseline**. The change preserved the certificate and key mapping.

## Findings

1. **Holder-change wire contract confirmed byte-for-byte.** The vendor's user-role
   change is exactly `00 24 00 11 20` + current(16)‖new(16), zero-padded, with
   **no retry-maximum parameter and no prior VERIFY** — the current value
   authenticates inside the change. This matches the pinned OpenSC 0.27.1
   `iso7816_build_pin_apdu` CHANGE builder and the owner's earlier OpenSC
   acceptance. Maximum preservation is a method contract, not a written value.
2. **This issuance is not linked.** Attempt 1 changed the user role (`9000`)
   while the signature role refused the same values (`63C2`); the signature PIN
   kept its own value and still authenticated afterwards. A user-role change did
   not propagate to the signature role. The vendor's own server log corroborates
   this from the PKCS#11 layer: the first attempt surfaced as
   `ChangePinDialog → C_SetPIN → CKR_PIN_INCORRECT` ("Attempt with invalid PIN"),
   i.e. the provider issues one `C_SetPIN` per role and reports failure when the
   signature role refuses. This is affirmative mode-independent evidence for the
   physical user role on this device, not a general claim about IDPrime issuances.
3. **Non-consuming status with exact remaining, even while authenticated.**
   GET DATA `00 CB 00 FF 05 A0 03 83 01 <ref> 00` returns
   `A0{83=<ref>, 8C/9C=F0000000, DF21=<remaining> FF A5 <flags>, DF27=FFFF, DF28=<stored length>}`.
   `DF21[0]` tracked every counter event in the capture (03→02 on `63C2`, reset to
   03 after a successful VERIFY) and matches the independent OpenSC post-check.
   The vendor reads it freely before/after changes; it is a read and spends no
   attempt. Unlike the ISO case-1 VERIFY status (which returns `9000`/unknown when
   already authenticated), this reports the remaining count in any authentication
   state. `DF27=FFFF`: the card does not disclose the configured maximum.
4. **Counter semantics.** `63Cx` carries the post-decrement remaining count;
   `6983` is blocked. A successful VERIFY resets the budget to the maximum (3
   observed); a successful CHANGE neither spends nor resets an attempt.
5. **Provider VERIFY uses INS `0x21`** (P1=`00`, P2=reference; logout P1=`FF`).
   The native driver's ISO INS `0x20` VERIFY is also accepted by this card (prior
   signing acceptance). The change INS `0x24` is identical in both paths.
6. **Vendor cache writes.** After a change the provider writes PIN-dependent
   bytes to minidriver files `0202`, `0012`, `0021` (UPDATE BINARY). The format is
   vendor-internal and is not decoded here; the native adapter will not replicate
   it. Hypothesis (unproven): an OpenSC-only change leaves these caches stale,
   which may explain the installed-client authentication refusal observed after
   the earlier independent OpenSC change
   ([safenet-desktop-hardware-2026-12-29](safenet-desktop-hardware-2026-12-29.md#mac-mpass-authentication-refusal-after-the-opensc-user-change)).
7. **No secure messaging on the provider's PIN path.** All PIN-path commands use
   plain CLA `00`; the values travel in clear over the local USB connection, as
   the native driver's VERIFY already does.
8. **The vendor's retry behavior is unsafe under our contract.** On the second
   attempt the provider probed both entered values against both roles, spending
   retries (the signature role reached **1 try left** before its successful
   VERIFY reset the budget). The eSemnBun adapter must never probe candidate
   values, replay, or switch roles after a refusal: one change dispatch, then a
   categorical stop per `spec/token-pin-change.md`.

## Safety incident and remediation

The interposer's PIN mask covered INS `20/24/2C/DA/DB`, but this provider verifies
with INS `0x21` and writes PIN-derived cache bytes with INS `0xD6`. Clear PIN bytes
therefore entered the private trace. Remediation the same session:

- 18 TX lines redacted in place (headers, offsets and lengths preserved; data
  replaced with the mask marker). A pattern scan confirms zero clear PIN bytes
  remain in the trace.
- `re/pcsc_trace.c` mask extended with INS `0x21` and `0xD6`; the universal
  `re/pcsc_trace.dylib` rebuilt. Future captures mask these commands.
- The trace, baseline certificate and runner stay owner-private in
  `.local/captures/` (git-ignored). The redacted trace keeps every structural
  fact used above.

The owner was informed that the entered values appeared in the private trace
before redaction. No PIN was written to any tracked file, log or report.

## Evidence gates

For the md940 physical user role on this issuance the capture closes the method,
status and mode questions with reviewed records: the change builder (finding 1),
the GET DATA remaining-counter method (finding 3) and the independent-role
behavior (finding 2). Still open before any enablement: the complete issuer
PIN policy (the card accepted an 8-digit value; complexity/history rules remain
unconfirmed), and the separate owner physical acceptance of the **native**
adapter on each platform. The capability stays unavailable; wrong-PIN, transport
loss and interruption cases belong in the simulators, never on this token.

## Limits

One device and issuance, macOS vendor path only. The cache-file format is not
decoded. The configured retry maximum is not disclosed by the card (`FFFF`); the
observed reset value was 3. No wrong-PIN or loss injection was performed on
hardware. The second attempt's signature-role probe reached one remaining try
before reset; treat any future signature-role operation with fresh public status
reads first.

# ePass2003 vendor PIN-change capture (Windows)

Date: 2026-12-30. Owner-operated change in **MoldSign Desktop Suite 2.4.14** on the
Windows 11 ARM64 test VM (MacBook Air, QEMU USB passthrough of the FS USB Token,
`096E:0807`, COS `40 08 18`, AES-128 profile). Provider: the signed FEITIAN
`eps2003csp11.dll` from the installed MoldSign. One attempt, reported success.
The same physical token's baseline certificate SHA-256
(value kept with the private evidence) was read
without a PIN before the change and **matched exactly afterwards** (public
native read on macOS after the token returned). Validity unchanged.

Private evidence (git-ignored): the masked trace
`.local/captures/epass-pin-change-windows.log`, baseline/post-check DERs
`.local/captures/epass-{baseline,postcheck}-cert.der`. No PIN or holder identity
is reproduced here.

## Capture mechanism

A proxy `winscard.dll` cannot intercept this process: Java's `sunmscapi` loads
the system winscard first (forced system32), pinning the module name for every
later import. The working tool is an **in-process IAT hook** (`re/pcsc_hook.c`,
injected with `re/inject.c`): it rewrites the 12 WinSCard function imports of
`eps2003csp11.dll` to logging wrappers that forward to the originals. Verified
live: `patched 12 WinSCard imports`. Data fields of PIN-bearing INS
(20/21/24/2C/82/DA/DB/D6) are masked regardless of CLA; on this card every PIN
operation is additionally **encrypted inside the AES secure-messaging channel**
(CLA `0x0C`/`0x8C`, DO87/DO8E). A scan of all unmasked TX data found **zero
clear-text PIN bytes**. The VM was cleaned afterwards (hook/proxy DLLs, scheduled
tasks and the trace env var removed; guest shut down cleanly).

## Captured change sequence (one operation, SM-wrapped)

| # | Command (outer) | Response | Meaning |
|---|---|---|---|
| 1 | `0C 84 00 00 0D 97 01 08 8E 08 <MAC>` | DO87(8B) + `9902 9000` | GET CHALLENGE, 8 bytes |
| 2 | `0C 82 01 81 1D` + 29 B masked | `9902 9000` | EXTERNAL AUTHENTICATE, PIN ref `0x81`: current PIN via challenge–response |
| 3 | `0C A4 00 00 20 87 11 <16B> 97 01 00 8E 08 <MAC>` | DO87(32B FCI) + `9902 9000` | SELECT (encrypted path: `3F00/5015/9F00`) |
| 4 | `0C B0 00 00 0D 97 01 02 8E 08 <MAC>` | DO87(2B) + `9902 9000` | READ BINARY, 2 bytes: the retry-counter file |
| 5 | `8C E5 04 01 2D 87 21 01 <32B ciphertext> 8E 08 <MAC>` | `9902 9000` | **the PIN change**: INS `0xE5`, P1=`0x04`, P2=`0x01` |

The operation ends at step 5's success; the vendor performs **no post-change
verify or counter read**. The UI's success is the `0xE5` protected `9000`.

## Cross-reference: OpenSC 0.27.1 `card-epass2003.c`

The reviewed source matches the capture structure exactly:

- `external_key_auth(kid, oldPIN)`: GET CHALLENGE 8B;
  `hash = SHA1(PIN zero-padded to 16) || uint32be(len)` (24 bytes);
  3DES-CBC encrypt the challenge with that key, zero IV;
  `00 82 01 (0x80|kid) 08 <cryptogram>`. A wrong current PIN fails **here**,
  before any change command is dispatched.
- `get_external_key_maxtries`: SELECT `3F00/5015/9F00`, READ BINARY 2 bytes,
  **byte 0 = configured retry maximum** (10 on the previously tested unit).
- `update_secret_key(ktype=0x04, kid, newPIN)`:
  `data = [(maxtries<<4)|maxtries] || SHA1(newPIN padded to 16)||uint32be(len)`
  (1 + 24 = **25 bytes**); `80 E5 04 kid 19 <data>`. The 32-byte DO87 ciphertext
  in the capture is the 25-byte payload with block padding. **No ISO `0x24`
  anywhere in this driver.**
- Remaining attempts: `get_external_key_retries` sends a **no-data (case-1)
  EXTERNAL AUTHENTICATE** `00 82 01 (0x80|kid)` and reads `63Cx`. The vendor did
  not use this probe in the captured change; it is OpenSC's status method.

## Findings

1. **The ePass2003 holder-change contract is established** for COS `40 08 18`:
   challenge–response authentication of the current PIN at ref `0x81`, then the
   proprietary `80 E5 04 01` write of the new PIN's digest. It is not an ISO
   CHANGE REFERENCE DATA operation; do not reuse the SafeNet builder.
2. **Retry maximum is read-echoed, not omitted.** The change payload's first
   byte is `(max<<4)|max` with `max` read from `9F00` byte 0 immediately before.
   Maximum preservation is a method contract of read-and-echo; the adapter must
   never invent or hard-code this byte.
3. **Wrong-current refusal is provably pre-mutation**: authentication is a
   separate dispatched step; the change command is sent only after its success.
   This maps to the contract's `authenticationDispatched/Confirmed` stages.
4. **A non-consuming remaining-count method exists in reviewed source** (case-1
   `0x82` → `63Cx`), but its non-consuming behavior on this issuance is **not
   yet evidenced** — the vendor never exercised it. It must be verified before
   it can gate a preparation budget.
5. `9F00` byte 1 remains uninterpreted; the counter direction question from the
   feasibility report is unchanged. The captured 2-byte read is SM-encrypted,
   so the trace does not disclose the values.
6. All PIN material travels encrypted in the SM channel; the capture contains
   no clear PIN bytes (verified by scan). The native adapter's existing
   signing-login code already implements the same digest/TDEA authentication.

## macOS vendor path (blocked, recorded for completeness)

The portable MoldSign Server 2.4.12 on macOS cannot read this token at all:
`libcastle.1.0.0.dylib` sends wrapped READ BINARY with **short Lc + extended Le
on a T=1 connection**; macOS PC/SC rejects every one
(`SCARD_E_NOT_TRANSACTED`, 0x80100016), the SM state desyncs (`6988`/`6A86`) and
the token never registers. This is the same length-format mix corrected by
TOK-08 in the native drivers. OpenSC 0.27.1 matches the card driver but cannot
bind the STISC MSCP layout (`Unsupported card`; the MSCP adapter is an unmerged
PR). The Windows FEITIAN provider is the working vendor path.

## Evidence gates

For the ePass2003 `40 08 18` physical user role the method contract is now
capture- and source-backed. Still open before any enablement: non-consuming
evidence for the case-1 `0x82` status probe, the meaning of `9F00` byte 1 and
counter direction, the complete issuer PIN policy (the Windows form required
≥8 digits; the provider reported min 8 / max 255 and a change-required flag),
and separate owner physical acceptance of the **native** adapter per platform.
The capability stays unavailable. Wrong-PIN, loss and interruption cases belong
in the simulators, never on this token.

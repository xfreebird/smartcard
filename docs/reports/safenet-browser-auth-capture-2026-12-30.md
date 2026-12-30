# SafeNet md940 browser-auth (MPass SHA-1) capture

Date: 2026-12-30. Owner-operated MPass **Semnătura electronică** login on macOS 27.2.1
through the portable **MoldSign Server 2.4.12** under the `re/pcsc_trace` interposer,
with the SafeNet eToken Fusion (md940) attached. Provider `libeToken.dylib`, IAIK
PKCS#11 `SHA1withRSA`. The login completed with the correct current PIN. Private
evidence (git-ignored): the masked trace
`.local/captures/safenet-browser-auth-20261230-013225.log`. No PIN, challenge,
session identifier, signature or holder identity is reproduced here.

This supplies the live vendor SHA-1 signing contract that the
[web-login acceptance plan](token-web-login-acceptance-plan-2026-12-29.md) required
before any native SHA-1 parity work. It establishes the interface for this device,
profile and portal flow only.

## PIN resolution (categorical)

The first browser attempt refused both roles (`63C2`) because a wrong PIN was
entered. A separate vendor PDF-sign test then established the correct current PIN:
its first attempt refused (`63C1`, one try left), its second attempt authenticated
**both** roles (`9000`) and the successful verify reset the budget to 3. That PDF
sign itself failed on a malformed document (`iText: Append mode requires a document
without errors`), unrelated to the PIN. The browser login was then repeated with the
correct PIN and succeeded. No PIN value is recorded; the token ended healthy at 3
tries per role. The vendor verifies the signature role (`0x83`) and the user role
(`0x11`) for this flow.

## Captured SHA-1 signing exchange (all `9000`)

After PIN authentication, the vendor signs the XAdES `SignedInfo` whose SHA-1 digest
is computed off-card (IAIK external-hash RSA, `CKM_RSA_PKCS`):

| # | Command | Response | Meaning |
|---|---|---|---|
| 1 | `00 22 41 B6 06 80 01 02 84 01 <key>` | `9000` | MSE: algorithm reference **`0x02`** (tag 80), key reference (tag 84) |
| 2 | `00 2A 90 A0 25 90 23 <35-byte DigestInfo>` | `6123` | PSO hash input: tag 90, length `0x23`=35 |
| 3 | `00 C0 00 00 23` | `90 23 <35-byte DigestInfo>` + `9000` | GET RESPONSE: the card echoes the DigestInfo |
| 4 | `00 2A 9E 9A 00` | 256-byte signature + `9000` | PSO compute: RSA signature of the selected key size |
| 5 | `00 21 FF 11` / `00 21 FF 83` | `9000` | logout both roles |

The 35-byte tag-90 payload is the standard SHA-1 `DigestInfo`:
`30 21 30 09 06 05 2B 0E 03 02 1A 05 00 04 14` (15-byte constant header) followed by
the 20-byte SHA-1 digest. The digest and signature are session-specific and are not
retained here.

## Comparison with the native SHA-256 path

The existing native IDPrime signing ([IDPrimeCard](../../swift/MoldSignKit/Sources/MoldSignKit/Card/IDPrimeCard.swift))
uses the same MSE/PSO structure with two differences:

| | Native SHA-256 | Captured vendor SHA-1 |
|---|---|---|
| MSE algorithm reference (tag 80) | `0x42` | `0x02` |
| PSO `2A 90 A0` tag-90 input | raw 32-byte SHA-256 hash | full 35-byte SHA-1 `DigestInfo` |
| Required echo | the 32-byte hash | the 35-byte `DigestInfo` |
| PSO compute | `00 2A 9E 9A 00` | `00 2A 9E 9A 00` |

So the md940 accepts a SHA-1 signature through algorithm reference `0x02` with the
full `DigestInfo` as the hash input, echoing it before the compute step. This is the
affirmative, live evidence the acceptance plan asked for; it is not an inferred
selector and does not change any card security mode.

## Findings and limits

1. The vendor's MPass SHA-1 path is the ordinary `CKM_RSA_PKCS` interface with
   off-card SHA-1 and library `DigestInfo` preparation, matching the static IAIK
   evidence in the acceptance plan. The card-side selector is algorithm reference
   `0x02` with `DigestInfo` input.
2. This establishes the contract for the tested md940 Fusion, this certificate and
   this portal flow. It does not establish other IDPrime profiles, FIPS modes,
   mobile, or other desktop platforms.
3. Native SHA-1 parity remains a separate, reviewed implementation step under the
   release gate. The current native pre-PIN SHA-256 guard stays in place until that
   work is designed, simulator-tested and owner-accepted per platform. No algorithm
   fallback or request rewriting is authorized by this capture.
4. The portal's SHA-1 challenge and XAdES-T envelope are preserved unchanged; the
   capture observes the vendor honoring them, not negotiating a stronger algorithm.

## Next step

Design the native md940 SHA-1 signing path (algorithm reference `0x02`, `DigestInfo`
input and echo) behind the existing MPass gate, with synthetic vectors and simulator
tests, then owner-run per-platform acceptance. Keep the one-attempt, unknown-outcome,
exact-certificate and fresh-consent policies unchanged.

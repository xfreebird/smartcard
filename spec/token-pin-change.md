# Native USB token PIN-change contract

The user-PIN change is implemented in the Swift, Kotlin, modern C# and legacy C# cores and in the
macOS, Linux and Windows CLIs. It is on under the owner's validation override of 2026-12-30
(`ownerValidating`), with the evidence gaps below still open. Every app offers it in the token's options
menu ("App screens" below). The owner confirmed real PIN changes on
ePass2003 and SafeNet on all platforms on 30 December 2026.

The local ePass2003 driver
can read the [configured limit](../docs/epass2003.md#user-pin-metadata) separately
from signing. A maximum alone leaves `hasExactRemaining` false. The read must
never trigger a status check that submits an empty or guessed PIN, a new login,
an update or a vault edit. Existing eID PIN change keeps its separate implementation
and acceptance rules.

The proposed scope is the physical user role of ePass2003 COS `40 08 18` and `40 30 18`, and
SafeNet IDPrime md940 on a local reader. NFC, phone, bridge, MCP, Shortcuts and
unattended operation are excluded. Administrator reset, unblock, initialization,
signature-role changes and changing linked-mode configuration are excluded.
Real-card PIN changes remain owner-only.

## Evidence and preparation

`TokenPINChangeCapability` / `TokenPinChangeCapability` without arguments reports unavailable. The
adapters use the form that takes the open evidence issues and the platform acceptance; the owner
override replaces both. Input checks, the fresh identity check, the retry budget (at least two when
known) and the single attempt hold with or without the override.
An empty result from `assess` means that a supplied proposal is internally
consistent for adapter review; it does not establish issuer policy or support.
Evidence identifiers name reviewed source records. Arbitrary strings, ATR matches,
issuer names, provider exports and synthetic fixtures do not establish capability.

A later adapter needs affirmative evidence for this exact profile, physical role
and issuance, including all of the following:

- The current-value representation and complete new-value policy, not merely
  a provider's advertised minimum and maximum. Validate without trimming,
  normalization, truncation or silently changing character encoding.
- A non-consuming status method with a documented counter meaning. An attempts
  used counter is not a remaining counter. Unknown direction, flags alone or a
  guessed retry maximum cannot qualify. A known low flag or fewer than two
  remaining attempts stops preparation.
- An authenticated holder-change method that preserves the issued retry maximum
  and applicable policy. If a method rewrites a maximum, require the authoritative
  existing maximum and preserve it exactly. The ePass proposal requires that
  explicit maximum; it must not assume a default such as five or fifteen.
  The current value can authenticate within one old/new change operation. This
  contract does not require a separate login or VERIFY; an adapter must not add
  an unproved extra secret attempt.
- The affected on-card role and any linked-mode effects. For md940 an unknown or
  linked mode qualifies only with an affirmative mode-independent method record
  that affects only the physical user role and preserves mode and policies. A
  generic PKCS#11 `CKU_USER` value does not identify the physical role: a virtual
  signature slot can use that value too. Cache invalidation cannot establish
  on-card safety or replace this evidence.
- A defensible affected saved-account scope and fresh reader/insertion,
  certificate SHA-256, application/key/role and device binding.

The records impose conservative profile representation envelopes (4–16 ASCII
characters for the ePass proposal; 4–16 digits with a stored length of 16 for the
md940 proposal). These envelopes are not confirmed issuer policy. Current and new
value constraints are separate: existing current values retain their prior
per-profile representation rules.

For **new USB holder PINs only**, the application proposes a minimum of eight
ASCII digits (`0`–`9`). This is an additional application rule, not a claim about
the token's issued policy. A new value must satisfy both this rule and the complete
confirmed issuer policy. A stricter issuer minimum remains mandatory; the issued
maximum is never raised or replaced. A policy with a maximum below eight, or any
other requirement incompatible with ASCII digits, must be rejected rather than
weakened. A printable-ASCII alphabet permits a digit subset only when the complete
issuer policy permits it; unrepresented or unknown complexity requirements do not
qualify as confirmed policy. Current values are not retroactively subject to this
new-value minimum or alphabet. Validation performs no trimming, normalization or
transliteration. This proposal changes neither eID rules nor capability status.

A preparation binds the exact original issuer policy and a nonblank evidence
revision. Any binding or revision
change invalidates it; future code must recollect metadata and consent rather than
silently reusing it.

## Saved-account scope

An exact device-role scope requires an affirmative device binding and evidence;
certificate identity alone is insufficient proof of a physical device. Native
token accounts use `token-v1:<family>:<role>:<certificate-sha256>`. The pure
validator accepts only the known native token families and user/signature roles;
it rejects eID SHA-1 accounts and malformed identities.

Where device scope is ambiguous, a future UI may present the enumerated broader
set of native-token accounts and obtain explicit consent to invalidate that set.
`consentedBroader` records this decision. It never authorizes an implicit deletion
of other devices' credentials, and it does not relax on-card method evidence.
The records defensively retain their own account collection. This slice edits no
vault and does not store either PIN.

## Results and uncertain outcomes

The classifier takes a trusted stage supplied by a future reviewed adapter. It
does not derive trust from a raw status code or provider exception.
An adapter must record the relevant dispatched stage before invoking a call that
can send a secret and retain that stage if the call throws or loses its reply.
Only an affirmative reviewed response can promote it to confirmed. A vendor GUI
success message or an exception handler that logs and returns is insufficient.

| Last confirmed stage | Interruption or reply | Result |
| --- | --- | --- |
| Before any secret was dispatched | Cancel | Cancelled before secret; no mutation |
| Authentication dispatched | Untrusted, lost or malformed reply | Authentication outcome unknown; stop |
| Authentication confirmed, change not dispatched | Stop or cancel | Stopped before change |
| Change dispatched | Lost, malformed, untrusted, cancelled or unclassified refusal | Change outcome unknown; stop |
| Change dispatched | Trusted wrong-current/blocked/policy refusal | Unchanged only if the method proves that refusal cannot mutate |
| Change dispatched | Trusted success | Changed |
| Change confirmed | Later cancel, loss or failed status postcheck | Changed; qualify unavailable postcheck separately |

Only authoritative, bounded remaining counts are reported. Zero remaining on a
trusted wrong-current reply is blocked. No classifier branch retries, verifies a
candidate PIN, restores an old value, resumes a sequence or dispatches anything.
In particular, cancellation after dispatch cannot turn an unknown outcome into
an unchanged one, and a failed postcheck cannot turn confirmed change into
failure.

`vaultImpact` describes a future action only. Wrong current, blocked,
authentication unknown, change unknown and confirmed change require invalidating
the explicitly established affected scope before a future operation; early stop
and an affirmative unchanged policy refusal retain it. No automatic PIN retry or
stored-PIN substitution follows any result. A future successful flow may save a
new value only through its normal separate user choice after confirmation.

## App screens

- **Change USB token PIN** is offered for a native ePass2003 or SafeNet user-PIN certificate in a local reader that is ready
  and not busy. The dedicated SafeNet signature PIN cannot be changed there.
- The screen names the token, the holder and the reader, and shows the public status without a PIN: the attempts left
  on SafeNet, only the configured maximum on ePass2003. It checks the new PIN while it is typed. Submitting is the consent.
- The saved PIN of that role is removed before the current PIN is sent. If it cannot be removed, nothing is sent.
- A wrong current PIN is cleared and never sent again by the app. An unknown outcome ends the screen with an
  instruction to check the token.
- Only after a confirmed change can the person choose to save the new PIN on the device.
- **Change saved PIN** is a different action: it replaces only the value kept on the device, never reaches the token,
  works while the token is disconnected, and drops the "checked" mark until the token accepts the new value. The two
  actions are named and explained separately ("Change USB token PIN" / "Change saved PIN") in every app.
- **New PIN with PUK** is a disabled entry marked as not implemented, for tokens and ID cards. No app sends a PUK.

## Evidence still missing

Official holder-change workflows establish that the vendors support legitimate
PIN management, but do not yet close these native acceptance gates:

- ePass COS `40 08 18`: the [Windows vendor capture](../docs/reports/epass2003-pin-change-capture-2026-12-30.md)
  and the reviewed OpenSC 0.27.1 `card-epass2003.c` establish the holder-change
  contract: challenge–response EXTERNAL AUTHENTICATE of the current PIN at ref
  `0x81`, a 2-byte read of `3F00/5015/9F00` (byte 0 = configured maximum), then
  the proprietary `80 E5 04 01` write of `[(max<<4)|max] || SHA1(new padded to
  16)||uint32be(len)` — not an ISO `0x24` operation. A wrong current PIN fails
  at authentication before any change dispatch. The maximum is read-echoed,
  never invented. Still open: non-consuming evidence for OpenSC's case-1 `0x82`
  remaining probe (`63Cx`), the meaning of `9F00` byte 1 and counter direction,
  and the complete issuer PIN policy. The STISC provider's `EP_GetPinInfo` API
  shape exposes user maximum/current bytes and flags but documents none of
  these. The [issuer software change](../docs/reports/epass2003-desktop-hardware-2026-12-29.md#holder-change-and-post-change-acceptance)
  preserved the configured maximum and selected certificate on the tested token.
- ePass COS `40 30 18` (`epass2003-cos403018`): the same commands inside the TDEA channel, from OpenSC's
  single path for both ciphers. There is no vendor capture, no `9F00` read and no change on a physical token yet.
  See [what is unknown](../docs/epass2003.md#pin-change-on-cos-40-30-18).
- md940: local implementation sources describe a user-role old/new operation,
  and the [physical test](../docs/reports/safenet-desktop-hardware-2026-12-29.md#independent-post-change-checks-on-macos)
  established public role and remaining-attempt reporting with OpenSC 0.27.1.
  The [vendor capture](../docs/reports/safenet-pin-change-capture-2026-12-30.md)
  confirmed the change builder (`00 24 00 11 20` + current(16)‖new(16), no
  retry-maximum parameter, no prior VERIFY), a non-consuming GET DATA status
  whose `DF21[0]` is the remaining count in any authentication state, and
  independent user/signature values on the tested issuance: the user change
  succeeded while the signature role refused the same values. The
  [subsequent login refusal](../docs/reports/safenet-desktop-hardware-2026-12-29.md#mac-mpass-authentication-refusal-after-the-opensc-user-change)
  and the vendor's own cross-role probing show why provider counters can
  disagree; never infer linked mode from equal counters, and never assume a
  native user PIN also authorizes a provider operation. The vendor writes
  PIN-dependent cache bytes to minidriver files after a change; a native change
  does not replicate them, so installed-client state may be stale afterwards.
  The complete issuer policy remains open.

With the override off, no implementation is enabled until the applicable evidence is reviewed and the
owner has performed the physical acceptance on that platform.

## Shared fixtures and ports

[`vectors/token-pin-change.json`](vectors/token-pin-change.json) contains synthetic
policy, retry, binding, scope, input and outcome cases. A non-default maximum of
seven tests preservation without suggesting a real token value. Tests in Swift,
Kotlin, modern C# and the actual legacy C# source share these cases. They also
exercise freshness, collection value semantics and dispatch/confirmation
invariants, the eight-digit application minimum, unchanged current-value rules,
stricter issuer limits and incompatible policy rejection. None of these tests
consults hardware or loads a provider.

Sources: `TokenPINManagement.swift`, `TokenPinManagement.kt` and
`TokenPinManagement.cs`. The C# source is shared with .NET Framework 4.6.1.

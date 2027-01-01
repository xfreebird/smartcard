# PIN change

Part of the [integration guide](../18-integration-guide.md). A PIN change is the operation with the most to lose, so it has the strictest rules:
an attached reader, the person in front of the app, one attempt, no retry.

## Where it is offered

| | eID | ePass2003 COS `40 08 18` and `40 30 18` | IDPrime 940, user PIN |
|---|---|---|---|
| Apps and CLI, attached reader | yes | yes | yes |
| New PIN | exactly 8 digits | 8 to 16 digits | 8 to 16 digits |
| Current PIN | exactly 8 characters | 4 to 16 printable characters | 4 to 16 digits |

It is deliberately **not** offered over NFC, through the phone connection, by the browser bridge, MCP, Shortcuts or the unattended service.
Not offered either: the IDPrime signature PIN, the 930 profiles, installed clients, and unblocking with the PUK.

**State of testing.** The eID change was accepted on a real card by the owner. The owner also confirmed real PIN changes on an
ePass2003 and a SafeNet token on all platforms on 30 December 2026. That ePass2003 was COS `40 08 18`; a change on COS `40 30 18` has run on simulated tokens only
([details](../epass2003.md#pin-change-on-cos-40-30-18)). The automated tests use simulators. The token changes are switched on by an owner override for validation (`TokenPINChangeAcceptance.ownerValidating`, the same name in Kotlin and C#).
What is still unknown about the issuer's PIN rules is listed in [token PIN change](../../spec/token-pin-change.md).

## eID: three PINs in order

The card holds three PIN objects that the vendor's software keeps equal: `0A` (qualified signature), `0B` (encryption) and `03` (main PIN, the one
signing uses). The change follows the vendor's order.

```mermaid
sequenceDiagram
    autonumber
    actor P as Person
    participant D as eID driver
    participant C as eID card
    P->>D: Current PIN, new PIN twice
    Note over D: Check both PINs before the reader is opened
    D->>C: Mutual authentication, compare the certificate
    D->>C: GET DATA, read the attempt counters
    D->>C: VERIFY the current PIN, reference 03
    Note over D,C: A wrong PIN stops here and nothing was changed
    loop 0A, then 0B, then 03
        D->>C: SELECT the PIN's application
        D->>C: CHANGE REFERENCE DATA, old and new
        C-->>D: 9000
        D->>C: VERIFY the new PIN
        C-->>D: 9000
    end
    D->>C: GET DATA, read the counters again
    D-->>P: Changed
```

If a step does not answer with a plain success, the driver stops and says which PINs were already changed. Running the
same change again with the same two PINs completes it: an object that refuses the old PIN with at least two attempts left is checked once
against the new one and skipped if it matches.

## Tokens

```mermaid
sequenceDiagram
    autonumber
    actor P as Person
    participant A as App
    participant D as Token driver
    participant C as Token
    P->>A: Current PIN, new PIN twice, consent
    A->>D: Change, with reader and exact certificate
    D->>C: Read the identity again and compare
    D->>C: Read the counter or the configured maximum
    Note over D: Fewer than two attempts known to be left: stop
    D-->>A: About to send the PIN
    A->>A: Delete the saved PIN of this token
    Note over A: If deleting fails, stop. No PIN was sent
    alt ePass2003
        D->>C: Challenge login with the current PIN
        D->>C: Write the new PIN hash, keep the maximum
    else IDPrime 940
        D->>C: CHANGE REFERENCE DATA 11, current and new
    end
    C-->>D: Answer
    D-->>A: Changed, wrong PIN, blocked or unknown
    A-->>P: Result, and an offer to save the new PIN
```

"Unknown" means that the command was sent and no trustworthy answer came back. The app then says so and does not try either PIN. The saved PIN is
deleted before the change so that a crash cannot leave an old PIN behind that would spend an attempt later.

For the ePass2003 the remaining attempts are probed with a login command that carries no data. Whether that is free on every issued token is one of the open questions
in the specification.

"Change **saved** PIN" in the apps is something else: it replaces only the copy on the device.

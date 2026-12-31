# Other entry points

Part of the [integration guide](../18-integration-guide.md). There are many ways to start, and few that can sign.

| Entry point | Can it sign? | Who approves | Where the PIN comes from |
|---|---|---|---|
| App, Sign screen | yes | The person in the app | Prompt, or a saved PIN after unlocking |
| CLI | yes | The person who runs the command | eID: `--pin-stdin`, then `MSIGN_PIN`, then a hidden prompt. Tokens: `--pin-stdin` or the prompt, never `MSIGN_PIN` |
| CLI `server` (macOS, Linux) | yes, for allowed websites | Nobody if a PIN is supplied | The page, then `MSIGN_PIN`, then a dialog on macOS |
| Browser bridge in the apps | yes | The person in the app, or on the phone | As in the app |
| MCP agent | asks only | The person in the desktop app, after seeing the PDF | As in the app, never the agent |
| Shortcuts, Siri, launcher and Assistant | no, they open or prepare | The person in the app | As in the app |
| Finder service, Explorer menu, Open with, Share | no, they queue files | The person in the app | As in the app |
| Unattended Linux service | yes | The operator, once, by configuring it | A systemd credential |

## CLI

`esemnbun` uses an attached reader. It does not use the app's saved PINs, NFC or a phone. A PIN is never an argument. Commands, exit codes and JSON output are in
[cli.md](../../spec/cli.md). A token needs the exact reader name and the full certificate fingerprint for each signature.

`esemnbun server` is the [browser bridge](browser.md) without an app. **With `MSIGN_PIN` set, matching requests sign without a question.** Use it for tests, or use the app.
The Windows CLI has no `server`.

## Agents over MCP

The desktop apps offer [MCP](../../spec/mcp.md) at `http://127.0.0.1:18481/mcp`. The person turns it on, picks one folder and creates a bearer token for each client.

```mermaid
sequenceDiagram
    autonumber
    participant G as Agent
    participant M as MCP listener
    actor P as Person
    participant S as SigningService
    G->>M: prepare_signing: file name, optional stamp and SHA-256
    M->>M: Check token, folder, size and hash, take a snapshot
    M-->>G: job_id, pending
    M->>P: Show the PDF and who asks
    loop Until the job ends
        G->>M: get_job, waits up to 15 seconds
        M-->>G: pending
    end
    P->>M: Approve, choose the stamp, enter the PIN
    M->>S: Sign the same snapshot
    S-->>M: New file in the folder
    G->>M: get_job
    M-->>G: completed, file name and SHA-256
```

The agent cannot choose a card, supply a PIN, approve or name another folder. A batch has 2 to 10 PDFs in one review. An agent must not send a request again on its own, also
after a timeout. With "Phone" chosen, the computer shows the PDF and the phone then asks its owner.

## Shortcuts and file menus

| Platform | What exists | Code |
|---|---|---|
| macOS, iOS | App Shortcuts and Siri: open documents, verify a PDF, prepare a PDF for signing, latest signed document | [`ESemnBunShortcuts.swift`](../../apple/Apps/Shared/AppIntents/ESemnBunShortcuts.swift) |
| macOS | Services in Finder: sign, verify. Open with | [`MoldSignMacApp.swift`](../../apple/Apps/macOS/MoldSignMacApp.swift) |
| iOS | Share extension: saves the files for the app, the person then opens the app. Widget | [`ShareExtension`](../../apple/ShareExtension/ShareViewController.swift) |
| Android | Launcher shortcuts, Assistant, share target, widget | [`AndroidManifest.xml`](../../android/app/src/main/AndroidManifest.xml) |
| Windows | Explorer menu: sign, verify. The verbs start the app with `--sign` or `--verify` | [`Package.wxs`](../../windows/installer/Package.wxs) |
| Linux | Open with, for PDF and XML | [desktop entry](../../linux/data/md.moldsign.MoldSign.desktop) |

They accept a file or a feature name. None accepts a PIN or a permission to sign. See [assistant shortcuts](../15-assistant-shortcuts.md).

## Unattended service on Linux

`esemnbun server --unattended` is for a dedicated computer that signs for known local programs. It is a systemd user unit and is disabled by default.

```mermaid
sequenceDiagram
    autonumber
    actor O as Operator
    participant U as Unattended service
    participant L as Local client
    participant C as Card
    O->>U: Configure one certificate, the PIN and client token hashes
    L->>U: POST /sign/data with a bearer token
    U->>U: Known client? No Origin, no PIN, no file path?
    U-->>L: 201 and a result address
    L->>U: GET the result, same token
    U->>C: Compare the exact certificate
    alt The configured card
        U->>C: VERIFY PIN once, sign
        C-->>U: Signature
        U-->>L: Signed document
    else Another card, wrong PIN or an interrupted check
        U-->>L: Error
        Note over U: Stop signing until the operator<br/>checks the card and restarts the service
    end
```

**Every authorized client can sign without another question while the card is connected.** The PIN is a plain file that only the service account may read. A failed check suspends the
service, so a wrong stored PIN costs one attempt and not three. Never restart it automatically. Setup: [Linux README](../../linux/README.md#unattended-signing-for-local-clients).

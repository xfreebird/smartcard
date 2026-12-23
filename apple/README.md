# Apple application source ownership

`Apps/Shared` contains the shared Apple presentation layer. `Apps/macOS` and `Apps/iOS`
contain the native application shells and integrations; `Helpers/ReaderWatcher` is the
opt-in macOS reader activation utility. The cross-platform Swift protocol
implementation remains in `../swift/MoldSignKit` and is not duplicated into either app.

Responsibilities and dependency boundaries:

- `Shared/Model/AppModel` coordinates observable presentation state and user flows.
- `Shared/Services/Documents` defines independent `CertificateReading`, `DocumentSigning`
  and `DocumentVerifying` ports. Core adapters own security-scoped file access, detached
  file lookup and output policy. A scenario can replace each port independently.
- `Shared/Services/Activity` defines activity persistence independently of signing/UI.
- `Shared/Services/SigningBatchRunner` owns the frozen batch and single-authorization policy.
- `Shared/Services/ReaderMonitor` and `PinVault` expose reader and credential ports.
- `macOS/Startup` manages the system background-item registration, separately from UI and
  signing. The helper observes slot presence only and never constructs a signing service.
- `Shared/Screens` and `Shared/DesignSystem` compose native views and reusable artwork.
- `Shared/Services/L10n.swift` and the string catalog are generated from the shared keyed
  catalog. Use typed `L10n.text(.key)` references; translated prose is never a lookup key.

The app model accepts reader, credential, certificate, signing, verification and activity
implementations through its initializer. Debug demo scenarios bypass hardware and the bridge,
use an in-memory vault/activity store, and optionally use a separate preferences domain.
`MSIGN_DEMO_PREFERENCES_SUITE` must start with `md.esemnbun.qa.`. Release builds ignore it.

See `scripts/README.md` for captures and `Helpers/ReaderWatcher/README.md` for activation.
The App Store configuration excludes the separate helper and uses CryptoTokenKit/container
output/native export. Signing credentials are not part of this source tree.

## User demo mode

The persistent native setting, disclaimer, hardware interlock, mock output behavior and validation
are documented in [DEMO.md](DEMO.md).

## Built-in MCP on macOS (unreleased)

Both standalone and Mac App Store builds run [the MCP server](Apps/macOS/Automation/MCP)
inside the app. It is off by default and inactive in Demo mode. The [Mac setup guide](../website/docs/platforms/macos/automation.md#approve-a-local-automation-request)
covers folder selection and per-client configuration. The app server has no unattended signing mode.

The separate [stdio helper](../spec/mcp.md) `esemnbun-mcp` can verify documents under a configured
`--root` with the Mac app closed. Its [unattended signing policy](../spec/mcp.md#explicit-unattended-signing)
also works independently and requires explicit configuration. Only foreground approval needs
the standalone app running with **Command-line requests → Review signing requests from esemnbun-mcp**
enabled and the helper pointed at the displayed folder with `--broker-directory`. Leave this
switch off for built-in HTTP clients, including clients that run in a terminal.

While eSemnBun is running and MCP is enabled, a local client sends one JSON-RPC message per
HTTP POST to `http://127.0.0.1:18481/mcp`. Send `Content-Type: application/json`, `Content-Length`
and `Authorization: Bearer <token>` on each request. The listener rejects browser `Origin` headers.

Under **Manage MCP… → Add Client…**, choose the **Client app** and a unique **Client name**.

- For Google Antigravity CLI (agy), Claude Code, Cline CLI, Codex, Cursor, Gemini CLI,
  GitHub Copilot CLI, Kiro, OpenCode (2.x) and Zed, click **Create and Copy**. Merge the copied
  configuration into the private file at the path shown in the app. Preserve existing settings.
- For **Other (Streamable HTTP)**, enter the endpoint above in the client first. Click
  **Create and Copy** and paste the entire value into the `Authorization` header. It already
  includes the `Bearer` prefix.

The app copies the secret once and clears it from the clipboard after 60 seconds. Keep it out
of chats and shared files. The app stores only the token hash with the named client. Revoke
individual clients in Settings. Replacing or forgetting the folder revokes every token.

| Tool | Arguments | Result |
| --- | --- | --- |
| `verify_pdf` | `filename` | Offline signature status, count and input SHA-256 |
| `prepare_signing` | `filename`, optional `stamp` | A `job_id` for review of the captured PDF in eSemnBun |
| `get_job` | `job_id` | State and hashes, plus `output_filename` on completion |
| `cancel_job` | `job_id` | Cancels a pending request and returns its state |

All clients share the chosen folder. Use the exact filename of a regular, visible PDF directly
in that folder, up to 32 MiB. Only the requesting client can query or cancel its jobs. Approval
expires after five minutes. Until the outcome is final, both polling and cancellation
return `pending`. Final states are `completed`, `cancelled`, `expired` and `failed`.
The signing method, device state, PIN status and specific signing errors are local to
eSemnBun. A failure to confirm signing gives `SIGNING_NOT_CONFIRMED`. If a signature
was obtained but the file could not be written, the result is `SIGNED_OUTPUT_NOT_SAVED`.
Neither result is a reason to retry automatically. Signing requires review on the Mac and authorization with the selected
card or paired phone. Cancellation cannot undo signing already in progress. Check uncertain
outcomes before retrying.

The app writes `<stem>-semnat-<job_id>.pdf` beside the original without overwriting existing
files. Long names use `document` as the stem. MCP returns metadata only. PINs and PDF bytes
stay out of the protocol.

### Suggest a visible stamp

Omit `stamp` from `prepare_signing` for the default request without a visible stamp.
Use `"stamp": {}` to suggest the default position on the last page. These example
arguments suggest the same stamp on pages 1, 3, 4 and 5, moved to the right on page 3.

```json
{
  "filename": "Contract.pdf",
  "stamp": {
    "pages": "1,3-5",
    "placements": [{"page": 3, "x": 0.54, "y": 0.72, "width": 0.40}]
  }
}
```

- `pages` accepts `"last"` (default), `"all"` or a string of up to 64 comma-separated, one-based
  page numbers or ranges (1,024 UTF-8 bytes). Select up to 512 pages, including for `"all"`.
  Pages must exist and cannot repeat or overlap.
- Measure `x` and `y` from the displayed page’s top left as fractions of its width and height.
  The defaults are `x = 0.06`, `y = 0.72` and `width = 0.40` of the page width. Use
  `0.10 ≤ width ≤ 1`, `x ≥ 0`, `x + width ≤ 1` and `0 ≤ y < 1`. The app calculates height
  for each page and shifts the stamp up if needed.
- The optional `placements` array accepts up to 64 overrides, one per selected page at most.
  Each entry requires exactly `page` (a one-based integer), `x`, `y` and `width`.

The client can suggest only pages, position and width. The Mac review window shows an
editable preview with local artwork preferences and the standard signing reason. The signer
can choose another reason, change the placement or turn off **Show stamp in PDF** before approving.
MCP never discloses the signing method.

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
The App Store configuration uses a sandboxed reader watcher, CryptoTokenKit, container output and native export. Signing credentials are not part of this source tree.

## User demo mode

The persistent native setting, disclaimer, hardware interlock, mock output behavior and validation
are documented in [DEMO.md](DEMO.md).

## Built-in MCP on macOS

Both standalone and Mac App Store builds run [the MCP server](Apps/macOS/Automation/MCP) inside the app. It is off by default and inactive in Demo mode. Open **Settings → General → Local automation → Manage MCP…**, select a dedicated PDF folder and enable MCP. See the [setup guide](../website/docs/integrations/mcp-agents.md) and [protocol contract](../spec/mcp.md).

The separate [CLI](../spec/cli.md) uses a connected reader and does not host MCP. Its `server` command is the browser bridge. No CLI installation, helper process or approval directory is required for MCP.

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
| `get_pdf_folder` | Omit arguments or send `{}` | Current absolute `folder_path`, `max_pdf_bytes` as `"33554432"` and `next_step` |
| `verify_pdf` | `filename` | Offline signature status, count and input SHA-256 |
| `prepare_signing` | `filename`, optional `stamp` and `expected_sha256` | A `job_id` for review of the captured PDF in eSemnBun |
| `prepare_signing_batch` | `documents` in review order | One `job_id` for one review and approval covering all PDFs |
| `get_job` | `job_id` | State and hashes, plus saved filenames and available output paths |
| `cancel_job` | `job_id` | Requests cancellation. Poll the same job for its final state |

After upgrading, reconnect and refresh `tools/list`. Authorized clients can read the folder path.
MCP cannot list the folder or transfer files. A client with its own local file permissions can
copy the requested attachment under a new, unique, visible basename. Treat paths as literal data.
Never overwrite, delete or search other paths. Compare `input_sha256` from `verify_pdf` with the
source hash. Pass the original hash (64 ASCII hexadecimal digits) in `expected_sha256` when
requesting signing. Stop on `PDF_MISMATCH`. On `PDF_UNAVAILABLE`, call `get_pdf_folder`. For
`FOLDER_UNAVAILABLE`, ask the user to check the selection in eSemnBun.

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

The app saves a new signed copy beside each original. Use the returned `output_filename`.
When `get_job` includes an absolute `output_path`, verify the signed bytes against
`output_sha256` before presenting a link or file in the requesting session. If the path is
unavailable, follow `next_step` and ask the user to check the folder. Never sign again to
recover a path or automatically forward the file. MCP returns no PINs or PDF contents.

### Review several PDFs together

Send `prepare_signing_batch` once with 2–10 distinct filenames totaling at most 32 MiB.
The only argument is `documents`. Each entry takes the same fields as `prepare_signing`.
The app checks all inputs before opening one review. Preview each PDF and edit its stamp
separately. Approval covers the entire list. Replace the example hashes with the originals.

```json
{
  "documents": [
    {
      "filename": "agreement-c16fb8da.pdf",
      "expected_sha256": "c318fe778d505acc0c9a87ae1170bb7153aa4c17b162c567ed7db6b7939d817b",
      "stamp": {"pages": "last"}
    },
    {
      "filename": "annex-9acf72e1.pdf",
      "expected_sha256": "9c03052bfe94c03bb1805f36128249d2d20b5025f51b55e7aac6dbab34c58b42"
    }
  ]
}
```

Batch replies put per-file fields inside `documents`, in request order. Each entry includes
`filename` and `input_sha256`. Saved copies add `output_filename` and `output_sha256`, with
`output_path` when available through `get_job`. Inspect individual results even after `failed`
or `cancelled`. Some signed copies may already exist. Never resubmit automatically.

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

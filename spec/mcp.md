# eSemnBun desktop MCP contract

The macOS, Windows and Linux desktop apps host **Model Context Protocol (MCP) over Streamable HTTP**. The app must be running, outside demo mode, with a PDF folder selected and the local MCP server enabled. Each signature needs a local review. A client can suggest a stamp and check the result. It cannot select a signing method, read a card, obtain a certificate, supply a PIN or approve a signature.

For setup and client presets see [Connect an AI agent](https://esemnbun.md/docs/integrations/mcp-agents/). The [CLI](https://esemnbun.md/docs/developers/formats-and-bridge/#reader-only-cli) runs independently with a physical reader. It has no MCP mode. The MoldSign-compatible browser bridge uses separate ports and permissions.

## Granting access

1. Select an existing, dedicated folder. Clients share the current folder and the same four tools. A client with a valid token can check a known filename without another prompt. Signing also requires permission to create a new file in the selected folder.
2. Create a named client in the app. Up to 16 clients can be registered. The app generates a separate 256-bit random bearer token per client and stores its SHA-256 digest. The copied configuration contains the secret. Keep it in private client settings. Creating another client with the same display name is not a way to restore a token.
3. Use the same token for every request concerning the same job. Revoke a client to withdraw its access. Turning off MCP stops the listener. Replacing or forgetting the folder also revokes all client grants. Existing files remain in the folder.

The listener owns in-memory jobs. Restarting the app or listener can discard history. Revocation and cancellation cannot undo an operation that has reached the signer. Check the folder before requesting a replacement signature.

## HTTP binding

Send one UTF-8 JSON-RPC 2.0 object per HTTP POST to `http://127.0.0.1:18481/mcp`. Use HTTP/1.1, the exact host and path, a computed Content-Length and these headers.

```http
Host: 127.0.0.1:18481
Content-Type: application/json
Authorization: Bearer <client-token>
MCP-Protocol-Version: 2025-11-25
```

The token is 64 lowercase hex characters. Never put it in a URL, prompt, log or shared configuration. The local endpoint rejects browser Origin headers and transfer encoding. Headers are bounded to 16 KiB and the body to 64 KiB. No GET event stream, browser CORS, remote listener or session cookie is required. Use a local client that can send the authorization header on every POST.

A missing protocol header is accepted. An unsupported header returns HTTP 400. The supported revisions, in preferred order, are `2025-11-25`, `2025-06-18` and `2025-03-26`. On initialization the app echoes a supported request or offers its preferred revision. Confirm compatibility before proceeding.

```json
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"local-client","version":"1"},"capabilities":{}}}
```

Send `notifications/initialized` without an ID, then request `tools/list`. The server advertises tools only. `ping` and `tools/list` take empty parameters. Notifications return HTTP 202 with no body and have no tool side effects. A tool call needs a string or integer request ID. A job ID is separate from the JSON-RPC ID.

```json
{"jsonrpc":"2.0","method":"notifications/initialized"}
```

```json
{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}
```

## Files and results

Pass the visible PDF basename including its extension, for example `agreement.pdf`. Use a regular file directly in the selected folder, at most 32 MiB. Paths, subdirectories, hidden files, links and non-PDF inputs are rejected. Use short filenames without control characters. There is no folder listing, download, arbitrary output path or XML tool.

An accepted tool call returns a JSON-RPC result with `content[0].type` equal to `text`. Parse `content[0].text` as a JSON object whose values are **strings**. Check the HTTP status, JSON-RPC error, `result.isError`, then the verification status or job state. A successful HTTP response alone says nothing about the validity of a signature. Error results can include a final job state.

### verify_pdf

```json
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"verify_pdf","arguments":{"filename":"agreement.pdf"}}}
```

Verification runs offline without a card. It returns `input_sha256`, `signature_count` and `status`. A result of `valid` means the recognized signatures and content passed the local checks and the chains are trusted locally. `unconfirmed` means the signatures and content passed but at least one chain was not established. `invalid` indicates a signature or integrity failure. `no_recognized_signature` means the validator found no supported signature. Offline checks do not establish current revocation status.

### prepare_signing

```json
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"prepare_signing","arguments":{"filename":"agreement.pdf","stamp":{"pages":"1,3-4","x":0.08,"y":0.62,"width":0.32,"placements":[{"page":3,"x":0.55,"y":0.12,"width":0.30}]}}}}
```

Only `filename` is required. Omit `stamp` to request a signature without a visible stamp. Include `"stamp": {}` to propose an editable stamp on the last page. On macOS and Windows the stamp editor appears only for a proposal. The GNOME editor opens with the stamp off when no proposal is present. The optional fields describe geometry only. The user reviews the actual PDF in eSemnBun and can change the proposed placement or remove the stamp. The app controls its artwork, language and signing settings.

| Field | Allowed values |
| --- | --- |
| `pages` | `"last"`, `"all"`, or a one-based list such as `"1,3-4"`. At most 1,024 bytes of selection text, 64 entries and 512 distinct pages. No duplicates or out-of-range pages. |
| `x`, `y` | Fractions from the top left of the displayed page. Both must be nonnegative. `y` must be below 1 and `x + width` at most 1. |
| `width` | Fraction of page width from 0.1 through 1. The app calculates height for each page, including rotated pages. |
| `placements` | Up to 64 overrides. Each must supply `page`, `x`, `y` and `width` for one selected page, once only. |

Read coordinate defaults from `tools/list`. Unknown arguments, a client-supplied image, reason, identity, PIN or output path are outside the schema. The app reads a snapshot of the selected input. Review and signing use the same bytes. A proposal requires an available signing method in the app and may contact the timestamp service when signing.

### get_job and cancel_job

Preparation returns `job_id`, `input_sha256` and `state`. Use that job UUID and the original client token for status and cancellation. The following UUID is illustrative.

```json
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"get_job","arguments":{"job_id":"1e73eaaf-7990-48d0-bf21-361b74902138"}}}
```

```json
{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"cancel_job","arguments":{"job_id":"1e73eaaf-7990-48d0-bf21-361b74902138"}}}
```

| State | Client action |
| --- | --- |
| `pending` | Wait and poll the same job. The app keeps device and approval stages private. Cancellation may still be in progress. |
| `completed` | Report `output_filename` and `output_sha256`. The signed copy is a new file in the authorized folder, typically `agreement-semnat-UUID.pdf`. Use the returned name for verification. |
| `cancelled`, `expired` | Stop. A fresh request requires a new user decision. |
| `failed` | Show the error and ask the user to check eSemnBun before taking any further action. |

One request at a time can await approval or sign. The review timeout is five minutes. Requests may encounter a short cooldown between prompts. History is bounded. Cancellation is best effort, so continue checking the same job until a final outcome. **Never automatically repeat `prepare_signing`**, even after a timeout or lost response.

## Errors and recovery

| Symptom | Action |
| --- | --- |
| Connection refused | Open the app, check the folder and listener status and ensure only one app instance uses the port. |
| HTTP 401 | Check the private authorization header. Revoke and recreate the client if its token was lost. |
| HTTP 403 | Check the exact host and ensure this is a local MCP client without a browser Origin. |
| `PDF_UNAVAILABLE`, `FOLDER_NOT_WRITABLE` | Check the basename, file restrictions and folder access locally. |
| `INVALID_STAMP` | Review the page selection against the actual PDF. |
| `BUSY` | Allow the current operation to finish. Do not create a second approval request automatically. |
| `JOB_NOT_FOUND` | Confirm the token and job ID. Check the folder and app for a previous result. |
| `SIGNING_NOT_CONFIRMED`, `SIGNED_OUTPUT_NOT_SAVED` | Check locally. A signature may already have been made even if no output file was saved. |

The result contains no PDF bytes, certificate, signer name, private key or signing method. Filenames, hashes and job metadata can still identify a document. Review the agent's own data handling before giving it access.

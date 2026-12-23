---
title: "Use Shortcuts and automation — Mac"
sidebar_label: "Use Shortcuts and automation"
description: "Set up Siri, Spotlight, Handoff and the supported approval workflow."
pagination_prev: "platforms/macos/preferences"
pagination_next: "platforms/macos/help"
---



# Use Shortcuts and automation — Mac

[Platform overview](../macos.md) · [Installation and reader setup](./setup.md)

Set up Siri, Spotlight, Handoff and the supported approval workflow.

## Use Shortcuts and Siri

1. Open Apple **Shortcuts** and create a shortcut. In the action search, choose **eSemnBun**.
2. Add **Open Documents** to open the collection, **Prepare PDF for Signing** to stage a PDF, or **Verify PDF** to inspect PDF signatures offline. Supply a PDF to the file actions; the limit is 32 MiB.
3. Run the shortcut and review the foreground eSemnBun screen. Preparing a PDF does not sign it: connect the intended card and complete the normal Sign/PIN approval yourself.
4. Give the shortcut a memorable name and invoke it through Siri if Siri supports your system language and configuration. Inspect the full verification result in the app, including trust limitations.

The system’s suggested actions, newer Siri search/open presentation and language availability depend on your macOS/SDK version and Siri configuration. Live Siri invocation is not illustrated or claimed as validated here. No shortcut silently signs, changes a PIN or approves a website request.

## Find documents with Spotlight and resume with Handoff

1. Enable discovery in General as illustrated above. Sign an eligible app-owned PDF/XML and keep its file readable.
2. Open Spotlight with **⌘Space**, search its filename and select the eSemnBun result. The app opens the corresponding saved-document details when the entry is still eligible.
3. To resume on another Apple device, keep both devices signed into the same Apple Account with Bluetooth, Wi-Fi and Handoff enabled. Open Documents in eSemnBun, then use the system’s Handoff entry on the other device.
4. Handoff resumes **Documents navigation only**. It does not copy the file, transfer a PIN or continue a pending signature. Independently move the file through your chosen file-sharing method if needed.

Spotlight indexing is opt-in and limited; a file written beside its source by the standalone app is not automatically eligible.

## Approve a local automation request

### Connect a client to the built-in MCP server

**Unreleased.** The standalone and Mac App Store builds include this option. It’s off by default and works only while eSemnBun is running with Demo mode off. You don’t need the CLI.

1. Open **Settings → General → Local automation → Manage MCP…**. Click **Choose Folder…** and select a dedicated folder. All clients share it. Place PDFs up to 32 MiB each directly in that folder.
2. Turn on **Enable MCP on this Mac**. Wait for **Running** before connecting a client.
3. Click **Add Client…** and choose your app from the **Client app** menu. Enter a unique **Client name** you’ll recognize on signing requests or keep the suggested name if one appears.
4. Follow the instructions for your app below. eSemnBun copies the secret token only once and clears it from the clipboard after 60 seconds. Keep it out of chats and shared files.
   - For Google Antigravity CLI (agy), Claude Code, Cline CLI, Codex, Cursor, Gemini CLI, GitHub Copilot CLI, Kiro, OpenCode (2.x) or Zed, open the private configuration file at the path shown. Click **Create and Copy** and merge the copied configuration into the file, keeping your existing settings.
   - If you chose **Other (Streamable HTTP)**, copy `http://127.0.0.1:18481/mcp` first. In the client, select Streamable HTTP, paste the server URL and add an `Authorization` header. Click **Create and Copy** in eSemnBun. Paste the entire copied value into that header. It already includes `Bearer`.
5. For signing, select your card reader or paired phone in eSemnBun and have your card ready. Ask the client to verify a PDF offline or prepare it for signing. Give the exact filename, such as `Contract.pdf`, without a folder path.

Signatures have no visible stamp by default. If you ask for one, the client can suggest only the pages, position and width.

> Prepare `Contract.pdf` for signing. Place a stamp near the bottom left of the last page, 40% of the page width.

### Review an MCP signing request

1. In **Review signing request** on the Mac, check the client name, each PDF page and the selected signer. Click **View details** to inspect the SHA-256 hashes of the PDF and signing certificate. You have five minutes to approve.
2. If the client suggested a stamp, edit it directly in the preview. Change the pages, drag the stamp to move it or drag a corner to resize it. The preview uses your local picture settings and the standard signing reason unless you choose another. Turn off **Show stamp in PDF** to sign without it.
3. Click **Reject** for an unexpected request. To sign, click **Approve signing** and follow the prompts in eSemnBun. If you selected **Phone**, confirm and enter your PIN on the phone.
4. Look for `Contract-semnat-<job_id>.pdf` beside the original. Existing files stay intact. If the outcome is unclear, check the folder before requesting another signature.

Only the requesting client can check the status or ask to cancel. The status stays `pending` until the outcome is final. Cancellation can’t undo signing already in progress.

Only eSemnBun shows your signing method, device status and PIN status. MCP never returns your PIN or the PDF contents. The client may share filenames, hashes and results with its provider.

Disconnect the client when finished. If you lose the token, choose **Revoke…** and add the client again. Changing the folder or choosing **Forget Folder…** turns off MCP and revokes all clients’ access.

### Approve requests from the CLI

The separate `esemnbun-mcp` helper can verify documents in a folder configured with `--root` while the Mac app is closed. [Unattended signing](../macos-cli/unattended.md) also works independently and requires its own explicit setup.

To review each PDF on the Mac, keep the standalone edition running. Under **Local automation → Command-line requests**, turn on **Review signing requests from esemnbun-mcp**. Pass the displayed folder to the helper with `--broker-directory` as shown in the [macOS CLI guide](../macos-cli/approval.md). Review the PDF, hash and identity before approving.

Leave this switch off for the built-in HTTP server, even if your client runs in a terminal.

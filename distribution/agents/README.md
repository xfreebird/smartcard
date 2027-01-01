# eSemnBun desktop MCP examples

Start with [Connect an AI agent](https://esemnbun.md/docs/integrations/mcp-agents/). The eSemnBun desktop app hosts the MCP server on macOS, Windows and Linux. Keep the app open while using the agent.

In eSemnBun, select a dedicated folder for PDFs, enable MCP and add a client. Copy its configuration into that client's private local settings. The bearer token is a secret. Never paste it into a prompt, commit it to a repository or use a shared team configuration. Each client needs its own token. Revoke the client in eSemnBun if its configuration leaks.

The ZIP contains 20 example configurations with placeholder tokens and two optional skills. Follow your client's instructions to install a skill if supported. Opening the ZIP grants no access. Every signing request requires your approval.

- [Document skill](skills/esemnbun-documents/SKILL.md): use the MCP tools safely. The desktop app shows the PDF before you approve.
- [Command-line skill](skills/esemnbun-cli/SKILL.md): use the `esemnbun` command instead of MCP. For a signature its helper opens a window where you type the PIN. The agent does not see it.

## Using a PDF attachment

All authenticated clients can discover the selected folder's absolute path with `get_pdf_folder`. A local path may include your username. MCP does not grant the client filesystem permissions or transfer the PDF. A client that knows a filename can request a report containing signer names and certificate details without another prompt. Use a folder dedicated to files you intend to share with these clients.

If the client can access the attachment and the selected folder, it can copy the requested PDF there under a unique name. The copy stays in that folder. If the client cannot do this, place the PDF there yourself and give it the exact filename. Keep the PDF directly inside the folder and within 32 MiB.

For example, ask the agent to “Check the attached PDF, then ask me to sign that exact copy with a stamp on the last page.” The skill compares the files' SHA-256 hashes and sends the checked digest with the signing request. Review the PDF and the stamp in eSemnBun.

## Checking existing signatures

Ask “How many signatures does this PDF have, and did they pass the offline checks?” The skill reports the total and overall result. To investigate a problem, ask which signature failed, whether its signed content changed or whether the app could establish trust in its certificate chain. The report covers all recognized signatures and includes individual details for the first 100 in order.

The skill shares personal details only on request. The app checks the PDF offline. It does not check for current certificate revocation or verify the timestamp authority's signature. A displayed time alone cannot establish when the document was signed.

## Signing several PDFs together

Ask the agent to “Prepare the agreement and its annex for signing together. Put a stamp on the last page of the agreement only.” The agent can use `prepare_signing_batch` for 2–10 PDFs with distinct filenames, up to 32 MiB in total. The app checks all files, then opens one review. Preview each PDF and adjust its stamp. One approval signs the entire list.

## Finding signed copies

The agent calls `get_job` immediately for a pending request. The app waits up to 15 seconds and responds sooner when the result is ready. The agent keeps checking the same job without adding delays. You can approve the request in eSemnBun as soon as you finish reviewing it.

Before returning a link or file, the agent checks the signed file at `output_path` against `output_sha256`, ignoring upper and lower case in the hash. If the path is unavailable or the check fails, look for the returned filename in your selected folder. If signing stops early, some PDFs may already be signed. Check the reported copies before deciding what to do next. The skill never resubmits the batch automatically.

[MCP contract and limits](https://esemnbun.md/packages/mcp.md)

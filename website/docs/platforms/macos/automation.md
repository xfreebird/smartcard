---
title: "Use Shortcuts and Siri — Mac"
sidebar_label: "Use Shortcuts and Siri"
sidebar_position: 13
description: "Open documents, prepare a PDF or check a signature from Shortcuts, Siri and Spotlight."
pagination_prev: "platforms/macos/preferences"
pagination_next: "platforms/macos/help"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Use Shortcuts and Siri

Open documents, prepare a PDF or check a signature from Shortcuts, Siri and Spotlight.

<div className="guide-needs">

**You need**

- The Shortcuts app from Apple

</div>

1. Open **Shortcuts**, create a shortcut and search for **eSemnBun**.
2. Add an action: open your documents, prepare a PDF for signing, or verify a PDF.
3. Give the shortcut a name. You can then start it with Siri.

A shortcut never signs by itself. You always check the document and enter the PIN in the app.

## Find signed documents with Spotlight
In **Settings**, turn on **Find signed documents in Siri and Spotlight**. Only the names and dates of the documents are used, not their content.

## Let an AI assistant prepare documents
Assistants such as Claude Code or Cursor can ask eSemnBun to verify or prepare a PDF. You approve every signature yourself. See [Connect an assistant](/docs/integrations/mcp-agents/).

<GuideScreenshot src="/img/guide/macos/en/mcp-review.png" alt="Let an AI assistant prepare documents" steps={[{"x": 85.06, "y": 94.12, "w": 13.74, "h": 3.85, "text": "Check the document, then approve or reject the request."}]} />

---
title: "Lock a file with a password — Linux"
sidebar_label: "Lock a file with a password"
sidebar_position: 11
description: "Encrypt a file before sending it, and open an encrypted file you received."
pagination_prev: "platforms/linux/documents"
pagination_next: "platforms/linux/preferences"
---

import GuideScreenshot from '@site/src/components/GuideScreenshot';

# Lock a file with a password

Encrypt a file before sending it, and open an encrypted file you received.

<div className="guide-needs">

**You need**

- The file. No card is needed for a password

</div>

## Lock a file
In **Documents**, choose **Protect files**.

<GuideScreenshot src="/img/guide/linux/en/protect-password.png" alt="Lock a file" steps={[{"x": 30.3, "y": 26.8, "w": 39.2, "h": 6.1, "text": "Choose the file."}, {"x": 30.6, "y": 41.9, "w": 9.2, "h": 4.1, "text": "Type a password you have not used elsewhere."}, {"x": 28.8, "y": 83, "w": 42.4, "h": 6.5, "text": "Choose **Encrypt**. A locked copy is created and the original stays."}]} />

Send the file and the password separately, for example the file by email and the password by phone. A lost password cannot be recovered.

## Open a locked file
Choose **Decrypt**, then the file you received, and type its password.

<GuideScreenshot src="/img/guide/linux/en/protect-decrypt.png" alt="Open a locked file" steps={[]} />

If the file was locked for your certificate instead of a password, you need the card or token that holds its key.

## Delete a file from this computer
Choose **Remove file** and the file, then confirm. It does not go to the trash. Backups and other copies are not affected.

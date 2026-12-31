---
title: "Lock a file with a password — Android phone"
sidebar_label: "Lock a file with a password"
sidebar_position: 11
description: "Encrypt a file before sending it, and open an encrypted file you received."
pagination_prev: "platforms/android/documents"
pagination_next: "platforms/android/preferences"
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

<GuideScreenshot src="/img/guide/android-phone/en/protect-password.png" alt="Lock a file" steps={[{"x": 8, "y": 27, "w": 83.5, "h": 6.5, "text": "Choose the file."}, {"x": 8, "y": 55, "w": 83.5, "h": 15.5, "text": "Type a password you have not used elsewhere."}, {"x": 40.5, "y": 88.76, "w": 19.33, "h": 4.31, "text": "Choose **Encrypt**. A locked copy is created and the original stays."}]} />

Send the file and the password separately, for example the file by email and the password by phone. A lost password cannot be recovered.

## Open a locked file
Choose **Decrypt**, then the file you received, and type its password.

<GuideScreenshot src="/img/guide/android-phone/en/protect-decrypt.png" alt="Open a locked file" steps={[]} />

If the file was locked for your certificate instead of a password, you need the card or token that holds its key.

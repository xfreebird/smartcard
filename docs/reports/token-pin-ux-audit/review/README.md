# Cards, USB tokens and PIN entry

## Find a device on Mac

In **Settings → Cards & tokens**, use **Connected devices** to inspect the current device, save a PIN or pair a phone. Use **USB tokens** to manage support and saved token PINs, even with the token disconnected. **Saved ID cards** contains local identity records and their locking preferences.

**Add ID card** previously showed a ready USB token, an instruction to leave a card inserted and no way forward. Its title wrapped inside the source picker. The title now has its own line. The picker offers **Card reader** and **Phone**. Only an ID card can be selected for an identity read. A token can be viewed without registering an ID. Opening this sheet leaves the chosen signer alone.

| Mac settings | Add ID card with a USB token attached |
| --- | --- |
| ![Cards and tokens](mac-devices-en.png) | ![Add ID card](mac-add-id-token-en.png) |

See [Romanian](mac-devices-ro.png), [Russian](mac-add-id-token-ru.png) and a [mixed reader with a USB token](mac-add-id-mixed.png). The settings fixtures use fixed canvases.

## Sidebar and installed clients

The sidebar shows the selected device, status, count and signer separately. At 190 points, a long name can use two lines. The count includes devices with a selected certificate. The installed-client controls are indented under their permission switch. Links stay available before granting permission. Both captures use a fictional test identity or an isolated settings form.

| Mixed devices | Installed clients |
| --- | --- |
| ![Mac sidebar with two devices](mac-sidebar-mixed-en.png) | ![Mac client settings with links](mac-client-links-en.png) |

Also checked the [Romanian sidebar](mac-sidebar-mixed-ro.png), [Russian sidebar](mac-sidebar-mixed-ru.png), [Romanian links](mac-client-links-ro.png) and [Russian links](mac-client-links-ru.png). The Russian status uses two lines at minimum width. The number stays together with its icon.

## USB token dates

The expiry uses the same day, month and year as the ID card. In the Android fixtures, the [phone layout](android-token-phone.png) and [compact Russian layout](android-token-ru-320.png) keep the organization separate from the holder and the expiry aligned opposite the signing status.

## Sign a document

The SafeNet user PIN appeared three times in the old prompt. The new form shows who will sign, what they will sign, and which PIN to enter. The label and accepted format stay in place while typing. A malformed paste remains masked for correction. Sign stays disabled until the value is valid.

| Previous Mac panel · 480 × 472 pt | Current Mac panel · 440 × 355 pt |
| --- | --- |
| ![Previous SafeNet prompt](before-mac.png) | ![New SafeNet prompt](safenet-user-one-doc-en-light.png) |

The application uses separate PIN roles. A [signature PIN with a retry warning](safenet-signature-warning-ro-dark.png) is distinct from the user PIN. The [earlier MPass provider prompt](mpass-provider-en-light.png) shows the origin and provider and warns that the PIN can differ from PDF signing. This capture predates optional storage. The newer form offers a separate provider account and still needs an updated capture. [Manual saving](manual-save-fields-en-light.png) requires confirmation. See also the [eID boxes](eid-one-doc-en-light.png), [ePass2003 batch](epass-multi-long-name-en-light.png), [long Russian identity](safenet-long-wrapping-ru-dark.png) [iOS user PIN](ios-user.png) and [Android signature PIN](android-signature.png).

## Evidence and limits

The comparison uses an offscreen AppKit panel with the application's SwiftUI view, fixed sizing and fictional data. The panel test measures its natural size. The manual-save capture exercises the fields in a fixture. Android uses a Compose component test. These checks cover presentation and input handling. They do not authenticate to MPass, change a PIN or prove hardware or biometric support. The owner's screenshots and credentials are excluded.

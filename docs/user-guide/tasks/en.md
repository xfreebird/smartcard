=== setup
title: Get ready to sign
desc: Install eSemnBun, connect your card or token and check that it is recognised.
need: Your electronic identity card or USB token | Its signing PIN | :desktop: A USB card reader, or a phone with eSemnBun | :ios android: Nothing else if your phone has NFC | :ipad android-tablet: A USB card reader and, if needed, a USB-C adapter
:::if macos
1. Install eSemnBun from the **Mac App Store**, or download the DMG from [Downloads](/downloads/) and drag the app to **Applications**. Both work on Intel and Apple silicon with macOS 15 or later.
:::
:::if windows
1. Install eSemnBun from **Microsoft Store**, or download the MSI from [Downloads](/downloads/) and open it. You need Windows 10 or later.
:::
:::if windows7
1. Go to [Downloads](/downloads/) and take the **Windows 7** installer: **x64** for 64-bit Windows, **x86** for 32-bit. It also works on Windows 8 and 8.1.
2. Windows 7 needs Service Pack 1 and .NET Framework 4.6.1 or later. If the installer says something is missing, run Windows Update first.
:::
:::if linux
1. Open [Downloads](/downloads/) and take the package for your system: **DEB** for Ubuntu and Debian, **RPM** for Fedora, or **Flatpak** for other distributions.
2. The DEB and RPM packages install the smart card service for you. With Flatpak, install `pcscd` and `ccid` from your distribution.
3. On Fedora, Ubuntu and Debian you can add the eSemnBun package repository instead, with the commands under the Linux downloads. What you install from it then updates with your system.
:::
:::if ios ipad
1. Install eSemnBun from the **App Store**.
:::
:::if android android-tablet
1. Install eSemnBun from **Google Play**, or download the APK from [Downloads](/downloads/).
:::

## Connect your card
:::if desktop
Plug in the reader and insert the card with the chip facing in. A USB token goes straight into the computer. No PIN is asked at this point.
:::
:::if ios android
With NFC there is nothing to connect: you hold the card to the phone only when you sign. A USB reader or token also works, with an adapter if needed.
:::
:::if ipad android-tablet
Connect the reader to the tablet and insert the card. A USB token goes straight into the tablet, with an adapter if needed.
:::
@shot connect
{Sign|Sign documents} | Open **{Sign|Sign documents}**.
@shot sign-empty
#card | Check the name on the card. A green dot means it is ready to sign.
{Choose files…|Choose a document|Add files} | Now choose your first document.

:::if desktop
> **No reader?** Your phone can read the card instead. See [Sign with your phone](phone).
:::
:::if windows7
> **The card is in the reader but is not detected?** Windows 7 can miss a card that was already inserted. Take it out and put it back.
:::
Next: [Sign a document](signing).

=== signing
title: Sign a document
desc: Sign a PDF or another file with your card or token, step by step.
need: Your card or token, [connected](setup) | Your signing PIN | An internet connection, for the time stamp
anim: sign
You get a new, signed copy. The original stays as it was.

## Add the document
:::if desktop
@shot sign
#card | Check that this is the card you want to sign with.
{Choose files…|Add another document|Add files} | Choose files. You can add several and sign them together.
contract.pdf | Check the name of each document.
#sign-button | Choose **{Sign}**.
:::
:::if mobile
@shot sign-empty
{Choose a document} | Choose the document. You can pick several and sign them together.
@shot sign
contract.pdf | Check the name of each document.
#card | Check that this is the card you want to sign with.
#sign-button | Choose **{Continue}**.
:::

:::if desktop
You can also drag files into the window.
:::
:::if mobile
You can also open a file in another app and share it to eSemnBun.
:::

## Enter the PIN
@shot pin
contract.pdf | Check the document one last time.
#pin-field | Enter your signing PIN. It is not the password of your device.
#pin-sign | Choose **{Sign}**.

:::if ios android
With **NFC**, hold the card flat against the phone when asked and keep it still until the scan ends. One scan signs all the documents.
:::
> **Stop after a wrong PIN.** Three wrong attempts in a row block the card. The app never tries again on its own.

## Get your signed document
@shot success
contract-semnat.pdf | This is the signed copy. Its name ends in **-semnat**.
#share | Open, save or send it from here. You also find it later in [Documents](documents).

## Which files can I sign?
| You add | You get | What to send |
| --- | --- | --- |
| A PDF | A PDF with the signature inside | Only the signed PDF |
| Any other file | A separate signature file (.xml) | The .xml **and** the original file |

Keep the suggested format unless the recipient asks for another one. To add a visible mark on the page, see [Add a stamp](stamp).

## Someone else signed it first?
eSemnBun shows who already signed a PDF before you add your signature. Your signature is added next to theirs, and theirs stay valid.
@shot sign-signers
#signers | The people who signed before you. Open a name to see the details.

=== stamp
title: Add a stamp to a PDF
desc: Show a visible stamp with your name and the date on the pages you choose.
need: A PDF [added in Sign](signing)
A stamp is optional. The signature is valid without it, and a stamp alone does not prove that a document was signed.
:::if desktop
Under the document, choose **{No stamp|Stamp off|Without stamp}**.
:::
:::if mobile
Open the **⋯** menu of the document and choose **{Add stamp|Add a stamp|Add stamp…|Stamp}**.
:::
@shot stamp
{Visible stamp|Show stamp|Visible stamp on PDF} | Turn the stamp on.
#stamp | Drag the stamp where you want it. Drag a corner to change its size.
{Selected page only|This page only|All pages|Page} | Choose the pages: one, all, or a list such as 1, 3, 5-7.
{Apply|Save|Done} | Save, then sign as usual.

## Put it in a different place on one page
Turn off **{Same place on every page}**, open that page and move its stamp. The other pages keep theirs.

## Change how the stamp looks
Open **{Settings|Preferences}** and then **{Stamp|Visible stamp}**. You can use the coat of arms, your own picture or no picture, choose the reason, and hide the “Signed with eSemnBun” line.
@shot stamp-settings

=== phone
only: desktop
title: Sign with your phone
desc: Use your phone as the card reader of this computer, over Bluetooth.
need: An iPhone or Android phone with eSemnBun | Bluetooth turned on, on both devices | Your card
anim: phone
No card reader? Your phone reads the card and sends back only the signature. The documents stay on the computer and the PIN stays on the phone.
:::if windows7
> **Windows 7 needs a special Bluetooth adapter.** Ordinary ones do not work. You need a BLED112, or an adapter with a Broadcom chip and Broadcom's Bluetooth LE software. This option is experimental: a card reader or USB token is simpler.
:::

## Connect the phone once
In **{Sign}**, choose **{Phone}**, then **{Connect a phone…}**.
@shot phone-scan
#qr | **iPhone:** open Camera, point it at the code and tap the eSemnBun link. **Android:** in eSemnBun, open **Settings → Sign on a computer → Connect a computer** and scan the code.
@shot phone-code
#code | Type these six digits on the phone. That is all: next time it connects by itself.

## Sign
@shot sign-phone
#phone-status | Keep eSemnBun open on the phone until this shows that it is connected.
1. Add the document on the computer and choose **{Sign}**.
2. On the phone, check the request, enter the PIN and hold the card to the phone.

Websites that ask for a signature use the phone too, while **{Phone}** is selected.

## If it does not connect
| What happens | What to do |
| --- | --- |
| The phone is not found | Open eSemnBun on the phone, keep its screen on and turn Bluetooth on. |
| The code expired | It lasts five minutes. Choose **{Connect a phone…}** again. |
| You changed your phone | Choose **{Phone options}** and forget the old one, then connect the new one. |

=== computer
only: mobile
title: Sign on a computer with this device
desc: Turn this phone or tablet into the card reader of your computer.
need: eSemnBun on your computer (Mac, Windows or Linux) | Bluetooth turned on, on both devices | Your card
The computer sends only the names of the documents and a code to sign. The documents stay on the computer and your PIN stays here.

## Connect the computer once
1. On the computer, open eSemnBun, choose **Sign**, then **Phone** and **Connect a phone…**. It shows a QR code.
:::if ios ipad
2. Open **Camera**, point it at the code and tap the eSemnBun link.
:::
:::if android android-tablet
2. Here, open **{Settings|Preferences}**, then **{Sign on a computer}** and **{Connect a computer}**, and point the camera at the code.
:::
@shot phone-code
#code | Type the six digits shown on the computer.

## Sign
1. Keep eSemnBun open on this device.
2. Start signing on the computer.
3. Check the document and the computer name here, enter the PIN and present the card.

Refuse any request you did not start. To disconnect a computer, open **{Settings|Preferences}**, then **{Sign on a computer}**, and forget it.

=== usb-tokens
title: Sign with a USB token
desc: Use an ePass2003 or SafeNet eToken to sign documents and log in on websites.
need: An ePass2003 or SafeNet eToken (IDPrime) with a signing certificate | The token’s PIN
:::if windows7
> **SafeNet on Windows 7 needs its driver.** If it is missing, the app tells you and links to the download.
:::
:::if ios ipad android android-tablet
Connect the token to the USB port, with an adapter if needed, and choose **{Card reader or USB token|With a card reader or USB token|USB reader or token}** in **{Sign}**.
:::
:::if android android-tablet
Android asks for permission to use the token. Choose to allow it.
:::
:::if desktop
@shot sign-token
#card | Check the name on the token. Swipe or use the arrow if you connected more than one.
#sign-button | Add the document and choose **{Sign}**, as with a card.
:::
:::if mobile
@shot sign-token
#card | Check the name on the token. Swipe or use the arrow if you connected more than one.
#sign-button | Add the document and choose **{Continue}**, as with a card.
:::

Your token works for these tasks:

- [Sign documents](signing)
- [Log in with MPass and sign on websites](browser)
- [Save or change the PIN](pin)

## The token does not appear
1. Open the USB token settings and check that **{USB tokens}** is on.
2. Unplug the token, wait a few seconds and plug it back in.
3. Check that your model is on the list of [supported devices](/devices/). Two tokens with the same name can work differently.
@shot tokens
{USB tokens} | Turn on support for USB tokens.

=== verification
title: Check a signed document
desc: See who signed a document, when, and whether it was changed afterwards.
need: The signed file. No card, PIN or internet connection
anim: verify
@shot verify-empty
{Verify} | Open **{Verify}**.
{Choose files…|Choose a document|Choose a file|Choose file|Add files} | Choose the signed document.
@shot verify
#verdict | Read the result.
#signer | Open a signer to see the details.

## What the result means
| Result | What it means | What to do |
| --- | --- | --- |
| Valid | The signature is genuine and the document was not changed. | Check that the signer is the person you expected. |
| Invalid | The document was changed after signing, or the signature is damaged. | Do not rely on it. Ask for the document again. |
| Not confirmed | The signature may be fine, but the app cannot confirm the issuer or needs the original file. | Read the explanation shown and follow the next section for .xml files. |
| No signature | The file has no electronic signature. A scanned signature or a picture of a stamp does not count. | Ask for the signed file. |
@shot verify-invalid
#verdict | An example of a document changed after it was signed.

## Check an .xml signature
An .xml file holds only the signature. When the app asks for the original document, choose the exact file that was signed, unchanged.

> The check works offline. It does not tell you whether the certificate was cancelled later.

=== browser
title: Log in and sign on websites
desc: Use your card or token with MPass, MSign, EVO and other public services.
need: Your card or token, [ready](setup) | Its PIN
:::if macos linux
You can use the browser inside eSemnBun or your usual one, such as Chrome, Firefox or Edge.
:::
:::if windows
You can use the browser inside eSemnBun or your usual one, such as Edge, Chrome or Firefox.
:::
:::if windows7
eSemnBun works together with the browser installed on your computer. Keep the app open while you use the website.
:::
:::if mobile
Open the website inside eSemnBun, so that it can use your card.
:::
@shot browser
{Browser} | Open **{Browser}**.
MPass | Choose the service, or type its address.

1. On the website, choose the login or signature with an **electronic signature**.
2. eSemnBun shows who is asking and what will be signed.
@shot browser-consent
msign.gov.md | Check the website.
contract.pdf | Check the document.
#approve | Continue only if you started this. Then enter the PIN and return to the website.

:::if desktop
## Use your usual browser
Keep eSemnBun running and check in the settings that the browser connection is on.
@shot browser-settings

| What happens | What to do |
| --- | --- |
| The website finds no card | Connect the card, then reload the page. If the browser asks to access your local network, allow it. |
| Another program uses the connection | Close MoldSign, then try again. |
:::if macos windows linux
| It still does not work | Open the website in the **{Browser}** page of eSemnBun. |
:::
:::

=== pin
title: Save or change your PIN
desc: Sign without typing the PIN each time, or change the PIN of your card or token.
need: Your current PIN | :mobile: To change the PIN: the card in a USB reader, not NFC
anim: pin

## Save the PIN on this device
:::if macos windows mobile
When you sign, turn on **{Remember PIN|Remember PIN (Windows Hello)}** before you confirm. Next time, you confirm with your fingerprint, face or device password.
:::
:::if linux
When you sign, turn on **{Remember PIN|Remember PIN (Windows Hello)}** before you confirm. Next time, you only confirm the signature. Your PIN stays in the keyring of your Linux account, so lock the computer when you leave it.
:::
:::if windows7
When you sign, tick the option that saves the PIN for your Windows account. Next time, choose the saved PIN and confirm with your fingerprint. Without a fingerprint reader, you can allow the use of the saved PIN through your Windows account only. In that case, lock the computer when you leave it.
:::
@shot pin
{Remember PIN|Remember PIN (Windows Hello)} | Keep the PIN on this device, protected.

Saving a PIN here does not change it on the card. You can delete it at any time from [your saved cards](saved-cards) or the USB token settings.

## Change the PIN
Connect the card or token, open its **⋯** menu and choose to change the PIN.
@shot pin-change
{Current PIN} | Type the PIN you use now.
{New PIN} | Type the new PIN, then repeat it.
#pin-change-button | Confirm, and leave the card or token connected until it is done.
@shot pin-changed

| Device | New PIN |
| --- | --- |
| Identity card | Exactly 8 digits |
| ePass2003 or SafeNet token | 8 to 16 digits |

If the PIN was saved here, eSemnBun deletes the old one. Save the new one when it offers to.

## Forgot the PIN, or is it blocked?
eSemnBun cannot unblock a PIN. Do not guess: each wrong attempt brings you closer to a blocked card.
- **Identity card:** go to the public services centre that issues identity cards.
- **USB token:** contact the company that issued it.

=== saved-cards
title: Keep your cards in the app
desc: Save your card with its photo, choose the default one and manage its PIN.
need: Your identity card
A card is added to the list after you sign with it. You can also add it yourself, without a PIN.
@shot cards
#first-card | Open a card to see its certificate, photo and saved PIN.

## Add the photo and details
1. Open the card and choose to add its details.
2. Scan the three lines at the bottom of the back of the card, or type the card number, the birth date and the expiry date.
:::if desktop
3. Put the card back in the reader and leave it there until the photo appears.
:::
:::if ios android
3. Hold the card to the phone, or put it in the USB reader, until the photo appears.
:::
:::if ipad android-tablet
3. Put the card in the USB reader and leave it there until the photo appears.
:::
4. Check the preview and save. The copy is protected and stays on this device.
@shot card-details

The photo is optional. You can sign without it.

## Remove a card
Open the card and choose to remove it. This deletes its photo and saved PIN from this device. Your signed documents stay.

=== documents
title: Find and send signed documents
desc: Open, share or check again the documents you signed.
need: Nothing. Your card is not needed here
@shot documents
{Documents|Files} | Open **{Documents|Files}**.
#first-document | Choose a document to see its signatures, open it or send it.
@shot details

- **PDF:** send only the signed PDF.
- **.xml signature:** send it together with the original file.

:::if macos
Signed copies are saved next to the original. The Mac App Store edition keeps them in the app; choose a folder in **{Settings|Preferences}** to also save copies there.
:::
:::if android android-tablet
Signed files are also in the **Downloads/eSemnBun** folder of your device.
:::

## Clear the history
Open **{History}** and clear the list. This removes only the list of operations. Your documents stay.

=== protect
title: Lock a file with a password
desc: Encrypt a file before sending it, and open an encrypted file you received.
need: The file. No card is needed for a password

## Lock a file
In **{Documents|Files}**, choose **{Protect files}**.
@shot protect-password
{Choose file|Choose file…|Choose a file|Choose a file…} | Choose the file.
{Password} | Type a password you have not used elsewhere.
#protect-button | Choose **{Encrypt}**. A locked copy is created and the original stays.

Send the file and the password separately, for example the file by email and the password by phone. A lost password cannot be recovered.

## Open a locked file
Choose **{Decrypt}**, then the file you received, and type its password.
@shot protect-decrypt

If the file was locked for your certificate instead of a password, you need the card or token that holds its key.
:::if desktop

## Delete a file from this computer
Choose **{Remove file}** and the file, then confirm. It does not go to the trash. Backups and other copies are not affected.
:::

=== preferences
title: Change the settings
desc: Language, appearance, stamp, automatic start and demo mode.
need: Nothing
@shot settings

| You want to | Where |
| --- | --- |
| Change the language or the light or dark look | **{Settings|Preferences}** |
| Change the stamp or the reason | **{Settings|Preferences}** → **{Stamp|Visible stamp}** |
| Manage cards, tokens and saved PINs | [Your cards](saved-cards), [USB tokens](usb-tokens) |
| Try the app without a card | Turn on **{Demo mode}** |
:::if desktop
| Open the app when you connect a card | The start options in **{Settings|Preferences}** |
| Sign on websites from any browser | [Browser connection](browser) |
:::

> **Demo mode uses made-up cards.** What you sign with it has no value. Turn it off before you sign real documents.

:::if desktop
## Close or quit
When you close the window, eSemnBun can keep running, so that websites can ask for a signature. To stop it completely, choose **{Quit|Exit|Quit eSemnBun}** from its icon or menu.
:::

=== automation
only: macos ios ipad
title: Use Shortcuts and Siri
desc: Open documents, prepare a PDF or check a signature from Shortcuts, Siri and Spotlight.
need: The Shortcuts app from Apple
1. Open **Shortcuts**, create a shortcut and search for **eSemnBun**.
2. Add an action: open your documents, prepare a PDF for signing, or verify a PDF.
3. Give the shortcut a name. You can then start it with Siri.

A shortcut never signs by itself. You always check the document and enter the PIN in the app.

## Find signed documents with Spotlight
In **{Settings|Preferences}**, turn on **{Find signed documents in Siri and Spotlight}**. Only the names and dates of the documents are used, not their content.
:::if macos

## Let an AI assistant prepare documents
Assistants such as Claude Code or Cursor can ask eSemnBun to verify or prepare a PDF. You approve every signature yourself. See [Connect an assistant](/docs/integrations/mcp-agents/).
@shot mcp-review
#approve | Check the document, then approve or reject the request.
:::

=== approval
only: windows windows7 linux
title: Let an assistant prepare documents
desc: Connect a local AI assistant that prepares PDFs, while you approve every signature.
need: An assistant that supports MCP, such as Claude Code or Cursor
The assistant can check a PDF or prepare it for signing. It never sees your PIN and cannot sign without you.
@shot mcp
1. In **{Settings|Preferences}**, open **{Local automation}**.
2. Choose a folder. The assistant works only with the PDFs you put there.
3. Turn on the connection and add your assistant. Follow the steps shown.

The full steps for each assistant are in [Connect an assistant](/docs/integrations/mcp-agents/).

## Approve a request
@shot mcp-review
#approve | Check every page and the signer, then approve or reject. You have five minutes.

=== help
title: Fix a problem
desc: Quick answers for the reader, the card, the PIN and failed signatures.
need: Nothing

## Card, reader and token
| What you see | What to do |
| --- | --- |
:::if windows7
| The card is not detected | Take it out of the reader and put it back. |
| A message about the SafeNet driver | Install the driver from the link shown, then reconnect the token. |
:::
| The reader does not appear | Unplug it and plug it into another USB port, without a hub. |
:::if linux
| The reader is still missing | Check that the `pcscd` service is running. |
:::
| The card is not read | Take it out, wait a few seconds and put it back with the chip facing in. |
:::if ios android
| NFC does not read the card | Take off the phone case, hold the card flat and slowly move it until the phone reacts. Then keep it still. |
:::
| The token does not appear | See [Sign with a USB token](usb-tokens). |
| Another name appears | Choose the right card before you enter the PIN. |

## PIN
| What you see | What to do |
| --- | --- |
| Wrong PIN | Stop and make sure you use the signing PIN. Three wrong attempts block an identity card. |
| The PIN is blocked | Only the issuer can unblock it. See [Forgot the PIN](pin). |

## Signing
| What you see | What to do |
| --- | --- |
| The time stamp service does not answer | Check the internet connection and sign again. Nothing is wrong with your card. |
| A PDF cannot be signed | It may be damaged or protected with a password. Ask for another copy. |
| Some documents failed | The others are signed. Add only the failed ones again. |
@shot sign-failure

## Websites
See [Log in and sign on websites](browser).

## Ask for help
Write to us from the [support page](/support/). Say which device, reader and version of the app you have and what you did. **Never send your PIN or private documents.**

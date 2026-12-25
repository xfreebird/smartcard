# Saved cards on Sign

These are native eSemnBun captures with fictional identities. Select a thumbnail to open the full image.

| iPhone | iPad mini | Android phone | Android tablet |
| --- | --- | --- | --- |
| <a href="iphone.png"><img src="iphone.png" alt="iPhone showing a saved card in reader mode" width="158"></a> | <a href="ipad.png"><img src="ipad.png" alt="iPad showing a saved card in portrait" width="208"></a> | <a href="android-phone.png"><img src="android-phone.png" alt="Android phone showing a saved card" width="158"></a> | <a href="android-tablet.png"><img src="android-tablet.png" alt="Android tablet showing the middle card" width="250"></a> |

| macOS | Windows 11 | Fedora GNOME |
| --- | --- | --- |
| <a href="macos.png"><img src="macos.png" alt="Two saved cards with no connected reader" width="280"></a> | <a href="windows-saved.png"><img src="windows-saved.png" alt="A saved card selected while another is inserted and a document is queued" width="280"></a> | <a href="linux.png"><img src="linux.png" alt="A saved account identified by its certificate fingerprint suffix" width="280"></a> |

## What to verify

1. Start with a registered card in a reader and a second saved card outside the reader. Each appears once. Swipe to the saved card. Its lock and insertion guidance identify it as disconnected.
2. Queue a document. Signing stays disabled while the selected card is absent, even if another card is ready. On Windows the title bar still reports the connected reader. Compare the [earlier Windows view](windows-before.png).
3. Return to the inserted card. The document remains queued. The local reader can sign again. Changing a PIN still requires a matching card in a reader.
4. On a phone with NFC, select a known card or use another card. Changing pages leaves the saved default alone and does not start a scan.
5. On iPad, cancel Change PIN and rotate. The document button remains above the tabs.

<a href="ipad-landscape.png"><img src="ipad-landscape.png" alt="iPad after cancelling Change PIN and rotating to landscape" width="590"></a>

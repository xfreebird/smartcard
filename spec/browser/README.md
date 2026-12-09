# Browser and bookmarks

`services.json` supplies the default tiles for MSign, EVO, eVMS, MPay and [MPass](https://mpass.gov.md/). A tile is a navigation shortcut. Bridge origin checks, card selection and consent still apply to requests from an opened site.

## Launch destinations

| Platform | Destinations | Signing connection |
| --- | --- | --- |
| iPhone | In app | Enabled automatically while eSemnBun is active |
| iPad and unfolded iPhone Duo | In app or alongside eSemnBun | Keep the app visible beside the external browser |
| Android phone and tablet | In app or external browser | The independent foreground-service switch is accessible from Browser. Opening a site while the service is stopped prompts to start it |
| macOS | In app or external browser | The Card sidebar tab shows card and reader details |
| Windows | In app (WebView2) or default browser | A stopped service prompts to start before opening the chosen address |
| Linux | Default browser | Keep eSemnBun available to handle signing requests |

The destination applies to both bookmark tiles and the address field. On macOS and Windows, the address field stays in the browser navigation toolbar on the launcher and the open page. Use ⌘L on Mac or Ctrl+L on Windows to select the address, then Return or Enter to navigate. On iPhone, Favorites sits above a compact bottom address field. On iPad and unfolded iPhone Duo, the browser toolbar keeps the address field at the top. The field shows the site on an open page and reveals the full address for editing. On mobile, the top-bar method indicator opens the authentication picker. NFC and Card reader share the same placement and attention badge. An NFC method without a usable identity and a reader method without a ready card need different recovery actions.

## Personal bookmarks

- From the embedded page, open **Bookmarks** to switch sites or choose **Save this page**. The editor starts with the current title and URL. A saved address offers **Edit this bookmark**.
- **Manage bookmarks** opens the list. **Add bookmark** starts a separate empty form. Editing an entry opens its populated form. Save returns to the invoking page or list. Removal asks for confirmation.
- From an external browser, copy its address and add it in eSemnBun. The system browser manages its own favorites.
- Store HTTP(S) URLs and reject credentials, non-web schemes and whitespace. A missing scheme defaults to HTTPS. Keep user-edited names, addresses, artwork choices, order and intentionally empty collections across launches. Clearing browsing data is independent of bookmarks.
- Built-in icons keep their original colors. Custom bookmarks can use globe, bookmark, document, person, building or star icons. Loading the bookmark list uses bundled artwork.

## Updating default sites

Edit `services.json`, place official artwork in `icons/`, and record the source URL, dimensions and SHA-256 in `icons/sources.json`. Run `python3 scripts/export-browser-services.py` for the native Swift/Kotlin lists and assets. Windows and Linux package the shared catalog and icons. Use `--check` to detect stale exports.

MPass supplies its 96-pixel PNG favicon. MSign also uses its favicon, eVMS uses its Apple touch icon, and EVO and MPay use rasterized versions of their official SVGs. The [artwork inventory](icons/sources.json) records each source and conversion.

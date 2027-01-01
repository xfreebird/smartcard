# eSemnBun for GNOME (Linux desktop app)

The native Linux desktop app: **Swift + GTK 4 + libadwaita**. It calls the GTK/libadwaita C API directly
through SwiftPM system-library targets. There are no wrapper packages, .NET, Electron or Python.
It links the same core as the macOS/iOS apps and the CLI (`../swift/MoldSignKit`).
Behavior mirrors the macOS app (`apple/Apps/Shared/Model/AppModel.swift`). The UI follows the GNOME HIG and
implements docs/10 §0 (status light) and §0.2b ("v3": ID-card face, card and selector as one component).

**Names (UX-12).** The public name is **eSemnBun**: window title, About, `.desktop` / metainfo name, the
`esemnbun-gnome` binary, the `esemnbun` CLI and the `esemnbun` / `esemnbun-cli` packages.
The codename stays in code and IDs: app ID `md.moldsign.MoldSign` (and the
data file names), the Swift module `MoldSignGnome`, settings/activity paths (`…/moldsign/`), the Secret Service
schema `md.moldsign.pin`, `MSIGN_*` variables. Vendor references stay "MoldSign" (MoldSign Desktop, its bridge protocol).

Plan items: LNX-06…LNX-15, UX-01, UX-02, UX-07, UX-09…UX-12 in [`../PLAN.md`](../PLAN.md) (referenced in code as `TODO(LNX-xx)`).

## Design (docs/10 §0, §0.2b)

* **ID-card face (UX-09).** The inserted card is drawn with cairo + Pango (`Presentation/DesignSystem/CardArt.swift`) as a stylized
  illustration of the Moldovan identity card: pastel paper, guilloche waves and a rosette (hue rotated ±20° per
  card from the certificate SHA-1), "REPUBLICA MOLDOVA / REPUBLIC OF MOLDOVA" and "CARTE DE IDENTITATE / IDENTITY
  CARD", a **neutral shield outline** (never the coat of arms), the gold chip, a grey portrait frame with a
  silhouette, and the fields Numele/Surname, Prenumele/Given name(s), Valabil până la/Valid until (`dd MM yyyy`,
  the certificate's notAfter) and Emitent/Issuer, taken from the signing certificate only (SN/GN, else the CN split
  at the first space). No photo, document number, MRZ or IDNP. A status strip at the bottom: green "Pregătit
  pentru semnare", amber "Se citește cardul…" (placeholder bars instead of values), blue "Se semnează…", red
  problem text, and the reader as a caption on large cards. Fixed colors in light and dark, a hairline and a
  CSS shadow; sizes relative to the width (340 × 214, or 260 × 164 in windows ≤ 420sp).
* **Card + selector = one component (UX-10, revised).** Nothing sits outside the card. Collapsed, the
  component shows only the selected card. With more than one card, a round disclosure button sits inside the
  card (right edge, vertically centred; field values stop at 0.88 W). It expands the component in place (each
  card in a `GtkRevealer`, slide-down 250 ms, no motion when animations are off) into a vertical list of every
  card: same size, 12 px apart, reader order. The selected card keeps an accent outline and the disclosure (now
  pointing down), and its status strip reads "✓ Folosit pentru semnare" in brand blue (the others keep
  "● Pregătit pentru semnare"). Click a card → it signs from now on and the list
  collapses; the disclosure, Escape or a click on the selected card collapse without a change. ↑/↓ move between
  the listed cards; ←/→/Home/End switch cards while collapsed. Right-click, long-press, Menu or Shift+F10 open
  "Recitește cardul" plus "Semnează cu {holder}" for the other cards. A click on the collapsed card opens the Card
  page. Accessibility: collapsed, the card is one element ("{holder}, card de identitate, valabil până la …, {i}
  din {n}"); the disclosure is "Alege cardul ({n} carduri)" with the expanded state; expanded, each card is a
  button "Semnează cu {holder}" and the selected one reports *selected*. A change of card is announced. The header
  bar has a re-read button.
* **Empty states are cards too.** Reader without a card: dashed "Introdu cardul". No reader: reader + cable
  "Conectează cititorul". PC/SC down or a mute card: a red-tinted card with the recovery text and "Reîncearcă".
  On the Card page these are `AdwStatusPage`s with the card illustration. (These follow the theme.)
* **Status (UX-01, UX-11).** GNOME has no tray. The Background portal (`org.freedesktop.portal.Background.SetStatus`,
  Quick Settings → Background Apps) gets the two-state text: "Card conectat · {holder}" while at least one card
  is inserted (reading, ready or signing), otherwise "Niciun card conectat" or the error's one-liner. The window
  keeps the five-state light in the Semnează action bar: green ready, amber reader only / reading, blue signing
  (also a browser request), red error, no dot when nothing is connected. Without a session bus or portal (macOS,
  old portals) the portal part is logged once and skipped.
* **Documents (Semnează).** The list of added documents comes first; the drop zone ("Trage documentele aici" +
  "Alege fișiere…") is large while the list is empty and stays, compact, under it afterwards. Every PDF row offers
  PAdES-T (default), XAdES-BES, XAdES-T and XAdES-C (detached XAdES over the PDF bytes → `<name>-semnat.xml`);
  other files offer the XAdES levels. "Semnează" drops `suggested-action` while it is disabled. With a Romanian
  identity card (CEI) in the reader the rows follow that card (`spec/country-profiles.md`): a PDF offers the
  signature inside the PDF, written without a timestamp, and the plain XAdES; other files get the plain XAdES
  only, also by default. XAdES-T and XAdES-C are not offered and a queued one becomes the plain XAdES before
  signing. No timestamp service is asked for such a signature and the step strip has no timestamp step.
* **Activity.** File entries show only while the file still exists (pruned on load, re-checked whenever the page
  is shown and once a minute); browser requests (no file) always stay. "Golește lista" asks first
  (`AdwAlertDialog`, destructive); signed documents stay on disk.
* GNOME HIG: `AdwToast` for outcomes ("Document semnat" · "Arată"), one suggested-action pill (Semnează),
  `AdwPreferencesDialog`, `AdwAlertDialog` for PIN and consent, `AdwBanner` only for the bridge's busy ports.
* **Preferences.** Demo mode comes first. Cards and devices groups Card (with live connection or holder
  status), USB tokens and Saved cards. These open focused native dialogs; closing returns to the same Preferences
  position. Card management keeps the actual card artwork and carousel, puts the selected card's PIN
  status before its certificate, and folds troubleshooting into a disclosure. Saved PINs shows connected
  identities with individual trash actions plus the existing confirmed delete-all action; deleting another
  card's saved PIN does not change the signing selection. USB tokens has the canonical native support switch,
  saved token PINs (including disconnected entries) and a separate experimental installed-client section;
  it contains no eID photo-preview unlock controls. Signature reason follows (the text written into PDF
  signatures made in the app). Appearance and background behavior remain inline; browser compatibility and
  HTTPS identity import are under Technical details. Diagnostics (the log switch, "Save log…", "Delete log",
  "Device report…") comes before About, which opens the native dialog.

### Browser and bookmarks

Open **Browser** in the GNOME view switcher, then choose a bookmark tile or enter an HTTP(S) address and press Enter.
The switch beside the title decides where it opens: **In app** (the app's own browser, WebKitGTK 6.0; LNX-17) or
**External browser** (your default browser through GTK’s URI launcher, including the Flatpak OpenURI portal). The
choice is kept between runs. Above an open page are back, forward, reload or stop, the address and a button back
to the bookmarks; addresses typed there open in the same view. The web view is created when the first page is
opened, so the app starts no web processes before that. Cookies and site data stay in
`$XDG_DATA_HOME/moldsign/browser`, the cache in `$XDG_CACHE_HOME/moldsign/browser`; passwords are not offered to
the keyring. Pop-ups load in the same view, a clicked mail or phone link goes to the desktop's program, files a
site sends are saved through the file dialog.

The header-bar bookmark button opens **Add bookmark**, **Manage bookmarks** and, with the built-in browser,
**Clear browsing data…** (cache, cookies, history; clearing cookies or history closes the open page). **Add
bookmark** starts from the page that is open in the app; for a page in the external browser, copy its address and
paste it. The manager opens a separate editor for each entry. **Save** returns to the list; removal requires
confirmation. A missing scheme defaults to HTTPS.

On a network whose router hides `localhost.cts.md` (DNS Rebind Protection), pages in the built-in browser still
reach the bridge: WebKitGTK takes a proxy per scheme, not per host, so on such a network (and only there) the
built-in browser's HTTPS connections go through a tunnel the app opens on 127.0.0.1 (`BridgeNameTunnel`). It
joins `localhost.cts.md:18443` to the bridge on this computer and connects every other host as the browser would
have, without reading the bytes; it serves only the web view, which holds a secret made for that run. A host
that cannot be reached is a closed connection, never a status of the tunnel's own: a status would reach the page
as if the site had sent it (Cloudflare's check on evms.md then waits without end).

The built-ins are MSign, EVO, eVMS, MPay and MPass, with artwork bundled from
[`spec/browser`](../spec/browser). Personal bookmarks live in `$XDG_DATA_HOME/moldsign/bookmarks.json`; removing
all entries keeps the list empty across restarts. The interactive demo has an independent in-memory collection
and leaves external sites unopened.

### Romanian CEI and HUB MAI

With a CEI in a USB reader, select **Browser → In app → HUB MAI**. Choose **Sign in to HUB with CEI** on the login page. If several readers hold a CEI, choose one. Check the name and host, then enter the CEI authentication PIN. This action never uses a saved signing PIN. A refused PIN ends the attempt.

The Linux client validates the server with the system OpenSSL trust store and the login certificate with the bundled MAI chain. Only a direct HTTPS redirect to the main HUB host can return to the initiating view. The reader, TLS exchange and dialog have simulated coverage. A signed-in session with a real CEI still needs verification.

### Demo mode

Preferences offers an interactive demo in a separate window (`esemnbun-gnome --demo`). The window is clearly
labelled and uses in-memory preferences, activity and PIN storage. It cannot read a real card, use the keyring,
or start the browser/automation services. Closing the preview returns to the original app and its settings.

The screenshot scenario environment variables below require `MOLDSIGN_DEMO`, defined only for Debug builds.

```bash
MSIGN_DEMO_CARDS=2 .build/debug/esemnbun-gnome          # two fake, readable cards (1…4)
MSIGN_DEMO_CARDS=empty|noreader|error|pcscd …           # the empty / error states
MSIGN_DEMO_PAGE=card MSIGN_DEMO_WINDOW=400x760 …        # open a page, set the window size (screenshots)
ADW_DEBUG_COLOR_SCHEME=prefer-dark …                    # dark style (libadwaita)
```

Phone states for screenshots (Debug, together with `MSIGN_DEMO_CARDS=1`; nothing uses Bluetooth):

```bash
MSIGN_DEMO_PHONE=intro|searching|away|choose|connected|token|safenet|token-away|off|denied|none …   # the Sign page with "Phone" chosen
MSIGN_DEMO_PAIRING=scan|code|wrong|expired|failed|off …                    # also opens the connection dialog
```

The fake cards carry self-made EC test certificates of fictional people (`Presentation/Preview/DemoMode.swift`). Demo mode never touches PC/SC,
the keyring or the network: the bridge does not start and "Semnează" only shows a toast.

## Build and run on Linux

Requirements: GTK ≥ 4.14, libadwaita ≥ 1.5 and WebKitGTK 6.0 (Ubuntu 24.04, Debian 13, Fedora 40, or newer), plus a
Swift 6 toolchain from [swift.org](https://www.swift.org/install/linux/) or `swiftly`.

```bash
# Debian / Ubuntu
sudo apt install libpoppler-glib-dev libadwaita-1-dev libwebkitgtk-6.0-dev libsecret-1-dev libopenjp2-7-dev libpcsclite-dev libssl-dev pkg-config \
                 pcscd libccid gnome-keyring
# Fedora
sudo dnf install poppler-glib-devel libadwaita-devel webkitgtk6.0-devel libsecret-devel openjpeg-devel pcsc-lite-devel openssl-devel pcsc-lite pcsc-lite-ccid

sudo systemctl enable --now pcscd.socket     # the reader is reached through pcscd

cd linux
swift build                                  # debug
.build/debug/esemnbun-gnome
swift build -c release --static-swift-stdlib # self-contained binary
```

Build the [`esemnbun` CLI](../spec/cli.md) with `cd ../swift/MoldSignKit && swift build --product esemnbun`. The CLI uses an attached PC/SC reader for `sign`, `xades` and optional `card` reads. `verify --json` checks PDF/XML signatures offline. `server` hosts the browser bridge. The GNU/Linux backend uses OpenSSL, POSIX sockets and zlib. Install GdkPixbuf for PNG and JPEG stamps.

Install a local build into `~/.local` (same layout as the packages; the GNOME app needs both release builds
only for `all`):

```bash
(cd ../swift/MoldSignKit && swift build -c release --product esemnbun --static-swift-stdlib)
swift build -c release --static-swift-stdlib
packaging/install.sh "" ~/.local all          # bin/, share/{applications,metainfo,icons,systemd/user}
```

## Packages (LNX-07, LNX-13, LNX-15)

`scripts/package-linux.sh` (run on Linux, from the repository root) builds the CLI and the GNOME app in
release mode with the static Swift stdlib, stages them with [`packaging/install.sh`](packaging/install.sh), and
writes `dist/linux/`. A package whose tool is missing is skipped with a message. CI (`linux` job) runs it and
uploads the tarball, `.deb` and `.rpm` as artifacts.

| Package | Contents | Built with |
|---|---|---|
| `eSemnBun-<v>.flatpak` | the GNOME app (primary for GNOME), app ID `md.moldsign.MoldSign` | `flatpak-builder`, [`flatpak/md.moldsign.MoldSign.yml`](flatpak/md.moldsign.MoldSign.yml) |
| `esemnbun_<v>-1_<arch>.deb` | GNOME app `esemnbun-gnome`; Depends pcscd, libccid, libpcsclite1, libadwaita-1-0, libwebkitgtk-6.0-4, libsecret-1-0, libssl3t64 \| libssl3 | `dpkg-buildpackage`, [`packaging/debian/`](packaging/debian) |
| `esemnbun-cli_<v>-1_<arch>.deb` | `esemnbun` CLI and optional `esemnbun-server.service` user unit | same |
| `esemnbun-<v>-1.<arch>.rpm`, `esemnbun-cli-…rpm` | same split, Fedora names (pcsc-lite, pcsc-lite-ccid, libadwaita, webkitgtk6.0, libsecret, openssl-libs) | `rpmbuild`, [`packaging/rpm/esemnbun.spec`](packaging/rpm/esemnbun.spec) |
| `esemnbun-<v>-linux-<arch>.tar.gz` | the CLI (static Swift stdlib) and user unit for `/usr/bin/esemnbun` | `tar` |

```bash
sudo apt install dpkg-dev debhelper rpm flatpak flatpak-builder   # whichever packages you want
scripts/package-linux.sh                                          # or MOLDSIGN_PACKAGES="deb rpm" …
```

The packaging definitions also work on their own: `cp -r linux/packaging/debian . && dpkg-buildpackage -us -uc -b -d`
from the repository root, or `rpmbuild -bb --define "moldsign_src $PWD" linux/packaging/rpm/esemnbun.spec`
(`swift` on `PATH`; the swift.org toolchain is not a distro package, hence `-d` / `--nodeps`).
The RPMs that CI builds on Ubuntu link against Ubuntu 24.04's libraries. Fedora users should build them on
Fedora (glibc ≥ 2.39, same sonames). One difference is handled in the spec: Ubuntu's libcurl gives its symbols the
version `CURL_OPENSSL_4` and Fedora's has no symbol versions, so that automatic requirement is excluded. With it
`dnf` refuses the package (`nothing provides libcurl.so.4(CURL_OPENSSL_4)(64bit)`), although the loader accepts the
library and only warns (`no version information available`). `package-linux.sh` fails if an RPM requires it again.

The desktop DEB and RPM packages require OpenJPEG for chip portraits encoded as JPEG 2000.
Install the headers before building the app. Packaging checks that the GNOME binary includes
the decoder. The CLI works without OpenJPEG.

### Flatpak

```bash
flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak-builder --user --install-deps-from=flathub --force-clean --install build-dir linux/flatpak/md.moldsign.MoldSign.yml
flatpak run md.moldsign.MoldSign
```

Runtime `org.gnome.Platform//51` (freedesktop-sdk 26.08) with the `org.freedesktop.Sdk.Extension.swift6` toolchain
(same branch). pcsc-lite's client library is built as a module (the runtime does not ship it; pcscd is the
host's). Permissions: `--socket=pcsc` (reader), `--share=network` (TSA/OCSP/CRL and the loopback bridge),
`--talk-name=org.freedesktop.secrets` (PIN vault), `--filesystem=xdg-documents` (fallback output folder).
A file picked outside `Documents` arrives alone through the document portal, which would keep a second file in its
folder as a hidden `.xdp-…` one: its signed copy goes to `Documents/MoldSign` (`DocumentSigner.isLonePortalDocument`).
The Background portal needs no permission. The Flatpak sandbox has no direct webcam access
and does not include Tesseract. To add a card, enter the printed fields manually or use a paired phone
to share an existing saved copy.

### Browser bridge

Enable **Preferences → Conexiune browser** in GNOME or run `esemnbun server` with a local reader.
Run only one bridge per port pair. GNOME, the CLI and MoldSign Desktop all default to ports 18480
and 18443. Stop the [unattended service](#unattended-signing-for-local-clients) before reusing its ports.

The [CLI browser bridge](../spec/cli.md#browser-bridge-on-macos-and-linux) accepts a PIN sent by the
portal or falls back to `MSIGN_PIN`. Without either, a new request is declined. No terminal or separate
confirmation is required. Setting `MSIGN_PIN` allows automatic signing for matching requests.
Use the separate unattended service for per-client authorization.

GNOME and the CLI use the [vendor origin patterns](../docs/04-server-replica.md#request-origin-and-cors),
including listed HTTP and intranet sites. Each request needs a single `Host` naming `127.0.0.1`,
`localhost` or `localhost.cts.md` with the listener's port. Send document bytes to `/sign/data`.

GNOME's optional [legacy desktop client](../docs/04-server-replica.md#optional-legacy-desktop-client)
can list certificates through the vendor chooser and request `/sign/pdf` and `/sign/file` without
browser headers. The public chooser header lets other local programs list cards when enabled. Each operation requires fresh
approval in GNOME, even when a paired phone holds the card. Check every input path and the output
path before approving. The bridge ignores PINs from native clients. Inputs may total up to 64 MiB
per request. Use a new `.pdf`, `.xml` or `.xades` destination beside the first input.
For verification, open the file in GNOME or use `esemnbun verify`. The bridge denies file verification.

### Unattended signing for local clients

The CLI package includes `esemnbun-server.service`, a disabled-by-default systemd user unit
that runs `esemnbun server --unattended`. **Each authorized client can sign documents without
another prompt while the configured card is connected.** Use a dedicated, trusted account with
PC/SC access. Any process with access to the client token can request signatures. Processes
running as the service account can also read the PIN file. Keep these files out of source control,
logs and shared folders.

#### First-time setup

Stop other bridges and connect only the intended card. Run the following in a private Bash
terminal as the user who will run the unit. Check the certificate holder and serial shown by
`esemnbun cert` before enabling the service. The example creates a token for one client,
writes the PIN directly from a hidden prompt and avoids overwriting an existing configuration.

```bash
(
  set -euo pipefail
  set -o noclobber
  umask 077
  config="$HOME/.config/esemnbun"
  client="$HOME/.config/esemnbun-client"
  install -d -m 0700 "$config" "$client"
  esemnbun cert --out "$config/bridge-card.der"
  systemd-ask-password 'Card PIN' > "$config/bridge-pin"
  openssl rand -hex 32 | tr -d '\n' > "$client/token"
  sha256sum < "$client/token" | cut -d ' ' -f 1 > "$config/bridge-clients"
  chmod 0600 "$config/bridge-card.der" "$config/bridge-pin" "$config/bridge-clients" "$client/token"
)
```

Keep the directories at mode `0700` and all files at `0600`. The unit uses
[systemd credentials](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html#Credentials)
to load three files from `~/.config/esemnbun/` at startup.

| File | Required contents |
|---|---|
| `bridge-card.der` | The exact signing certificate exported by `esemnbun cert --out`, in binary DER. |
| `bridge-pin` | One line containing the card PIN. This file is plaintext. Never pass the PIN on a command line or through the environment. |
| `bridge-clients` | 1–128 SHA-256 digests, one per line, each 64 lowercase hexadecimal characters. A final newline is optional. Omit names, comments, spaces and blank lines. |

Give each client a separate token using its private credential storage. The example stores
the first token in `~/.config/esemnbun-client/token`. For each additional client, generate
32 fresh random bytes with [OpenSSL](https://docs.openssl.org/3.0/man1/openssl-rand/), encode
them as 64 lowercase hexadecimal characters and add the SHA-256 digest of **those exact 64
ASCII characters** to `bridge-clients`. Hash the text without a newline. Keep the token itself
on the client side. The [PIN prompt](https://www.freedesktop.org/software/systemd/man/latest/systemd-ask-password.html)
writes directly to the protected file.

#### Enable and use the service

```bash
systemctl --user daemon-reload
systemctl --user enable --now esemnbun-server.service
systemctl --user status esemnbun-server.service
```

Use a native HTTP client on the same machine, connecting directly to `http://127.0.0.1:18480`.
Send `Authorization: Bearer <token>` on **every** request, including the result poll. Read the
token from protected storage and construct the header in memory. Omit `Origin`, browser
headers and the legacy desktop header. Disable proxying, redirects and credential logging.

| Request | Purpose |
|---|---|
| `GET /certificates` | Check the configured card without signing. |
| `POST /sign/data` | Submit document bytes through the [bridge protocol](../docs/04-server-replica.md). Omit PINs, filesystem paths and PIN session parameters. |
| `GET /sign/data/PKCS11/<id>/Any` | Read the result using the ID from the accepted request. Do not repeat the signing POST to retrieve a result. |

To revoke a token, remove its digest and restart the unit with
`systemctl --user restart esemnbun-server.service`. Restart after any credential change.
If no clients should retain access, run `systemctl --user disable --now esemnbun-server.service`.
After a rejected PIN the service stops signing. Check the card and correct its PIN file before
manually restarting. Never automate restarts or retry failed signatures.

### Bridge TLS identity

The HTTPS listener (`localhost.cts.md:18443`) needs the vendor's `localhost.p12` (see AGENTS.md §5). The GUI
packages (deb, rpm, Flatpak) ship it as `<prefix>/share/moldsign/localhost.p12` (D-03), so nothing has to be set up.
To replace it (e.g. after the vendor renews the certificate), use **Preferences → Conexiune browser → Identitate HTTPS
MoldSign → Importă…**, or the **Importă…** button in the setup banner, and select a `localhost.p12`
(not a personal signing certificate). The app validates it before replacing the installed copy, stores it
with mode 0600, and restarts an enabled bridge. The file picker also works inside Flatpak.

Alternatively, copy it to `~/.local/share/moldsign/localhost.p12`, or for Flatpak to
`~/.var/app/md.moldsign.MoldSign/data/moldsign/localhost.p12`; an imported copy wins over the packaged one.
`MSIGN_TLS_P12=<path>` overrides both.
The GUI now requires a usable HTTPS identity instead of claiming the browser connection is active with
only HTTP. The CLI server can still run HTTP-only (127.0.0.1:18480), but that is not enough for msign.gov.md.
Run the browser on the same Linux machine as the app: `localhost.cts.md` points to that machine's loopback.

### Reader setup (pcscd, udev)

* Install `pcscd` + `libccid` (Fedora: `pcsc-lite` + `pcsc-lite-ccid`) and enable socket activation:
  `sudo systemctl enable --now pcscd.socket`. The packages depend on both.
* No custom udev rule is needed. The bit4id miniLector is a CCID reader, and libccid's own udev rules plus pcscd's
  polkit policy give the active local session access. Over SSH or in a container, polkit refuses the access
  (`pcsc_scan` from `pcsc-tools` shows that). Run from the desktop session, or adjust
  `org.debian.pcsc-lite.access_pcsc` / `access_card` in polkit.
* Flatpak and Snap-confined browsers: the bridge is plain loopback TCP and needs nothing extra.
* The app shows "Serviciul PC/SC nu rulează" when pcscd doesn't answer, and "Conectează cititorul" when it runs
  without a reader.

## UI development on macOS

Homebrew's GTK stack compiles and runs this app on a Mac. That's handy for layout work. The Mac uses the
real PC/SC reader through PCSC.framework.

```bash
brew install gtk4 libadwaita libsecret pkgconf
brew install adwaita-icon-theme              # optional: symbolic icons (otherwise "missing image" glyphs)
cd linux && swift build && .build/debug/esemnbun-gnome
```

* Run with `MSIGN_DEMO_CARDS=2` for UI work without touching the cards (see Demo mode).
* GTK on macOS runs at 72 dpi, so `sp` breakpoints trigger at 0.75× the Linux pixel width (the 420sp compact
  cards need a 315 px window there, below the 360 px minimum).
* SwiftPM finds the libraries through `pkg-config` in `/opt/homebrew/bin`. No `PKG_CONFIG_PATH` is needed
  with a default Homebrew prefix. For another prefix, export `PKG_CONFIG_PATH=$(brew --prefix)/lib/pkgconfig`.
* `ld: warning: … built for newer version 26.0` lines are expected. Homebrew's bottles target the host
  macOS, while the package keeps MoldSignKit's macOS 14 floor. The app code itself builds warning-free.
* There is no Secret Service on macOS. The PIN vault reports itself unavailable, "Ține minte PIN-ul" is
  disabled, and the PIN is asked every time.
* There is no D-Bus session bus either, so GApplication runs non-unique and the Background portal is skipped. A second launch is a second
  process, and its bridge reports the ports as busy. With the bridge on, closing the window keeps the
  process running in the background (as on Linux); quit with Ctrl+Q or from the main menu.
* To keep test runs out of your real settings and history, point `XDG_CONFIG_HOME` / `XDG_DATA_HOME`
  at a scratch directory.
* **A card in the reader is real.** On every launch (and every card insert) the app reads the certificate
  without a PIN. That is a full mutual authentication, the same as the macOS app. Signing asks for the PIN.
  Each wrong PIN costs one attempt from the card's counter.

## Layout

```
Package.swift                 executable product esemnbun-gnome; system libraries CAdwaita, CLibSecret;
                              MOLDSIGN_DEMO defined for debug builds
Sources/CAdwaita/             module.modulemap + shim.h (#include <adwaita.h>), pkg-config libadwaita-1
Sources/CWebKitGTK/           module.modulemap + shim.h (#include <webkit/webkit.h>), pkg-config webkitgtk-6.0; Linux only
Sources/CLibSecret/           module.modulemap + shim.h (#include <libsecret/secret.h>), pkg-config libsecret-1
Sources/MoldSignGnome/
  main.swift                  --background handling, runs the application
  App.swift                   AdwApplication md.moldsign.MoldSign: actions/accels, window lifetime, background hold
  Application/               UI orchestration and injectable use cases
    AppController.swift      observable screen state; coordinates dialogs and service results
    ReaderSession.swift      reader generations, selection, stale certificate-read rejection
    BatchSigningService.swift frozen identity/PIN, stop-on-first-error, one vault-save attempt
    SettingsCoordinator.swift preference invariants and SettingsStoring persistence
    ActivationPolicy.swift   first presentation before background activation
    LaunchWindowPolicy.swift whether a start shows the window ("Show the window when the app starts")
    StampPreferences.swift   the stamp's remembered look (reason, picture, app line), the SVG picture check,
                             which pages a stamp covers (one, all, a list like 1, 3, 5-7), and what each
                             gesture of the editor does to the stamp's place (`StampEditing`)
  Domain/                    card, signing, verification, activity value types
  Infrastructure/            PC/SC, Secret Service, JSON settings/launch state, portal/login adapters
    BridgeHost.swift         HTTPS listener lifetime and worker/main-loop boundary
    DocumentSigner.swift     core signing and output-file persistence
    DocumentVerifier.swift   signature validation and detached-file resolution
    StampPictureStore.swift  the SVG file chosen last for the stamp ($XDG_DATA_HOME/moldsign/stamp-picture.svg)
    AppDiagnostics.swift     the diagnostic log's file ($XDG_STATE_HOME/moldsign/esemnbun-diagnostics.jsonl)
                             and the `app eSemnBun <version> <platform>` line of a device report
    GTK/                     thin C API helpers and native file dialogs
    Localization/            generated typed catalog keys and format helper
  Presentation/
    Views/                   GTK pages, dialogs, wallet, card artwork and CSS
    Preview/                 debug-only fictional cards and deterministic scenarios
    UserFacingError.swift    localized error/recovery mapping at the source
Tests/MoldSignGnomeTests/     controller flows on fakes, adapters, card artwork, and the real GTK pages and dialogs
  Support/                   GTK harness (display, main loop, widget queries, signals, file chooser), fakes
```

### The C-API helper layer (`Infrastructure/GTK/Gtk.swift`)

Swift imports the GTK headers directly. The helper layer only fills the gaps the importer leaves:

* **Casts.** `GTK_BOX(w)`-style macros don't import. Derivable types arrive as `UnsafeMutablePointer<T>`
  and final types as `OpaquePointer`. `GPointer.cast()` / `.opaque` / `.widget` convert between them,
  unchecked like the C macros.
* **Signals.** `g_signal_connect` is a macro. `onSignal(obj, "clicked") { … }` calls
  `g_signal_connect_data` with a `@convention(c)` thunk and boxes the closure through `Unmanaged`. A
  `GClosureNotify` releases the box. The closure shape must match the signal. Use `{ }` for
  `(instance, data)`, `{ arg in }` for one pointer argument (`response`, `notify::…`, `GSimpleAction::activate`),
  and the dedicated helpers for `close-request`, `drop`, `open`, gestures (`onClickPressed`, `onLongPressed`)
  and keys (`onKeyPressed`). Signals with integer arguments need their own thunk (the upper half of a pointer
  register is undefined).
* **Drawing.** `setDrawFunc(area) { cr, w, h in }` wraps `gtk_drawing_area_set_draw_func` (cairo calls are plain C).
* **GVariant / GDBus.** `g_variant_new` is variadic: build values with the typed constructors and a
  `GVariantBuilder` (see `BackgroundPortal.swift`). `GDBusCallFlags` is a flag enum too: raw values.
* **Main loop.** GLib owns the main loop, so `DispatchQueue.main` is never drained on Linux. Use
  `onMain { }` (`g_idle_add_full`) to get back to the GTK thread from background work.
* **Async GIO calls.** `asyncReady { result in }` makes a one-shot `GAsyncReadyCallback`.
* **Variadic C functions** (`g_object_set`, `secret_password_store_sync`, `adw_breakpoint_add_setters`,
  `gtk_accessible_update_property`) don't import. The code uses their non-variadic forms: GValue setters,
  the `…v_sync` libsecret calls and `gtk_accessible_update_property_value`.
* Recent GLib (2.90 on Homebrew) marks `GApplicationFlags` as a flag enum, which renames its Swift constants. The code passes
  raw values so it builds against every GLib.

## Behavior (contracts from docs/09)

* **Threading.** Everything in the core blocks. Card, vault and validation calls run on background
  queues; UI state lives on the GTK thread. The core serializes card access (one card operation at a time).
* **Reader monitor (LNX-08).** Polls `PCSCTransport.readerStates()` every second without connecting.
  When a card appears, it reads the certificate without a PIN so the UI can greet the holder.
* **USB tokens.** Compatible STISC ePass2003 and SafeNet IDPrime tokens work directly, independently of
  the optional installed-client switches in **Preferences → Cards and devices → USB tokens**. The stable **USB tokens** switch
  starts on for a new installation and preserves an existing disabled USB-token choice on upgrade. Choose **Card reader or USB token**
  on Sign. A supported token appears by name with a USB-key illustration. If it holds several eligible signing
  certificates, choose one using its expiry and SHA-256 fingerprint. A single eligible certificate is selected
  automatically. ePass2003 accepts 4–16 printable ASCII characters; native SafeNet accepts 4–16 ASCII digits and
  distinguishes the user PIN from the dedicated signature PIN. A local batch prompts once and stops at the
  first token error. The SafeNet signature-PIN role permits only one document per operation.
  **Remember PIN** saves the PIN in Secret Service only after a successful signature. Every reuse needs the
  existing local confirmation or browser/agent approval. Token accounts bind the full certificate SHA-256,
  native family and PIN role, never an eID account. A refused PIN or uncertain authentication outcome clears
  that token credential. Deleting one PIN or all PINs revokes pending Remember choices, including a signature
  that is still completing; a late result cannot restore its keyring entry or display metadata. A native token
  command already underway may finish, but remaining local or agent batch documents cannot reuse its cached PIN
  after deletion. A lost connection
  can still cost an attempt; no token operation is retried automatically.
  Public display metadata is separate in `token-pins.json`; the PIN stays in Secret Service. **USB tokens** lists
  every saved token PIN, also for a disconnected token, and can replace or delete it; **Saved cards** lists ID cards only. Installed SafeNet/ACS clients retain separate opt-ins and fresh
  manual PIN entry. See [ePass2003](../docs/epass2003.md) and [SafeNet](../docs/safenet.md) for supported profiles.
* **eID PIN (LNX-10).** The PIN dialog takes 4–8 digits and shows the remaining attempts. "Ține minte PIN-ul"
  stores the PIN in the Secret Service, keyed by the certificate SHA-1, and only after the card accepted it.
  A wrong or blocked PIN deletes the stored one. The app never retries it automatically. For a Romanian identity
  card the same dialog asks for the signing PIN: 6–12 characters, letters and signs included, sent exactly as
  typed (nothing is dropped or cut), and saved the same way. That card's photo and handwritten signature are
  read with the card in a reader as an attempt (PLAN RO-22): the card details, and "Handwritten signature from
  the card…" in a PDF's menu, ask for the CAN printed on the card, never a PIN, and read once for one press.
  What was read is shown and each part is kept on this computer only when the person asks; a kept handwritten
  signature is placed on a PDF as that card's own stamp. A card that refuses the way to them through the reader
  (`RomanianCEIError.contactlessOnly`) gets the sentence that they are read with eSemnBun on a phone over NFC,
  with no word about a wrong number, and the read is not offered again while that dialog is open. Any other
  failure shows the failure text. Nothing is tried again by itself.
* **Bridge (LNX-11).** `MoldSignServer` starts with the app when the setting is on. **Trust this site
  for 10 minutes** lets that exact origin and eID reuse a saved or page-supplied PIN without
  another consent dialog. An unlocked keyring can therefore allow silent signing. If neither
  source supplies the PIN, GNOME asks for it. A portal can continue a batch only after a successful
  first poll with `keep_pin_session=1` for the same origin and card. A batch lasts at most five
  minutes and cannot extend a trust window. Each USB token request needs fresh local consent,
  even when its bound PIN is saved. Installed clients still require fresh manual PIN entry. A page PIN or browser batch cannot
  authorize a USB token. For a paired phone, the phone handles web
  approval and PIN entry. When the vendor suite holds 18480/18443, a banner offers "Reîncearcă".
* **Background (LNX-12).** With the bridge running and "Rulează în fundal" on, closing the window hides it,
  `g_application_hold()` keeps the process (and the bridge) alive, and the app asks the Background portal
  (`RequestBackground`, no autostart). Launching the app again shows the window. `--background` starts without
  a window (for autostart). The autostart toggle is still TODO.
* **Status (UX-11).** The two-state text goes to the Background portal's `SetStatus` on every change
  (deduplicated, ≤ 96 characters).

## Phone as the card (PS-12, spec/phone-signer.md)

The header bar's **Card reader | Phone** switch (Sign page only; icons alone below 860 sp) chooses where the card is.
With "Phone" the wallet gives way to `PhonePanel`: the card the phone announced (dimmed while the phone is away) or a
card-sized placeholder, one status line, and at most one action. Signing sends one DigestInfo per document to the
phone; the PIN is typed there, and the Sign button reads "Cancel" while the phone is asked. Nothing here asks for,
shows or stores that card's PIN, and a PIN saved for the same card is left alone.

| File | Role |
|---|---|
| core `PhoneSigner/PhoneSignerComputerController.swift` | Rules shared with macOS: pairing, reconnect, retry delays, what each state shows (`PhoneSignerPanel`, `PhoneSignerPairingView`) |
| `Infrastructure/PhoneSigner/BlueZCentral.swift` | BlueZ over the system D-Bus (GDBus, main thread) for the adapter's state, discovery filtered on the service UUID and the phone's address; one connection at a time, retry delays. BlueZ's own GATT client (`Connect`, `AcquireNotify`, `WriteValue`) is the fallback described below |
| `Infrastructure/PhoneSigner/ATTSocket.swift`, `ATTClient.swift` | The app's own link (LNX-19): a Bluetooth packet socket on the main loop, and the attribute protocol without socket or clock (unit-tested in `ATTClientTests`): packet size, service discovery, "Service Changed", subscription, one write with response at a time, replies to the phone's own questions |
| `Infrastructure/PhoneSigner/PhoneSignerKeyStore.swift` | This computer's key in the Secret Service (schema `md.moldsign.phone-signer`), read off the main thread and only once a phone is paired or a code is asked for; paired phones in `$XDG_DATA_HOME/moldsign/phone-signer.json` |
| `Presentation/PhonePanelContent.swift`, `Views/PhonePanel.swift` | Content per state (unit-tested without GTK) and its widgets |
| `Views/PhonePairingDialog.swift` | QR code drawn with cairo from the core's `QRCode`, three steps, then six digits; Preferences › Phone for signing lists the phones with "Forget" |

Bluetooth is used only while "Phone" is chosen and the window is open, or while the connection dialog is open. No
Bluetooth pairing is made: after a link ends, the device entry BlueZ created is removed again unless the owner had
paired or trusted that device themselves. Flatpak: `--system-talk-name=org.bluez` and `--allow=bluetooth` (the
sandbox blocks Bluetooth sockets otherwise); the deb and rpm packages need nothing. Without BlueZ or an adapter the
panel says "This computer has no Bluetooth".

**Why the app opens the link itself (LNX-19).** When BlueZ connects, its battery plugin reads the iPhone's battery
level. The iPhone answers "Insufficient Authentication", BlueZ raises the security of the link, a system pairing starts
that nobody can confirm, and the link ends while the six digits are on screen: with 0.2.27 and older an iPhone could
not be connected on a stock Fedora. The kernel gives a link's attribute channel to whoever opened the link, so with the
app's own socket (security "low", never raised) `bluetoothd` only notes that the device is connected and reads nothing.
BlueZ's client is still used when BlueZ already holds the phone's attribute channel (`EBUSY`: a phone the owner paired
in the system's settings, whose battery is readable) and when the app may not open Bluetooth sockets. In the second case an
iPhone has the old problem; the log line "no link of its own" names the reason. A device the owner paired is not
disconnected when the app is done: the app closes its channel only.
For 0.2.27 and older the workaround is on the system's side: run `bluetoothd` without the plugins (`-P battery,midi`, a
systemd drop-in for `bluetooth.service`); the computer then shows no battery level for any Bluetooth device.

### Local MCP server

Open **Preferences → General → Local automation → Local MCP server**. Select a dedicated PDF folder, enable MCP and use **Add Client…** to copy a private configuration. Keep the GNOME app running. The listener in [Infrastructure/MCP](Sources/MoldSignGnome/Infrastructure/MCP) accepts authenticated Streamable HTTP requests at `http://127.0.0.1:18481/mcp`. No CLI helper is involved.

Authorized clients can call the read-only `get_pdf_folder` to obtain the selected absolute path and size limit. MCP provides no directory listing or file transfer. Use the client’s own local permissions to copy one requested attachment under a fresh visible basename without overwriting or deleting files. Compare `input_sha256` from `verify_pdf` with the original digest. Pass that original digest as `expected_sha256` to `prepare_signing` or the corresponding batch item. Stop on any mismatch.

`verify_pdf` returns an offline verdict. `prepare_signing` opens the captured PDF for native review with an optional editable stamp suggestion. `AppController.signAgentPDF` follows the selected reader or paired phone. In phone mode, authorization and PIN entry take place on the phone after desktop review. The app keeps the signing method private. Use `get_job` after `cancel_job` to check the final outcome. Never retry a signing request automatically.

For 2–10 PDFs totaling at most 32 MiB, call `prepare_signing_batch` once. Its only argument is an ordered `documents` array. Each item requires a unique `filename` and can include its own `expected_sha256` and `stamp`. All inputs must pass preflight before one job opens for review. The user previews each PDF, edits individual stamps and approves the entire batch once.

Batch results place per-file fields in `documents` in the same order. Each entry has `filename` and `input_sha256`. Check every entry for `output_filename` and `output_sha256` even after `failed` or `cancelled`. Some signed copies may already exist. Never resubmit automatically.

Use `get_job` to obtain the absolute `output_path` for each saved file when available. Verify the signed bytes against `output_sha256` before sharing the file or a local link in the requesting session. If the path is stale or missing, ask the user to check `output_filename` locally. Never sign again to recover a path or automatically forward the file.

[Setup and client presets](../website/docs/integrations/mcp-agents.md) · [MCP contract](../spec/mcp.md)

## Known gaps / TODO

| ID | What |
|---|---|
| LNX-08 | Event-driven monitor: blocking `SCardGetStatusChange` on `\\?PnP?\Notification` + `SCardCancel` instead of 1 s polling. |
| LNX-09 | Detached XAdES: inline picker for signed files that are not next to the `.xml`. Opțiuni avansate (output folder). Translations (`ru`, `en`) via gettext. |
| LNX-10 | Optional per-use gate for the stored PIN (polkit `auth_self`, or a dedicated locked collection). |
| LNX-12 | Autostart toggle (`RequestBackground` with `autostart: true` + `--background`). |
| LNX-13 | Flatpak: a real reader and card, and the phone over Bluetooth, inside the sandbox. A save dialog when `Documents/MoldSign` cannot be written either. |
| LNX-14 | Final icon, screenshots in metainfo, project license (also `debian/copyright`, the spec's `License:`, the maintainer address). |
| LNX-15 | Install the `.deb`/`.rpm` on Ubuntu 24.04 and Fedora, launch from the overview and check `esemnbun server` in a terminal. Build the RPM on Fedora itself. Sign the packages / publish a repository. |
| UX-01 | Blue status light for bridge requests starts when the request is approved, not when it arrives. On host (non-Flatpak) installs the Background Apps list may not show the app (GNOME lists sandboxed apps there). |
| UX-09 | The headings shrink to fit the system font next to the chip (Cantarell/Inter are wider than the spec's reference); long field values shrink (to 70 %) before they are cut. |
| UX-10 | GTK has no "adjustable" accessible role, so increment/decrement on the collapsed card is not exposed: ←/→ and the disclosure list are the accessible ways to change cards. |

### Desktop preferences and mock captures

Preferences now include system/light/dark appearance, Romanian/English/Russian language selection
(restart to rebuild the window in the selected language), deleting this application's saved PINs
including absent cards and native tokens, and showing the window after a card or USB-token insertion. Insertion activation requires
the app to remain running; enable background mode before closing the window. It never verifies a PIN.
The default does not bring the app forward when a card or token is inserted.

Enable **Start at login** to keep the utility available after signing in. It starts quietly with
`--background`; **Show application on card or USB token insertion** controls whether an insertion presents the
window. Both options default off. Login registration uses an XDG user autostart entry on native Linux
and the Background portal inside Flatpak. A denied portal request leaves the option off; disabling it
removes only this app's login registration. The app never runs a privileged daemon or stores a PIN in
the startup entry. Enabling login startup also enables background mode. Once the process has quit, attachment alone
does not start it: the current native and Flatpak paths provide user-session login startup and a running-app
PC/SC monitor, rather than an OS device-activation service.

**Show the window when the app starts** (on by default) decides what a plain start does. Off, the app starts
in the background, with the same notification as after closing the window, and starting it again shows the
window. Turning it off also enables background mode. The window still comes at a start when nothing keeps the
app running without one (background mode off, or no browser connection, automation, login startup or card
watch), on the first run, and where a hidden app could not be opened again: without a session bus a second
start is a second process, so the row is disabled there and says so. In Flatpak the start asks the Background
portal first and shows the window if it refuses. Opened files, a second start of the running app and
`--background` behave as before. The decision is `LaunchWindowPolicy` (`Application/`), ahead of
`ActivationPolicy`.

### Visible stamp, signature reason and diagnostics

**Stamp editor** (`Views/PDFStampEditor.swift`, spec/pdf/visible-signature.md). "Apply to" chooses the selected
page, all pages or chosen pages; chosen pages are typed as a list like `1, 3, 5-7` (`PDFStampPages`). A list that
names no page of this document shows why under the field and cannot be saved. Working on a page that is not in
the list adds it, and that page carries the signature field. Below: the reason (standard, Approved, Endorsed, or
the person's own words, 80 characters at most), the picture (the coat of arms, none, or an SVG file of at most
512 KiB that `PDFStampEmblem.canUse` accepts; a refused file changes nothing and says so) and the switch for the
"Semnat cu eSemnBun" line. The stamp on the page previews is the real one: the core's `placement.preview(holder:)`
PDF, painted once by Poppler (`StampArtwork`) and drawn at the stamp's place on every page that shows it. The
Sign list's tag names the pages ("Stamp: pages 1, 3, 5-7").

**A place of its own on each page.** While the stamp is on more than one page (all pages of a document with
more than one, or a list of more than one) the editor shows the switch "Same place on every page", on at first.
Off: moving, resizing ("+" and "−" on the focused preview too) or clicking changes the stamp of that page alone,
and a page that was never touched stays at the shared place; the saved placement carries those places
(`pagePlaces`). On again: every page takes the place of the page worked on last, the one that carries the
signature field (all previews are in view at once here, so that page stands for "the page in view"). That page
can be out of sight, so while the switch is off a line under the hint names it before the switch is turned on
("Turn this on to use the place the stamp has on page 3."). A stamp saved with places opens with the switch off. "Selected page" gives the stamp one place again, the one it has on
that page; a list keeps its places while it is being typed, and the pages that are not chosen lose theirs when
the stamp is saved. `StampEditing` (`Application/StampPreferences.swift`) decides all of this without GTK;
the window measures the pointer in fractions of the page and draws `place(on:)` for each preview. "Apply to
all queued PDFs" (`AppController.setStampForQueue`) copies the places of the pages each document has. Requests
from websites and agents open the same editor, and the placement they answer with is passed on unchanged.

A new stamp starts from the last reason, picture and app-line choice (`StampLook` in the settings file; the SVG
itself in `stamp-picture.svg` beside the app's data). The place and the pages are never remembered: they belong
to one document. A stamp asked for by a website starts from the standard look and names a reason only when the
person chooses one in the editor.

**Signature reason** (Preferences, `Views/SignatureReasonRows.swift`, the same rows as in the editor). It is
written into every PDF signature made in the app, with or without a stamp: the batch takes it once when it starts
(`SignItem.reason` → `signPDF(reason:)`), for the card and for a phone. Saving a stamp with another reason changes
it. Signing for websites (the bridge) and for agents keeps the standard reason.

**PDF errors.** A PDF the core refuses (`PDFSigningFailure.encrypted`, `.damaged`, `.emblem`) is described in the
app's language with what to do (`UserFacingError`), on the document's row as well: the batch goes on, so the row
is where the person reads it. Any other signing failure reads "The document could not be signed".

**Diagnostics** (Preferences, `Views/DiagnosticsSettings.swift`, spec/diagnostics.md). "Diagnostic log" is off by
default. On, `DiagnosticLog.shared` writes to `$XDG_STATE_HOME/moldsign/esemnbun-diagnostics.jsonl` (mode 0600)
and continues that file at the next start; off, it stops and the file stays until "Delete log". A log that
cannot be written leaves the switch off. "Save log…" writes a copy where the person chooses; nothing is sent.
The log's API takes numbers, booleans, card bytes and code words only: never add a text field to it.
"Device report…" opens a dialog with the explanation and "Read the device": `SigningService.probeDevice` runs
off the main thread with read-only commands (no PIN, no authentication), the report appears in a monospaced
selectable view under an `app eSemnBun <version> <platform>` line (`Linux-<kernel>+<distribution>-<version>`,
`+flatpak` in the sandbox), and "Save report…" and "Copy" hand it over. The demo has no reader: it keeps a log
of its own in the temporary folder and does not offer the device report.

Multiple cards use one horizontal scrollable row; click another card to select it, or use Left/Right,
Home/End. The selected card has an accent outline. The card illustration uses golden-ratio proportions and the portrait frame uses a 3:5 width-to-height
ratio, with an unstretched silhouette. The chip is centered vertically on the right margin.

`AppController` accepts a signing service, `CardMonitoring`, `PINStoring`, a card transport factory,
`BatchSigning`, `DocumentVerifying`, `SettingsStoring`, `BridgeHosting`, a `StampPictureStoring` and the
`AppDiagnostics` file. `MoldSignApp` accepts a
`LaunchStateStoring` adapter. Run `swift test` inside `linux/` for hardware-free application tests.

### Tests

The suite never touches PC/SC, the keyring, the network or your settings: it points the XDG directories at a
temporary folder, disables the session bus, and replaces the reader monitor, vault, signer, verifier and bridge
with fakes (`Tests/MoldSignGnomeTests/Support/Fakes.swift`). Controller, adapter and card-artwork tests need only
GLib. Page, dialog, wallet, stamp-editor, protection and application tests build the real GTK widgets and drive
them through their signals, so they need a display; the Background portal tests start a private `dbus-daemon`.

```bash
swift test                                                      # GTK tests skip without a display
xvfb-run -a env MSIGN_REQUIRE_DISPLAY=1 GDK_BACKEND=x11 swift test   # CI: everything, a missing display fails
# Coverage the way SonarQube Cloud measures it (from the repository root):
xvfb-run -a env MSIGN_REQUIRE_DISPLAY=1 GDK_BACKEND=x11 \
  bash scripts/ci/sonar-swift-coverage.sh linux linux/Sources /tmp/linux.xml /tmp/linux-coverage-build
```

`MSIGN_REQUIRE_DISPLAY=1` also requires `dbus-daemon` (Debian/Ubuntu `dbus-daemon`, Fedora `dbus-daemon`).

On a fresh profile, `--background` still presents the main window. Only after GTK maps it does the app
persist `$XDG_CONFIG_HOME/moldsign/launch-state.json`; subsequent background activation may hide the window
when the configured background features are available. A normal launch presents it, unless **Show the window
when the app starts** is off (see Desktop preferences above).

Localization uses generated `L10n.Key` values, including formatted and accessibility text. Views and GTK
helpers render already-localized strings; certificate names, file paths and external diagnostic details
are never looked up as translation keys. Historic activity descriptions retain their language at creation.
This permits fake monitor/vault implementations and the core simulated card without accessing PC/SC.
Debug builds also retain `MSIGN_DEMO_CARDS=noreader|empty|pcscd|error|1|2|4`,
`MSIGN_DEMO_PAGE=sign|verify|activity|card`, and `MSIGN_DEMO_DARK=1` for deterministic reader/card layouts.
Run `linux/scripts/capture-mocks-air.sh` **on the Air**, with Fedora already running, to capture 46
light/dark reader/card/preferences screenshots (including all three languages) using the existing VNC tool. No PINs or signing operations occur.
Both capture drivers wait for a Debug-only JSON ready marker containing the run ID, scenario and rendered
page before taking a picture. State files and app data live in isolated temporary directories.

`linux/scripts/capture-scenarios-air.sh` adds 34 representative UI captures: queued PDF/text documents,
signing progress, PIN entry and remaining-attempt warning, result handoff actions, signing error,
verification in progress/valid/invalid/unknown-chain/unsigned, recent activity and preferences. Set
`MSIGN_DEMO_SCENARIO` to `documents|signing|pin|pin-error|success|signing-error|verify-checking|verify-valid|verify-invalid|verify-unknown|verify-unsigned|activity|settings`
in a Debug build. Unknown scenario names fail rather than entering hardware mode. The app shows a
permanent demo-data banner. Result PDFs are valid **unsigned** PDFs labelled DEMO, not fake real signatures;
verification outcomes are presentation fixtures. No PIN is populated, no keyring/network/card operation
is performed, and the driver never submits a PIN or chooses a handoff app. The result's native **Open with**
action lets the user select another installed app; available sharing destinations depend on the desktop.
These are representative layouts, not an exhaustive inventory of arbitrary file chooser, portal,
hardware, accessibility, error and authentication combinations.

`linux/scripts/validate-ubuntu.sh` builds inside an Ubuntu 24.04 (Noble) Swift container with native
GTK/libadwaita development packages. It requires Podman (or `CONTAINER_ENGINE=docker`). A successful
container build checks Ubuntu library compatibility, not Ubuntu desktop behavior or physical-card I/O.

Batch PIN/consent lifecycle audit: [Linux batch audit](../docs/reports/linux-batch-audit-2026-10-30.md).

### Reproduce the scoped desktop check

After copying and building the current source in the guests, run the following on the Air with both
VMs already started without a reader:

```bash
bash capture-desktop-air.sh ubuntu /path/to/ubuntu-screenshots
bash capture-desktop-air.sh fedora /path/to/fedora-screenshots
bash verify-first-launch-air.sh ubuntu /path/to/ubuntu-screenshots
bash verify-first-launch-air.sh fedora /path/to/fedora-screenshots
```

The scripts are in `linux/scripts/`; they use the existing VNC tools under `~/VMs/shots`. The capture
script creates 28 fictional-state images with matching readiness markers. The launch script adds three
native images using a fresh XDG profile: first `--background` launch, subsequent background launch, and
explicit activation. Ubuntu's launch check uses the installed release package. Fedora uses its native
debug binary without demo variables. Use 100% desktop scaling for the 1600×1000 VM display; restore the
original scale after capture. These checks do not exercise a physical card or Flatpak portal permissions.

# eSemnBun (codename MoldSign) — Documentation

Native re-implementation (macOS, iOS, Android, Windows, Linux/GNOME; CLI on macOS, Linux, Windows) of the Moldovan STISC MoldSign signing stack:
eID smart-card driver, PAdES/XAdES signing (single + counter-signatures with timestamps),
offline validation, and a drop-in replica of the MoldSign Server used by msign.gov.md.

**New developers:** [Developer onboarding](13-developer-onboarding.md) covers local toolchains, configurable VM access, UI evidence and publishing boundaries. Copy [the environment example](developer-environment.example.json) to the ignored `.local/` directory for your own machine inventory.

**Start here:** `../AGENTS.md` (project map, sensitivity rules) and **`../PLAN.md`** (living development plan: phases, task IDs, decisions, progress log).

| Doc | Contents |
|---|---|
| [18-integration-guide.md](18-integration-guide.md) | **Start here to understand the system.** How every connection works, with sequence diagrams: card readers, NFC, USB tokens, PIN change, phone as the card, browser and MPass, trust services, CLI, agents. Continues in [integration/](integration/) |
| [15-assistant-shortcuts.md](15-assistant-shortcuts.md) | Android launcher/Assistant shortcuts, Siri file selection, privacy boundaries and device validation |
| [01-card-protocol.md](01-card-protocol.md) | IAS/ECC mutual auth, SM channel rules, P2=04/Le=00/SSC traps, status-word playbook, Slicing crashes, recapture tools |
| [epass2003.md](epass2003.md) | Native STISC ePass2003 USB signing on five platforms, saved PINs, CLI checks and hardware acceptance |
| [safenet.md](safenet.md) | Native SafeNet IDPrime signing for supported 5110/Fusion profiles, saved PIN roles and separately gated installed clients |
| [cryptomate64.md](cryptomate64.md) | ACS CryptoMate64 recognition, desktop client requirements and hardware checks |
| [02-pades-signing.md](02-pades-signing.md) | iText-faithful incremental updates, fixed-width ByteRange, counter-signing via existing AcroForm, CMS with signingCertificateV2+chain+MDQTSA, the BouncyCastle rejection bug, byte-template method |
| [03-xades-signing.md](03-xades-signing.md) | XAdES-BES/T/C byte-exact structures incl. vendor quirks (id/basename mismatch, duplicated OCSPRef, DN spellings, #WithComments), CRL/OCSP fetching, golden extraction, XMLDSig harness |
| [04-server-replica.md](04-server-replica.md) | localhost.cts.md TLS + 18480/18443, auth/CORS rules, async session protocol (absolute Location, long-poll result), every DTO, Jersey list parsing traps, PIN UX, frontend wiring of the portal |
| [05-offline-validation.md](05-offline-validation.md) | PDF signature fields and revisions, XML references and canonicalization, offline certificate chains and report fields |
| [06-infrastructure.md](06-infrastructure.md) | CA chain, TSA/OCSP/CRL URLs, vendor suite layout, TLS p12 extraction, sensitivity table |
| [07-re-derivation-runbook.md](07-re-derivation-runbook.md) | How to re-extract EVERYTHING after a vendor update: pcsc_trace capture, memory-scan for keys, CFR decompile list, golden generation, validation harness builds, trap log |
| [08-re-inventory.md](08-re-inventory.md) | File-by-file guide to the re/ artifacts: captures, key vectors, card dumps, reference CMS, decompiled jars, RE tooling |
| [09-architecture.md](09-architecture.md) | Cross-platform architecture: layers, per-language module map, CardTransport / CosmoXCard / PinVault / Bridge / ReaderMonitor contracts, testing strategy, why no shared core |
| [10-design-system.md](10-design-system.md) | Design tokens, components, every screen (macOS menu bar, windows, sheets, iOS, Android, Windows), copy ro→en, accessibility |
| [11-build-and-release.md](11-build-and-release.md) | Per-platform build/test/package commands, `scripts/package-*.sh`, signing inputs (env only), what's been packaged, notarization recipe |
| [14-github-actions.md](14-github-actions.md) | Workflow selection, CI routing, artifact reuse, store boundaries, recovery and secret storage inventory |
| [17-android-nfc.md](17-android-nfc.md) | Android single-session NFC signing, shared PIN identities, physical evidence and diagnostics |
| [16-ios-nfc.md](16-ios-nfc.md) | Verified NFC research, iOS reader/NFC signing choice, shared PIN flow, protocol constraints and pending acceptance |
| [18-romanian-cei.md](18-romanian-cei.md) | Romanian CEI source review, experimental USB signing on Apple, Windows and GNOME, iPhone NFC, Apple HUB MAI login, simulations and hardware acceptance |
| [20-romanian-cei-apple.md](20-romanian-cei-apple.md) | macOS and iOS feature parity, Romanian CEI input and on-device CAN capture workflow |
| [19-hub-mai-iphone-plan.md](19-hub-mai-iphone-plan.md) | iPhone HUB MAI action matrix for USB, NFC, TLS and WebKit session continuity, with simulated and live acceptance criteria |
| [13-developer-onboarding.md](13-developer-onboarding.md) | Developer setup, host/device inventory, builds, UI validation, signing and release access |
| [privacy-policy.txt](privacy-policy.txt) | Public privacy policy for the store listings (App Store, Google Play, Microsoft Store): what stays on the device, what goes to the Moldovan trust services |
| [../spec/](../spec) | Cross-platform contracts: `vectors/card-crypto.json` (golden bytes every port must pass), `bridge/allowed-origins.properties`, `cli.md`, `phone-signer.md` (a paired phone signs for a computer over Bluetooth) |

## Quick start

```bash
cd swift/MoldSignKit && swift build && swift test              # core + CLI (MSIGN_NETWORK_TESTS=1 adds live TSA/CRL/OCSP)
.build/debug/esemnbun sign ~/Downloads/doc.pdf                 # → doc-semnat.pdf (PIN prompt, or MSIGN_PIN)
.build/debug/esemnbun verify ~/Downloads/doc-semnat.pdf        # validate offline
.build/debug/esemnbun server                                   # browser bridge on 127.0.0.1:18480 / :18443
open ../../apple/eSemnBun.xcodeproj                            # macOS menu-bar app, iOS app, CLI targets
cd ../../android && ./gradlew :core:test :app:assembleDebug    # Android
cd ../windows && dotnet test MoldSign.Portable.slnf            # Windows core + CLI tests (see windows/README.md)
```

Browser flow: https://msign.gov.md/#/ → Sign with MoldSign — talks to our bridge instead
of the Java suite (quit the vendor suite first — they share ports 18480/18443).

## Module map

`swift/MoldSignKit/Sources/MoldSignKit/`: `Card/` (CosmoXCard IAS/ECC driver, SecureChannel, AES/CMAC, CardTransport: PC/SC +
CryptoTokenKit) · `Formats/` (PAdES + CMS, XAdES, Validator, ChainCerts, RFC3161 request) · `Network/TrustServices`
(TSA/OCSP/CRL over plain HTTP) · `Bridge/` (MoldSign Server protocol + origin policy) · `Services/SigningService`
(app facade, card lock) · `Support/Log`. `CPCSC` = PC/SC + CommonCrypto C shims. `moldsign` = CLI source (product `esemnbun`).
Apps: `apple/Apps/{Shared,macOS,iOS}` (Xcode project `apple/eSemnBun.xcodeproj`) · `linux/` (GNOME) · `android/` · `windows/`.

## Command-line and agent integrations

- [CLI contract](../spec/cli.md) — native `esemnbun` on macOS, Linux and Windows. Card operations require an attached reader. Use `capabilities --json` for discovery and `verify --json` for offline PDF/XML checks. The explicit `card` command can read a portrait without the signing PIN.
- [Connect a local agent](../website/docs/integrations/mcp-agents.md) — configure a PDF folder and a named client in the desktop app. Ten presets and a generic Streamable HTTP option are available. Each signature requires native review, including any suggested stamp.
- [Desktop MCP contract](../spec/mcp.md) — authenticated loopback HTTP, tool arguments, job ownership, cancellation and privacy. The desktop app must be running. It owns the signing method and approval.
- [Browser bridge](04-server-replica.md) — the separate MoldSign-compatible website interface.

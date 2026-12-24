---
title: Layered architecture
description: The native apps, application services, cryptographic core, platform adapters and external systems in eSemnBun.
---

The project shares behavior across platforms without sharing one web-based UI. Apple and Linux use the Swift core. Android uses a Kotlin implementation and Windows a C# implementation. Shared contracts and golden byte vectors keep their card behavior aligned.

## Component diagram

![Layered component diagram: native interfaces call application services, which coordinate the cryptographic core and platform adapters; adapters reach the card, storage and PKI services.](/img/developers/architecture.svg)

[Open the full-size diagram](https://esemnbun.md/img/developers/architecture.svg). Arrows show calls or data exchange; the layers describe responsibilities, not separate servers. Most components run inside the app process. The operating system's smart-card service and remote PKI endpoints are outside it.

| Layer | Responsibility | What belongs elsewhere |
| --- | --- | --- |
| Native presentation | Screens, accessibility, file selection, progress and consent UI | APDU construction and cryptographic keys |
| Application services | Selected signing method and card, queued documents, identity checks, batch policy, persistence and bridge lifetime | Drawing a card or parsing USB descriptors |
| Cryptographic core | Card session, secure messaging, PDF/XML signing, verification and protocol models | Native dialogs and credential-store UI |
| Platform adapters | Card transport, cryptographic primitives, HTTP, file access and protected storage | User-facing workflow decisions |
| External systems | The reader/card, OS services, filesystem and timestamp/revocation services | App state |

## Implementation map

| Target | UI and orchestration | Core and physical transport |
| --- | --- | --- |
| macOS | SwiftUI/AppKit; `apple/Apps/macOS`, `apple/Apps/Shared` | `swift/MoldSignKit`; CryptoTokenKit for native slot access, PC/SC for CLI paths |
| iPhone / iPad | SwiftUI/UIKit; `apple/Apps/iOS`, shared screens and model | Same Swift core with `TKSmartCard` for reader sessions and Core NFC ISO 7816 sessions on supported iPhones |
| Android | Compose / Material 3; `android/app` | Kotlin `android/core` with USB CCID/T=1 in `android/transport-usb` and `IsoDep` in Android reader mode |
| Windows | WinUI 3; `windows/src/MoldSign.App` | C# `windows/src/MoldSign.Core`; Windows `WinSCard` |
| Linux | GTK4/libadwaita via Swift C interop; `linux/` | Same Swift core, pcsc-lite, OpenSSL and POSIX sockets |
| CLI | Swift on macOS/Linux and C# on Windows | Local PC/SC reader for card operations. Offline verification needs no device. |
| Desktop MCP | macOS, Windows and Linux app listeners at `http://127.0.0.1:18481/mcp` | User-selected PDF folder, one token per client and local approval for each signature |

The Swift C shim in `Sources/CPCSC/cpcsc.c` includes the platform's real PC/SC headers. Swift sees fixed-width wrappers. This matters because similarly named PC/SC types have different widths on macOS and Linux. Do not reproduce operating-system declarations by guessing their size.

## A small interface makes hardware replaceable

The Swift card transport contract is intentionally narrow:

```swift
public protocol CardTransport: AnyObject {
    var readerName: String { get }
    func transmit(_ apdu: Data) throws -> Data
    func disconnect()
}
```

`transmit` returns response data **including the final two status bytes**. `CosmoXCard` interprets card status and handles `61xx` response continuation. Kotlin's `ApduTransport` and C#'s `ICardTransport` serve the same role. A simulated card implements this boundary, so card workflows can be exercised without a physical device or a real PIN.

## Mobile NFC signing

Sign offers both methods on supported NFC phones, even with a USB reader connected. The same PIN coordinator or dialog serves both methods. NFC collects authorization first, then reads the signing certificate and signs during one foreground session per batch. The batch binds to the first accepted certificate, and known certificates must match the scanned card before PIN verification. Connection loss, a card mismatch or a PIN error ends the attempt so the user can decide how to proceed.

Stored PINs use the signing-certificate identity across both transports. NFC reuses document preparation and output handling. See the [iOS and Android protocol and sequence diagrams](reader-protocol.md#mobile-nfc-transport).

## Card identity and optional details

Signing can register a card from its public certificate without reading a portrait. The separate **Read card** flow uses the printed document number, date of birth and document expiry to access identity data without the signing PIN. One saved card can have a certificate, a protected PIN and optional details. Link an older record only when the corresponding identity is known. Removing a saved card clears associated local card data and keeps signed documents.

The certificate expiration date belongs to the signing credential. Document expiry comes from the identity document. Show the correct label for each. A saved copy of the photo never replaces the physical card for signing.

## Desktop signing requests

The native desktop app can use its own reader or a paired phone. With phone signing, the desktop prepares the document and the phone handles card authorization. A local MCP client supplies a PDF basename and optional stamp placement. The app renders the PDF and controls the selected device and approval. The client sees a job state, never a device choice. The [CLI and MCP interfaces](formats-and-bridge.md#cli-and-mcp) share document code but have different permissions.

## State, concurrency and identity

Card operations are serialized through the signing service. A secure session contains a changing send sequence counter; interleaving two operations would make the host and card disagree. Kotlin and C# use static/shared locks; Swift's lock belongs to the service instance, so callers must share the intended service instead of creating independent services for the same reader. These locks do not coordinate unrelated processes such as the vendor app.

Each reader has a card generation. Removal/reinsertion changes that generation and invalidates cached certificate data. A slow certificate read must not overwrite the state of a newer card. Selection identifies a reader and certificate, not just a position in a list.

Before PIN verification, the service reads the certificate again and compares it with the approved identity. A mismatch stops the operation before `VERIFY`. Certificate SHA-1 is used as an identity/cache identifier in this protocol; that does not mean PDF signatures use SHA-1.

Blocking card and network work runs away from the UI thread. Results return through the platform's UI scheduler: the main actor/queue on Apple, coroutine/UI state on Android, the WinUI dispatcher on Windows, and GLib's main loop on Linux. `DispatchQueue.main` alone is not a GTK main-loop integration.

## Platform services and their limits

| Concern | Platform solution |
| --- | --- |
| Remembered PIN | Apple Keychain and system authentication; Android Keystore encryption and biometric APIs; Windows credential storage and platform authentication; Linux Secret Service |
| Files | Apple document pickers/security-scoped access; Android Storage Access Framework and content URIs; Windows native pickers/filesystem; Linux GTK/GIO and desktop portals |
| Background operation | macOS menu bar and helper, Windows tray/helper, Android foreground service, Linux application hold/desktop portal; iOS execution depends on app lifecycle |
| Network compatibility | A controlled HTTP path for the PKI endpoints, preserving required HTTP URLs and avoiding unintended HSTS/proxy behavior |

These mechanisms have different guarantees. Linux Secret Service, for example, does not provide the same per-read biometric gate as a mobile keystore flow. A simulator cannot establish physical reader compatibility or distribution entitlements.

## Where to begin a change

Trace a user action from its screen to the application service, then into the core or adapter. For a protocol change, inspect `Card/Card.swift`, the Kotlin/C# equivalents, `spec/vectors/card-crypto.json` and simulated-card tests together. For a UI change, begin with [the design-system boundaries](design-system.md). For a delivery change, begin with [the workflow matrix](releasing.md).

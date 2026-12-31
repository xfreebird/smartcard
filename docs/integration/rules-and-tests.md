# Safety rules, failures and tests

Part of the [integration guide](../18-integration-guide.md).

## Rules that must survive any change

A wrong PIN costs the person an attempt, and a blocked card can mean a visit to an office. These rules exist for that reason.

1. **One attempt.** A PIN is sent once per operation. No code sends it again: not after an error, not with another role, not with another driver.
2. **Unknown is not failed.** If the connection breaks after a PIN command left, the outcome is unknown. Say so and stop.
3. **Bind before the PIN.** Compare the live certificate with the chosen one directly before the PIN goes out. Use the full DER or SHA-256 for tokens.
4. **Recovery only before the PIN.** One power cycle, once per reader in 30 seconds, only for the eID in a reader. Add no other retries.
5. **Know the device first.** A recognized token is never tried as an eID. An unsupported token stops the operation.
6. **End the login.** A token session ends with a reset or power-off, also on errors.
7. **One card operation at a time.** Everything goes through the process-wide card lock. Two mixed sessions break secure messaging.
8. **Check what comes back.** A signature from a token, a phone or a vendor library is verified before it enters a document.
9. **Approval is separate from the PIN.** A saved PIN is no permission. A website, an agent or a computer always needs its own approval.
10. **Never overwrite.** Signed copies are new files.
11. **A PIN stays where it was typed.** Never on a command line, in a log, in a crash report or over the phone link.
12. **No real-card experiments.** Wrong PINs, blocked states and PIN changes are tested with simulators. Real cards only with their owner.

### What is never logged

The diagnostic log is off by default and records numbers, yes or no values, status words and fixed code words only. Never add a text field or an error description: these carry paths and
names. Never logged: PINs, keys, card data, certificates, names, document names and serial numbers. The rules are in [diagnostics.md](../../spec/diagnostics.md).

## Failures

| What happened | What the code sees | What it does |
|---|---|---|
| No reader or no card | Transport error | Ask for it. No PIN was sent |
| Another card than chosen | Certificate differs | Stop with `cardChanged`. No PIN was sent |
| Card in a strange state | `6985`, `6988` or a wrong MAC during authentication | One power cycle, one more authentication, then ask to insert the card again |
| Card key refused | `63xx` during authentication | Stop. Repeating costs the card's own counter |
| Wrong PIN | `63Cx` | Stop, delete the saved PIN, show the attempts left |
| Wrong PIN on ePass2003 | `6300` | The same, without a number |
| PIN blocked | `6983` | Stop, explain the PUK |
| Token login without a clear answer | Anything else after the PIN | "Outcome unknown", delete the saved PIN, stop |
| Token still active after power-off (Android) | `reader.power-off.unconfirmed` in the log | Tell the person to unplug the token |
| NFC card moved away | Connection lost | Stop the batch. Files already signed stay |
| Timestamp server not reachable | Network error after the card step | Write no file. The PIN was right |
| Phone link lost | `connectionLost` | Write no file, do not repeat |
| Portal shows no card | Name not resolved, ports taken, or access refused in the browser | `BridgeNameCheck`, quit the vendor suite, allow local network access |

## Testing without hardware

| Connection | Simulator or fake | Shared vectors |
|---|---|---|
| eID | [`SimulatedCosmoXCard`](../../swift/MoldSignKit/Tests/MoldSignKitTests/Support/SimulatedCosmoXCard.swift), [`TestEidCard`](../../android/core/src/testFixtures/kotlin/md/moldsign/core/TestEidCard.kt), [`CosmoXCardTests`](../../windows/tests/MoldSign.Core.Tests/CosmoXCardTests.cs) | [`card-crypto.json`](../../spec/vectors/card-crypto.json) |
| ePass2003 | `SimulatedEPass2003` in [Swift](../../swift/MoldSignKit/Tests/MoldSignKitTests/Support/SimulatedEPass2003.swift), [Kotlin](../../android/core/src/test/kotlin/md/moldsign/core/SimulatedEPass2003.kt) and [C#](../../windows/tests/MoldSign.Core.Tests/SimulatedEPass2003.cs) | [`epass2003.json`](../../spec/vectors/epass2003.json), [`epass2003-tdea.json`](../../spec/vectors/epass2003-tdea.json) |
| SafeNet IDPrime | `SimulatedIDPrime` in [Swift](../../swift/MoldSignKit/Tests/MoldSignKitTests/Support/SimulatedIDPrime.swift), [Kotlin](../../android/core/src/test/kotlin/md/moldsign/core/SimulatedIDPrime.kt) and [C#](../../windows/tests/MoldSign.Core.Tests/SimulatedIDPrime.cs) | [`idprime.json`](../../spec/vectors/idprime.json) |
| Installed client | [`SafeNetClientCardTests`](../../swift/MoldSignKit/Tests/MoldSignKitTests/SafeNetClientCardTests.swift), a synthetic library in the tests | - |
| Android USB | [`SimulatedCcidReader`](../../android/transport-usb/src/test/kotlin/md/moldsign/transport/usb/SimulatedCcidReader.kt) | - |
| Token PIN change | The token simulators | [`token-pin-change.json`](../../spec/vectors/token-pin-change.json) |
| Phone | [`TestComputer`](../../android/core/src/testFixtures/kotlin/md/moldsign/core/phonesigner/TestComputer.kt), [`PhoneSignerTests`](../../swift/MoldSignKit/Tests/MoldSignKitTests/PhoneSignerTests.swift) | [`phone-signer.json`](../../spec/vectors/phone-signer.json), [`qr-code.json`](../../spec/vectors/qr-code.json) |
| Browser bridge | [`BridgeEndToEndTests`](../../swift/MoldSignKit/Tests/MoldSignKitTests/BridgeEndToEndTests.swift), [`BridgeHostTests`](../../windows/tests/MoldSign.Core.Tests/BridgeHostTests.cs), [`SigningBridgeRoutesTest`](../../android/core/src/test/kotlin/md/moldsign/core/SigningBridgeRoutesTest.kt) | [`allowed-origins.properties`](../../spec/bridge/allowed-origins.properties) |
| PDF input | - | [`corpus/manifest.json`](../../spec/pdf/corpus/manifest.json), [`stamp-vectors.json`](../../spec/pdf/stamp-vectors.json) |

A simulator that accepts a command proves that the code follows our understanding of the device. It does not prove the device. Say in the pull request which of the two you have.

```bash
(cd swift/MoldSignKit && swift test)      # Swift core with simulated devices
scripts/test-portable-macos.sh            # the same through the Linux code paths
scripts/test-offline-macos.sh             # with outside connections refused
(cd android && ./gradlew :core:test :transport-usb:testDebugUnitTest)
(cd windows && dotnet test MoldSign.Portable.slnf)
```

Live timestamp, CRL and OCSP tests run only with `MSIGN_NETWORK_TESTS=1`.

### Screens without a device

Debug builds show fictional cards and connection states. These variables never open a reader or a radio.

| Variable | Shows |
|---|---|
| `MSIGN_DEMO_CARDS=2` or `none` | Fictional cards, or none |
| `MSIGN_DEMO_PAIRING=code` or `wrong` | The pairing dialog. More steps per platform: see [AGENTS.md](../../AGENTS.md) |
| `MSIGN_DEMO_PHONE=connected`, `searching`, `token` and others | "Phone" as the source, Windows and GNOME |
| `MSIGN_DEMO_BRIDGE_NAME=blocked` | The notice about a blocked bridge name, Mac and Windows |

UI suites are in [testing](../testing/README.md).

## Where is it in the code

Paths are relative to the root named in the header.

| Topic | Swift: `swift/MoldSignKit/Sources/MoldSignKit/` | Kotlin: `android/core/src/main/kotlin/md/moldsign/core/` | C#: `windows/src/MoldSign.Core/` |
|---|---|---|---|
| Signing facade | `Services/SigningService.swift`, `Card/SigningCredential.swift` | `application/SigningService.kt` | `Services/SigningService.cs` |
| Transports | `Card/Transport.swift` | `card/ApduTransport.kt`, USB: `CcidTransport.kt` in `android/transport-usb` | `Transport/WinSCardTransport.cs` |
| Token recognition | `Card/TokenRecognition.swift` | `card/TokenRecognition.kt` | `Card/TokenRecognition.cs` |
| eID | `Card/Card.swift`, `Card/SecureChannel.swift` | `card/CosmoXCard.kt` | `Card/CosmoXCard.cs`, `Card/CardRecovery.cs` |
| ePass2003 | `Card/EPass2003Card.swift`, `Card/EPass2003Channel.swift` | `card/EPass2003Card.kt`, `card/EPass2003Channel.kt` | `Card/EPass2003Card.cs` |
| SafeNet IDPrime | `Card/IDPrimeCard.swift` | `card/IDPrimeCard.kt` | `Card/IDPrimeCard.cs` |
| Installed clients | `Card/SafeNetClientCard.swift` | - | `Card/SafeNetClientProvider.cs` |
| PIN change | `Card/PINManagement.swift`, `Card/TokenPINManagement.swift` | `card/PinManagement.kt`, `card/TokenPinManagement.kt` | `Card/PinManagement.cs`, `Card/TokenPinManagement.cs` |
| Phone protocol | `PhoneSigner/PhoneSignerSession.swift` | `phonesigner/PhoneSignerPhoneSession.kt` | `PhoneSigner/` |
| Bridge | `Bridge/Server.swift` | `bridge/BridgeServer.kt`, `bridge/SigningBridgeRoutes.kt` | `Bridge/BridgeProtocol.cs`, host: `BridgeHost.cs` in `MoldSign.App` |
| PAdES and XAdES | `Formats/Signing.swift`, `Formats/XAdES.swift` | `formats/PadesCmsSigner.kt`, `formats/XadesDocumentSigner.kt` | `Signing/PadesSigner.cs`, `Signing/XadesSigner.cs` |
| Validation | `Formats/Validation.swift`, `Formats/XMLSignatureValidator.swift` | `formats/OfflineValidator.kt` | `Signing/Validator.cs` |
| Trust services | `Network/TrustServices.swift` | `network/MdTrustServices.kt` | `Signing/TrustServices.cs` |
| Diagnostics | `Diagnostics/DiagnosticLog.swift`, `Diagnostics/DeviceProbe.swift` | `diagnostics/DiagnosticLog.kt`, `diagnostics/DeviceProbe.kt` | `Diagnostics/DiagnosticLog.cs`, `Diagnostics/DeviceProbe.cs` |

Platform code outside the cores:

| Topic | Apple: `apple/Apps/` | Android: `android/app/src/main/kotlin/md/moldsign/app/` | Windows: `windows/src/` | GNOME: `linux/Sources/MoldSignGnome/` |
|---|---|---|---|---|
| NFC | `iOS/Services/NFCSigningSession.swift`, `Shared/Services/NFCBatchPlan.swift` | `nfc/NfcSigningController.kt`, `nfc/NfcRadio.kt` | - | - |
| Bluetooth | `iOS/PhoneSigner/PhoneSignerPeripheral.swift`, `macOS/PhoneSigner/PhoneSignerCentral.swift` | `phonesigner/AndroidPhoneSignerPeripheral.kt` | `MoldSign.App/Services/PhoneSignerCentral.cs` | `Infrastructure/PhoneSigner/BlueZCentral.swift` |
| Approval | `Shared/Model/BridgeAuthorizationCoordinator.swift`, `Shared/Model/PINCoordinator.swift` | `application/ConsentBroker.kt` | `MoldSign.App/Services/ConsentCoordinator.cs` | `Application/BridgeAuthorizationCoordinator.swift` |
| Saved PINs | `Shared/Services/PinVault.swift` | `pin/PinVault.kt` | `MoldSign.App/Services/PinVault.cs` | `Infrastructure/PinVault.swift` |
| Bridge host | `Shared/Model/AppModel.swift` | `bridge/BridgeService.kt` | `MoldSign.App/Services/BridgeHost.cs` | `Infrastructure/BridgeHost.swift` |
| MCP | `macOS/Automation/MCP/` | - | `MoldSign.Desktop/Mcp/` | `Infrastructure/MCP/` |

The Windows 7 to 8.1 app has its own files in [`windows/legacy/Core`](../../windows/legacy/Core): `LegacySigningService.cs`, `Bridge/LegacyBridgeHost.cs`, `PhoneSigner/`.

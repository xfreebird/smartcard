// swift-tools-version: 6.0
import PackageDescription

// Hardware-free tests for the app's authorization/session policy. UI apps remain Xcode targets.
let package = Package(
    name: "AppleAppPolicies",
    platforms: [.macOS(.v14), .iOS(.v17)],
    dependencies: [.package(path: "../swift/MoldSignKit")],
    targets: [
        .target(name: "MacMCPKit", dependencies: [.product(name: "MoldSignKit", package: "MoldSignKit")],
                path: "Apps/macOS/Automation/MCP"),
        .testTarget(name: "MacMCPTests", dependencies: ["MacMCPKit"], path: "Tests/MacMCPTests"),
        // Compiles reusable UI without access to the signing core or application models.
        .target(name: "DesignSystem", path: "Apps/Shared/DesignSystem"),
        .target(name: "VerificationPolicies", dependencies: [.product(name: "MoldSignKit", package: "MoldSignKit")],
                path: "Apps/Shared/Services/Documents",
                exclude: ["CoreCertificateReader.swift", "CoreDocumentSigner.swift", "DocumentWorkflows.swift", "RomanianDocumentOperation.swift"],
                sources: ["DocumentVerifying.swift", "DocumentVerificationModel.swift", "CoreDocumentVerifier.swift",
                          "DocumentStamps.swift", "ExistingSignaturesModel.swift", "ExistingSigner.swift"]),
        .target(name: "IdentityScan", dependencies: [.product(name: "MoldSignKit", package: "MoldSignKit")],
                path: "Apps/Shared/Services/Identity", sources: ["IdentityDocumentScan.swift", "PhoneIdentityPreview.swift", "IdentityUnlockSession.swift"]),
        .testTarget(name: "VerificationPoliciesTests", dependencies: [
            "VerificationPolicies", "DesignSystem", .product(name: "MoldSignKit", package: "MoldSignKit"),
            .target(name: "IdentityScan", condition: .when(platforms: [.macOS]))
        ], path: "Tests/VerificationPoliciesTests"),
        .target(name: "AppBatch", path: "Apps/Shared/Services",
                exclude: ["Identity", "SelectedReader.swift", "BridgeDecisionBox.swift", "StampDecisionBox.swift", "PinVault.swift", "ReaderMonitor.swift", "MockReaderMonitor.swift", "MemoryPinVault.swift", "Activity", "Documents", "BridgeName", "L10n.swift", "AppPreferencesStore.swift", "BrowserLocale.swift", "Demo", "PhoneSigner"],
                sources: ["BrowserNavigationPolicy.swift", "MobilePortalLoginPolicy.swift", "SavedCardIdentityStore.swift", "SavedTokenIdentityStore.swift", "PINPersistenceAuthority.swift", "NFCSigningIdentity.swift", "NFCBatchPlan.swift", "NFCSessionDiagnostics.swift", "BlockingCardCommand.swift", "CancellableRequestScope.swift", "DecisionChannel.swift", "DroppedDocumentLoader.swift", "SigningBatchRunner.swift", "ReaderSelectionPolicy.swift", "UpdateManifest.swift", "BrowserBookmark.swift", "ProcessShutdown.swift", "BrowserLocaleScript.swift"]),
        .target(name: "DemoModePolicy", path: "Apps/Shared/Services/Demo",
                exclude: ["ProtectionPreview.swift", "ScenarioDocumentSigner.swift", "DemoScenarioState.swift", "GatedCardTransport.swift", "DemoDocumentSigner.swift", "DemoDocumentVerifier.swift", "DemoServiceProviding.swift", "DemoServices.swift", "ScreenshotFixtures.swift"], sources: ["DemoHardwareGate.swift", "DemoDocumentProviding.swift", "DemoDocumentFiles.swift", "DemoNotices.swift"]),
        .testTarget(name: "DemoModePolicyTests", dependencies: ["DemoModePolicy"], path: "Tests/DemoModePolicyTests"),
        .testTarget(name: "AppBatchTests", dependencies: ["AppBatch"], path: "Tests/AppBatchTests"),
        .target(name: "DocumentLibrary", path: "Apps/Shared/Services/Activity"),
        .testTarget(name: "DocumentLibraryTests", dependencies: ["DocumentLibrary"], path: "Tests/DocumentLibraryTests"),
        .target(name: "ReaderInsertionPolicy", path: "Helpers/ReaderWatcher",
                exclude: ["main.swift", "md.esemnbun.reader-watcher.plist", "StoreInfo.plist", "README.md", "ReaderWatcher.entitlements"], sources: ["InsertionPolicy.swift"]),
        .testTarget(name: "ReaderInsertionPolicyTests", dependencies: ["ReaderInsertionPolicy"], path: "Tests/ReaderInsertionPolicyTests"),
        .target(name: "MainWindowPolicy", path: "Apps/macOS/WindowPolicy"),
        // The bridge's name on networks whose router drops it: the built-in browser's own route (both apps) and
        // the Mac's notice for other browsers.
        .target(name: "BridgeNameRouting", dependencies: [.product(name: "MoldSignKit", package: "MoldSignKit")],
                path: "Apps/Shared/Services/BridgeName"),
        .target(name: "BridgeNameNotice", dependencies: [.product(name: "MoldSignKit", package: "MoldSignKit")],
                path: "Apps/macOS/BridgeName"),
        .testTarget(name: "BridgeNameTests", dependencies: ["BridgeNameRouting", "BridgeNameNotice", .product(name: "MoldSignKit", package: "MoldSignKit")],
                    path: "Tests/BridgeNameTests"),
        // iOS logic that runs on any Apple platform: share-extension inbox and the NFC bridge transport.
        .target(name: "MobileServices", dependencies: [.product(name: "MoldSignKit", package: "MoldSignKit")],
                path: "Apps/iOS",
                exclude: ["Assets.xcassets", "en.lproj", "ro.lproj", "ru.lproj", "Info.plist", "LaunchResources",
                          "LaunchScreen.storyboard", "PrivacyInfo.xcprivacy", "eSemnBun.entitlements",
                          "BrowserAuthenticationOptions.swift", "BrowserScreen.swift", "DocumentActions.swift",
                          "RomanianCardChoice.swift", "RomanianCANEntry.swift",
                          "HomeScreenQuickActions.swift", "MobileSettingsView.swift", "MoldSigniOSApp.swift",
                          "MobileSavePINSheet.swift", "MobileIdentityView.swift", "MobileIdentityActions.swift", "MobileIdentityHome.swift", "MobileIdentityCamera.swift", "MobileIdentityEntry.swift", "MobileIdentitySample.swift",
                          "Services/NFCIdentityReader.swift", "Services/NFCBrowserCoordinator.swift", "Services/NFCSigningSession.swift",
                          "Services/SigningCardChoice.swift", "Services/PortalBrowserProxy.swift", "PhoneSigner/ComputerSigningViews.swift",
                          "PhoneSigner/PhoneSignerPeripheral.swift", "PhoneSigner/PhoneSignerPhone.swift"],
                sources: ["PhoneSigner/PhonePairingLifecycle.swift", "SharedDelivery.swift", "SharedDocumentInbox.swift", "Services/NFCBrowserTransport.swift", "Services/MobileCertificateDiscovery.swift", "Services/MobileIdentityPreview.swift", "Services/MobileIdentityShare.swift", "Services/MobileIdentityVault.swift"]),
        .testTarget(name: "MobileServicesTests", dependencies: ["MobileServices", .product(name: "MoldSignKit", package: "MoldSignKit")],
                    path: "Tests/MobileServicesTests"),
        .testTarget(name: "MainWindowPolicyTests", dependencies: ["MainWindowPolicy"], path: "Tests/MainWindowPolicyTests")
    ],
    swiftLanguageModes: [.v5]
)

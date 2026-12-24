# macOS distribution variants

Two shared schemes use the same macOS target and source:

| Scheme | Run configuration | Archive configuration | Distribution |
| --- | --- | --- | --- |
| `eSemnBun-macOS-Desktop` | `Debug` | `Release` | Full desktop app, Developer ID signing and notarized DMG |
| `eSemnBun-macOS-AppStore` | `AppStore Debug` | `AppStore Release` | Sandboxed app, Apple Distribution signing and App Store package |

The original `eSemnBun-macOS` scheme remains a compatible alias for the desktop build. Both variants use the existing `md.esemnbun.mac` identifier and therefore share the application identity; install one distribution at a time.

The Store configurations define `APP_STORE`, use CryptoTokenKit for smart-card access and use `Configuration/AppStore.entitlements`. The Store app embeds a separately sandboxed reader watcher. Users can enable it in onboarding or General settings to reopen the app after Quit. The existing foreground-only preference does not register the agent on upgrade. Signed results stay in the app library. Save As exports a result, and General settings can remember a user-selected folder for automatic PDF and XML copies. A failed copy leaves the signed result available for export.

The Store bridge retains normal TLS validation, allowed-origin checks and consent/PIN authorization. Arbitrary filesystem bridge routes are disabled. The bundled vendor localhost identity remains a distribution/review consideration; network entitlements permit the listener but do not imply Store approval.

Feature availability:

| Feature | Desktop | App Store |
| --- | --- | --- |
| Sign and verify documents, activity, language/theme, demo mode, saved PINs | Yes | Yes |
| Smart-card transport | PC/SC | CryptoTokenKit |
| Embedded browser, loopback HTTPS bridge and bundled localhost identity | Yes | Yes, data-only signing routes |
| Separate reader-insertion watcher | Yes | Opt-in sandboxed agent |
| Reader detection while app is running | Yes | Yes |
| Output beside original file | Yes | Save As or choose the original folder for automatic copies |
| Direct-distribution vendor termination | Yes | Disabled |

Build locally without distribution credentials:

```sh
xcodebuild -project apple/eSemnBun.xcodeproj -scheme eSemnBun-macOS-Desktop -configuration Debug build
xcodebuild -project apple/eSemnBun.xcodeproj -scheme eSemnBun-macOS-AppStore -configuration 'AppStore Debug' build
```

Package the full desktop version:

```sh
MACOS_SIGN_IDENTITY='Developer ID Application' scripts/package-macos.sh
```

Package the Store version using match signing assets:

```sh
bundle exec fastlane mac_store_release
```

Or use installed signing assets directly:

```sh
MAC_APP_STORE_PROFILE='match AppStore md.esemnbun.mac' apple/scripts/package-app-store.sh
```

The Store script archives `AppStore Release` and exports locally; it does not upload. `APPLE_TEAM_ID` overrides the configured team, `MAC_APP_STORE_PROFILE` selects the provisioning profile, and `MAC_APP_STORE_OUTPUT` selects the output directory (default `dist/macos-app-store`). `AppStore.xcconfig` remains available as a compatibility override for external archive tooling; the shared Store scheme does not require it.

## Privacy manifests

The app targets bundle `Apps/iOS/PrivacyInfo.xcprivacy` and `Apps/macOS/PrivacyInfo.xcprivacy`. Verify both with `plutil -lint` and inspect the manifests in the exported apps before submission.

| API category | Reasons | Uses in the app |
| --- | --- | --- |
| UserDefaults | `CA92.1`, `1C8F.1` | App preferences, the iOS document widget’s shared settings and the Mac reader watcher’s shared demo preference. |
| File timestamps | `C617.1`, `3B52.1` | Document discovery inside the app container and metadata checks on user-selected files and folders. These checks include file protection, detached verification and the Mac MCP folder. |

There is no third-party crash or performance reporter in the app targets. Recheck the declared data types and [Apple’s required reasons](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api) when adding SDKs or changing file handling. Test hardware signing, Keychain access and export on installed signed builds before submission.

import SwiftUI

/// The existing product artwork identifies a physical token without exposing
/// certificate data or implying that a disconnected device is ready to sign.
struct TokenDeviceArtwork: View {
    var family: SavedTokenIdentityStore.Entry.Family? = nil

    var body: some View {
        ZStack {
            if family == .cryptoMateClient {
                Image(systemName: "cable.connector")
                    .font(.system(size: 28, weight: .medium)).foregroundStyle(.white)
            } else if let family {
                Image(family == .ePass2003 ? "EPass2003" : "SafeNet", bundle: USBTokenFace.artworkBundle)
                    .resizable().scaledToFit().padding(6)
                    .rotationEffect(.degrees(-8))
            } else {
                Image("EPass2003", bundle: USBTokenFace.artworkBundle)
                    .resizable().scaledToFit().frame(width: 62, height: 26)
                    .rotationEffect(.degrees(-12)).offset(x: -3, y: -9)
                Image("SafeNet", bundle: USBTokenFace.artworkBundle)
                    .resizable().scaledToFit().frame(width: 59, height: 26)
                    .rotationEffect(.degrees(8)).offset(x: 3, y: 11)
            }
        }
        .frame(width: 76, height: 56)
        .background(LinearGradient(colors: [Color(rgb: 0x142751), Color(rgb: 0x245CD3)],
                                   startPoint: .bottomLeading, endPoint: .topTrailing),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.18)))
        .accessibilityHidden(true)
    }
}

/// Shared entry into USB-token settings. Explicit text colours prevent an
/// enclosing Button's accent tint from lowering the description's contrast.
struct USBTokenSettingsEntry: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "key.horizontal")
                    #if os(macOS)
                    .font(.title2)
                    #endif
                    .foregroundStyle(Theme.brand)
                    .frame(width: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.text(.token_native_title)).font(.headline)
                    Text(L10n.text(.token_settings_detail)).font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .foregroundStyle(Color.secondary).accessibilityHidden(true)
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.tokens")
    }
}

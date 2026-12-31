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
                    .resizable().interpolation(.high).antialiased(true).scaledToFit().padding(6)
                    .rotationEffect(.degrees(-8))
            } else {
                Image("EPass2003", bundle: USBTokenFace.artworkBundle)
                    .resizable().interpolation(.high).antialiased(true).scaledToFit().frame(width: 62, height: 26)
                    .rotationEffect(.degrees(-12)).offset(x: -3, y: -9)
                Image("SafeNet", bundle: USBTokenFace.artworkBundle)
                    .resizable().interpolation(.high).antialiased(true).scaledToFit().frame(width: 59, height: 26)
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

#if os(iOS)
/// The words of the entry into USB-token settings, in the style of the rows around it.
struct USBTokenSettingsLabel: View {
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text(.token_native_title)).foregroundStyle(Color.primary)
                Text(L10n.text(.token_settings_detail)).font(.caption).foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
        } icon: { Image(systemName: "key").foregroundStyle(Theme.brand) }
    }
}
#endif

package md.moldsign.app.ui.components

import androidx.compose.ui.graphics.ImageBitmap

/** Values ready to draw; no certificate, device or service objects cross this boundary. */
data class IdentityCardContent(
    val readerId: String,
    val readerName: String,
    val holder: String,
    val surname: String,
    val givenNames: String,
    val validUntil: String,
    val issuer: String,
    val hasIdentity: Boolean,
    val problem: String?,
    val hueShift: Float,
    val description: String,
    val portrait: ImageBitmap? = null,
    val documentExpiry: Boolean = false,
    val savedCopy: Boolean = false,
    /** Zero for an eID. Positive values keep all credentials on a single USB token face. */
    val tokenCertificateCount: Int = 0,
    val tokenBusy: Boolean = false,
    val tokenBrand: UsbTokenBrand? = null,
    /** A token without an available signing identity uses a neutral USB status panel. */
    val usbStatus: String? = null,
    /** Keep a token holder and the structured organization on separate lines. */
    val tokenOrganization: String? = null,
    val romanian: Boolean = false,
)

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
    val needsCertificateChoice: Boolean = false,
)

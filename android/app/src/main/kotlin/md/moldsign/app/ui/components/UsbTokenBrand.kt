package md.moldsign.app.ui.components

import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.painter.BitmapPainter
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.imageResource
import androidx.compose.ui.graphics.ImageBitmap
import md.moldsign.app.R

/** The wallet and PIN prompt show the same product for a selected credential. */
enum class UsbTokenBrand(
    val maker: String,
    val product: String,
    @DrawableRes val artwork: Int,
    @StringRes val pinHint: Int,
    @StringRes val pinHelp: Int,
) {
    EPASS2003("FEITIAN", "ePass2003", R.drawable.epass2003, R.string.token_epass_pin_hint, R.string.token_epass_pin_description),
    SAFENET("THALES", "SafeNet eToken", R.drawable.safenet, R.string.token_safenet_pin_hint, R.string.token_safenet_pin_description),
}

/** The drawing is far larger than most places that show it. Mipmaps keep its edges smooth when it is shrunk. */
@Composable
internal fun UsbTokenBrand.artworkPainter(): Painter {
    val resources = LocalResources.current
    return remember(resources, artwork) {
        val image = ImageBitmap.imageResource(resources, artwork)
        image.asAndroidBitmap().setHasMipMap(true)
        BitmapPainter(image, filterQuality = FilterQuality.High)
    }
}

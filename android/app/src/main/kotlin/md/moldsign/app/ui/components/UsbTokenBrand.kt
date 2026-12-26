package md.moldsign.app.ui.components

import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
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

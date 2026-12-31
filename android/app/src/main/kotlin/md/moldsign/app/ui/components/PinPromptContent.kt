package md.moldsign.app.ui.components

import md.moldsign.app.R

data class PinPromptContent(
    val holder: String,
    val requester: String?,
    val documentNames: List<String>,
    val format: String,
    val attemptsLeft: Int?,
    val tokenBrand: UsbTokenBrand? = null,
    val usesSignaturePin: Boolean = false,
) {
    val pinLabel: Int? get() = when (tokenBrand) {
        UsbTokenBrand.SAFENET -> if (usesSignaturePin) R.string.token_safenet_signature_pin_label else R.string.token_safenet_pin_label
        UsbTokenBrand.EPASS2003 -> R.string.token_epass_pin_label
        null -> null
    }

    val pinHint: Int? get() = if (tokenBrand == UsbTokenBrand.SAFENET && usesSignaturePin)
        R.string.token_safenet_signature_pin_hint else tokenBrand?.pinHint

    val pinHelp: Int get() = if (tokenBrand == UsbTokenBrand.SAFENET && usesSignaturePin)
        R.string.token_safenet_signature_pin_description else tokenBrand?.pinHelp ?: R.string.pin_hint

    val invalidInputHelp: Int get() = when (tokenBrand) {
        UsbTokenBrand.EPASS2003 -> R.string.token_pin_invalid_ascii
        UsbTokenBrand.SAFENET -> R.string.token_pin_invalid_digits
        null -> R.string.pin_invalid_digits
    }

    fun hasInvalidCharactersOrLength(pin: String): Boolean =
        pin.length > (if (tokenBrand == null) 8 else 16) || pin.any {
            if (tokenBrand == UsbTokenBrand.EPASS2003) it.code !in 0x20..0x7E else it !in '0'..'9'
        }

    /** Validate the original input. Discarding characters could silently change a pasted PIN. */
    fun accepts(pin: String): Boolean = when (tokenBrand) {
        UsbTokenBrand.EPASS2003 -> pin.length in 4..16 && pin.all { it.code in 0x20..0x7E }
        UsbTokenBrand.SAFENET -> pin.length in 4..16 && pin.all { it in '0'..'9' }
        null -> pin.length in 4..8 && pin.all { it in '0'..'9' }
    }
}

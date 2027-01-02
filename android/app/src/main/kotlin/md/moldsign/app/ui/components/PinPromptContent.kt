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
    /** A Romanian identity card: its signing PIN, six to twelve characters. */
    val romanian: Boolean = false,
    /** The card access number is asked for with the PIN (NFC, none kept for the card). */
    val asksAccessNumber: Boolean = false,
    /** The sheet came back because a card held to the phone turned out to be a Romanian identity card. */
    val announcesRomanianCard: Boolean = false,
) {
    private val cei: Boolean get() = romanian && tokenBrand == null

    val pinLabel: Int? get() = when (tokenBrand) {
        UsbTokenBrand.SAFENET -> if (usesSignaturePin) R.string.token_safenet_signature_pin_label else R.string.token_safenet_pin_label
        UsbTokenBrand.EPASS2003 -> R.string.token_epass_pin_label
        null -> if (cei) R.string.ro_pin_title else null
    }

    val pinHint: Int? get() = if (tokenBrand == UsbTokenBrand.SAFENET && usesSignaturePin)
        R.string.token_safenet_signature_pin_hint else tokenBrand?.pinHint

    val pinHelp: Int get() = if (tokenBrand == UsbTokenBrand.SAFENET && usesSignaturePin)
        R.string.token_safenet_signature_pin_description else tokenBrand?.pinHelp ?: if (cei) R.string.ro_pin_format else R.string.pin_hint

    val invalidInputHelp: Int get() = when (tokenBrand) {
        UsbTokenBrand.EPASS2003 -> R.string.token_pin_invalid_ascii
        UsbTokenBrand.SAFENET -> R.string.token_pin_invalid_digits
        null -> if (cei) R.string.ro_pin_format else R.string.pin_invalid_digits
    }

    /**
     * The PIN may hold letters and signs: an ePass2003 PIN, and a Romanian card's signing PIN once its holder
     * changed the six digits it came with. The keyboard then offers them; the other PINs get the digits alone.
     */
    val takesLetters: Boolean get() = tokenBrand == UsbTokenBrand.EPASS2003 || cei

    fun hasInvalidCharactersOrLength(pin: String): Boolean =
        pin.length > (if (cei) ROMANIAN_PIN_MAXIMUM else if (tokenBrand == null) 8 else 16) || pin.any {
            if (takesLetters) it.code !in 0x20..0x7E else it !in '0'..'9'
        }

    /** Validate the original input. Discarding characters could silently change a pasted PIN. */
    fun accepts(pin: String): Boolean = when (tokenBrand) {
        UsbTokenBrand.EPASS2003 -> pin.length in 4..16 && pin.all { it.code in 0x20..0x7E }
        UsbTokenBrand.SAFENET -> pin.length in 4..16 && pin.all { it in '0'..'9' }
        null -> if (cei) isRomanianSigningPin(pin) else pin.length in 4..8 && pin.all { it in '0'..'9' }
    }

    /** The card access number, where it is asked for: exactly six digits, whatever the PIN may be. */
    fun acceptsAccessNumber(number: String): Boolean = !asksAccessNumber || isSixDigits(number)
}

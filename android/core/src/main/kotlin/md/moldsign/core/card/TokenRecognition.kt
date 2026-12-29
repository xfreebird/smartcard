package md.moldsign.core

/**
 * USB signing tokens recognized by ATR (Phase TOK, experimental). Port of the Swift
 * `TokenRecognition.swift`; the table mirrors `spec/tokens/token-families.json`.
 * Only [EPass2003Card.matches] and [IDPrimeCard.matches] enable signing.
 */
enum class TokenFamily(val id: String, val displayName: String) {
    EPASS2003("epass2003", "Feitian ePass2003"),
    SAFENET_JAVA("safenet-etoken-java", "SafeNet eToken"),
    IDPRIME("idprime", "SafeNet IDPrime"),
    CRYPTOMATE64("cryptomate64", "ACS CryptoMate64"),
}

/** A candidate of the same length matches when `(candidate & mask) == (atr & mask)` byte by byte. */
class AtrPattern(atrHex: String, maskHex: String) {
    val atr: ByteArray = Hex.decode(atrHex)
    val mask: ByteArray = Hex.decode(maskHex)

    fun matches(candidate: ByteArray): Boolean {
        if (candidate.size != atr.size || mask.size != atr.size) return false
        return candidate.indices.all { i ->
            (candidate[i].toInt() and mask[i].toInt()) == (atr[i].toInt() and mask[i].toInt())
        }
    }
}

internal enum class IDPrimeProfile { MD930, MD930_PLUS, MD940 }

object TokenRecognizer {
    private const val EXACT14 = "FFFFFFFFFFFFFFFFFFFFFFFFFFFF"

    private const val CONTACT_930 = "FFFF00FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF"
    private const val USB_IDPRIME = "FFFF00FFFFFFFF00FFFFFFFFFFFFFF000000FFFFFFFFFFFF00"

    private val idPrimeProfiles = listOf(
        AtrPattern("3B7F00000080318065B0846160FB120FFD829000", CONTACT_930) to IDPrimeProfile.MD930,
        AtrPattern("3B7F00000080318065B0846160FB120FFE829000", CONTACT_930) to IDPrimeProfile.MD930,
        AtrPattern("3BFF0000008131004380318065B08400000012017882900000", USB_IDPRIME) to IDPrimeProfile.MD930_PLUS,
        AtrPattern("3B7F00000080318065B085000000120FFE829000", "FFFF00FFFFFFFFFFFFFFFF000000FFFFFFFFFFFF") to IDPrimeProfile.MD940,
        AtrPattern("3BFF0000008131004380318065B085000000120FFE82900000", USB_IDPRIME) to IDPrimeProfile.MD940,
        AtrPattern("3BFF0000008131004380318065B08500000012017882900000", USB_IDPRIME) to IDPrimeProfile.MD940,
    )

    /** The 840 overlaps the 940 ATR mask but uses different key and PIN rules. */
    internal fun idPrimeProfile(atr: ByteArray?): IDPrimeProfile? {
        if (atr == null) return null
        val profile = idPrimeProfiles.firstOrNull { it.first.matches(atr) }?.second ?: return null
        val offset = if (atr.size == 20) 11 else 15
        if (profile == IDPrimeProfile.MD940 && atr.u8(offset) == 3 && atr.u8(offset + 1) == 0 &&
            atr.u8(offset + 2) == 0xEF) return null
        return profile
    }

    /** Only the supported 3B 7F contact profiles use the Android reader's T=0 TPDU path. */
    fun supportsIDPrimeT0(atr: ByteArray): Boolean =
        atr.size == 20 && atr.u8(1) == 0x7F && idPrimeProfile(atr) != null

    // ACOS5 v2 only. Recognition never grants permission to issue commands.
    private val cryptoMate64 = AtrPattern("3BBE9600004105200000000000000000009000",
        "FFFF00FFFFFFFFFFFF000000000000FFFFFFFF")

    fun isCryptoMate64(atr: ByteArray?): Boolean = atr != null && cryptoMate64.matches(atr)

    /** Keep in sync with the spec file (TokenRecognitionTest compares them). */
    val patterns: List<Pair<TokenFamily, AtrPattern>> = listOf(
        TokenFamily.EPASS2003 to AtrPattern("3B9F958131FE9F006646530500000071DF000000000000",
            "FFFFFFFFFFFFFFFFFFFFFFFF000000FFFFFFFFFFFFFF00"),
        TokenFamily.SAFENET_JAVA to AtrPattern("3BD518008131FE7D8073C82110F4", EXACT14),
        TokenFamily.SAFENET_JAVA to AtrPattern("3BD5180081313A7D8073C8211030", EXACT14),
        TokenFamily.SAFENET_JAVA to AtrPattern("3BD518008131FE7D68BF81AA4547", EXACT14),
        TokenFamily.SAFENET_JAVA to AtrPattern("3BD5180081313A7D68BF81AA4583", EXACT14),
        TokenFamily.SAFENET_JAVA to AtrPattern("3BD518008131FE7DDE2D8E7400F7", EXACT14),
        TokenFamily.SAFENET_JAVA to AtrPattern("3BD5180081313A7DDE2D8E740033", EXACT14),
        TokenFamily.SAFENET_JAVA to AtrPattern("3BD518008131FE7D9DAB4639D661", EXACT14),
        TokenFamily.SAFENET_JAVA to AtrPattern("3BD5180081313A7D9DAB4639D6A5", EXACT14),
        TokenFamily.IDPRIME to AtrPattern("3BFF9600008131FE4380318065B00000000012917882900069",
            "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF"),
        TokenFamily.IDPRIME to AtrPattern("3BFF0000008131004380318065B00000000012021082900000",
            "FFFF00FFFFFFFF00FFFFFFFFFFFF00000000FFFFFFFFFFFF00"),
    ) + idPrimeProfiles.map { TokenFamily.IDPRIME to it.first } + (TokenFamily.CRYPTOMATE64 to cryptoMate64)

    /** The token family for this ATR, or null (an eID card, another card, or no ATR). */
    fun family(atr: ByteArray?): TokenFamily? {
        if (atr == null || atr.isEmpty()) return null
        return patterns.firstOrNull { it.second.matches(atr) }?.first
    }

    /** Recognition is a safety boundary, independent of any native or experimental signing setting. */
    internal fun requireEid(atr: ByteArray?) {
        family(atr)?.let { throw UnsupportedTokenException(it) }
    }

    /** Mask IDPrime and CryptoMate64 identifiers. Preserve the ePass COS version. */
    fun diagnosticAtr(atr: ByteArray): ByteArray {
        val match = patterns.firstOrNull { (family, pattern) ->
            (family == TokenFamily.IDPRIME || family == TokenFamily.CRYPTOMATE64) && pattern.matches(atr)
        } ?: return atr
        return ByteArray(atr.size) { (atr.u8(it) and match.second.mask.u8(it)).toByte() }
    }
}

/** Recognized token with a disabled or unsupported profile, reader or operation. */
class UnsupportedTokenException(val family: TokenFamily) :
    Exception("${family.displayName} recognized. This operation is unavailable for this token.")

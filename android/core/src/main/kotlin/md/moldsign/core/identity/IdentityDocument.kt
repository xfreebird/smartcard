package md.moldsign.core

import java.io.ByteArrayOutputStream
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.time.DateTimeException
import java.time.LocalDate

/** Parsed TD1 document. DG1 dates retain YYMMDD, DG11 may supply the birth century. */
class IdentityDocument(
    val documentNumber: String,
    val surname: String,
    val givenNames: String,
    val nationality: String,
    val issuingState: String,
    val sex: String,
    val birthDate: String,
    val expiryDate: String,
    val portrait: ByteArray,
    val birthPlace: String? = null,
    val address: String? = null,
    val personalNumber: String? = null,
    val fullName: String? = null,
    val fullBirthDate: String? = null,
) {
    override fun toString() = "IdentityDocument(<redacted>)"

    /** Identical across NFC and contact reads, independent of the signing certificate. */
    val documentReference: String
        get() {
            val fields = listOf("eSemnBun document v1", issuingState, documentNumber, birthDate, expiryDate)
            return Sha.sha256(fields.joinToString("\u0000").encodeToByteArray(), Sha.sha256(portrait)).toHex().lowercase()
        }

    fun matchesSigningCertificate(certificate: CertificateSummary): Boolean {
        val der = certificate.der ?: return false
        if (issuingState != "MDA" || personalNumber == null || !validHolderID(personalNumber)) return false
        return try {
            holderID(der) == personalNumber
        } catch (_: Exception) {
            false
        }
    }

    /** IDP v1. The caller must encrypt these bytes at rest or in transit. */
    fun mobilePreview() = encode(Sha.sha256(documentReference.encodeToByteArray()))

    fun savedPreview(certificateDER: ByteArray): ByteArray {
        require(certificateDER.size in 1..4096)
        return encode(Sha.sha256(certificateDER))
    }

    private fun encode(binding: ByteArray): ByteArray {
        require(portrait.size <= PORTRAIT_LIMIT)
        val output = ByteArrayOutputStream(portrait.size + 1024)
        output.write(header)
        output.write(binding)
        for (field in listOf(documentNumber, surname, givenNames, nationality, issuingState, sex,
            birthDate, expiryDate, birthPlace, address, personalNumber, fullName, fullBirthDate)) {
            val value = field.orEmpty().encodeToByteArray()
            require(value.size <= 255)
            if (field != null) checkDisplayText(field)
            output.write(value.size)
            output.write(value)
        }
        output.write(portrait)
        require(output.size() + 32 <= PREVIEW_LIMIT)
        val content = output.toByteArray()
        return content + Sha.sha256(content)
    }

    companion object {
        internal const val PORTRAIT_LIMIT = 256 * 1024
        private const val PREVIEW_LIMIT = PORTRAIT_LIMIT + 1024
        private val header = bytesOf(0x49, 0x44, 0x50, 1)

        internal fun validDate(date: String): Boolean {
            if (date.length !in setOf(6, 8) || !date.all { it in '0'..'9' }) return false
            val year = date.dropLast(4).toInt()
            if (date.length == 8 && year == 0) return false
            return try {
                LocalDate.of(year, date.takeLast(4).take(2).toInt(), date.takeLast(2).toInt())
                true
            } catch (_: DateTimeException) {
                false
            }
        }

        internal fun validHolderID(id: String) = id.length == 13 && id.all { it in '0'..'9' }

        // Compare subject serialNumber (2.5.4.5), never the certificate serial or the holder's name.
        internal fun holderID(der: ByteArray): String? {
            require(der.size in 1..4096)
            val cert = CertificateFactory.getInstance("X.509").generateCertificate(der.inputStream()) as X509Certificate
            require(cert.encoded.contentEquals(der))
            val name = ChipReader(cert.subjectX500Principal.encoded).onlyChild(0x30)
            var result: String? = null
            while (!name.done) {
                val set = name.child(0x31)
                while (!set.done) {
                    val entry = set.child(0x30)
                    if (entry.read(6).toHex() != "550405") continue
                    require(result == null)
                    val encoding = when (entry.tag()) {
                        0x0C, 0x13, 0x16 -> Charsets.UTF_8
                        0x1E -> Charsets.UTF_16BE
                        0x1C -> Charsets.UTF_32BE
                        else -> return null
                    }
                    result = entry.value().toString(encoding)
                    entry.finish()
                }
            }
            return result
        }

        fun fromMobilePreview(bytes: ByteArray, reference: String): IdentityDocument {
            require(reference.length == 64)
            return decode(bytes, Sha.sha256(reference.encodeToByteArray())).also { require(it.documentReference == reference) }
        }

        internal fun fromSavedPreview(bytes: ByteArray, der: ByteArray): IdentityDocument =
            decode(bytes, Sha.sha256(der))

        private fun decode(bytes: ByteArray, binding: ByteArray): IdentityDocument {
            require(bytes.size in 68..PREVIEW_LIMIT)
            val content = bytes.copyOf(bytes.size - 32)
            require(Sha.sha256(content).contentEquals(bytes.copyOfRange(content.size, bytes.size)))
            val reader = ChipReader(content)
            require(reader.take(4).contentEquals(header))
            require(reader.take(32).contentEquals(binding))
            fun text(limit: Int): String {
                val count = reader.int(1)
                require(count <= limit)
                return displayText(reader.take(count))
            }
            fun mrz(limit: Int, digits: Boolean = false, optional: Boolean = false): String {
                val value = text(limit)
                require((optional || value.isNotEmpty()) && value.trim() == value && "  " !in value)
                require(value.all { it == ' ' || it in 'A'..'Z' || (digits && it in '0'..'9') })
                return value
            }
            fun optional(limit: Int) = text(limit).ifEmpty { null }
            val number = mrz(22, digits = true)
            val surname = mrz(30)
            val names = mrz(28, optional = true)
            val nationality = mrz(3)
            val state = mrz(3)
            val sex = text(1)
            val birth = text(6)
            val expiry = text(6)
            require(names.isEmpty() || surname.length + 2 + names.length <= 30)
            require(sex in setOf("M", "F", "<") && validDate(birth) && validDate(expiry))
            val place = optional(148)
            val address = optional(148)
            val id = optional(99)
            val fullName = optional(99)
            val date = optional(8)
            require(date == null || date.length == 8 && validDate(date) && date.endsWith(birth))
            require(reader.remaining <= PORTRAIT_LIMIT)
            val portrait = reader.take(reader.remaining)
            ChipPortrait.dimensions(portrait)
            return IdentityDocument(number, surname, names, nationality, state, sex, birth, expiry,
                portrait, place, address, id, fullName, date)
        }

        private fun displayText(bytes: ByteArray) = bytes.decodeToString(throwOnInvalidSequence = true)
            .also(::checkDisplayText)

        private fun checkDisplayText(text: String) {
            require(text.codePoints().noneMatch { scalar ->
                Character.isISOControl(scalar) || Character.getType(scalar) == Character.FORMAT.toInt()
            })
        }

        private fun words(text: String, separator: String = " ") =
            text.split('<').map { it.trim() }.filter { it.isNotEmpty() }.joinToString(separator)

        /** ICAO 9303-5 TD1. Check the three fields and the composite before using the chip data. */
        internal fun parse(dg1: ByteArray, dg2: ByteArray, dg11: ByteArray?): IdentityDocument {
            require(dg1.size <= 128 && dg2.size <= PORTRAIT_LIMIT && (dg11?.size ?: 0) <= 16384)
            val mrz = ChipReader(dg1).onlyChild(0x61).only(0x5F1F).toString(Charsets.US_ASCII)
            fun alpha(c: Char) = c in 'A'..'Z' || c == '<'
            require(mrz.length == 90 && mrz.all { alpha(it) || it in '0'..'9' })
            require(mrz[0] in "ACI" && mrz.substring(1, 5).all(::alpha) && mrz[37] in "MF<")
            require(mrz.substring(45, 48).all(::alpha) && mrz.substring(60).all(::alpha))
            val issuer = words(mrz.substring(2, 5))
            val nationality = words(mrz.substring(45, 48))
            val birth = mrz.substring(30, 36)
            val expiry = mrz.substring(38, 44)
            val names = mrz.substring(60)
            val surname = words(names.substringBefore("<<"))
            val given = words(names.substringAfter("<<", ""))
            require(surname.isNotEmpty() && issuer.isNotEmpty() && nationality.isNotEmpty())
            require(validDate(birth) && validDate(expiry))
            var number = mrz.substring(5, 14)
            var digit = mrz[14]
            if (digit == '<') {
                val end = mrz.indexOf('<', 15)
                require(end in 17..29)
                number += mrz.substring(15, end - 1)
                digit = mrz[end - 1]
            }
            val composite = mrz.substring(5, 37) + mrz.substring(38, 45) + mrz.substring(48, 59)
            require(words(number).isNotEmpty() && TravelDocumentReader.checkDigit(number) == digit)
            require(TravelDocumentReader.checkDigit(birth) == mrz[36] && TravelDocumentReader.checkDigit(expiry) == mrz[44])
            require(TravelDocumentReader.checkDigit(composite) == mrz[59])
            val info = dg11?.let(::details).orEmpty()
            val fullDate = info[0x5F2B]
            require(fullDate == null || fullDate.endsWith(birth))
            return IdentityDocument(words(number), surname, given, nationality, issuer, mrz[37].toString(),
                birth, expiry, ChipPortrait.parse(dg2), info[0x5F11], info[0x5F42], info[0x5F10], info[0x5F0E], fullDate)
        }

        private fun details(dg11: ByteArray): Map<Int, String> {
            val group = ChipReader(dg11).onlyChild(0x6B)
            val seen = mutableSetOf<Int>()
            var listed: Set<Int>? = null
            val result = mutableMapOf<Int, String>()
            while (!group.done) {
                val tag = group.tag()
                val bytes = group.value()
                require(seen.size < 24 && seen.add(tag))
                when (tag) {
                    0x5C -> {
                        require(seen.size == 1 && bytes.size <= 48)
                        val tags = ChipReader(bytes)
                        val names = mutableSetOf<Int>()
                        while (!tags.done) require(names.add(tags.tag()))
                        listed = names
                    }
                    0x5F2B -> {
                        val date = if (bytes.size == 4) bytes.toHex() else displayText(bytes)
                        require(date.length == 8 && validDate(date))
                        result[tag] = date
                    }
                    0x5F0E, 0x5F10, 0x5F11, 0x5F42 -> {
                        require(bytes.size <= 99)
                        val text = words(displayText(bytes), if (tag == 0x5F11 || tag == 0x5F42) ", " else " ")
                        if (text.isNotEmpty()) result[tag] = text
                    }
                }
            }
            require(listed == null || listed == seen - 0x5C)
            return result
        }
    }
}

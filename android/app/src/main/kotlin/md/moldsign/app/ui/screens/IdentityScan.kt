package md.moldsign.app.ui.screens

import md.moldsign.core.TravelDocumentReader
import java.time.DateTimeException
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

/** A CAN candidate must be a single, isolated six-digit value. The user reviews it before use. */
internal fun recognizeCAN(lines: List<String>): String? {
    if (lines.size > 128) return null
    val digits = Regex("(?<![A-Za-z0-9])[0-9]{6}(?![A-Za-z0-9])")
    return lines.asSequence().filter { it.length <= 64 }
        .flatMap { digits.findAll(it).map { match -> match.value } }.distinct().take(2).toList().singleOrNull()
}

/** For a first scan, prefer a checked TD1 over stray digits. Reject dates and fragments of longer values. */
internal fun registrationCAN(lines: List<String>): String? {
    if (lines.size > 128) return null
    val values = lines.map { it.trim().removePrefix("CAN ") }.filter { it.matches(Regex("[0-9]{6}")) }
    return values.distinct().singleOrNull()
}

/** Never persist, log or blindly submit these values. OCR always leads to the editable review. */
internal class IdentityScan(
    val number: String,
    val birth: String,
    val expiry: String,
    val holderId: String? = null,
) {
    companion object {
        private val row = Regex("[A-Z0-9<]{30}")
        private val printed = DateTimeFormatter.ofPattern("dd MM uuuu", Locale.ROOT)
        private val compositeGlyphs = mapOf('O' to '0', 'I' to '1', 'Z' to '2', 'S' to '5', 'B' to '8')

        /** Check both TD1 rows, including the composite digit. Never invent missing document characters. */
        fun recognize(lines: List<String>): IdentityScan? {
            if (lines.size > 128) return null
            // The bundled recognizer can render a single filler as a guillemet.
            // Normalize that one glyph only, never insert or remove a character.
            val rows = lines.filter { it.length <= 64 && it.all { ch -> ch.code < 128 || ch == '«' } }
                .map { it.uppercase(Locale.ROOT).replace(" ", "") }
                .filter { it.length == 30 }
                .map { text ->
                    when {
                        text.startsWith("IDMDA") || text.startsWith("I<MDA") ->
                            text.take(28) + text.takeLast(2).replace('«', '<')
                        text.substring(15, 18) == "MDA" ->
                            text.take(18) + text.substring(18, 29).replace('«', '<') + text.last()
                        else -> text
                    }
                }.filter(row::matches).distinct()
            val first = rows.filter {
                (it.startsWith("IDMDA") || it.startsWith("I<MDA")) &&
                    it.substring(15, 28).all(Char::isDigit) &&
                    TravelDocumentReader.checkDigit(it.substring(5, 14)) == it[14]
            }
            val second = rows.filter {
                it.substring(15, 18) == "MDA" && it[7] in "MF<" &&
                    it.substring(0, 6).all(Char::isDigit) && it.substring(8, 14).all(Char::isDigit) &&
                    TravelDocumentReader.checkDigit(it.substring(0, 6)) == it[6] &&
                    TravelDocumentReader.checkDigit(it.substring(8, 14)) == it[14]
            }
            if (first.size > 16 || second.size > 16) return null
            var scan: IdentityScan? = null
            for (a in first) for (b in second) {
                val combined = a.substring(5) + b.substring(0, 7) + b.substring(8, 15) + b.substring(18, 29)
                if (TravelDocumentReader.checkDigit(combined) != (compositeGlyphs[b.last()] ?: b.last())) continue
                val number = a.substring(5, 14).trimEnd('<')
                val birth = b.substring(0, 6)
                val expiry = b.substring(8, 14)
                if (!TravelDocumentReader.validInput(number, birth, expiry)) continue
                if (scan != null) return null
                scan = IdentityScan(number, displayDate(birth, birth = true), displayDate(expiry), a.substring(15, 28))
            }
            return scan
        }

        /** The travel chip uses YYMMDD. Prefer the full birth date from DG11 where available. */
        fun displayDate(value: String, birth: Boolean = false, today: LocalDate = LocalDate.now()): String {
            if (value.length !in listOf(6, 8) || !value.all(Char::isDigit)) return value
            val shortYear = value.dropLast(4).toInt()
            val year = if (value.length == 8) shortYear else {
                val current = (today.year / 100) * 100 + shortYear
                val future = current > today.year || (current == today.year &&
                    value.takeLast(4).toInt() > today.monthValue * 100 + today.dayOfMonth)
                if (birth && future) current - 100 else current
            }
            return value.takeLast(2) + " " + value.takeLast(4).take(2) + " " + year
        }

        fun chipDate(value: String): String? {
            return try {
                val date = LocalDate.parse(value, printed.withResolverStyle(java.time.format.ResolverStyle.STRICT))
                date.format(DateTimeFormatter.ofPattern("yyMMdd", Locale.ROOT))
            } catch (_: DateTimeException) {
                null
            }
        }
    }
}

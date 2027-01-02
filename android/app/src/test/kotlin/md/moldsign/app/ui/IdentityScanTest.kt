package md.moldsign.app.ui

import md.moldsign.app.ui.screens.IdentityScan
import md.moldsign.core.TravelDocumentReader.checkDigit
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate

class IdentityScanTest {
    @Test fun romanianCANPreservesZerosAndRejectsAmbiguousCandidates() {
        fun scan(vararg lines: String) = md.moldsign.app.ui.screens.recognizeCAN(lines.toList())
        assertEquals("012345", scan("CAN 012345"))
        assertNull(scan("012345", "678901"))
        assertNull(scan("A012345", "123456789", "01234O"))
    }
    @Test fun newCardAcceptsOnlyStandaloneAccessNumbers() {
        fun scan(vararg lines: String) = md.moldsign.app.ui.screens.registrationCAN(lines.toList())
        assertEquals("012345", scan("CAN 012345"))
        assertEquals("012345", scan("012345", "012345"))
        assertNull(scan("31.12.25", "0123456", "AB 123456", "12345O"))
        assertNull(scan("123456", "012345"))
    }

    private val birth = "000229"
    private val expiry = "350517"

    /** Fictional TD1 rows assembled independently of OCR. */
    private fun rows(number: String): List<String> {
        val top = "IDMDA" + number + checkDigit(number) + "0000000000000<<"
        val dates = birth + checkDigit(birth) + "F" + expiry + checkDigit(expiry)
        val bottom = dates + "MDA" + "<".repeat(11)
        val combined = top.drop(5) + dates.removeRange(7, 8) + "<".repeat(11)
        return listOf(top, bottom + checkDigit(combined))
    }

    @Test fun verifiedRowsOnly() {
        val lines = rows("AB0123456")
        val scan = requireNotNull(IdentityScan.recognize(lines.map { it.chunked(5).joinToString(" ") }))
        assertEquals("AB0123456", scan.number)
        assertEquals("0000000000000", scan.holderId)
        assertEquals("29 02 2000", scan.birth)
        assertEquals("17 05 2035", scan.expiry)
        assertEquals("AB0123456", IdentityScan.recognize(lines + lines)?.number)
        assertFalse(scan.toString().contains(scan.number))
        assertEquals("AB123456", IdentityScan.recognize(rows("AB123456<"))?.number)
    }

    @Test fun recognizesSingleGuillemetsInFillerPositionsOnlyAtFullWidth() {
        val (first, second) = rows("AB0123456")
        val glyphs = second.replace("<".repeat(11), "<<<<<««««««")
        assertEquals("AB0123456", IdentityScan.recognize(listOf(first, glyphs))?.number)
        assertNull(IdentityScan.recognize(listOf(first, glyphs.replaceFirst("«", ""))))
        val (short, next) = rows("AB123456<")
        assertNull(IdentityScan.recognize(listOf(short.replaceFirst('<', '«'), next)))
    }

    @Test fun refusesGuessesAndAmbiguity() {
        val (top, middle) = rows("AB0123456")
        assertNull(IdentityScan.recognize(listOf(top, middle.dropLast(1))))
        assertNull(IdentityScan.recognize(listOf(top, middle.dropLast(1) + ((middle.last() - '0' + 1) % 10))))
        assertNull(IdentityScan.recognize(listOf(top.replaceRange(7, 8, "O"), middle)))
        assertNull(IdentityScan.recognize(listOf(top, middle.replaceRange(8, 9, "1"))))
        assertNull(IdentityScan.recognize(listOf(top, middle) + rows("AB9876543")))
        assertNull(IdentityScan.recognize(List(150) { top } + middle))
    }

    @Test fun birthDateCenturiesAndLeapDays() {
        val now = LocalDate.of(2026, 4, 10)
        assertEquals("10 04 2026", IdentityScan.displayDate("260410", birth = true, today = now))
        assertEquals("11 04 1926", IdentityScan.displayDate("260411", birth = true, today = now))
        assertEquals("10 04 1926", IdentityScan.displayDate("19260410", birth = true, today = now))
        assertEquals("11 04 2026", IdentityScan.displayDate("260411", today = now))
        assertNull(IdentityScan.chipDate("29 02 2023"))
        assertNull(IdentityScan.chipDate("02 01 23"))
        assertEquals("240229", IdentityScan.chipDate("29 02 2024"))
    }
}

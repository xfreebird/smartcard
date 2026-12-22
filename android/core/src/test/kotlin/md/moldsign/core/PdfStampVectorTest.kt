package md.moldsign.core

import java.nio.charset.StandardCharsets.UTF_8
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** spec/pdf/stamp-vectors.json: what the Swift core writes and this port must reproduce exactly. */
class PdfStampVectorTest {
    private val vectors = MiniJson.parse(SpecFiles.read("spec/pdf/stamp-vectors.json"))

    private fun pages(value: Any?): List<Int>? = (value as? List<*>)?.map { (it as Long).toInt() }

    @Test
    fun reasonsAndPageLists() {
        val reasons = vectors.list("reasons")
        assertTrue(reasons.size >= 13)
        for (entry in reasons) {
            val language = PdfStampLanguage.valueOf(entry.str("language").uppercase())
            assertEquals(entry.str("reason"), entry.str("text"), PdfSignatureReason.fromStored(entry.str("reason")).text(language))
        }
        val lists = vectors.list("pageLists")
        assertTrue(lists.size >= 17)
        for (entry in lists) {
            val fields = entry as Map<*, *>
            val text = entry.str("text")
            assertEquals(text, pages(fields["pages"]), PdfStampPages.parse(text, (fields["pageCount"] as Long).toInt()))
        }
        val texts = vectors.list("pageTexts")
        assertTrue(texts.size >= 4)
        for (entry in texts) {
            assertEquals(entry.str("text"), PdfStampPages.text(pages((entry as Map<*, *>)["pages"]) ?: emptyList()))
        }
    }

    @Test
    fun emblemsBecomeTheSameOperatorsInEveryCore() {
        val emblems = vectors.list("emblems")
        assertTrue(emblems.size >= 40)
        val failures = ArrayList<String>()
        for (entry in emblems) {
            val name = entry.str("name")
            var svg = entry.str("svg").toByteArray(UTF_8)
            if (name == "not-utf8-text") svg = byteArrayOf(0x3C, 0x73, 0x76, 0x67, 0xFF.toByte(), 0xFE.toByte(), 0x3E)
            try {
                if ((entry as Map<*, *>)["error"] == true) {
                    val error = assertThrows(name, CardError.Format::class.java) { SvgEmblem.convert(svg) }
                    assertEquals(name, PdfSigningFailure.EMBLEM, error.message)
                    assertFalse(name, PdfStampEmblem.canUse(svg))
                    continue
                }
                val form = SvgEmblem.convert(svg)
                assertEquals(name, entry.str("width"), SvgEmblem.fmt(form.width, 6))
                assertEquals(name, entry.str("height"), SvgEmblem.fmt(form.height, 6))
                assertEquals(name, entry.str("content"), form.content)
                assertTrue(name, PdfStampEmblem.canUse(svg))
            } catch (error: Throwable) {
                // One drawing's failure must not hide the others.
                failures += "$name: $error"
            }
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())

        // The bundled coat of arms: too long to list, so its size and digest stand for it.
        val arms = SvgEmblem.form(PdfStampEmblem.CoatOfArms)!!
        val expected = vectors.obj("coatOfArms")
        val content = arms.content.toByteArray(UTF_8)
        assertEquals(expected["length"], content.size.toLong())
        assertEquals(expected["sha256"], Sha.sha256(content).toHex().lowercase())
        assertEquals(expected["width"], SvgEmblem.fmt(arms.width, 6))
        assertEquals(expected["height"], SvgEmblem.fmt(arms.height, 6))
        assertNull(SvgEmblem.form(PdfStampEmblem.None))
    }

    @Test
    fun hostileInputStopsAtTheLimits() {
        val deep = "<g>".repeat(200) + "<rect width='1' height='1'/>" + "</g>".repeat(200)
        assertFalse(PdfStampEmblem.canUse("<svg viewBox='0 0 1 1'>$deep</svg>".toByteArray(UTF_8)))
        val large = "<svg viewBox='0 0 1 1'>".toByteArray(UTF_8) + ByteArray(SvgEmblem.MAXIMUM_INPUT) { 0x20 } + "</svg>".toByteArray(UTF_8)
        assertFalse(PdfStampEmblem.canUse(large))
        val many = "<rect width='1' height='1'/>".repeat(60_000)
        assertFalse(PdfStampEmblem.canUse("<svg viewBox='0 0 1 1'>$many</svg>".toByteArray(UTF_8)))
        // Numbers no drawing has, entities and a document type: refused or ignored, never followed.
        assertFalse(PdfStampEmblem.canUse("<svg viewBox='0 0 1 1'><path d='M0 0 A 1 1 0 0 1 1e308 1e308'/></svg>".toByteArray(UTF_8)))
        val entity = "<!DOCTYPE svg [<!ENTITY a 'black'><!ENTITY b SYSTEM 'file:///etc/hosts'>]><svg viewBox='0 0 1 1'><rect width='1' height='1' fill='&a;'/></svg>"
        assertFalse("an entity is never expanded", PdfStampEmblem.canUse(entity.toByteArray(UTF_8)))
    }

    @Test
    fun colourNumbersAreReadAsTheSwiftCoreReadsThem() {
        // Compared with the Swift core on each of these: what its number parser takes, and nothing more.
        fun red(text: String): Double? = try {
            SvgEmblem.color("rgb($text,0,0)")?.first
        } catch (error: CardError) {
            null
        }
        assertEquals(16 / 255.0, red("0x10")!!, 0.0)
        assertEquals(3 / 255.0, red("0x1.8p1")!!, 0.0)
        assertEquals(1.5 / 255.0, red("0x1.8")!!, 0.0)
        assertEquals(50 / 255.0, red(".5e2")!!, 0.0)
        assertEquals(5 / 255.0, red("5.")!!, 0.0)
        assertEquals(1.0, red("inf")!!, 0.0)
        assertEquals(1.0, red("+Infinity")!!, 0.0)
        assertEquals(0.0, red("-inf")!!, 0.0)
        // Not a number is taken as one, and drawn as 0.
        for (nan in listOf("nan", "NaN", "-nan", "snan", "sNaN", "nan()", "nan(017)", "nan(0x1F)", "nan(1)", "snan(0x1)")) {
            assertTrue(nan, red(nan)!!.isNaN())
            val drawn = SvgEmblem.convert("<svg viewBox='0 0 1 1'><rect width='1' height='1' fill='rgb($nan,128,255)'/></svg>".toByteArray(UTF_8))
            assertTrue(nan, drawn.content.contains("\n0 0.502 1 rg\n"))
        }
        assertEquals("spaces around a number are dropped before it is read", 1 / 255.0, red(" 1 ")!!, 0.0)
        for (bad in listOf("1f", "1d", "1L", "0x", "0x1p", "1e", "1e+", "1 0", "1_0", "١", "１", "nan(abc)", "nan(08)", "nan(1 2)", "snanx", "infx", "--1", ".", "")) {
            assertNull(bad, red(bad))
        }
        assertEquals(0.5, SvgEmblem.color("rgb(50%, 0x10%, 1e1%)")!!.first, 0.0)
        assertNull(SvgEmblem.color(" None "))
        assertEquals(Triple(1.0, 0.0, 0.0), SvgEmblem.color("RED"))
        assertEquals(Triple(0.0, 0.0, 0.0), SvgEmblem.color("currentColor"))
    }

    @Test
    fun numbersArePrintedTheSameWayInEveryCore() {
        assertEquals("0", SvgEmblem.fmt(0.0))
        assertEquals("0", SvgEmblem.fmt(-0.0004))
        assertEquals("-0.001", SvgEmblem.fmt(-0.0005))
        assertEquals("1.5", SvgEmblem.fmt(1.5))
        assertEquals("0.333", SvgEmblem.fmt(1.0 / 3))
        assertEquals("0.333333", SvgEmblem.fmt(1.0 / 3, 6))
        assertEquals("12", SvgEmblem.fmt(11.9996))
        assertEquals("0", SvgEmblem.fmt(Double.NaN))
        assertEquals("0", SvgEmblem.fmt(1e9))
        // The stamp's own numbers follow C's "%.5f": the exact binary value, ties to even.
        assertEquals("0.12500", StampPdf.num(0.125))
        assertEquals("0.00001", StampPdf.num(0.000005))
        assertEquals("3.00111", StampPdf.num(3.001115)) // the nearest double is below the tie: Java's own "%.5f" prints 3.00112
        assertEquals("2.00333", StampPdf.num(2.003335))
        assertEquals("1.00001", StampPdf.num(1.000005))
        assertEquals("0.00000", StampPdf.num(0.0))
        assertEquals("-0.00000", StampPdf.num(-0.000001))
        assertEquals("174.00000", StampPdf.num(174.0))
    }
}

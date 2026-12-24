package md.moldsign.core

import java.nio.charset.StandardCharsets.ISO_8859_1
import org.junit.Assert.*
import org.junit.Test

class PdfSyntaxEdgesTest {
    private fun parser(text: String) = PdfParser(text.toByteArray(ISO_8859_1))

    @Test fun mixedTokensKeepTheirMeaningAfterCompactSerialization() {
        val source = "[% metadata\r\n true false null /A#2fB +9 -8 -.5 2 0 % ref\n R 8 9 (end)]"
        val parsed = parser(source).value()
        val items = parsed.arrayValue!!
        assertTrue((items[0] as PdfValue.Bool).value)
        assertFalse((items[1] as PdfValue.Bool).value)
        assertSame(PdfValue.Null, items[2])
        assertEquals("/A/B", items[3].nameValue)
        assertEquals(9L, items[4].intValue)
        assertEquals(-8L, items[5].intValue)
        assertEquals(-0.5, items[6].doubleValue!!, 0.0)
        assertNull(items[6].intValue)
        assertEquals(2L, (items[7] as PdfValue.Ref).number)
        assertEquals("[true false null/A#2fB +9 -8 -.5 2 0 R 8 9(end)]", parsed.serialized)
        assertEquals(parsed.serialized, parser(parsed.serialized).value().serialized)
    }

    @Test fun stringsHandleContinuationsNewlinesOctalAndOddHexDigits() {
        assertEquals("ab\nc\nd", parser("(a\\\r\nb\rc\r\nd)").value().textValue)
        assertEquals("abcdef", parser("(ab\\\rcd\\\nef)").value().textValue)
        assertEquals("\r\t\b\u000c(q)\u00ff8", parser("(\\r\\t\\b\\f(\\q)\\7778)").value().textValue)
        assertEquals("\u0007a\u00008", parser("(\\7a\\08)").value().textValue)
        assertEquals("AB\u00f0", parser("<41 \t42 f>").value().textValue)
        assertNull(PdfValue.Str(byteArrayOf()).textValue)
        assertNull(PdfValue.Str("<0z>".toByteArray()).textValue)
        val multiline = "Line\r\n2 (ref)\\"
        assertEquals("(Line\\r\\n2 \\(ref\\)\\\\)", PdfValue.text(multiline).serialized)
        assertEquals(multiline, parser(PdfValue.text(multiline).serialized).value().textValue)
        val unicode = "Șină \uD83D\uDD8B"
        assertEquals(unicode, parser(PdfValue.text(unicode).serialized).value().textValue)
    }

    @Test fun dictionaryRewritesCollapseEscapedDuplicatesWithoutChangingSource() {
        val dict = parser("<</K#65y 1 /Broken#Z#4X# /Ok /Key 2 /K#65y 3>>").value().dictValue!!
        assertEquals(3L, dict["/Key"]?.intValue)
        assertEquals("/Ok", dict["/Broken#Z#4X#"]?.nameValue)
        assertEquals("<</K#65y false/Broken#Z#4X#/Ok>>", dict.with("/Key", PdfValue.Bool(false)).serialized)
        assertEquals("<</Broken#Z#4X#/Ok>>", dict.with("/Key", null).serialized)
        assertEquals(4, dict.entries.size)
        assertEquals("/Moș", PdfDict.decodedName("/Mo#C8#99"))
    }

    @Test fun failedLookaheadKeepsTheNextTokenReadable() {
        val parser = parser(" % note\r\u0000\u000c\tstreaming +2 9223372036854775808 1 0 Ref")
        assertFalse(parser.take("stream"))
        assertEquals(0, parser.position)
        assertTrue(parser.take("streaming"))
        assertNull(parser.unsignedIntegerOrNull())
        assertEquals(2L, parser.value().intValue)
        assertNull(parser.unsignedIntegerOrNull())
        assertNull(parser.value().intValue)
        assertEquals(1L, parser.value().intValue)
        assertEquals(0L, parser.unsignedInteger())
        assertTrue(parser.take("Ref"))
        assertFalse(parser.take("endobj"))
        for (bad in listOf("", "+", "-", "١", "1.0", "1-2", "9223372036854775808")) {
            assertNull(bad, PdfValue.asciiLong(bad))
        }
        assertEquals(Long.MIN_VALUE, PdfValue.asciiLong("-9223372036854775808"))
    }

    @Test fun syntaxErrorsFailAtTheTokenAndNestingIsBounded() {
        for (invalid in listOf("", "% comment", "(", "(abc\\", "(abc()", "<", "<af", "<xx>", "[1", "<<",
            "<< /Name 1 >", "<< /Name 1 >]", "<< /Key >>", "<< Key 3 >>", "}", "+", ".", "1-2", "12e3", "unknown")) {
            assertNull(invalid, parser(invalid).valueOrNull())
            assertThrows(PdfSyntaxError::class.java) { parser(invalid).value() }
        }
        fun nested(n: Int) = parser("[".repeat(n) + "true" + "]".repeat(n))
        assertNotNull(nested(199).valueOrNull())
        assertEquals(200, assertThrows(PdfSyntaxError::class.java) { nested(200).value() }.offset)
    }

    @Test fun indirectObjectOffsetsStartOnFirstPayloadByte() {
        for (end in listOf("\r", "\n", "\r\n")) {
            val header = "17 4 obj << /Length 3 >> stream$end"
            val parser = parser(header + " A\nendstream")
            val item = parser.indirectObject()
            assertEquals(17L, item.number)
            assertEquals(4L, item.generation)
            val offset = requireNotNull(item.stream)
            assertEquals(header.length, offset)
            assertEquals(" A\n", PdfParser.latin1(parser.bytes, offset, offset + 3))
        }
        for (invalid in listOf("1 obj true", "2 -1 obj true", "1 0 object true", "1 0 obj <<")) {
            assertNull(invalid, parser(invalid).indirectObjectOrNull())
        }
    }
}

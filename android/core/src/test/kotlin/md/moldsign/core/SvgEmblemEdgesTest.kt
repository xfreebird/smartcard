package md.moldsign.core

import org.junit.Assert.*
import org.junit.Test

/** Exercise the custom image import with SVG constructs common in exported logos. */
class SvgEmblemEdgesTest {
    private fun svg(body: String) = "<svg viewBox='0 0 100 100'>$body</svg>".encodeToByteArray()
    private fun drawing(body: String) = SvgEmblem.convert(svg(body)).content
    private fun path(commands: String) = drawing("<path d='$commands'/>")

    @Test fun physicalUnitsAndCompactNumberListsUseSvgCoordinates() {
        for (length in listOf("1in", "72pt", "25.4mm", "2.54cm", "96px", "+.96e+2", " 96 ")) {
            assertEquals(length, 96.0, SvgEmblem.length(length)!!, 1e-8)
        }
        for (length in listOf("", "50%", "2em", "-.", "1e+", "1e", "++5")) assertNull(length, SvgEmblem.length(length))
        assertEquals(listOf(1.5, .5, 10.0, -5.0, .002, 300.0), SvgEmblem.numbers("1.5.5 10-5,\t2e-3 +3E2"))
        val form = SvgEmblem.convert("<svg width='72pt' height='2in'><circle r='3'/></svg>".encodeToByteArray())
        assertEquals(96.0, form.width, 0.0)
        assertEquals(192.0, form.height, 0.0)
        assertTrue(form.content.startsWith("1 0 0 -1 0 192 cm\n"))
    }

    @Test fun namespacedVectorEditorFileHonoursStylesAndSkipsForeignFallbacks() {
        val input = """
            <?xml version="1.0"?>
            <!DOCTYPE svg [<!ENTITY dummy "unused">]>
            <svg:svg xmlns:svg="http://www.w3.org/2000/svg" viewBox="-2 -3 10 9">
              <!-- hidden Illustrator scaffolding -->
              <svg:defs><svg:rect width="99" height="99"/></svg:defs>
              <svg:style><![CDATA[
                /* precedence overrides order */ #brand { fill: #00f; stroke: red }
                rect.brand, .other { fill: yellow; stroke: green }
                rect { fill: black } rect:hover, .brand[x], g rect, g>rect {fill: none}
              ]]></svg:style>
              <svg:switch>
                <svg:foreignObject/>
                <svg:g stroke-width="2" stroke-linecap="square" stroke-linejoin="bevel" stroke-miterlimit="7">
                  <svg:rect class="logo brand" id="brand" fill="#fff" style="malformed; :foo; STROKE: #0f0; fill-rule:evenodd"
                            width="8" height="6" />
                </svg:g>
                <svg:image/>
              </svg:switch>
            </svg:svg>
        """.trimIndent()
        val content = SvgEmblem.convert(input.encodeToByteArray()).content
        assertTrue(content, content.startsWith("1 0 0 -1 2 6 cm\n"))
        assertTrue(content, content.contains("0 0 1 rg\n0 1 0 RG 2 w\n2 J\n2 j\n7 M\n"))
        assertTrue(content, content.endsWith("0 0 m\n8 0 l\n8 6 l\n0 6 l\nh\nB*\nQ\n"))
    }

    @Test fun invisibleShapesStayOutAndVisibleDescendantsCanOverrideHiddenParents() {
        val expected = path("M1 2 L3 4")
        val operators = drawing("""
            <g display="none"><image/></g>
            <rect width="0" height="1"/><circle r="0"/><ellipse rx="1" ry="0"/>
            <path d="M0 0" opacity="0" stroke="red"/>
            <path d="M1 1" fill-opacity="0" stroke="red" stroke-opacity="0"/>
            <path d="M2 2" fill="transparent" stroke="red" stroke-width="0"/>
            <g visibility="hidden"><path d="M3 3"/><path d="M1 2 L3 4" visibility="visible" fill="inherit"/></g>
        """)
        assertEquals(expected, operators)
        assertEquals(path("M1 2 L3 4 Z"), drawing("<polygon points='1,2 3,4'/>"))
        assertEquals(expected, drawing("<polyline points='1 2,3 4'/>"))
        assertTrue(drawing("<line x2='8' stroke='currentColor'/>").contains("0 0 m\n8 0 l\nS\n"))
    }

    @Test fun transformationsComposeAndPreserveSmallScaleFactors() {
        val matrices = mapOf("translate(5) scale(2)" to "2 0 0 2 5 0",
            "scale(2,3),translate(4,5)" to "2 0 0 3 8 15",
            "rotate(90,10,5)" to "0 1 -1 0 15 -5", "rotate(-90)" to "0 -1 1 0 0 0",
            "skewX(45)" to "1 0 1 1 0 0", "skewY(-45)" to "1 -1 0 1 0 0",
            "matrix(.000125 0 0 .00025 3 4)" to "0.000125 0 0 0.00025 3 4")
        for ((input, matrix) in matrices) {
            val content = drawing("<g transform='$input'><circle r='4'/></g>")
            assertTrue(content, content.contains("q $matrix cm\n"))
            assertTrue(content.endsWith("Q\nQ\n"))
        }
    }

    @Test fun repeatedRelativeAndSmoothSegmentsMatchExplicitPaths() {
        assertEquals(path("M1 2 L4 6 L5 6 L5 8 Z M2 4 L4 6"), path("m1 2 3 4 h1 v2 z m1 2 2 2"))
        assertEquals(path("M0 0 C0 0 1 2 3 4 C5 6 6 7 8 9"), path("M0 0 s1 2 3 4 S6 7 8 9"))
        assertEquals(path("M1 1 Q1 1 3 4 Q5 7 7 8"), path("M1 1 t2 3 T7 8"))
        assertEquals(path("M1 1 Q2 3 4 4 C4 4 6 7 8 9 Q8 9 9 10"), path("M1 1 Q2 3 4 4 S6 7 8 9 T9 10"))
        assertEquals(path("M1 2 L5 2 L5 2"), path("M1 2 a0 4 0 01 4 0 A3 4 0 01 5 2"))
        assertEquals(path("M1 2 A4 7 30 1 0 5 8"), path("M1 2 a-4 -7 30 10 4 6"))
        assertNotEquals(path("M1 2 A4 7 30 1 0 5 8"), path("M1 2 A4 7 30 1 1 5 8"))
    }

    @Test fun roundedRectanglesClampBothRadiiAndUseTheOtherRadiusWhenMissing() {
        fun rect(radii: String) = drawing("<rect x='2' y='3' width='10' height='6' $radii/>")
        assertEquals(rect("rx='5' ry='3'"), rect("ry='80'"))
        assertEquals(rect("rx='2' ry='2'"), rect("rx='2'"))
        assertEquals(rect(""), rect("rx='-1'"))
        assertEquals(4, rect("rx='1'").lines().count { it.endsWith(" c") })
    }

    @Test fun malformedXmlAndUnsupportedContentCannotBeSavedAsAnEmblem() {
        val xml = listOf("", "not XML", "<?xml", "<!--", "<![CDATA[", "<svg", "<svg/", "<svg/ >", "<svg =''>",
            "<svg width", "<svg width=", "<svg width=3>", "<svg width='", "</svg>", "<svg/><svg/>", "<x/>",
            "<svg><g>", "<svg width='1'/>", "<svg viewBox='0 0 0 1'/>", "<svg viewBox='0 0 1 1e8'/>")
        xml.forEach { assertFalse(it, PdfStampEmblem.canUse(it.encodeToByteArray())) }
        assertFalse(PdfStampEmblem.canUse(byteArrayOf(0xC3.toByte(), 0x28)))
        val shape = "<circle r='1'/>"
        for (invalid in listOf("<svg/>", "<use/>", "<text/>", "<rect width='3'/>", "<rect height='3'/>",
            "<rect width='2' height='-3'/>", "<circle/>", "<circle r='-1'/>", "<ellipse rx='4'/>",
            "<ellipse ry='3'/>", "<ellipse rx='3' ry='-2'/>", "<polygon/>", "<polyline points='1 2 3 4 5'/>",
            "<g clip-path='url(#clip)'/>", "<g filter='blur(1)'/>", "<g mask='url(#mask)'/>")) {
            assertFalse(invalid, PdfStampEmblem.canUse(svg(shape + invalid)))
        }
        for (invalid in listOf("translate(", "translate()", "scale(1 2 3)", "rotate(1 2)", "matrix(1)",
            "skewX(1 2)", "skewY()", "unknown(1)", "rotate(90) extra", "scale(1e999)")) {
            assertFalse(invalid, PdfStampEmblem.canUse(svg("<g transform='$invalid'>$shape</g>")))
        }
        for (bad in listOf("0 1", "M1 1Z3", "M1 1z3", "M1 1X2 3", "M1", "L1e999 4",
            "M0 0 A1 1 0 2 1 0 1", "M0 0 A1 1 0 1 2 0 1", "M0 0 A1 1 0 1")) {
            assertFalse(bad, PdfStampEmblem.canUse(svg("<path d='$bad'/>")))
        }
    }
}

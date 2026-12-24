package md.moldsign.core

import java.time.ZonedDateTime
import java.util.Locale
import org.junit.Assert.*
import org.junit.Test

class PdfStampEdgesTest {
    private fun singlePage(page: String, parent: String = "/Kids [3 0 R]", extra: List<Pair<Int, String>> = emptyList()) =
        TestPdf.build(listOf(1 to "<</Type/Catalog /Pages 2 0 R>>", 2 to "<<$parent>>", 3 to "<<$page>>") + extra, root = 1)

    @Test fun indirectReversedCornersAreClippedBeforeNegativeRotation() {
        val source = singlePage("/CropBox 6 0 R /Rotate 7 0 R /UserUnit 8 0 R",
            "/Kids 4 0 R /MediaBox [200 300 0 0] /Rotate 180",
            listOf(4 to "[3 0 R]", 5 to "250", 6 to "[5 0 R 260 -40 20]", 7 to "-90", 8 to "1.0"))
        val pdf = PdfStructure(source)
        val page = StampPdf.pages(pdf, pdf.catalog()).single()
        assertEquals(listOf(0.0, 20.0, 200.0, 260.0), page.box)
        assertEquals(270, page.rotation)
        assertEquals(listOf(PdfPageSize(240.0, 200.0)), PdfStampDocument.pageSizes(source))
    }

    @Test fun brokenPageGeometryCannotReceiveAReusedPlacement() {
        val media = "/MediaBox [0 0 100 100]"
        for (body in listOf("", "/Type /Form $media", "/MediaBox /invalid", "/MediaBox [0 1 2]",
            "/MediaBox [0 1 null 2]", "/MediaBox [0 1 1 1]", "/MediaBox [2 1 2 3]",
            "/MediaBox [0 1 2 " + "9".repeat(400) + "]", "$media /CropBox [200 0 250 40]",
            "$media /CropBox [0 101 100 180]", "$media /Rotate 1", "$media /Rotate 90.5",
            "$media /UserUnit 2", "$media /UserUnit /pt")) {
            val source = singlePage(body)
            val placement = PdfStampPlacement(allPages = true)
            assertNull(body, PdfStampDocument.pageSizes(source))
            assertFalse(body, StampPdf.canApply(placement, source))
            assertNull(body, StampPdf.reusable(placement, source))
        }
        for (kids in listOf("[]", "[2 0 R]", "[3 0 R 3 0 R]", "[0]", "[99 0 R]", "null")) {
            assertNull(kids, StampPdf.pageCount(singlePage(media, "/Type/Pages /Kids $kids")))
        }
    }

    @Test fun annotationUpdatesRetainAnExistingArrayAndRejectInvalidObjects() {
        fun updatedPage(annots: String): List<String> {
            val pdf = PdfStructure(singlePage("/MediaBox [0 0 200 100] /Annots $annots",
                extra = listOf(4 to "[5 0 R 6 0 R]", 5 to "<</Subtype/Text>>", 6 to "<</Subtype/Link>>")))
            val update = PdfIncrement(pdf)
            val appearance = StampPdf.appearance(pdf, pdf.catalog(), update, update.allocate(), update.allocate(),
                "Signature1", PdfStampPlacement(emblem = PdfStampEmblem.None), "Approved", "TEST",
                ZonedDateTime.parse("2026-01-01T00:00:00Z"))
            val page = appearance.chunks.single { it.first == 3L }.second
            return PdfParser(page.toByteArray()).value().dictValue!!["/Annots"]!!.arrayValue!!.map { it.serialized }
        }
        val annotations = updatedPage("4 0 R")
        assertEquals(listOf("5 0 R", "6 0 R"), annotations.dropLast(1))
        assertTrue(annotations.last().endsWith(" 0 R"))
        assertEquals(1, updatedPage("null").size)
        assertThrows(CardError.Format::class.java) { updatedPage("5 0 R") }
    }

    @Test fun invalidGesturesCannotCorruptPageOverridesOrArtworkRatio() {
        val place = PdfStampRect(.25, .25, .5, .25)
        assertEquals(place, place.resized(-1, .1, .1))
        assertEquals(place, place.resized(4, .1, .1))
        for (bad in listOf(Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY)) {
            assertEquals(place, place.resized(2, bad, 0.0))
            assertEquals(place, place.resized(3, 0.0, bad))
            assertEquals(place, place.moved(bad, .1))
            assertEquals(place, place.moved(.1, bad))
        }
        val placement = PdfStampPlacement(preservesArtworkAspectRatio = true).placing(place, 2)
        for (size in listOf(PdfPageSize(0.0, 1.0), PdfPageSize(1.0, -1.0), PdfPageSize(Double.NaN, 1.0),
            PdfPageSize(1.0, Double.POSITIVE_INFINITY), PdfPageSize(5.0, 4.0))) {
            assertEquals(place, placement.placeOn(2, size))
        }
        assertEquals(placement, placement.selecting(listOf(-1)))
        assertThrows(CardError.Format::class.java) { placement.placing(place, -1).validate() }
        for (invalid in listOf(place.copy(x = -.01), place.copy(y = -.01), place.copy(width = 0.0),
            place.copy(height = 0.0), place.copy(x = .9), place.copy(y = .9), place.copy(height = Double.NaN))) {
            assertThrows(CardError.Format::class.java) { placement.placing(invalid, 7).validate() }
        }
    }

    @Test fun importedArtworkOwnsItsBufferAndCanBeComparedByContents() {
        val data = "<svg><title>private</title></svg>".encodeToByteArray()
        val svg = PdfStampEmblem.Svg(data)
        val snapshot = PdfStampEmblem.Svg(data.copyOf())
        data.fill(0)
        svg.bytes.fill(1)
        assertEquals(snapshot, svg)
        assertEquals(snapshot.hashCode(), svg.hashCode())
        assertNotEquals(PdfStampEmblem.Svg(data), svg)
        assertFalse(svg.toString().contains("private"))

        val pixels = intArrayOf(1, 2)
        val raster = PdfStampEmblem.Raster(2, 1, pixels)
        val copy = PdfStampEmblem.Raster(2, 1, pixels.copyOf())
        pixels.fill(0)
        raster.pixels.fill(1)
        assertEquals(copy, raster)
        assertEquals(copy.hashCode(), raster.hashCode())
        assertNotEquals(raster, PdfStampEmblem.Raster(1, 2, copy.pixels))
        assertNotEquals(raster, PdfStampEmblem.Raster(2, 2, IntArray(4)))
        assertNotEquals(raster, PdfStampEmblem.Raster(2, 1, pixels))
        assertNotEquals(raster, svg)
        assertNull(SvgEmblem.form(raster))
        assertEquals("Raster(2x1)", raster.toString())
        for ((width, height) in listOf(0 to 1, 1 to 0, 1 to 301, 1 to 1)) {
            assertThrows(IllegalArgumentException::class.java) { PdfStampEmblem.Raster(width, height, pixels) }
        }
    }

    @Test fun localizedReasonsHandlePastedLineBreaksAndLongGraphemes() {
        val locales = listOf("ro-MD", "en-GB", "ru-MD")
        val approved = listOf("Aprobat", "Approved", "Утверждено")
        val endorsed = listOf("Avizat", "Endorsed", "Согласовано")
        for ((index, tag) in locales.withIndex()) {
            val language = PdfStampLanguage.fromLocale(Locale.forLanguageTag(tag))
            assertEquals(approved[index], PdfSignatureReason.Approved.text(language))
            assertEquals(endorsed[index], PdfSignatureReason.Endorsed.text(language))
        }
        val pasted = "\tOne\u000bTwo\u000cThree\u0085Four\u2028Five\u2029Six\u00a0"
        assertEquals("One Two Three Four Five Six", PdfSignatureReason.Custom(pasted).text(PdfStampLanguage.EN))
        for (last in listOf("s\u0326", "\uD83D\uDD8B")) {
            val limit = "a".repeat(79) + last
            assertEquals(limit, PdfSignatureReason.Custom(limit + "extra").text(PdfStampLanguage.RO))
        }
    }
}

package md.moldsign.core

import java.nio.charset.StandardCharsets.UTF_8
import java.time.ZonedDateTime
import java.util.Base64
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class PdfStampTest {
    private val date: ZonedDateTime = ZonedDateTime.parse("1970-01-01T00:00:00Z")

    // Page order deliberately differs from object order; crop/rotation are inherited.
    private val pdf = TestPdf.build(listOf(
        1 to "<< /Type /Pages /Kids [3 0 R 2 0 R] /Count 2 /MediaBox [0 0 600 800] /CropBox [20 30 520 730] /Rotate 90 >>",
        2 to "<< /Type /Page /Parent 1 0 R /Rotate 0 /Annots [] >>",
        3 to "<< /Type /Page /Parent 1 0 R /Annots 7 0 R /Private (keep \\(text\\) /Annots [999 0 R]) >>",
        7 to "[8 0 R]",
        8 to "<< /Type /Annot /Subtype /Link /Rect [0 0 10 10] >>",
        9 to "<< /Type /Catalog /Pages 1 0 R >>",
    ), root = 9)

    private fun fivePages(): ByteArray = TestPdf.build(
        listOf(1 to "<< /Type /Pages /Kids [10 0 R 11 0 R 12 0 R 13 0 R 14 0 R] /Count 5 /MediaBox [0 0 600 800] >>") +
            (0 until 5).map { 10 + it to "<< /Type /Page /Parent 1 0 R >>" } + listOf(20 to "<< /Type /Catalog /Pages 1 0 R >>"),
        root = 20,
    )

    /** Runs the stamp code against [source] the way the signer does. */
    private fun stamp(placement: PdfStampPlacement, holder: String = "Ion Popescu", reason: String = PdfSignatureReason.STANDARD_TEXT,
                      source: ByteArray = pdf): StampPdf.Appearance {
        val document = PdfStructure(source)
        val update = PdfIncrement(document)
        val signature = update.allocate()
        val field = update.allocate()
        return StampPdf.appearance(document, document.catalog(), update, field, signature, "Signature1", placement, reason, holder, date)
    }

    private fun text(chunks: List<Pair<Long, String>>): String = chunks.joinToString("\n") { "${it.first} 0 obj ${it.second}" }

    private fun count(text: String, part: String): Int = text.split(part).size - 1

    private fun drawing(update: String): String? = TestPdf.hexStreams(update).firstOrNull { it.startsWith("q 0.65 G") }

    @Test fun rasterPreviewAndEveryPageShareOneProportionalImageAndAlphaMask() {
        val pixels = intArrayOf(0xFFFF0000.toInt(), 0x80FF0000.toInt(), 0x0000FF00, 0xFF0000FF.toInt())
        val raster = PdfStampEmblem.Raster(4, 1, pixels)
        pixels.fill(0)
        val placement = PdfStampPlacement(allPages = true, emblem = raster)
        val images = stamp(placement).chunks.filter { it.second.contains("/Subtype /Image") }
        assertEquals(2, images.size)
        val color = images.single { it.second.contains("/DeviceRGB") }
        val alpha = images.single { it.second.contains("/DeviceGray") }
        assertTrue(color.second.contains("/SMask ${alpha.first} 0 R"))
        fun samples(obj: String): String {
            assertTrue(obj.contains("/Width 4 /Height 1"))
            assertTrue(obj.contains("/Filter [/ASCIIHexDecode /FlateDecode]"))
            val encoded = obj.substringAfter("\nstream\n").substringBefore(">").decodeHex()
            return java.util.zip.InflaterInputStream(encoded.inputStream()).use { it.readBytes() }.toHex()
        }
        assertEquals("FF0000FF00000000000000FF", samples(color.second))
        assertEquals("FF8000FF", samples(alpha.second))
        val command = "64.00000 0 0 16.00000 174.00000 45.00000 cm /E Do".toByteArray().toHex()
        val preview = placement.preview("Ion Popescu", date).toString(UTF_8)
        assertTrue(preview.contains(command))
        val forms = stamp(placement).chunks.filter { it.second.contains("/Subtype /Form") }
        assertEquals(2, forms.size)
        assertTrue(forms.all { it.second.contains(command) && it.second.contains("/E ${color.first} 0 R") })
    }

    @Test fun opaqueStampsHaveNoMaskAndRejectOversizeImages() {
        val emblem = PdfStampEmblem.Raster(1, 2, intArrayOf(-1, -1))
        val preview = PdfStampPlacement(emblem = emblem).preview("Ion Popescu").toString(UTF_8)
        assertEquals(1, count(preview, "/Subtype /Image"))
        assertFalse(preview.contains("/SMask"))
        assertThrows(IllegalArgumentException::class.java) { PdfStampEmblem.Raster(301, 1, IntArray(301)) }
        assertThrows(IllegalArgumentException::class.java) { PdfStampEmblem.Raster(2, 2, IntArray(3)) }
    }

    @Test
    fun localizedStampUsesSupportedFontAndKeepsLanguageWhenCopied() {
        assertEquals(PdfStampLanguage.RU, PdfStampLanguage.fromLocale(java.util.Locale.forLanguageTag("ru-RU")))
        assertEquals(PdfStampLanguage.EN, PdfStampLanguage.fromLocale(java.util.Locale.US))
        assertEquals(PdfStampLanguage.RO, PdfStampLanguage.fromLocale(java.util.Locale.FRANCE))
        for (language in PdfStampLanguage.entries) {
            val placement = PdfStampPlacement(language = language)
            assertEquals(language, placement.resized(3, 0.1, 0.0).boundTo(ByteArray(0)).language)
            val lines = language.lines("Ștefan Иванов", date)
            assertEquals(6, lines.size)
            assertTrue(lines[0].contains("Ștefan Иванов"))
            assertTrue(lines[2].contains("MoldSign Signature"))
            // Rendering all languages and every preset reason exercises the embedded font's glyph coverage.
            for (reason in PdfSignatureReason.presets) {
                assertTrue(text(stamp(placement, "Ștefan Иванов", reason.text(language)).chunks).contains("/ToUnicode"))
            }
        }
        assertEquals("Semnat cu eSemnBun", PdfStampLanguage.RO.lines("Ion", date).last())
        assertEquals("Signed with eSemnBun", PdfStampLanguage.EN.lines("Ion", date).last())
        assertEquals("Подписано с eSemnBun", PdfStampLanguage.RU.lines("Ion", date).last())
    }

    @Test
    fun reasonPresetsCustomTextAndStoredForm() {
        assertEquals("MoldSign Signature", PdfSignatureReason.Standard.text(PdfStampLanguage.RO))
        assertEquals("Aprobat", PdfSignatureReason.Approved.text(PdfStampLanguage.RO))
        assertEquals("Avizat", PdfSignatureReason.Endorsed.text(PdfStampLanguage.RO))
        assertEquals("Approved", PdfSignatureReason.Approved.text(PdfStampLanguage.EN))
        assertEquals("Согласовано", PdfSignatureReason.Endorsed.text(PdfStampLanguage.RU))
        assertEquals("Verificat juridic", PdfSignatureReason.Custom("  Verificat\njuridic ").text(PdfStampLanguage.EN))
        assertEquals("MoldSign Signature", PdfSignatureReason.Custom("   ").text(PdfStampLanguage.RO))
        assertEquals(PdfSignatureReason.MAXIMUM_LENGTH, PdfSignatureReason.Custom("a".repeat(200)).text(PdfStampLanguage.RO).length)
        // The limit counts what a reader sees: a letter with a combining accent is one, and is never cut in two.
        assertEquals("e\u0301".repeat(80), PdfSignatureReason.Custom("e\u0301".repeat(90)).text(PdfStampLanguage.RO))
        for (reason in PdfSignatureReason.presets + PdfSignatureReason.Custom("Verificat: da")) {
            assertEquals(reason, PdfSignatureReason.fromStored(reason.storedValue))
        }
        assertEquals(PdfSignatureReason.Standard, PdfSignatureReason.fromStored(null))
        assertEquals(PdfSignatureReason.Standard, PdfSignatureReason.fromStored("unknown"))
        val lines = PdfStampLanguage.RO.lines("Ion", date, "Aprobat", showsAppName = false)
        assertEquals(5, lines.size)
        assertEquals("Motiv: Aprobat", lines[2])
        assertEquals("MOLDOVA EUROPEANĂ", lines.last())
    }

    @Test
    fun pageListsParseLikeAPrintDialog() {
        assertEquals(listOf(0, 2, 4, 5, 6), PdfStampPages.parse("1, 3, 5-7", 9))
        assertEquals(listOf(0, 2), PdfStampPages.parse("3;1;1", 3))
        assertEquals(listOf(1, 2), PdfStampPages.parse(" 2 – 3 ", 3))
        for (bad in listOf("", "0", "4", "2-1", "1-", "-2", "a", "1,,x", "1.5", "１")) {
            assertNull(bad, PdfStampPages.parse(bad, 3))
        }
        assertEquals("1, 3, 5-7", PdfStampPages.text(listOf(6, 0, 2, 4, 5, 2)))
        assertEquals("", PdfStampPages.text(emptyList()))
        val placement = PdfStampPlacement(page = 4).selecting(listOf(6, 2, 4), preferred = 4)
        assertEquals(4, placement.page)
        assertEquals(listOf(2, 6), placement.otherPages)
        assertEquals(listOf(4, 2, 6), placement.stampedPages(9))
        assertEquals(2, PdfStampPlacement(page = 4).selecting(listOf(6, 2), preferred = 4).page)
        assertEquals(listOf(1, 0, 2), PdfStampPlacement(page = 1, allPages = true).stampedPages(3))
    }

    @Test
    fun cornerResizeKeepsOppositeCornerAndProportionsInsidePage() {
        val start = PdfStampPlacement(x = 0.2, y = 0.3, width = 0.4, height = 0.16)
        for (corner in 0 until 4) {
            for (delta in listOf(-100.0, -0.05, 0.05, 100.0)) {
                val resized = start.resized(corner, delta, delta)
                resized.validate()
                assertEquals(0.4, resized.height / resized.width, 0.000001)
                assertEquals(if (corner % 2 == 1) start.x else start.x + start.width,
                    if (corner % 2 == 1) resized.x else resized.x + resized.width, 0.000001)
                assertEquals(if (corner >= 2) start.y else start.y + start.height,
                    if (corner >= 2) resized.y else resized.y + resized.height, 0.000001)
            }
        }
    }

    @Test
    fun pageTreeOrderAndInheritedGeometry() {
        val document = PdfStructure(pdf)
        val pages = StampPdf.pages(document, document.catalog())
        assertEquals(listOf(3L, 2L), pages.map { it.number })
        assertEquals(listOf(90, 0), pages.map { it.rotation })
        assertEquals(listOf(20.0, 30.0, 520.0, 730.0), pages[0].box)
        assertEquals(2, StampPdf.pageCount(pdf))
        assertTrue(StampPdf.canApply(PdfStampPlacement(page = 1), pdf))
        assertFalse(StampPdf.canApply(PdfStampPlacement(page = 2), pdf))
        assertFalse(StampPdf.canApply(PdfStampPlacement(page = 0, otherPages = listOf(5)), pdf))
    }

    @Test
    fun artworkAspectUsesTheDisplayedPageAndFitsAtTheEdges() {
        val explicit = PdfStampPlacement(allPages = true, x = .1, y = .85, width = .4, height = .113)
        val size = PdfPageSize(842.0, 595.0)
        assertEquals(explicit.place, explicit.placeOn(1, size))

        val proportional = explicit.copy(preservesArtworkAspectRatio = true)
        val portrait = proportional.placeOn(0, PdfPageSize(595.0, 842.0))
        val landscape = proportional.fitted(2).placeOn(1, size)
        assertEquals(.4, portrait.width, 1e-9)
        assertEquals(.4, landscape.width, 1e-9)
        assertEquals(95.2, portrait.height * 842, 1e-9)
        assertEquals(134.72, landscape.height * 595, 1e-9)
        assertEquals(explicit.y, portrait.y, 1e-9)
        assertEquals(1.0, landscape.y + landscape.height, 1e-9)
        val banner = proportional.placeOn(2, PdfPageSize(4000.0, 400.0))
        assertEquals(.25, banner.width, 1e-9)
        assertEquals(1.0, banner.height, 1e-9)
        assertEquals(0.0, banner.y, 1e-9)
        assertEquals(explicit.place, proportional.place)
    }

    @Test
    fun mixedPagesUseTheSameArtworkRatioForWidgetStampsAndLinks() {
        val source = TestPdf.build(listOf(
            1 to "<< /Type /Pages /Kids [10 0 R 11 0 R 12 0 R 13 0 R] /Count 4 /MediaBox [0 0 700 900] >>",
            10 to "<< /Type /Page /Parent 1 0 R /MediaBox [0 0 600 800] >>",
            11 to "<< /Type /Page /Parent 1 0 R /MediaBox [0 0 800 600] >>",
            12 to "<< /Type /Page /Parent 1 0 R /CropBox [10 20 610 820] /Rotate 90 >>",
            13 to "<< /Type /Page /Parent 1 0 R /CropBox [10 20 610 820] /Rotate 270 >>",
            20 to "<< /Type /Catalog /Pages 1 0 R >>",
        ), root = 20)
        val placement = PdfStampPlacement(allPages = true, x = .1, y = .2, width = .4, height = .113,
            preservesArtworkAspectRatio = true).placing(PdfStampRect(.5, .8, .25, .1), 3)
        val update = text(stamp(placement, source = source).chunks)
        val widget = "60.00000 544.00000 300.00000 640.00000"
        assertTrue(update.contains("/Subtype /Widget /Parent 22 0 R /P 10 0 R /Rect [$widget]"))
        for ((page, rect) in listOf(
            11 to "80.00000 352.00000 400.00000 480.00000",
            12 to "130.00000 100.00000 258.00000 420.00000",
            13 to "50.00000 220.00000 130.00000 420.00000",
        )) {
            assertTrue("stamp on object $page", update.contains("/Subtype /Stamp /P $page 0 R /Rect [$rect]"))
            assertTrue("link on object $page", update.contains("/Subtype /Link /P $page 0 R /Rect [$rect] /Border [0 0 0] /Dest [10 0 R /FitR $widget]"))
        }
    }

    @Test
    fun allPagesHasOneSignatureWidgetAndLinkBackFromCopies() {
        val result = stamp(PdfStampPlacement(allPages = true, x = 0.1, y = 0.2, width = 0.4, height = 0.1, emblem = PdfStampEmblem.None),
            holder = "Ștefan Țurcanu Иванов")
        val update = text(result.chunks)
        val forms = TestPdf.hexStreams(update).filter { it.startsWith("q 0.65 G") }.joinToString("")
        assertFalse("The stamp must not paint an opaque background", forms.contains(" re f"))
        assertTrue(forms.contains("0.5 10 174.00000 21 re S"))
        assertEquals(1, count(update, "/Subtype /Widget"))
        assertEquals(1, count(update, "/Subtype /Stamp"))
        assertTrue(update.contains("/Dest [3 0 R /FitR 120.00000 100.00000 170.00000 380.00000]"))
        assertTrue(update.contains("/Annots[8 0 R "))
        assertTrue(update.contains("/Private(keep \\(text\\) /Annots [999 0 R])"))
        assertTrue(update.contains("/Matrix [0 1 -1 0 96 0]"))
        assertTrue(result.field.contains("/V ${PdfStructure(pdf).nextObjectNumber} 0 R"))
    }

    @Test
    fun onePageDoesNotTouchOtherPages() {
        val result = stamp(PdfStampPlacement(page = 1))
        assertTrue(result.field.contains("/V ${PdfStructure(pdf).nextObjectNumber} 0 R"))
        assertTrue(result.chunks.any { it.first == 2L })
        assertFalse(result.chunks.any { it.first == 3L })
        assertFalse(text(result.chunks).contains("/Subtype /Stamp"))
    }

    @Test
    fun chosenPagesGetCopiesAndTheOthersStayUntouched() {
        val placement = PdfStampPlacement().selecting(listOf(4, 1, 3), preferred = 3)
        val chunks = stamp(placement, source = fivePages()).chunks
        val update = text(chunks)
        assertEquals(setOf(11L, 13L, 14L), chunks.map { it.first }.filter { it in 10L..14L }.toSet())
        assertEquals(1, count(update, "/Subtype /Widget"))
        assertEquals(2, count(update, "/Subtype /Stamp"))
        assertEquals(2, count(update, "/Subtype /Link"))
        assertTrue(update.contains("/Subtype /Widget /Parent"))
        assertTrue("copies link to the page that carries the signature", update.contains("/Dest [13 0 R /FitR"))
    }

    /** A place of its own on each page (spec/pdf/visible-signature.md): moving one page's stamp leaves the others. */
    @Test
    fun eachPageKeepsItsOwnPlace() {
        val topLeft = PdfStampRect(0.05, 0.05, 0.3, 0.1)
        val bottomRight = PdfStampRect(0.65, 0.85, 0.3, 0.1)
        val shared = PdfStampPlacement(language = PdfStampLanguage.RO).selecting(listOf(0, 2), preferred = 0)
        assertEquals("one place for every page unless a page is moved", emptyMap<Int, PdfStampRect>(), shared.pagePlaces)
        assertEquals(shared.place, shared.placeOn(0))
        assertEquals(shared.place, shared.placeOn(2))
        assertEquals(PdfStampRect(shared.x, shared.y, shared.width, shared.height), shared.place)

        val first = shared.placing(topLeft, 0)
        assertEquals(topLeft, first.placeOn(0))
        assertEquals("page 3 did not move", shared.place, first.placeOn(2))
        assertEquals(shared.place, first.place)
        val both = first.placing(bottomRight, 2)
        assertEquals("page 1 did not move when page 3 did", topLeft, both.placeOn(0))
        assertEquals(bottomRight, both.placeOn(2))
        assertEquals("page 2 shows no stamp", listOf(0, 2), both.stampedPages(3))
        // Moving page 1 again, and resizing it, still leaves page 3.
        val moved = both.placing(both.placeOn(0).moved(0.5, 0.4).resized(3, 0.1, 0.0), 0)
        assertEquals(bottomRight, moved.placeOn(2))
        assertEquals(0.5, moved.placeOn(0).x, 0.0)
        assertEquals(0.4, moved.placeOn(0).width, 1e-12)
        assertNotEquals(both, moved)
        assertEquals("the order of moving does not matter", both, shared.placing(bottomRight, 2).placing(topLeft, 0))
        assertEquals(both.hashCode(), shared.placing(bottomRight, 2).placing(topLeft, 0).hashCode())
        assertNotEquals(first, both)
        // The numbers are compared as they are: the smallest difference is another place.
        assertNotEquals(both, both.placing(topLeft.copy(x = Math.nextUp(topLeft.x)), 0))

        // A rectangle is kept inside its page when moved.
        assertEquals(PdfStampRect(0.7, 0.0, 0.3, 0.1), topLeft.moved(2.0, -1.0))
        assertEquals(topLeft, topLeft.moved(Double.NaN, 0.0))
        assertEquals(topLeft, topLeft.moved(0.0, Double.POSITIVE_INFINITY))
        // The placement's own resize is the shared place's.
        assertEquals(both.place.resized(3, 0.1, 0.0), both.resized(3, 0.1, 0.0).place)
        assertEquals(both.pagePlaces, both.resized(3, 0.1, 0.0).pagePlaces)
        assertEquals(bottomRight, bottomRight.resized(4, 0.1, 0.1))
        assertEquals(bottomRight, bottomRight.resized(0, Double.NaN, 0.1))
        assertEquals(PdfStampRect(0.2, 0.2, 0.0, 0.1), PdfStampRect(0.2, 0.2, 0.0, 0.1).resized(3, 0.1, 0.1))

        // One place again: the one the page in view has.
        val again = both.sharingPlaceOf(2)
        assertEquals(emptyMap<Int, PdfStampRect>(), again.pagePlaces)
        assertEquals(bottomRight, again.placeOn(0))
        assertEquals(bottomRight, again.placeOn(2))
        assertEquals(listOf(2), again.otherPages)
        // A page without a place of its own gives the shared one.
        assertEquals(shared, first.sharingPlaceOf(2))

        // Choosing pages: a page that is no longer chosen loses its place, a new one stands at the shared place.
        val other = both.selecting(listOf(2, 4), preferred = 2)
        assertEquals(mapOf(2 to bottomRight), other.pagePlaces)
        assertEquals(shared.place, other.placeOn(4))
        // A stamp left on one page has one place.
        val single = both.selecting(listOf(2))
        assertEquals(emptyMap<Int, PdfStampRect>(), single.pagePlaces)
        assertEquals(bottomRight, single.place)
        assertEquals(2, single.page)
        assertEquals(emptyList<Int>(), single.otherPages)

        // Another document: the places of the pages it has, and the last page for a stamp left without one.
        assertEquals(both, both.boundTo(byteArrayOf(1)).fitted(5))
        val shorter = both.fitted(2)
        assertEquals(PdfStampPlacement(page = 0, x = 0.05, y = 0.05, width = 0.3, height = 0.1, language = PdfStampLanguage.RO), shorter)
        val gone = PdfStampPlacement(page = 4, language = PdfStampLanguage.RO).placing(bottomRight, 4).fitted(2)
        assertEquals(PdfStampPlacement(page = 1, x = 0.65, y = 0.85, width = 0.3, height = 0.1, language = PdfStampLanguage.RO), gone)
        val every = PdfStampPlacement(page = 1, allPages = true, language = PdfStampLanguage.RO).placing(topLeft, 0).placing(bottomRight, 4)
        assertEquals(mapOf(0 to topLeft), every.fitted(3).pagePlaces)
        assertEquals(listOf(1, 0, 2), every.fitted(3).stampedPages(3))
        // Nothing to count: the places stay with the stamp.
        assertEquals(both, both.boundTo(byteArrayOf(1)).fitted(0))
        // Copies of the placement carry the places.
        assertEquals(both.pagePlaces, both.boundTo(byteArrayOf(1)).copy(reason = PdfSignatureReason.Approved).pagePlaces)

        // What is written: each page's own rectangle, one widget, and links to it.
        val source = TestPdf.build(listOf(1 to "<< /Type /Pages /Kids [10 0 R 11 0 R 12 0 R] /Count 3 /MediaBox [0 0 600 800] >>") +
            (0 until 3).map { 10 + it to "<< /Type /Page /Parent 1 0 R >>" } + listOf(20 to "<< /Type /Catalog /Pages 1 0 R >>"), root = 20)
        val chunks = stamp(both, source = source).chunks
        val update = text(chunks)
        assertEquals("page 2 is not written again", setOf(10L, 12L), chunks.map { it.first }.filter { it in 10L..12L }.toSet())
        assertTrue(update, update.contains("/Subtype /Widget /Parent 22 0 R /P 10 0 R /Rect [30.00000 680.00000 210.00000 760.00000]"))
        assertTrue(update, update.contains("/Subtype /Stamp /P 12 0 R /Rect [390.00000 40.00000 570.00000 120.00000]"))
        assertTrue(update, update.contains("/Subtype /Link /P 12 0 R /Rect [390.00000 40.00000 570.00000 120.00000] /Border [0 0 0] /Dest [10 0 R /FitR 30.00000 680.00000 210.00000 760.00000]"))
        assertEquals(1, count(update, "/Subtype /Widget"))
        assertEquals(1, count(update, "/Subtype /Stamp"))
        assertTrue(StampPdf.canApply(both, source))
        assertFalse(StampPdf.canApply(both, TestPdf.build(listOf(1 to "<< /Type /Pages /Kids [10 0 R 11 0 R] /Count 2 /MediaBox [0 0 600 800] >>",
            10 to "<< /Type /Page /Parent 1 0 R >>", 11 to "<< /Type /Page /Parent 1 0 R >>", 20 to "<< /Type /Catalog /Pages 1 0 R >>"), root = 20)))
        // Without places of their own the pages are written as they always were.
        val plain = text(stamp(shared, source = source).chunks)
        assertEquals(plain, text(stamp(shared.placing(shared.place, 2), source = source).chunks))
        assertEquals(3, count(plain, "/Rect [36.00000 133.60000 276.00000 224.00000]"))

        // A place that does not fit its page refuses the stamp, also on a page that shows none.
        for (bad in listOf(PdfStampRect(0.8, 0.85, 0.3, 0.1), PdfStampRect(0.2, 0.2, 0.0, 0.1), PdfStampRect(Double.NaN, 0.2, 0.3, 0.1),
            PdfStampRect(-0.1, 0.2, 0.3, 0.1), PdfStampRect(0.2, 0.95, 0.3, 0.1), PdfStampRect(0.2, 0.2, 0.3, Double.POSITIVE_INFINITY))) {
            assertThrows("$bad", CardError.Format::class.java) { stamp(shared.placing(bad, 2), source = source) }
            assertThrows("$bad", CardError.Format::class.java) { stamp(shared.placing(bad, 1), source = source) }
            assertThrows("$bad", CardError.Format::class.java) { shared.placing(bad, 7).validate() }
        }
        assertThrows(CardError.Format::class.java) { stamp(shared.placing(topLeft, -1), source = source) }
    }

    @Test
    fun emblemAndAppLineAreOptional() {
        val plain = text(stamp(PdfStampPlacement(emblem = PdfStampEmblem.None)).chunks)
        assertFalse(plain.contains("/XObject << /E"))
        assertEquals(6, count(drawing(plain)!!, " Tj ET"))

        val arms = text(stamp(PdfStampPlacement()).chunks)
        assertTrue(arms.contains("/XObject << /E"))
        val content = drawing(arms)!!
        assertTrue(content.contains("/E Do"))
        assertTrue("the outlined label stops before the emblem", content.contains("0.5 10 168.00000 21 re S"))

        val short = text(stamp(PdfStampPlacement(emblem = PdfStampEmblem.None, showsAppName = false)).chunks)
        assertEquals(5, count(drawing(short)!!, " Tj ET"))

        val custom = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 20'><rect width='10' height='20' fill='#ff0000'/></svg>".toByteArray(UTF_8)
        assertTrue(PdfStampEmblem.canUse(custom))
        val own = text(stamp(PdfStampPlacement(emblem = PdfStampEmblem.Svg(custom))).chunks)
        assertTrue(own.contains("/BBox [0 0 10.00000 20.00000]"))
        assertTrue(own.contains("1 0 0 rg"))
        val error = assertThrows(CardError.Format::class.java) {
            stamp(PdfStampPlacement(emblem = PdfStampEmblem.Svg("<svg><text>x</text></svg>".toByteArray(UTF_8))))
        }
        assertEquals(PdfSigningFailure.EMBLEM, error.message)
        assertEquals(PdfStampEmblem.Svg(custom), PdfStampEmblem.Svg(custom.copyOf()))
    }

    /** The editor's preview is the stamp itself: one page of 240 × 96 drawn by the signing code. */
    @Test
    fun thePreviewIsAOnePagePdfOfTheStamp() {
        val placement = PdfStampPlacement(language = PdfStampLanguage.RO, reason = PdfSignatureReason.Approved)
        val withArms = placement.preview("ION EXEMPLU", ZonedDateTime.parse("2027-01-15T08:00:00Z"))
        assertEquals(1, StampPdf.pageCount(withArms))
        val document = PdfStructure(withArms)
        assertFalse("the table of the preview is sound", document.rebuilt)
        assertEquals(listOf(0.0, 0.0, 240.0, 96.0), StampPdf.pages(document, document.catalog())[0].box)
        // Catalog, page tree, page and drawing; then the font's five objects and the picture, in the order the signer uses.
        assertEquals((0L..10L).toList(), document.locations.keys.sorted())
        for ((number, location) in document.locations) {
            if (number == 0L) continue
            val offset = (location as PdfStructure.Location.Offset).offset.toInt()
            assertEquals(number, PdfParser(document.bytes, offset).indirectObjectOrNull()?.number)
        }
        val text = String(withArms, UTF_8)
        assertTrue(text.contains("/MediaBox [0 0 240 96] /Resources << /Font << /F 5 0 R >> /XObject << /E 10 0 R >> >> /Contents 4 0 R"))
        // The same bytes as the signer draws for this placement, reason, holder and date.
        val signed = drawing(text(stamp(placement, "ION EXEMPLU", PdfSignatureReason.Approved.text(PdfStampLanguage.RO)).chunks))!!
        assertEquals(signed, drawing(String(placement.preview("ION EXEMPLU", date), UTF_8)))
        assertEquals(6, count(signed, " Tj ET"))

        val plain = placement.copy(emblem = PdfStampEmblem.None, showsAppName = false).preview("ION EXEMPLU")
        assertFalse(String(plain, UTF_8).contains("/XObject << /E"))
        assertEquals(5, count(drawing(String(plain, UTF_8))!!, " Tj ET"))
        assertTrue(plain.size < withArms.size)
        assertEquals("a reason of its own is not needed", 1, StampPdf.pageCount(PdfStampPlacement(emblem = PdfStampEmblem.None).preview("ION EXEMPLU")))

        val refused = assertThrows(CardError.Format::class.java) {
            placement.copy(emblem = PdfStampEmblem.Svg("<svg><text>no</text></svg>".toByteArray(UTF_8))).preview("ION EXEMPLU")
        }
        assertEquals(PdfSigningFailure.EMBLEM, refused.message)
        assertThrows(CardError.Format::class.java) { placement.preview("\u4E2D") }
        // In a folder of its own: the folder itself holds signed files only, which the outside check expects.
        System.getenv("MSIGN_PDF_CORPUS_OUT")?.takeIf { it.isNotEmpty() }?.let {
            java.io.File(it, "preview").apply { mkdirs() }.resolve("stamp-preview.pdf").writeBytes(withArms)
        }
    }

    @Test
    fun pageSizesFollowCropBoxAndRotation() {
        assertEquals("rotation swaps the first page's sides", listOf(700.0, 500.0), PdfStampDocument.pageSizes(pdf)?.map { it.width })
        assertNull(PdfStampDocument.pageSizes("not a pdf".toByteArray()))
        val page = PdfStampDocument.pageSizes(fivePages())!!.first()
        assertEquals(0.3 * 600 / 800 * 96 / 240, PdfStampDocument.height(0.3, page), 1e-9)
    }

    @Test
    fun invalidPlacementAndUnsupportedTreesFailBeforeSignature() {
        for (placement in listOf(PdfStampPlacement(page = 8), PdfStampPlacement(x = Double.NEGATIVE_INFINITY), PdfStampPlacement(x = Double.NaN),
            PdfStampPlacement(x = 0.9, width = 0.4), PdfStampPlacement(otherPages = listOf(9)), PdfStampPlacement(otherPages = listOf(-1)))) {
            assertThrows(CardError.Format::class.java) { stamp(placement) }
        }
        val loop = TestPdf.build(listOf(1 to "<< /Type /Pages /Kids [1 0 R] >>", 2 to "<< /Type /Catalog /Pages 1 0 R >>"), root = 2)
        assertNull(StampPdf.pageCount(loop))
        val certified = TestPdf.build(listOf(1 to "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 600 800] >>",
            3 to "<< /Type /Page /Parent 1 0 R >>", 2 to "<< /Type /Catalog /Pages 1 0 R /Perms << >> >>"), root = 2)
        assertThrows(CardError.Format::class.java) { stamp(PdfStampPlacement(), source = certified) }
    }

    @Test
    fun documentBindingRejectsChangedBytes() {
        val data = "original".toByteArray()
        val placement = PdfStampPlacement().boundTo(data)
        placement.validate(data)
        assertThrows(CardError.Format::class.java) { placement.validate("changed".toByteArray()) }
    }

    /** The same stamp on every queued file: a shorter document keeps the pages it has. */
    @Test
    fun aStampMadeOnOneDocumentFitsAnother() {
        val made = PdfStampPlacement(page = 4, documentSHA256 = "ab").selecting(listOf(4, 5, 6), preferred = 4)
        val wide = made.fitted(10)
        assertEquals(listOf(4, 5, 6), wide.stampedPages(10))
        assertNull("not bound to the document it was made on", wide.documentSHA256)
        assertEquals(listOf(4, 5), made.fitted(6).stampedPages(6))
        // None of its pages exists: the last page takes the stamp.
        val two = made.fitted(2)
        assertEquals(1, two.page)
        assertEquals(emptyList<Int>(), two.otherPages)
        assertFalse(two.allPages)
        // All pages stays all pages; the field moves onto a page that exists.
        val all = PdfStampPlacement(page = 7, allPages = true).fitted(3)
        assertEquals(2, all.page)
        assertTrue(all.allPages)
        assertEquals(listOf(2, 0, 1), all.stampedPages(3))
        // Nothing to count: the stamp is kept, and signing says what is wrong with the file.
        assertEquals(listOf(4, 5, 6), made.fitted(0).stampedPages(10))
    }
}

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

    private fun placement(json: Any?): PdfStampPlacement {
        val entry = json as Map<*, *>
        fun number(source: Map<*, *>, key: String) = (source[key] as Number).toDouble()
        fun rect(source: Map<*, *>) = PdfStampRect(number(source, "x"), number(source, "y"), number(source, "width"), number(source, "height"))
        return PdfStampPlacement(page = (entry["page"] as Long).toInt(), allPages = entry["allPages"] as Boolean, language = PdfStampLanguage.RO,
            otherPages = pages(entry["otherPages"])!!,
            pagePlaces = (entry["places"] as List<*>).associate { place -> ((place as Map<*, *>)["page"] as Long).toInt() to rect(place) })
            .withPlace(rect(entry))
    }

    /**
     * Places of their own on pages of different sizes and rotations: the rectangles written, and what choosing
     * pages and fitting to another document make of the placement.
     */
    @Test
    fun placementsWithPlacesOfTheirOwn() {
        val section = vectors.obj("placements")
        val pageList = section.list("pages")
        assertEquals(5, pageList.size)
        val objects = arrayListOf(1 to "<< /Type /Pages /Kids [${pageList.indices.joinToString(" ") { "${10 + it} 0 R" }}] /Count ${pageList.size} >>",
            2 to "<< /Type /Catalog /Pages 1 0 R >>")
        pageList.forEachIndexed { index, page ->
            val fields = page as Map<*, *>
            objects += 10 + index to "<< /Type /Page /Parent 1 0 R /MediaBox [${pages(fields["box"])!!.joinToString(" ")}] /Rotate ${fields["rotate"]} >>"
        }
        val source = TestPdf.build(objects, root = 2)
        val pageObjects = 10L until 10L + pageList.size
        val cases = section.list("cases")
        assertTrue(cases.size >= 10)
        var refused = 0
        for (entry in cases) {
            val fields = entry as Map<*, *>
            val name = entry.str("name")
            val placement = placement(fields["placement"])
            val document = PdfStructure(source)
            val update = PdfIncrement(document)
            val signature = update.allocate()
            val field = update.allocate()
            fun write() = StampPdf.appearance(document, document.catalog(), update, field, signature, "Signature1", placement,
                PdfSignatureReason.STANDARD_TEXT, "Ion Popescu", ZonedDateTime.parse("1970-01-01T00:00:00Z")).chunks
            if (fields["refused"] == true) {
                assertThrows(name, CardError.Format::class.java) { write() }
                assertThrows(name, CardError.Format::class.java) { placement.validate() }
                refused++
                continue
            }
            assertEquals(name, pages(fields["stamped"]), placement.stampedPages(pageList.size))
            val chunks = write()
            val rects = entry.list("rects").map { it as Map<*, *> }
            assertEquals(name, rects.map { 10 + it["page"] as Long }.toSet(), chunks.map { it.first }.filter { it in pageObjects }.toSet())
            // Every rectangle the update names belongs to one of the listed pages: the widget, then a stamp and a link for each other page.
            val written = Regex("""/Subtype /(Widget|Stamp|Link) (?:/Parent $field 0 R )?/P (\d+) 0 R /Rect \[([^\]]*)]""").findAll(chunks.joinToString("\n") { it.second })
                .map { Triple(it.groupValues[1], it.groupValues[2].toLong() - 10, it.groupValues[3]) }.toList()
            val expected = rects.flatMapIndexed { index, rect ->
                val page = rect["page"] as Long
                if (index == 0) listOf(Triple("Widget", page, rect["rect"])) else listOf(Triple("Stamp", page, rect["rect"]), Triple("Link", page, rect["rect"]))
            }
            assertEquals(name, expected, written)
            rects.forEachIndexed { index, rect ->
                val kind = if (index == 0) "/Subtype /Widget /Parent $field 0 R" else "/Subtype /Stamp"
                assertTrue("$name: page ${rect["page"]}", chunks.any { it.second.contains("$kind /P ${10 + rect["page"] as Long} 0 R /Rect [${rect["rect"]}]") })
            }
            // Every link leads to the widget's rectangle on the field's page.
            val destination = "/Dest [${10 + rects[0]["page"] as Long} 0 R /FitR ${rects[0]["rect"]}]"
            assertEquals(name, rects.size - 1, chunks.count { it.second.contains(destination) })
            for (choice in entry.list("selecting")) {
                val chosen = choice as Map<*, *>
                assertEquals("$name: selecting ${chosen["pages"]}", placement(chosen["placement"]),
                    placement.selecting(pages(chosen["pages"])!!, preferred = (chosen["preferred"] as Long?)?.toInt()))
            }
            for (fit in entry.list("fitted")) {
                val count = ((fit as Map<*, *>)["pageCount"] as Long).toInt()
                assertEquals("$name: fitted to $count", placement(fit["placement"]), placement.boundTo(source).fitted(count))
            }
        }
        assertEquals(4, refused)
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

    /**
     * The picture the stamp has by default is a line drawing: strokes of one ink and nothing filled, so the page
     * shows through it, with clear space inside its own box so no line is cut at the edge.
     */
    @Test
    fun theCoatOfArmsIsLinesOfOneInkWithClearSpaceAround() {
        val arms = SvgEmblem.form(PdfStampEmblem.CoatOfArms)!!
        var lineWidth = 0.0
        var thinnest = Double.MAX_VALUE
        var strokes = 0
        var left = Double.MAX_VALUE
        var top = Double.MAX_VALUE
        var right = -Double.MAX_VALUE
        var bottom = -Double.MAX_VALUE
        for (line in arms.content.split("\n")) {
            val words = line.split(" ").filter { it.isNotEmpty() }
            when (words.lastOrNull() ?: continue) {
                "cm", "q", "Q", "h", "J", "j" -> continue
                "w" -> {
                    assertEquals("one ink: $line", listOf("0", "0", "0", "RG"), words.take(4))
                    lineWidth = words[4].toDouble()
                    thinnest = minOf(thinnest, lineWidth)
                }
                "m", "l", "c" -> {
                    val numbers = words.dropLast(1).map { it.toDouble() }
                    assertEquals(line, if (words.last() == "c") 6 else 2, numbers.size)
                    for (index in numbers.indices step 2) {
                        left = minOf(left, numbers[index] - lineWidth / 2)
                        right = maxOf(right, numbers[index] + lineWidth / 2)
                        top = minOf(top, numbers[index + 1] - lineWidth / 2)
                        bottom = maxOf(bottom, numbers[index + 1] + lineWidth / 2)
                    }
                }
                "S" -> strokes += 1
                else -> fail("the coat of arms may only draw lines: $line")
            }
        }
        assertTrue(strokes > 0)
        // 8 units of the drawing on every side: about a point on the stamp, where the picture is 64 x 82 points.
        assertTrue("left $left top $top", minOf(left, top) >= 7.9)
        assertTrue("right $right of ${arms.width}", right <= arms.width - 7.9)
        assertTrue("bottom $bottom of ${arms.height}", bottom <= arms.height - 7.9)
        assertTrue("no hairlines at the stamp's own size", thinnest * minOf(64 / arms.width, 82 / arms.height) >= 0.3)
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

/**
 * A place of its own on each page in files signed through the simulated card: by the app itself, and for a website's
 * batch through the bridge routes. The rectangles are read back from the signed files.
 */
class PdfStampPlacesSigningTest {
    private val topLeft = PdfStampRect(0.05, 0.05, 0.3, 0.1)
    private val bottomRight = PdfStampRect(0.65, 0.85, 0.3, 0.1)

    /** The two places on a page of 600 × 800 points, as the file must name them. */
    private val topLeftRect = "30.00000 680.00000 210.00000 760.00000"
    private val bottomRightRect = "390.00000 40.00000 570.00000 120.00000"

    private val eid = TestEidCard("TEST SEMNATAR")
    private val summary = CertificateSummary.parse(eid.certificate)
    private var timestamps = 0
    private val service = CardSigningService(
        TransportProvider { eid.transport() },
        MutableStateFlow(ReaderState.NoReader),
        // No timestamp server is asked: any token exercises the encoding.
        pades = PadesCmsSigner(object : TrustServices {
            override fun timestamp(messageImprint: ByteArray): ByteArray {
                timestamps++
                return Der.seq(Der.oid("2A864886F70D010702".decodeHex()), Der.tlv(0xA0, Der.seq(Der.integer(3))))
            }
            override fun fetchCrl(url: String): ByteArray = throw UnsupportedOperationException()
            override fun ocsp(certificateDer: ByteArray, issuerDer: ByteArray): ByteArray = throw UnsupportedOperationException()
        }),
        chainDer = ChainCerts.chain,
    )
    private val closeables = mutableListOf<AutoCloseable>()

    @After
    fun tearDown() = closeables.forEach { it.close() }

    /** [count] pages of 600 × 800 points; [mark] makes two documents of the same length different files. */
    private fun pagesPdf(count: Int, mark: String = ""): ByteArray = TestPdf.build(
        listOf(1 to "<< /Type /Pages /Kids [${(0 until count).joinToString(" ") { "${10 + it} 0 R" }}] /Count $count /MediaBox [0 0 600 800] >>") +
            (0 until count).map { 10 + it to "<< /Type /Page /Parent 1 0 R >>" } + listOf(20 to "<< /Type /Catalog /Pages 1 0 R /Mark ($mark) >>"),
        root = 20,
    )

    /** What a signed file shows on each page: the kind and the rectangle of every annotation, read back from the file itself. */
    private fun annotations(signed: ByteArray): List<List<String>> {
        val document = PdfStructure(signed)
        return StampPdf.pages(document, document.catalog()).map { page ->
            (document.resolve(page.dict["/Annots"])?.arrayValue ?: emptyList()).map { item ->
                val annotation = document.resolve(item)!!.dictValue!!
                val numbers = document.resolve(annotation["/Rect"])!!.arrayValue!!.map { it.doubleValue!! }
                "${annotation["/Subtype"]?.nameValue} ${numbers.joinToString(" ", transform = StampPdf::num)}"
            }
        }
    }

    /** One signature that covers the whole file and verifies, over the untouched original. */
    private fun assertValidSignedPdf(signed: ByteArray, original: ByteArray) {
        assertArrayEquals("the original bytes stay", original, signed.copyOf(original.size))
        assertFalse("the signed file has sound cross-references", PdfStructure(signed).rebuilt)
        val reports = OfflineValidator().verifyPdf(signed)
        assertEquals("one signature", 1, reports.size)
        assertTrue(reports.single().details.toString(), reports.single().integrityOk && reports.single().signatureOk)
        val update = TestPdf.update(signed, original)
        assertEquals("one signature", 1, update.split("/ByteRange").size - 1)
        assertEquals("one signature field", 1, update.split("/FT /Sig").size - 1)
        assertEquals("one widget", 1, update.split("/Subtype /Widget").size - 1)
    }

    private fun twoPlaces() = PdfStampPlacement(language = PdfStampLanguage.RO).selecting(listOf(0, 2), preferred = 0)
        .placing(topLeft, 0).placing(bottomRight, 2)

    /** Pages 1 and 3 of one PDF, top left and bottom right, page 2 without a stamp: one signature over the whole file, made by the card. */
    @Test
    fun eachPageKeepsItsOwnPlaceInTheSignedFileUnderOneSignature() {
        val original = pagesPdf(3)
        val placement = twoPlaces().boundTo(original)
        var consents = 0
        val consent = Consent { consents++; ConsentResult.Pin(eid.pin.toCharArray()) }
        val signed = service.signPdfVisible(Document("document.pdf", original), consent, placement, expectedCertificateSha1 = summary.sha1Hex).output
        assertValidSignedPdf(signed, original)
        assertEquals(listOf(listOf("/Widget $topLeftRect"), emptyList(), listOf("/Stamp $bottomRightRect", "/Link $bottomRightRect")), annotations(signed))
        val update = TestPdf.update(signed, original)
        // The numbers as the file spells them, on the pages they belong to.
        val rects = Regex("""/Subtype /(Widget|Stamp|Link) (?:/Parent \d+ 0 R )?/P (\d+) 0 R /Rect \[([^\]]*)]""").findAll(update)
            .map { "${it.groupValues[1]} ${it.groupValues[2]} ${it.groupValues[3]}" }.toList()
        assertEquals(listOf("Widget 10 $topLeftRect", "Stamp 12 $bottomRightRect", "Link 12 $bottomRightRect"), rects)
        assertFalse("page 2 is not written again", update.contains("\n11 0 obj"))
        assertTrue("the copy leads to the signature's page", update.contains("/Dest [10 0 R /FitR $topLeftRect]"))
        assertEquals(1, eid.signatures)
        assertEquals(1, eid.pinAttempts)
        assertEquals(1, consents)
        assertEquals(1, timestamps)

        // The same pages at one place, as before: both stamps where the shared place is.
        val together = service.signPdfVisible(Document("document.pdf", original), consent, placement.sharingPlaceOf(2),
            expectedCertificateSha1 = summary.sha1Hex).output
        assertValidSignedPdf(together, original)
        assertEquals(listOf(listOf("/Widget $bottomRightRect"), emptyList(), listOf("/Stamp $bottomRightRect", "/Link $bottomRightRect")), annotations(together))
        // The document it was made on, and no other.
        assertThrows(CardError.Format::class.java) {
            service.signPdfVisible(Document("document.pdf", pagesPdf(3, mark = "changed")), consent, placement, expectedCertificateSha1 = summary.sha1Hex)
        }
        assertEquals("nothing was signed for the changed file", 2, eid.signatures)
    }

    /**
     * A website batch: the editor is asked once and its places are used for every document that has the pages, with
     * one consent. A document without one of the pages opens the editor again.
     */
    @Test
    fun aWebsiteBatchKeepsEachPagesPlaceAndAsksAgainForAShorterDocument() {
        val portal = "https://msign.gov.md"
        var consents = 0
        val both = twoPlaces()
        // What the person does in the editor: two places on a document with three pages; on a shorter one, page 1
        // where it was and page 2 at the bottom right.
        val shorter = PdfStampPlacement(language = PdfStampLanguage.RO).selecting(listOf(0, 1), preferred = 0)
            .placing(topLeft, 0).placing(bottomRight, 1)
        val shown = ArrayList<Int>()
        var editor: (Int) -> PdfStampDecision = { count -> PdfStampDecision.Proceed(if (count >= 3) both else shorter) }
        val routes = SigningBridgeRoutes(service, { listOf(BridgeCard("reader-1", summary)) },
            Consent { consents++; ConsentResult.Pin(eid.pin.toCharArray()) }, pollTimeoutMs = 60_000,
            previewPdf = { document, certificate, origin ->
                assertEquals(summary.sha1Hex, certificate.sha1Hex)
                assertEquals(portal, origin)
                val count = StampPdf.pageCount(document.bytes) ?: 0
                shown += count
                editor(count)
            }).also { closeables += it }
        fun request(method: String, path: String, query: String?, body: String = "") =
            BridgeRequest(method, path, query, mapOf("host" to "localhost.cts.md:18443", "origin" to portal), body.toByteArray())
        var session: String? = null
        fun post(pdf: ByteArray): String {
            val body = """{"data":"${Base64.getEncoder().encodeToString(pdf)}","contentType":"Pdf","certificate":{"certificateBase64":"${Base64.getEncoder().encodeToString(eid.certificate)}"}}"""
            val created = routes.handle(request("POST", "/sign/data", session?.let { "use_pin_session=$it" }, body))
            assertEquals(201, created.status)
            val id = created.headers.first { it.first == "sessionId" }.second
            if (session == null) session = id
            return id
        }
        fun sign(pdf: ByteArray): ByteArray {
            val result = routes.handle(request("GET", "/sign/data/PKCS11/${post(pdf)}/Any", "keep_pin_session=1"))
            assertEquals(String(result.body, UTF_8), 200, result.status)
            val signed = Base64.getDecoder().decode((MiniJson.parse(String(result.body, UTF_8)) as Map<*, *>)["base64File"] as String)
            assertValidSignedPdf(signed, pdf)
            return signed
        }
        val twoPlaces = listOf(listOf("/Widget $topLeftRect"), emptyList(), listOf("/Stamp $bottomRightRect", "/Link $bottomRightRect"))
        assertEquals(twoPlaces, annotations(sign(pagesPdf(3, mark = "first"))))
        assertEquals(listOf(3), shown)
        // Another document with the pages: the same places, no editor.
        assertEquals(twoPlaces + listOf(emptyList()), annotations(sign(pagesPdf(4, mark = "second"))))
        assertEquals(listOf(3), shown)
        // A document without page 3: the editor opens again, and its answer is what this document gets.
        assertEquals(listOf(listOf("/Widget $topLeftRect"), listOf("/Stamp $bottomRightRect", "/Link $bottomRightRect")),
            annotations(sign(pagesPdf(2, mark = "third"))))
        assertEquals(listOf(3, 2), shown)
        // That answer is the batch's now, and fits the next document.
        assertEquals(listOf(listOf("/Widget $topLeftRect"), listOf("/Stamp $bottomRightRect", "/Link $bottomRightRect"), emptyList()),
            annotations(sign(pagesPdf(3, mark = "fourth"))))
        assertEquals(listOf(3, 2), shown)
        assertEquals("one consent and one PIN entry for the batch", 1, consents)
        assertEquals("one signature for each document", 4, eid.signatures)
        assertEquals("the PIN reaches the card once for each document's session, never a wrong one", 4, eid.pinAttempts)
        assertEquals(4, timestamps)

        // Cancelling the editor cancels the request: nothing is signed without the stamp instead.
        editor = { PdfStampDecision.Cancel }
        val refused = routes.handle(request("GET", "/sign/data/PKCS11/${post(pagesPdf(1, mark = "fifth"))}/Any", "keep_pin_session=1"))
        assertEquals(400, refused.status)
        assertEquals("user denied the signing request", refused.headers.first { it.first == "error" }.second)
        assertEquals(listOf(3, 2, 1), shown)
        assertEquals(4, eid.signatures)
        assertEquals(4, eid.pinAttempts)
        assertEquals(1, consents)
    }

    /**
     * All pages of a five-page PDF, page 1 top left and page 5 bottom right; page 5 was worked on last, so it carries
     * the signature. The site then sends two pages and six pages. A stamp on all pages fits any document: the editor
     * is not opened again, the short document shows what its pages have, and the long one after it has both places
     * again, because what the person chose is kept as it was.
     */
    @Test
    fun aWebsiteBatchOnAllPagesFitsEveryDocumentAndAsksOnce() {
        val portal = "https://msign.gov.md"
        var consents = 0
        val chosen = PdfStampPlacement(page = 4, allPages = true, language = PdfStampLanguage.RO)
            .withPlace(PdfStampRect(0.35, 0.45, 0.3, 0.1)).placing(topLeft, 0).placing(bottomRight, 4)
        val shown = ArrayList<Int>()
        val routes = SigningBridgeRoutes(service, { listOf(BridgeCard("reader-1", summary)) },
            Consent { consents++; ConsentResult.Pin(eid.pin.toCharArray()) }, pollTimeoutMs = 60_000,
            previewPdf = { document, _, _ ->
                shown += StampPdf.pageCount(document.bytes) ?: 0
                // The first answer is the person's. An editor opened again would answer with a plain stamp.
                PdfStampDecision.Proceed(if (shown.size == 1) chosen.boundTo(document.bytes) else PdfStampPlacement(allPages = true))
            }).also { closeables += it }
        fun request(method: String, path: String, query: String?, body: String = "") =
            BridgeRequest(method, path, query, mapOf("host" to "localhost.cts.md:18443", "origin" to portal), body.toByteArray())
        var session: String? = null
        fun sign(pdf: ByteArray): ByteArray {
            val body = """{"data":"${Base64.getEncoder().encodeToString(pdf)}","contentType":"Pdf","certificate":{"certificateBase64":"${Base64.getEncoder().encodeToString(eid.certificate)}"}}"""
            val created = routes.handle(request("POST", "/sign/data", session?.let { "use_pin_session=$it" }, body))
            assertEquals(201, created.status)
            val id = created.headers.first { it.first == "sessionId" }.second
            if (session == null) session = id
            val result = routes.handle(request("GET", "/sign/data/PKCS11/$id/Any", "keep_pin_session=1"))
            assertEquals(String(result.body, UTF_8), 200, result.status)
            val signed = Base64.getDecoder().decode((MiniJson.parse(String(result.body, UTF_8)) as Map<*, *>)["base64File"] as String)
            assertValidSignedPdf(signed, pdf)
            return signed
        }
        val middleRect = "210.00000 360.00000 390.00000 440.00000"
        val first = listOf("/Stamp $topLeftRect", "/Link $topLeftRect")
        val middle = listOf("/Stamp $middleRect", "/Link $middleRect")
        assertEquals(listOf(first, middle, middle, middle, listOf("/Widget $bottomRightRect")), annotations(sign(pagesPdf(5, mark = "five"))))
        // Two pages: page 1 where it was put, the signature on the last page at the shared place.
        assertEquals(listOf(first, listOf("/Widget $middleRect")), annotations(sign(pagesPdf(2, mark = "two"))))
        // Six pages: page 5 has its place and the signature again, and page 6 stands at the shared place.
        assertEquals(listOf(first, middle, middle, middle, listOf("/Widget $bottomRightRect"), middle), annotations(sign(pagesPdf(6, mark = "six"))))
        assertEquals("the editor was opened for the first document only", listOf(5), shown)
        assertEquals("one consent and one PIN entry for the batch", 1, consents)
        assertEquals("one signature for each document", 3, eid.signatures)
        assertEquals(3, eid.pinAttempts)
        assertEquals(3, timestamps)
    }

    /** What is reused for another document of a batch, and when the person is asked again. */
    @Test
    fun aKeptStampIsFittedToAllPagesAndAsksAgainForAMissingChosenPage() {
        val everyPage = PdfStampPlacement(page = 4, allPages = true).placing(topLeft, 0).placing(bottomRight, 4).boundTo(pagesPdf(5))
        val short = StampPdf.reusable(everyPage, pagesPdf(2))!!
        assertEquals("the signature goes to the last page", listOf(1, 0), short.stampedPages(2))
        assertEquals(mapOf(0 to topLeft), short.pagePlaces)
        assertTrue(StampPdf.canApply(short, pagesPdf(2)))
        val long = StampPdf.reusable(everyPage, pagesPdf(6))!!
        assertEquals("the page the person worked on, when the document has it", 4, long.page)
        assertEquals(mapOf(0 to topLeft, 4 to bottomRight), long.pagePlaces)
        assertEquals(4, everyPage.page)
        assertEquals("what was kept is not changed", 2, everyPage.pagePlaces.size)

        // Chosen pages: a document without one of them asks again; one that has them takes the stamp as it is.
        val chosen = PdfStampPlacement().selecting(listOf(0, 2), preferred = 2).placing(topLeft, 0)
        assertNull(StampPdf.reusable(chosen, pagesPdf(2)))
        assertEquals(chosen, StampPdf.reusable(chosen, pagesPdf(3)))
        // One page that the document lacks, a file that is not a PDF, a page before the first: asked again.
        assertNull(StampPdf.reusable(PdfStampPlacement(page = 3), pagesPdf(2)))
        assertNull(StampPdf.reusable(everyPage, "not a PDF".toByteArray()))
        assertNull(StampPdf.reusable(PdfStampPlacement(page = -1, allPages = true), pagesPdf(2)))
    }
}

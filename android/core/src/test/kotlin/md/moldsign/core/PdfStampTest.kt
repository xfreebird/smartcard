package md.moldsign.core

import java.nio.charset.StandardCharsets.UTF_8
import java.time.ZonedDateTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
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

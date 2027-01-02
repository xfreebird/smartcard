package md.moldsign.core

import java.text.BreakIterator
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Closed, trusted wording shared by the signed PDF and its preview. Unsupported locales use Romanian. */
enum class PdfStampLanguage {
    RO, EN, RU;

    /** The stamp's lines, top to bottom. The last one names the app and is left out when [showsAppName] is false. */
    fun lines(holder: String, date: ZonedDateTime, reason: String = PdfSignatureReason.STANDARD_TEXT, showsAppName: Boolean = true,
              romanian: Boolean = false): List<String> {
        val timestamp = date.format(DateTimeFormatter.ofPattern("yyyy.MM.dd HH:mm:ss z", Locale.ROOT))
        val lines = when (this) {
            RO -> listOf("Semnat digital de $holder", "Data: $timestamp", "Motiv: $reason", "Locație: Moldova", "MOLDOVA EUROPEANĂ", "Semnat cu eSemnBun")
            EN -> listOf("Digitally signed by $holder", "Date: $timestamp", "Reason: $reason", "Location: Moldova", "EUROPEAN MOLDOVA", "Signed with eSemnBun")
            RU -> listOf("Подписано электронной подписью: $holder", "Дата: $timestamp", "Причина: $reason", "Место: Молдова", "ЕВРОПЕЙСКАЯ МОЛДОВА", "Подписано с eSemnBun")
        }
        // A Romanian identity card names no Moldovan place: the signer, the date, the reason and the app.
        val selected = if (romanian) lines.take(3) + lines[5] else lines
        return if (showsAppName) selected else selected.dropLast(1)
    }

    companion object {
        fun fromLocale(locale: Locale): PdfStampLanguage = when (locale.language) {
            "en" -> EN
            "ru" -> RU
            else -> RO
        }
    }
}

/**
 * Why the document is signed: written to the signature (/Reason) and shown on the stamp. [Standard] is the text
 * every signature had before; the other presets are the ones the owner asked for.
 */
sealed class PdfSignatureReason {
    data object Standard : PdfSignatureReason()
    data object Approved : PdfSignatureReason()
    data object Endorsed : PdfSignatureReason()
    data class Custom(val text: String) : PdfSignatureReason()

    /**
     * The reason a Romanian identity card writes: the standard one names the Moldovan suite, so it becomes plain
     * words in the stamp's language. Every other reason stays what the person chose.
     */
    fun forRomania(language: PdfStampLanguage): PdfSignatureReason = if (this != Standard) this else Custom(
        when (language) {
            PdfStampLanguage.RO -> "Semnătură electronică"
            PdfStampLanguage.EN -> "Electronic signature"
            PdfStampLanguage.RU -> "Электронная подпись"
        },
    )

    /** The text in the stamp's language. An empty custom reason is the standard one. */
    fun text(language: PdfStampLanguage): String = when (this) {
        Standard -> STANDARD_TEXT
        Approved -> when (language) { PdfStampLanguage.RO -> "Aprobat"; PdfStampLanguage.EN -> "Approved"; PdfStampLanguage.RU -> "Утверждено" }
        Endorsed -> when (language) { PdfStampLanguage.RO -> "Avizat"; PdfStampLanguage.EN -> "Endorsed"; PdfStampLanguage.RU -> "Согласовано" }
        is Custom -> {
            // One line: every kind of line end becomes a space.
            val line = StampText.trimSpaces(text.split('\n', '\u000B', '\u000C', '\r', '\u0085', '\u2028', '\u2029').filter { it.isNotEmpty() }.joinToString(" "))
            if (line.isEmpty()) STANDARD_TEXT else StampText.prefix(line, MAXIMUM_LENGTH)
        }
    }

    /** For preferences: "standard", "approved", "endorsed" or "custom:<text>". */
    val storedValue: String
        get() = when (this) {
            Standard -> "standard"
            Approved -> "approved"
            Endorsed -> "endorsed"
            is Custom -> "custom:$text"
        }

    companion object {
        const val STANDARD_TEXT = "MoldSign Signature"
        const val MAXIMUM_LENGTH = 80
        // Read on each call: the objects below do not exist yet while this class is being set up.
        val presets: List<PdfSignatureReason> get() = listOf(Standard, Approved, Endorsed)

        fun fromStored(value: String?): PdfSignatureReason = when {
            value == "approved" -> Approved
            value == "endorsed" -> Endorsed
            value != null && value.startsWith("custom:") -> Custom(value.substring(7))
            else -> Standard
        }
    }
}

/** The picture on the right side of the stamp. */
sealed class PdfStampEmblem {
    /** The coat of arms of the Republic of Moldova. */
    data object CoatOfArms : PdfStampEmblem()
    data object None : PdfStampEmblem()

    /** An SVG file chosen by the user (plain shapes and paths; see [SvgEmblem]). */
    class Svg(bytes: ByteArray) : PdfStampEmblem() {
        private val data = bytes.copyOf()
        val bytes: ByteArray get() = data.copyOf()
        override fun equals(other: Any?): Boolean = other is Svg && data.contentEquals(other.data)
        override fun hashCode(): Int = data.contentHashCode()
        override fun toString(): String = "Svg(${data.size} bytes)"
    }

    /** Straight sRGB ARGB pixels after platform decoding, scaling and orientation correction. */
    class Raster(val width: Int, val height: Int, pixels: IntArray) : PdfStampEmblem() {
        init {
            require(width in 1..MAX_SIDE && height in 1..MAX_SIDE && pixels.size == width * height)
        }
        private val data = pixels.copyOf()
        val pixels: IntArray get() = data.copyOf()
        override fun equals(other: Any?): Boolean = other is Raster && width == other.width &&
            height == other.height && data.contentEquals(other.data)
        override fun hashCode(): Int = 31 * (width * 31 + height) + data.contentHashCode()
        override fun toString() = "Raster(${width}x$height)"

        companion object { const val MAX_SIDE = 300 }
    }

    companion object {
        /** True when [svg] can be drawn on the stamp. Apps check a file with this before they keep it. */
        fun canUse(svg: ByteArray): Boolean = try {
            SvgEmblem.convert(svg)
            true
        } catch (error: Exception) {
            false
        }
    }
}

/**
 * Pages chosen as text, the way a print dialog takes them: "1, 3, 5-7". Page numbers start at 1 here and at 0 in
 * [PdfStampPlacement].
 */
object PdfStampPages {
    /** Sorted, without repeats; null when the text names no page, a page outside the document or is not a list. */
    fun parse(text: String, pageCount: Int): List<Int>? {
        val parts = text.split(',', ';').filter { it.isNotEmpty() }.map(StampText::trimSpaces)
        if (parts.isEmpty() || pageCount <= 0) return null
        val pages = sortedSetOf<Int>()
        for (part in parts) {
            val bounds = part.split('-', '–').map(StampText::trimSpaces)
            if (bounds.size !in 1..2 || bounds.any { it.isEmpty() || !it.all { digit -> digit in '0'..'9' } }) return null
            val first = bounds.first().toLongOrNull() ?: return null
            val last = bounds.last().toLongOrNull() ?: return null
            if (first < 1 || last < first || last > pageCount) return null
            for (page in first..last) pages += (page - 1).toInt()
        }
        return pages.toList()
    }

    fun text(pages: List<Int>): String {
        val parts = ArrayList<String>()
        var start: Int? = null
        var previous = 0
        fun close(first: Int) {
            parts += if (first == previous) "${first + 1}" else "${first + 1}-${previous + 1}"
        }
        for (page in pages.toSortedSet()) {
            if (start != null && page == previous + 1) {
                previous = page
                continue
            }
            start?.let(::close)
            start = page
            previous = page
        }
        start?.let(::close)
        return parts.joinToString(", ")
    }
}

/** Where a stamp stands on a page: fractions of the displayed CropBox, measured from its top-left. */
data class PdfStampRect(val x: Double, val y: Double, val width: Double, val height: Double) {
    /** Corner order: top-left, top-right, bottom-left, bottom-right. Deltas use page fractions. */
    fun resized(corner: Int, dx: Double, dy: Double): PdfStampRect {
        if (corner !in 0..3 || !dx.isFinite() || !dy.isFinite() || !(width > 0) || !(height > 0)) return this
        val right = corner % 2 == 1; val bottom = corner >= 2; val ratio = height / width
        val horizontal = if (right) dx else -dx; val vertical = (if (bottom) dy else -dy) / ratio
        val delta = if (kotlin.math.abs(horizontal) >= kotlin.math.abs(vertical)) horizontal else vertical
        val limit = lower(if (right) 1 - x else x + width, (if (bottom) 1 - y else y + height) / ratio)
        val w = lower(limit, upper(lower(.1, limit), width + delta)); val h = w * ratio
        return PdfStampRect(if (right) x else x + width - w, if (bottom) y else y + height - h, w, h)
    }

    /** The same size with its top-left corner at ([x], [y]), kept inside the page. */
    fun moved(x: Double, y: Double): PdfStampRect {
        if (!x.isFinite() || !y.isFinite()) return this
        return copy(x = lower(upper(0.0, x), upper(0.0, 1 - width)), y = lower(upper(0.0, y), upper(0.0, 1 - height)))
    }

    internal val fitsThePage: Boolean
        get() = listOf(x, y, width, height).all { it.isFinite() } && x >= 0 && y >= 0 && width > 0 && height > 0 &&
            x + width <= 1.000001 && y + height <= 1.000001
}

// The smaller and the larger of two numbers as Swift's `min` and `max` choose them: the first of two equal
// ones (a positive or a negative zero), and the same answer for a value that is not a number.
private fun lower(x: Double, y: Double) = if (y < x) y else x
private fun upper(x: Double, y: Double) = if (y >= x) y else x

/**
 * Fractions of the displayed CropBox from top-left; pages are zero-based. Null means invisible. The selection
 * belongs to one input document. [page] carries the signature field; [allPages], or else [otherPages], name the
 * pages that show a copy. The copies stand where the field's stamp stands ([x], [y], [width], [height]), except on
 * the pages that [pagePlaces] gives a place of their own.
 */
data class PdfStampPlacement(val page: Int = 0, val allPages: Boolean = false, val x: Double = .06,
    val y: Double = .72, val width: Double = .40, val height: Double = .113, val documentSHA256: String? = null, val language: PdfStampLanguage = PdfStampLanguage.fromLocale(Locale.getDefault()),
    val otherPages: List<Int> = emptyList(),
    /** Null: the reason the signing call was given. */
    val reason: PdfSignatureReason? = null,
    val emblem: PdfStampEmblem = PdfStampEmblem.CoatOfArms,
    /** The line "Signed with eSemnBun" at the bottom of the stamp. */
    val showsAppName: Boolean = true,
    /**
     * Pages whose stamp stands somewhere else than the shared place (zero-based page: its own place). Empty: the
     * same place on every stamped page.
     */
    val pagePlaces: Map<Int, PdfStampRect> = emptyMap(),
    /** Editors keep the artwork proportional on mixed page sizes. Explicit rectangles stay exact by default. */
    val preservesArtworkAspectRatio: Boolean = false,
    /**
     * The handwritten signature of a Romanian identity card's holder, read from the card: SHA-256 of the signing
     * certificate it belongs to. The picture is [emblem]; it is drawn alone, for that card only.
     */
    internal val handwritingCertificate: String? = null,
    /**
     * The stamp of a Romanian identity card: no Moldovan place, motto or coat of arms. The signer sets it from the
     * card that signs; an editor sets it to show the same stamp before signing.
     */
    val romanian: Boolean = false) {
    val isHandwritten get() = handwritingCertificate != null

    /** Whether the handwritten signature on this stamp was read from the card with this signing [certificate]. */
    fun isHandwritingOf(certificate: ByteArray?): Boolean =
        certificate != null && handwritingCertificate.equals(Sha.sha256(certificate).toHex(), ignoreCase = true)
    /** The place shared by every page that has none of its own. */
    val place: PdfStampRect get() = PdfStampRect(x, y, width, height)

    /** Where the stamp stands on [page]. */
    fun placeOn(page: Int): PdfStampRect = pagePlaces[page] ?: place

    /** Resolve the height on each displayed page without changing the shared placement. */
    fun placeOn(page: Int, displayedSize: PdfPageSize): PdfStampRect {
        val rect = placeOn(page)
        if (!preservesArtworkAspectRatio || !rect.fitsThePage || displayedSize.width <= 0 || displayedSize.height <= 0) return rect
        val height = PdfStampDocument.height(rect.width, displayedSize)
        if (!height.isFinite() || height <= 0) return rect
        // A round trip through page points can shift a normalized height by one ULP.
        // Keep an already fitted rectangle stable across repeated drags and reopening.
        if (kotlin.math.abs(height - rect.height) <= Math.ulp(rect.height)) return rect
        val width = if (height > 1) rect.width / height else rect.width
        return rect.copy(width = width, height = minOf(1.0, height)).moved(rect.x, rect.y)
    }

    /** The stamp of [page] put at [rect]. Every other page keeps its place. */
    fun placing(rect: PdfStampRect, page: Int): PdfStampPlacement = copy(pagePlaces = pagePlaces + (page to rect))

    /** One place for every page again: the one [page] has now. */
    fun sharingPlaceOf(page: Int): PdfStampPlacement = withPlace(placeOn(page)).copy(pagePlaces = emptyMap())

    /** The shared place put at [rect]. Pages with a place of their own keep it. */
    fun withPlace(rect: PdfStampRect): PdfStampPlacement = copy(x = rect.x, y = rect.y, width = rect.width, height = rect.height)

    /**
     * Corner order: top-left, top-right, bottom-left, bottom-right. Deltas use page fractions. Resizes the shared
     * place; [PdfStampRect.resized] does the same for a page's own.
     */
    fun resized(corner: Int, dx: Double, dy: Double): PdfStampPlacement = withPlace(place.resized(corner, dx, dy))

    /** The pages that show the stamp, [page] first. */
    fun stampedPages(pageCount: Int): List<Int> {
        val others = if (allPages) (0 until maxOf(pageCount, 0)).toList() else otherPages
        return listOf(page) + others.toSortedSet().filter { it != page }
    }

    /**
     * Chooses [pages] (zero-based). The field goes to [preferred] when it is among them, else to the first. A page
     * that is not chosen loses its own place, and a stamp on one page has one place: that page's.
     */
    fun selecting(pages: List<Int>, preferred: Int? = null): PdfStampPlacement {
        val chosen = pages.filter { it >= 0 }.toSortedSet().toList()
        val first = chosen.firstOrNull() ?: return this
        val field = preferred?.takeIf { it in chosen } ?: first
        val selected = copy(allPages = false, page = field, otherPages = chosen.filter { it != field },
            pagePlaces = pagePlaces.filterKeys { it in chosen })
        return if (chosen.size == 1) selected.sharingPlaceOf(field) else selected
    }

    /**
     * A stamp made on one document, for another one with [pageCount] pages (the same stamp on every queued file):
     * pages the other document does not have are left out, and a stamp left without a page goes to its last. The
     * result is not bound to the bytes of the document the stamp was made on. Pages keep their own places; the
     * places of pages the other document does not have go with them, and a stamp moved to the last page stands
     * where it stood on the page it was made on.
     */
    fun fitted(pageCount: Int): PdfStampPlacement {
        val free = copy(documentSHA256 = null)
        if (pageCount <= 0) return free
        if (allPages) return free.copy(page = page.coerceIn(0, pageCount - 1), pagePlaces = pagePlaces.filterKeys { it in 0 until pageCount })
        val pages = stampedPages(pageCount).filter { it in 0 until pageCount }
        if (pages.isEmpty()) return free.sharingPlaceOf(page).copy(page = pageCount - 1, otherPages = emptyList())
        return free.selecting(pages, preferred = page)
    }

    /** Ties the placement to [document]: signing another file with it fails. */
    fun boundTo(document: ByteArray): PdfStampPlacement = copy(documentSHA256 = Sha.sha256(document).toHex())

    /**
     * The stamp alone as a one-page PDF (240 × 96 points), for an editor's preview: the reason, the picture and the
     * lines exactly as a signed document shows them. Fails as signing would for a picture or a name that cannot be drawn.
     */
    fun preview(holder: String, date: ZonedDateTime = ZonedDateTime.now()): ByteArray = StampPdf.preview(this, holder, date)

    internal fun validate(document: ByteArray) {
        if (documentSHA256 != null && !documentSHA256.equals(Sha.sha256(document).toHex(), ignoreCase = true))
            throw CardError.Format("The PDF changed after stamp placement. Open the preview again")
    }

    /** An own place that does not fit its page refuses the stamp, also on a page that shows none. */
    fun validate() {
        if (page < 0 || otherPages.any { it < 0 } || !place.fitsThePage || pagePlaces.any { it.key < 0 || !it.value.fitsThePage })
            throw CardError.Format("The signature stamp must fit inside the page")
    }
}

sealed class PdfStampDecision {
    data object Cancel : PdfStampDecision()
    data class Proceed(val placement: PdfStampPlacement?) : PdfStampDecision()
}

/** Width and height of a page as a viewer shows it (crop box, rotation applied), in points. */
data class PdfPageSize(val width: Double, val height: Double)

/** What a visible stamp needs to know about a document before it is signed. */
object PdfStampDocument {
    /** The size of each page, or null when the document cannot receive a stamp (see [StampPdf.pages]). */
    fun pageSizes(data: ByteArray): List<PdfPageSize>? = try {
        val document = PdfStructure(data)
        StampPdf.pages(document, document.catalog()).map { it.displayedSize }
    } catch (error: Exception) {
        null
    } catch (error: OutOfMemoryError) {
        null
    } catch (error: StackOverflowError) {
        null
    }

    /** The stamp is drawn 240 units wide and 96 high: the height, as a fraction of the page, for [width]. */
    fun height(forWidth: Double, page: PdfPageSize): Double = forWidth * page.width / page.height * 96 / 240
}

/** Text rules of the Swift core that the Kotlin library does not have under the same name. */
internal object StampText {
    /** Space characters and the tab, not line ends: Swift's `CharacterSet.whitespaces`. */
    fun isSpace(char: Char): Boolean = char == '\t' || Character.getType(char) == Character.SPACE_SEPARATOR.toInt()

    /** [isSpace] and the line ends: Swift's `CharacterSet.whitespacesAndNewlines`. */
    fun isSpaceOrLineEnd(char: Char): Boolean = isSpace(char) || char in '\n'..'\r' || char == '\u0085' || char == '\u2028' || char == '\u2029'

    fun trimSpaces(text: String): String = text.trim(::isSpace)

    fun trimSpacesAndLineEnds(text: String): String = text.trim(::isSpaceOrLineEnd)

    /** The first [count] characters as a reader sees them: an accent or a surrogate pair is never cut in two. */
    fun prefix(text: String, count: Int): String {
        val boundaries = BreakIterator.getCharacterInstance(Locale.ROOT)
        boundaries.setText(text)
        var end = 0
        repeat(count) {
            val next = boundaries.next()
            if (next == BreakIterator.DONE) return text
            end = next
        }
        return text.substring(0, end)
    }
}

/**
 * Page geometry and the stamp's objects, read through [PdfStructure] (ported from Swift `StampPDF`): pages kept in
 * object streams, inherited boxes and indirect arrays are all supported. Encryption, rotations that are not a
 * multiple of 90 degrees and user units fail closed.
 */
internal object StampPdf {
    class Page(val number: Long, val dict: PdfDict, val box: List<Double>, val rotation: Int) {
        val displayedSize: PdfPageSize
            get() {
                val width = box[2] - box[0]
                val height = box[3] - box[1]
                return if (rotation % 180 == 0) PdfPageSize(width, height) else PdfPageSize(height, width)
            }
    }

    fun fail(): CardError = CardError.Format("This PDF cannot be stamped safely (unsupported page structure)")

    fun pages(document: PdfStructure, catalog: PdfDict): List<Page> {
        val root = catalog["/Pages"] as? PdfValue.Ref
        if (document.isEncrypted || root == null) throw fail()
        val visited = HashSet<Long>()
        val result = ArrayList<Page>()
        fun rectangle(value: PdfValue?): List<Double> {
            val items = document.resolve(value)?.arrayValue?.takeIf { it.size == 4 } ?: throw fail()
            val numbers = items.mapNotNull { document.resolve(it)?.doubleValue }
            if (numbers.size != 4 || numbers.any { !it.isFinite() }) throw fail()
            // Some writers give the corners in another order.
            val box = listOf(lower(numbers[0], numbers[2]), lower(numbers[1], numbers[3]), upper(numbers[0], numbers[2]), upper(numbers[1], numbers[3]))
            if (box[2] <= box[0] || box[3] <= box[1]) throw fail()
            return box
        }
        fun walk(number: Long, inherited: Map<String, PdfValue>, depth: Int) {
            if (depth >= 100 || !visited.add(number) || result.size >= 100_000) throw fail()
            val dict = document.obj(number).dictValue ?: throw fail()
            val properties = HashMap(inherited)
            for (key in listOf("/MediaBox", "/CropBox", "/Rotate", "/UserUnit")) dict[key]?.let { properties[key] = it }
            val type = dict["/Type"]?.nameValue
            if (type == "/Pages" || (type == null && dict["/Kids"] != null)) {
                val kids = document.resolve(dict["/Kids"])?.arrayValue ?: throw fail()
                for (kid in kids) walk((kid as? PdfValue.Ref ?: throw fail()).number, properties, depth + 1)
                return
            }
            val box = properties["/CropBox"] ?: properties["/MediaBox"]
            if (!(type == "/Page" || type == null) || box == null) throw fail()
            var numbers = rectangle(box)
            properties["/MediaBox"]?.let { media ->
                val bounds = rectangle(media)
                numbers = listOf(upper(numbers[0], bounds[0]), upper(numbers[1], bounds[1]), lower(numbers[2], bounds[2]), lower(numbers[3], bounds[3]))
            }
            // An entry that is there and is not a whole number (or a number) is refused, not read as the default.
            val rotation = document.resolve(properties["/Rotate"])?.let { it.intValue ?: -1 } ?: 0
            val unit = document.resolve(properties["/UserUnit"])?.let { it.doubleValue ?: 0.0 } ?: 1.0
            if (numbers[2] <= numbers[0] || numbers[3] <= numbers[1] || rotation % 90 != 0L || unit != 1.0) throw fail()
            result += Page(number, dict, numbers, ((rotation % 360 + 360) % 360).toInt())
        }
        walk(root.number, emptyMap(), 0)
        if (result.isEmpty()) throw fail()
        return result
    }

    /** Number of pages, or null when the document cannot be stamped. */
    fun pageCount(data: ByteArray): Int? = try {
        val document = PdfStructure(data)
        pages(document, document.catalog()).size
    } catch (error: Exception) {
        null
    } catch (error: OutOfMemoryError) {
        // A small file can unpack into more cross-reference data than a phone has memory for.
        null
    } catch (error: StackOverflowError) {
        null
    }

    fun canApply(placement: PdfStampPlacement, data: ByteArray): Boolean {
        val count = pageCount(data) ?: return false
        return placement.stampedPages(count).all { it in 0 until count }
    }

    /**
     * A placement kept for a batch of documents, for another document of it; null when the person must be asked
     * again. A stamp on all pages fits any document: the copy keeps the field on its page when the document has that
     * page, else moves it to the last one, and leaves out the places of pages the document does not have. A stamp on
     * chosen pages is reused only for a document that has them all. The placement given is not changed, so a longer
     * document after a shorter one has every place again.
     */
    fun reusable(placement: PdfStampPlacement, data: ByteArray): PdfStampPlacement? {
        if (placement.isHandwritten) return null
        val count = pageCount(data) ?: return null
        val candidate = if (placement.allPages && placement.page >= 0 && count > 0) placement.fitted(count) else placement
        return candidate.takeIf { it.stampedPages(count).all { page -> page in 0 until count } }
    }

    fun resource(file: String): ByteArray = StampPdf::class.java.getResourceAsStream("/md/moldsign/core/pdfstamp/$file")?.use { it.readBytes() }
        ?: throw CardError.Format("The signature font is missing")

    /** Five decimals, rounded as C's `%.5f` rounds (the Swift core prints with it): from the exact binary value, ties to even. */
    fun num(n: Double): String {
        if (!n.isFinite()) return String.format(Locale.ROOT, "%.5f", n)
        val text = java.math.BigDecimal(n).setScale(5, java.math.RoundingMode.HALF_EVEN).toPlainString()
        // C keeps the sign of a negative value that rounds to zero.
        return if ((n < 0 || (n == 0.0 && 1 / n < 0)) && !text.startsWith("-")) "-$text" else text
    }

    fun stream(data: ByteArray, extra: String = "", filter: String = "/ASCIIHexDecode"): String {
        val hex = data.toHex() + ">"
        return "<< /Length ${hex.length} /Filter $filter $extra >>\nstream\n$hex\nendstream"
    }

    /** The stamp is drawn in a box of 240 x 96 units. With an emblem the text keeps to the left of it. */
    private const val EMBLEM_X = 174.0
    private const val EMBLEM_Y = 12.0
    private const val EMBLEM_WIDTH = 64.0
    private const val EMBLEM_HEIGHT = 82.0

    /** The field object and the further objects, in the order they are written. */
    class Appearance(val field: String, val chunks: List<Pair<Long, String>>)

    /** The stamp's drawing (240 × 96): its content stream, the resources it names, and the objects behind them (font, emblem). */
    class Artwork(val content: String, val resources: String, val chunks: List<Pair<Long, String>>)

    /** [allocate] hands out object numbers: the signer's update, or the preview's own count. */
    fun artwork(placement: PdfStampPlacement, reason: String, holder: String, date: ZonedDateTime, allocate: () -> Long): Artwork {
        if (placement.isHandwritten) {
            val image = placement.emblem as? PdfStampEmblem.Raster ?: throw CardError.Format("Invalid CEI image")
            val number = allocate()
            val scale = minOf(240.0 / image.width, 96.0 / image.height)
            val w = scale * image.width
            val h = scale * image.height
            val drawing = "q ${num(w)} 0 0 ${num(h)} ${num((240 - w) / 2)} ${num((96 - h) / 2)} cm /E Do Q"
            return Artwork(drawing, "/XObject << /E $number 0 R >>", image.objects(number, allocate))
        }
        val emblem = SvgEmblem.form(placement.emblem)
        val raster = placement.emblem as? PdfStampEmblem.Raster
        val plain = emblem == null && raster == null
        val metrics = HashMap<Int, Pair<Int, Int>>()
        for (row in resource("metrics.txt").toString(Charsets.UTF_8).split('\n')) {
            val values = row.split(' ').mapNotNull { it.toIntOrNull() }
            if (values.size == 3) metrics[values[0]] = values[1] to values[2]
        }
        val romanian = placement.romanian
        val lines = placement.language.lines(holder, date, reason, placement.showsAppName, romanian)
        // Widths in thousandths of a unit at size 1: the room each line has.
        val roomLine = if (plain) 228000.0 else 168000.0
        val roomBoxed = if (plain) 164000.0 else 158000.0
        val roomBox = if (plain) 174.0 else 168.0
        val used = sortedMapOf<Int, Pair<Int, Int>>()
        // A Romanian card's stamp has a navy rule at its left edge in place of the boxed Moldovan motto.
        val content = StringBuilder(if (romanian) "q 0.08 0.21 0.44 rg 0 0 3 96 re f 0 g\n" else "q 0.65 G 0.5 w 0.5 10 ${num(roomBox)} 21 re S 0 g\n")
        lines.forEachIndexed { index, line ->
            var width = 0
            val hex = StringBuilder()
            line.codePoints().forEach { scalar ->
                val (gid, advance) = metrics[scalar] ?: throw CardError.Format("The signature font cannot display a character in the signer name")
                used[gid] = scalar to advance
                width += advance
                hex.append(String.format(Locale.ROOT, "%04X", gid))
            }
            val size = minOf(if (index == 5) 7.0 else 13.0, (if (index == 4) roomBoxed else roomLine) / maxOf(width, 1))
            val x = if (romanian) 9 else if (index == 4) 5 else 0
            val y = if (romanian) listOf(75, 54, 33, 12)[index] else listOf(82, 67, 52, 37, 16, 2)[index]
            content.append("BT /F ${num(size)} Tf 1 0 0 1 $x $y Tm <$hex> Tj ET\n")
        }
        val base = allocate()
        repeat(4) { allocate() }
        var resources = "/Font << /F $base 0 R >>"
        val emblemChunks = ArrayList<Pair<Long, String>>()
        if (!plain) {
            val picture = allocate()
            val width = emblem?.width ?: requireNotNull(raster).width.toDouble()
            val height = emblem?.height ?: requireNotNull(raster).height.toDouble()
            val scale = minOf(EMBLEM_WIDTH / width, EMBLEM_HEIGHT / height)
            val x = EMBLEM_X + (EMBLEM_WIDTH - width * scale) / 2
            val y = EMBLEM_Y + (EMBLEM_HEIGHT - height * scale) / 2
            // Image XObjects occupy the unit square. Form XObjects retain their own coordinates.
            val sx = if (raster != null) width * scale else scale
            val sy = if (raster != null) height * scale else scale
            content.append("q ${num(sx)} 0 0 ${num(sy)} ${num(x)} ${num(y)} cm /E Do Q\n")
            resources += " /XObject << /E $picture 0 R >>"
            if (emblem != null) {
                emblemChunks += picture to "<< /Type /XObject /Subtype /Form /BBox [0 0 ${num(emblem.width)} ${num(emblem.height)}] /Length ${emblem.content.length} >>\nstream\n${emblem.content}\nendstream"
            } else {
                emblemChunks += requireNotNull(raster).objects(picture, allocate)
            }
        }
        content.append("Q")
        val mappings = used.entries.map { (gid, value) -> "<${String.format(Locale.ROOT, "%04X", gid)}> <${String(Character.toChars(value.first)).toByteArray(Charsets.UTF_16BE).toHex()}>" }
        val sections = mappings.chunked(100).joinToString("") { "${it.size} beginbfchar\n" + it.joinToString("\n") + "\nendbfchar\n" }
        val cmap = "/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def /CMapName /StampUnicode def /CMapType 2 def 1 begincodespacerange <0000> <FFFF> endcodespacerange\n" + sections + "endcmap CMapName currentdict /CMap defineresource pop end end"
        val font = resource("LiberationSerif-Regular.ttf")
        val widths = used.entries.joinToString(" ") { "${it.key} [${it.value.second}]" }
        // Descendant and descriptor are direct dictionaries; only binary font/cmap streams need references.
        val descriptor = "<< /Type /FontDescriptor /FontName /LiberationSerif-Regular /Flags 34 /FontBBox [-1000 -1000 2000 2000] /ItalicAngle 0 /Ascent 891 /Descent -216 /CapHeight 655 /StemV 80 /FontFile2 ${base + 1} 0 R >>"
        val descendant = "<< /Type /Font /Subtype /CIDFontType2 /BaseFont /LiberationSerif-Regular /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /CIDToGIDMap /Identity /W [$widths] /FontDescriptor ${base + 4} 0 R >>"
        val chunks = ArrayList<Pair<Long, String>>()
        chunks += base to "<< /Type /Font /Subtype /Type0 /BaseFont /LiberationSerif-Regular /Encoding /Identity-H /DescendantFonts [${base + 3} 0 R] /ToUnicode ${base + 2} 0 R >>"
        chunks += base + 1 to stream(font, "/Length1 ${font.size}")
        chunks += base + 2 to stream(cmap.toByteArray(Charsets.UTF_8))
        chunks += base + 3 to descendant
        chunks += base + 4 to descriptor
        chunks += emblemChunks
        return Artwork(content.toString(), resources, chunks)
    }

    /**
     * The stamp alone as a one-page PDF of 240 × 96 points, drawn by the code that draws it in a signed document:
     * what an editor shows while the person chooses the reason, the picture and the lines.
     */
    fun preview(placement: PdfStampPlacement, holder: String, date: ZonedDateTime = ZonedDateTime.now()): ByteArray {
        var next = 5L
        val chosen = placement.reason ?: PdfSignatureReason.Standard
        val reason = (if (placement.romanian) chosen.forRomania(placement.language) else chosen).text(placement.language)
        val art = artwork(placement, reason, holder, date) { next++ }
        val objects = (listOf(
            1L to "<< /Type /Catalog /Pages 2 0 R >>",
            2L to "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            3L to "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 240 96] /Resources << ${art.resources} >> /Contents 4 0 R >>",
            4L to stream(art.content.toByteArray(Charsets.UTF_8)),
        ) + art.chunks).sortedBy { it.first }
        val out = java.io.ByteArrayOutputStream()
        fun text(value: String) = out.write(value.toByteArray(Charsets.UTF_8))
        text("%PDF-1.7\n")
        val offsets = ArrayList<Int>()
        for ((number, body) in objects) {
            offsets += out.size()
            text("$number 0 obj\n$body\nendobj\n")
        }
        val table = out.size()
        text("xref\n0 ${objects.size + 1}\n0000000000 65535 f \n")
        for (offset in offsets) text(offset.toString().padStart(10, '0') + " 00000 n \n")
        text("trailer\n<< /Size ${objects.size + 1} /Root 1 0 R >>\nstartxref\n$table\n%%EOF\n")
        return out.toByteArray()
    }

    /**
     * One signature widget on the placement's page. The other chosen pages carry stamp annotations with GoTo links
     * to it. Object numbers come from [update] in the same order as in the Swift core, so both write the same stamp.
     */
    fun appearance(document: PdfStructure, catalog: PdfDict, update: PdfIncrement, field: Long, signature: Long, name: String,
                   placement: PdfStampPlacement, reason: String, holder: String, date: ZonedDateTime): Appearance {
        placement.validate()
        if (catalog["/Perms"] != null) throw CardError.Format("A certified PDF cannot receive additional stamps")
        val pages = pages(document, catalog)
        val chosen = placement.stampedPages(pages.size)
        if (chosen.any { it !in pages.indices }) throw fail()
        val primary = pages[placement.page]

        val art = artwork(placement, reason, holder, date) { update.allocate() }
        val content = art.content
        val resources = art.resources
        val chunks = ArrayList(art.chunks)
        val kids = ArrayList<Long>()
        var destination = ""
        for (index in chosen) {
            val page = pages[index]
            val place = placement.placeOn(index, page.displayedSize)
            val widget = update.allocate()
            val ap = update.allocate()
            val isPrimary = page.number == primary.number
            if (isPrimary) kids += widget
            val b = page.box
            val w = b[2] - b[0]
            val h = b[3] - b[1]
            fun point(u: Double, v: Double): Pair<Double, Double> = when (page.rotation) {
                90 -> b[0] + v * w to b[1] + u * h
                180 -> b[0] + (1 - u) * w to b[1] + v * h
                270 -> b[0] + (1 - v) * w to b[1] + (1 - u) * h
                else -> b[0] + u * w to b[1] + (1 - v) * h
            }
            val a = point(place.x, place.y)
            val z = point(place.x + place.width, place.y + place.height)
            val rect = listOf(lower(a.first, z.first), lower(a.second, z.second), upper(a.first, z.first), upper(a.second, z.second)).joinToString(" ", transform = ::num)
            val matrix = when (page.rotation) { 90 -> "0 1 -1 0 96 0"; 180 -> "-1 0 0 -1 240 96"; 270 -> "0 -1 1 0 0 240"; else -> "1 0 0 1 0 0" }
            val pageRef = "${page.number} ${document.generation(page.number)} R"
            val added = arrayListOf(widget)
            if (isPrimary) {
                destination = "[$pageRef /FitR $rect]"
                chunks += widget to "<< /Type /Annot /Subtype /Widget /Parent $field 0 R /P $pageRef /Rect [$rect] /F 4 /AP << /N $ap 0 R >> >>"
            } else {
                chunks += widget to "<< /Type /Annot /Subtype /Stamp /P $pageRef /Rect [$rect] /F 4 /AP << /N $ap 0 R >> >>"
                val link = update.allocate()
                added += link
                chunks += link to "<< /Type /Annot /Subtype /Link /P $pageRef /Rect [$rect] /Border [0 0 0] /Dest $destination >>"
            }
            chunks += ap to stream(content.toByteArray(Charsets.UTF_8), "/Type /XObject /Subtype /Form /BBox [0 0 240 96] /Matrix [$matrix] /Resources << $resources >>")
            val annotations = when (val existing = document.resolve(page.dict["/Annots"])) {
                is PdfValue.Arr -> existing.items
                null, PdfValue.Null -> emptyList()
                else -> throw fail()
            }
            chunks += page.number to page.dict.with("/Annots", PdfValue.Arr(annotations + added.map { PdfValue.Ref(it, 0) })).serialized
        }
        return Appearance("<< /FT /Sig /T ($name) /V $signature 0 R /Kids [" + kids.joinToString(" ") { "$it 0 R" } + "] >>", chunks)
    }
}

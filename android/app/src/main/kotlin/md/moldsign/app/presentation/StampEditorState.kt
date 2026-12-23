package md.moldsign.app.presentation

import md.moldsign.core.PdfPageSize
import md.moldsign.core.PdfStampLanguage
import md.moldsign.core.PdfStampPages
import md.moldsign.core.PdfStampPlacement
import md.moldsign.core.PdfStampRect

/**
 * What the stamp editor holds between its controls and "Apply" (Apple `PDFStampEditor`): the placement being
 * edited, whether a stamp is wanted at all, the pages typed for "Chosen pages", and whether every page shows the
 * stamp at the same place. No Android types.
 */
data class StampEditorState(
    val placement: PdfStampPlacement,
    val enabled: Boolean = true,
    /** "Chosen pages": a list like 1, 3, 5-7 instead of one page or all of them. */
    val chosen: Boolean = false,
    val pagesText: String = "",
    /** Zero until the document is read. */
    val pageCount: Int = 0,
    /**
     * "Same place on every page". Off: moving the stamp on a page leaves the other pages where they are
     * (`PdfStampPlacement.pagePlaces`). A placement that has such places opens with it off.
     */
    val samePlace: Boolean = placement.pagePlaces.isEmpty(),
) {
    enum class Mode { Off, OnePage, AllPages, ChosenPages }

    val mode: Mode
        get() = when {
            !enabled -> Mode.Off
            placement.allPages -> Mode.AllPages
            chosen -> Mode.ChosenPages
            else -> Mode.OnePage
        }

    /** Zero-based; null while the text is not a list of this document's pages. */
    val chosenPages: List<Int>? get() = PdfStampPages.parse(pagesText, pageCount)

    val listsPages: Boolean get() = enabled && chosen && !placement.allPages

    /** The typed list is wrong for this document. Not before the document is read: its page count is not known. */
    val pagesInvalid: Boolean get() = listsPages && pageCount > 0 && chosenPages == null

    fun shows(page: Int): Boolean = enabled && when {
        placement.allPages -> true
        chosen -> chosenPages?.contains(page) == true
        else -> page == placement.page
    }

    val canApply: Boolean get() = !enabled || (pageCount > 0 && (!listsPages || chosenPages != null))

    /** The stamp is on more than one page: only then is there a choice between one place and a place for each. */
    val onSeveralPages: Boolean
        get() = enabled && when {
            placement.allPages -> pageCount > 1
            chosen -> (chosenPages?.size ?: 0) > 1
            else -> false
        }

    /** Where the stamp stands on [page]: the place of its own when it has one, else the place every page shares. */
    fun place(page: Int, displayedSize: PdfPageSize? = null): PdfStampRect =
        if (displayedSize == null) placement.placeOn(page) else placement.placeOn(page, displayedSize)

    fun select(mode: Mode): StampEditorState {
        if (mode == Mode.Off) return copy(enabled = false)
        val next = copy(enabled = true, chosen = mode == Mode.ChosenPages, placement = placement.copy(allPages = mode == Mode.AllPages))
        // One page: the stamp follows the page on screen, with the one place it has there.
        if (mode == Mode.OnePage) return next.copy(placement = next.placement.sharingPlaceOf(placement.page), samePlace = true)
        // A list that cannot be used starts again from the page on screen.
        return if (next.chosen && next.chosenPages == null) next.copy(pagesText = "${placement.page + 1}") else next
    }

    /**
     * The switch "Same place on every page". On: every page takes the place of the page on screen, or of the
     * first listed page when the one on screen shows no stamp. Off: nothing moves; each page can be moved from
     * where it stands.
     */
    fun withSamePlace(on: Boolean): StampEditorState = when {
        on == samePlace -> this
        !on -> copy(samePlace = false)
        else -> {
            val shown = if (shows(placement.page)) placement.page else chosenPages?.firstOrNull() ?: placement.page
            copy(samePlace = true, placement = placement.sharingPlaceOf(shown))
        }
    }

    /** The page on screen. */
    fun viewing(page: Int): StampEditorState = if (page == placement.page) this else copy(placement = placement.copy(page = page))

    /** The page being worked on. With a list of pages, touching a page that is not in it adds it. */
    fun focus(page: Int): StampEditorState {
        val next = viewing(page)
        val pages = chosenPages
        return if (listsPages && pages != null && page !in pages) next.copy(pagesText = PdfStampPages.text(pages + page)) else next
    }

    fun edit(change: PdfStampPlacement.() -> PdfStampPlacement): StampEditorState = copy(placement = placement.change())

    /**
     * The stamp moved or resized on [page], which becomes the page being worked on: [change] starts from the place
     * the stamp has on that page. With the same place on every page the result is every page's; else it is this
     * page's own and the other pages stay where they are.
     */
    fun editPlace(page: Int, displayedSize: PdfPageSize? = null, change: PdfStampRect.() -> PdfStampRect): StampEditorState {
        val next = focus(page)
        val rect = next.place(page, displayedSize).change()
        return next.copy(placement = if (next.samePlace) next.placement.withPlace(rect) else next.placement.placing(rect, page))
    }

    /**
     * The document is read: [pageCount] pages, bytes with the digest [documentSHA256]. A stamp bound to these bytes
     * was made on this document and stays as it is. Any other was made elsewhere ("the same stamp for all", or a
     * file that changed since): it is shown on the pages this document has, as signing would place it, and bound
     * to this document. A list that named pages 5–7 of a longer file opened as a wrong list with nothing to apply.
     */
    fun loaded(pageCount: Int, documentSHA256: String): StampEditorState {
        if (pageCount <= 0 || placement.documentSHA256 == documentSHA256) {
            return copy(pageCount = pageCount, placement = placement.copy(documentSHA256 = documentSHA256))
        }
        val fitted = placement.fitted(pageCount)
        val lists = chosen && !fitted.allPages && fitted.otherPages.isNotEmpty()
        // The pages this document has keep their own places; a stamp left on one page has one place.
        return copy(pageCount = pageCount, placement = fitted.copy(documentSHA256 = documentSHA256), chosen = lists,
            pagesText = if (lists) PdfStampPages.text(fitted.stampedPages(pageCount)) else "",
            samePlace = fitted.pagePlaces.isEmpty())
    }

    /**
     * What "Apply" hands over: null without a stamp. With a list, the signature field goes to the page on screen
     * when it is in the list, else to the first listed page. Pages keep the places of their own: the listed pages
     * with a list, the pages of the document with all pages. A stamp on one page has one place, that page's.
     */
    fun result(): PdfStampPlacement? {
        if (!enabled) return null
        val stamp = placement.copy(otherPages = emptyList())
        val pages = chosenPages
        return when {
            listsPages && pages != null -> stamp.selecting(pages, preferred = placement.page)
            stamp.allPages -> if (pageCount > 0) stamp.copy(pagePlaces = stamp.pagePlaces.filterKeys { it in 0 until pageCount }) else stamp
            else -> stamp.sharingPlaceOf(stamp.page)
        }
    }

    companion object {
        /** An existing stamp is edited as it is; a new one starts from [fresh] (the remembered look). */
        fun start(initial: PdfStampPlacement?, language: PdfStampLanguage, fresh: () -> PdfStampPlacement): StampEditorState {
            val opened = (initial ?: fresh()).copy(language = language, preservesArtworkAspectRatio = true)
            val lists = initial != null && !initial.allPages && initial.otherPages.isNotEmpty()
            // A stamp on one page has one place.
            val placement = if (opened.allPages || lists) opened else opened.sharingPlaceOf(opened.page)
            return StampEditorState(placement, chosen = lists,
                pagesText = if (lists) PdfStampPages.text(placement.stampedPages(0)) else "")
        }
    }
}

/**
 * A custom reason as it is typed: one line of at most 80 characters as a reader counts them, so that an accent
 * or a pair of code units is never cut in two. The signing core applies the same limit to what it writes.
 */
fun limitedReason(typed: String): String {
    val line = typed.replace('\n', ' ').replace('\r', ' ')
    val boundaries = java.text.BreakIterator.getCharacterInstance(java.util.Locale.ROOT)
    boundaries.setText(line)
    var end = 0
    repeat(md.moldsign.core.PdfSignatureReason.MAXIMUM_LENGTH) {
        val next = boundaries.next()
        if (next == java.text.BreakIterator.DONE) return line
        end = next
    }
    return line.substring(0, end)
}

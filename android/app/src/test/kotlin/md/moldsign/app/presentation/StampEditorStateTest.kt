package md.moldsign.app.presentation

import md.moldsign.core.PdfPageSize
import md.moldsign.core.PdfSignatureReason
import md.moldsign.core.PdfStampEmblem
import md.moldsign.core.PdfStampLanguage
import md.moldsign.core.PdfStampPlacement
import md.moldsign.core.PdfStampRect
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** The stamp editor's choices without a screen: one page, all pages, a typed list, and what "Apply" hands over. */
class StampEditorStateTest {
    private fun editor(pages: Int = 9, placement: PdfStampPlacement = PdfStampPlacement()) =
        StampEditorState(placement, pageCount = pages)

    @Test fun aNewStampStartsFromTheRememberedLook() {
        val remembered = PdfStampPlacement(reason = PdfSignatureReason.Approved, emblem = PdfStampEmblem.None, showsAppName = false)
        val state = StampEditorState.start(null, PdfStampLanguage.RU) { remembered }
        assertEquals(remembered.copy(language = PdfStampLanguage.RU, preservesArtworkAspectRatio = true), state.placement)
        assertEquals(StampEditorState.Mode.OnePage, state.mode)
        assertEquals("", state.pagesText)
    }

    @Test fun anExistingStampOpensAsItIs() {
        val existing = PdfStampPlacement(page = 4, otherPages = listOf(0, 2, 5, 6), reason = PdfSignatureReason.Custom("Verificat"))
        val state = StampEditorState.start(existing, PdfStampLanguage.RO) { error("an existing stamp is not replaced") }
        assertEquals(StampEditorState.Mode.ChosenPages, state.mode)
        assertEquals("1, 3, 5-7", state.pagesText)
        assertEquals(PdfSignatureReason.Custom("Verificat"), state.placement.reason)
        assertEquals(StampEditorState.Mode.AllPages,
            StampEditorState.start(PdfStampPlacement(allPages = true), PdfStampLanguage.RO) { error("unused") }.mode)
    }

    @Test fun theFourChoices() {
        var state = editor().viewing(2)
        assertEquals(StampEditorState.Mode.OnePage, state.mode)
        assertTrue(state.shows(2))
        assertFalse(state.shows(3))

        state = state.select(StampEditorState.Mode.AllPages)
        assertTrue(state.placement.allPages)
        assertTrue(state.shows(8))
        assertFalse(state.listsPages)

        state = state.select(StampEditorState.Mode.ChosenPages)
        assertFalse(state.placement.allPages)
        assertTrue(state.listsPages)
        assertEquals("the list starts with the page on screen", "3", state.pagesText)
        assertEquals(listOf(2), state.chosenPages)

        state = state.select(StampEditorState.Mode.Off)
        assertEquals(StampEditorState.Mode.Off, state.mode)
        assertFalse(state.shows(2))
        assertTrue("no stamp can always be applied", state.canApply)
        assertNull(state.result())

        state = state.select(StampEditorState.Mode.ChosenPages)
        assertEquals("a usable list is kept", "3", state.pagesText)
    }

    @Test fun pagesTextAndSelection() {
        val state = editor().select(StampEditorState.Mode.ChosenPages).copy(pagesText = " 1, 3 ,5-7 ")
        assertEquals(listOf(0, 2, 4, 5, 6), state.chosenPages)
        assertFalse(state.pagesInvalid)
        assertTrue(state.canApply)
        assertTrue(state.shows(4))
        assertFalse(state.shows(1))
        for (wrong in listOf("", "0", "10", "3-1", "a", "1,,x", "1-2-3", "-2")) {
            val refused = state.copy(pagesText = wrong)
            assertNull("\"$wrong\"", refused.chosenPages)
            assertTrue("\"$wrong\" is marked", refused.pagesInvalid)
            assertFalse("\"$wrong\" blocks Apply", refused.canApply)
            assertFalse(refused.shows(0))
        }
        // The list is wrong only in "Chosen pages".
        val allPages = state.copy(pagesText = "99").select(StampEditorState.Mode.AllPages)
        assertFalse(allPages.pagesInvalid)
        assertTrue(allPages.canApply)
    }

    @Test fun nothingIsAppliedBeforeTheDocumentIsRead() {
        val state = editor(pages = 0).select(StampEditorState.Mode.ChosenPages)
        assertFalse("the page count is not known yet: no complaint", state.pagesInvalid)
        assertFalse(state.canApply)
        assertFalse(editor(pages = 0).canApply)
    }

    /** "The same stamp for all": pages 5–7 chosen on a long document, opened on one of two pages. */
    @Test fun aStampMadeOnAnotherDocumentOpensOnThePagesThisOneHas() {
        val copied = PdfStampPlacement(page = 4, otherPages = listOf(5, 6))
        var state = StampEditorState.start(copied, PdfStampLanguage.RO) { error("unused") }
        assertEquals("5-7", state.pagesText)
        state = state.loaded(pageCount = 2, documentSHA256 = "aa")
        assertEquals(StampEditorState.Mode.OnePage, state.mode)
        assertEquals(1, state.placement.page)
        assertEquals(emptyList<Int>(), state.placement.otherPages)
        assertFalse("no wrong list is shown", state.pagesInvalid)
        assertTrue("and there is something to apply", state.canApply)
        assertEquals(listOf(1), state.result()!!.stampedPages(2))
        assertEquals("aa", state.result()!!.documentSHA256)

        // Some of the pages exist here: those stay, as a list.
        val mixed = PdfStampPlacement(page = 5, otherPages = listOf(0, 1))
        state = StampEditorState.start(mixed, PdfStampLanguage.RO) { error("unused") }.loaded(2, "aa")
        assertEquals(StampEditorState.Mode.ChosenPages, state.mode)
        assertEquals("1-2", state.pagesText)
        assertFalse(state.pagesInvalid)
        assertEquals(listOf(0, 1), state.result()!!.stampedPages(2))

        // All pages stays all pages, with the field on a page that exists.
        state = StampEditorState.start(PdfStampPlacement(page = 9, allPages = true), PdfStampLanguage.RO) { error("unused") }.loaded(2, "aa")
        assertEquals(StampEditorState.Mode.AllPages, state.mode)
        assertEquals(1, state.placement.page)
    }

    @Test fun aStampMadeOnThisDocumentOpensAsItIs() {
        val own = PdfStampPlacement(page = 4, otherPages = listOf(5, 6)).copy(documentSHA256 = "aa")
        val state = StampEditorState.start(own, PdfStampLanguage.RO) { error("unused") }.loaded(9, "aa")
        assertEquals(own.copy(language = PdfStampLanguage.RO, preservesArtworkAspectRatio = true), state.placement)
        assertEquals("5-7", state.pagesText)
        assertEquals(9, state.pageCount)
        // A new stamp: nothing to fit, bound to the document that was read.
        val fresh = StampEditorState.start(null, PdfStampLanguage.RO) { PdfStampPlacement() }.loaded(3, "bb")
        assertEquals(0, fresh.placement.page)
        assertEquals("bb", fresh.placement.documentSHA256)
        assertEquals(StampEditorState.Mode.OnePage, fresh.mode)
    }

    @Test fun touchingAPageAddsItToTheList() {
        var state = editor().select(StampEditorState.Mode.ChosenPages).copy(pagesText = "1, 3")
        state = state.focus(3)
        assertEquals("1, 3-4", state.pagesText)
        assertEquals(3, state.placement.page)
        state = state.focus(0)
        assertEquals("a listed page stays once", "1, 3-4", state.pagesText)
        // An unusable list is left for the person to correct.
        assertEquals("x", state.copy(pagesText = "x").focus(5).pagesText)
        // One page: the stamp follows the page, no list appears.
        assertEquals("", editor().focus(4).pagesText)
        assertEquals(4, editor().focus(4).placement.page)
    }

    @Test fun whatApplyHandsOver() {
        val one = editor(placement = PdfStampPlacement(otherPages = listOf(5))).viewing(3).result()!!
        assertEquals(3, one.page)
        assertEquals("one page leaves no other pages", emptyList<Int>(), one.otherPages)
        assertFalse(one.allPages)

        val all = editor().select(StampEditorState.Mode.AllPages).result()!!
        assertTrue(all.allPages)
        assertEquals(emptyList<Int>(), all.otherPages)

        val chosen = editor().select(StampEditorState.Mode.ChosenPages).copy(pagesText = "2, 5-6")
        val onListedPage = chosen.viewing(4).result()!!
        assertEquals("the field goes to the page on screen when it is listed", 4, onListedPage.page)
        assertEquals(listOf(1, 5), onListedPage.otherPages)
        assertEquals(listOf(4, 1, 5), onListedPage.stampedPages(9))
        val elsewhere = chosen.viewing(8).result()!!
        assertEquals("else to the first listed page", 1, elsewhere.page)
        assertEquals(listOf(4, 5), elsewhere.otherPages)

        val look = editor().edit { copy(reason = PdfSignatureReason.Endorsed, emblem = PdfStampEmblem.None, showsAppName = false) }.result()!!
        assertEquals(PdfSignatureReason.Endorsed, look.reason)
        assertEquals(PdfStampEmblem.None, look.emblem)
        assertFalse(look.showsAppName)
    }

    private val topLeft = PdfStampRect(0.05, 0.05, 0.3, 0.1)
    private val bottomRight = PdfStampRect(0.65, 0.85, 0.3, 0.1)
    private val middle = PdfStampPlacement(x = 0.25, y = 0.5, width = 0.3, height = 0.1)
    private val noPlaces = emptyMap<Int, PdfStampRect>()

    private fun opened(stamp: PdfStampPlacement?, pages: Int, document: String = "aa") =
        StampEditorState.start(stamp, PdfStampLanguage.RO) { middle }.loaded(pages, document)

    @Test fun mixedPagesMoveAndResizeFromTheDisplayedRectangle() {
        val portrait = PdfPageSize(600.0, 800.0)
        val landscape = PdfPageSize(800.0, 600.0)
        var state = opened(null, pages = 2).select(StampEditorState.Mode.AllPages).withSamePlace(false)
        val first = state.place(0, portrait)
        assertEquals(.09, first.height, 1e-9)
        assertEquals(.16, state.place(1, landscape).height, 1e-9)
        state = state.editPlace(1, landscape) { moved(.2, .95) }
        assertEquals(.84, state.place(1, landscape).y, 1e-9)
        state = state.editPlace(1, landscape) { resized(0, -.1, 0.0) }
        val saved = requireNotNull(state.result())
        assertTrue(saved.preservesArtworkAspectRatio)
        assertEquals(first, saved.placeOn(0, portrait))
        val resized = saved.placeOn(1, landscape)
        assertEquals(.4, resized.width, 1e-9)
        assertEquals(128.0, resized.height * 600, 1e-9)
        assertEquals(1.0, resized.y + resized.height, 1e-9)
    }

    /** "Same place on every page" is asked only while there is more than one page to place. */
    @Test fun theSwitchIsThereWhileTheStampIsOnSeveralPages() {
        assertFalse("one page", editor().onSeveralPages)
        assertTrue(editor().samePlace)
        assertTrue(editor().select(StampEditorState.Mode.AllPages).onSeveralPages)
        assertFalse("a document of one page", editor(pages = 1).select(StampEditorState.Mode.AllPages).onSeveralPages)
        assertFalse("not before the document is read", editor(pages = 0).select(StampEditorState.Mode.AllPages).onSeveralPages)
        val chosen = editor().select(StampEditorState.Mode.ChosenPages)
        assertFalse("a list of one page", chosen.onSeveralPages)
        assertTrue(chosen.copy(pagesText = "1, 3").onSeveralPages)
        assertFalse("a list that cannot be used", chosen.copy(pagesText = "1, 30").onSeveralPages)
        assertFalse(chosen.copy(pagesText = "1, 3").select(StampEditorState.Mode.Off).onSeveralPages)
        assertTrue("on at first", chosen.copy(pagesText = "1, 3").samePlace)
    }

    /** Pages 1 and 3 of three: top left on the first, bottom right on the third, nothing on the second. */
    @Test fun withPlacesOfTheirOwnMovingOnePageLeavesTheOther() {
        var state = opened(null, pages = 3).select(StampEditorState.Mode.ChosenPages).copy(pagesText = "1, 3")
        val between = PdfStampRect(0.3, 0.4, 0.3, 0.1)
        // The same place: a move on page 1 is page 3's too.
        state = state.editPlace(0) { moved(0.3, 0.4) }
        assertEquals(between, state.place(0))
        assertEquals(between, state.place(2))
        assertEquals(noPlaces, state.placement.pagePlaces)

        // Places of their own: nothing moves when the switch is turned off.
        state = state.withSamePlace(false)
        assertFalse(state.samePlace)
        assertSame(state, state.withSamePlace(false))
        assertEquals(between, state.place(0))
        assertEquals(between, state.place(2))
        assertEquals("a page that was never moved has no place of its own", noPlaces, state.result()!!.pagePlaces)

        // Page 1 to the top left: page 3 stays.
        state = state.viewing(0).editPlace(0) { moved(0.05, 0.05) }
        assertEquals(topLeft, state.place(0))
        assertEquals(between, state.place(2))
        // To page 3, past page 2, and to its bottom right: page 1 stays.
        state = state.viewing(1)
        assertFalse("page 2 shows no stamp", state.shows(1))
        state = state.viewing(2).editPlace(2) { moved(0.65, 0.85) }
        assertEquals(bottomRight, state.place(2))
        assertEquals(topLeft, state.place(0))
        // Back on page 1 and on page 3 again: each where it was put.
        state = state.viewing(0)
        assertEquals(topLeft, state.place(0))
        state = state.viewing(2)
        assertEquals(bottomRight, state.place(2))
        assertEquals("1, 3", state.pagesText)
        assertEquals("the shared place is the one a page that was not moved shows", between, state.placement.place)

        // A corner is dragged from where this page's stamp stands, and only this page's stamp changes size.
        val larger = state.editPlace(2) { resized(0, -0.1, 0.0) }
        assertEquals(bottomRight.resized(0, -0.1, 0.0), larger.place(2))
        assertEquals(topLeft, larger.place(0))
        // A move too goes on from this page's place.
        assertEquals(PdfStampRect(0.0, 0.85, 0.3, 0.1), state.editPlace(2) { moved(x - 1, y) }.place(2))

        // What Apply hands over: both places, the field on the page on screen.
        val result = state.result()!!
        assertEquals(2, result.page)
        assertEquals(listOf(2, 0), result.stampedPages(3))
        assertEquals(mapOf(0 to topLeft, 2 to bottomRight), result.pagePlaces)
        assertEquals(topLeft, result.placeOn(0))
        assertEquals(bottomRight, result.placeOn(2))
        assertEquals("aa", result.documentSHA256)
        val fromFirst = state.viewing(0).result()!!
        assertEquals(0, fromFirst.page)
        assertEquals("the places belong to the pages, wherever the field is", result.pagePlaces, fromFirst.pagePlaces)
        result.validate()

        // Opened again it is as it was left: the switch off, each page at its place.
        val again = opened(result, pages = 3)
        assertFalse(again.samePlace)
        assertTrue(again.onSeveralPages)
        assertEquals(StampEditorState.Mode.ChosenPages, again.mode)
        assertEquals("1, 3", again.pagesText)
        assertEquals(topLeft, again.place(0))
        assertEquals(bottomRight, again.place(2))
        assertEquals(result, again.result())

        // On again: every page takes the place of the page on screen.
        val together = again.viewing(2).withSamePlace(true)
        assertTrue(together.samePlace)
        assertEquals(bottomRight, together.place(0))
        assertEquals(bottomRight, together.place(2))
        assertEquals(noPlaces, together.placement.pagePlaces)
        assertEquals(noPlaces, together.result()!!.pagePlaces)
        assertEquals(bottomRight, together.result()!!.place)
        assertEquals(listOf(2, 0), together.result()!!.stampedPages(3))
        assertEquals(topLeft, again.viewing(0).withSamePlace(true).place(2))
        // The page on screen shows no stamp: the first listed page's place.
        assertEquals(topLeft, again.viewing(1).withSamePlace(true).place(2))
        // And a move is every page's again.
        assertEquals(topLeft, together.editPlace(0) { moved(0.05, 0.05) }.place(2))
    }

    @Test fun aPageAddedByTouchingItGetsAPlaceOfItsOwn() {
        var state = opened(null, pages = 5).select(StampEditorState.Mode.ChosenPages).copy(pagesText = "1, 3").withSamePlace(false)
        state = state.editPlace(0) { moved(0.05, 0.05) }
        state = state.editPlace(4) { moved(0.65, 0.85) }
        assertEquals("1, 3, 5", state.pagesText)
        assertEquals(4, state.placement.page)
        assertEquals(bottomRight, state.place(4))
        assertEquals(topLeft, state.place(0))
        assertEquals("page 3 was not touched", middle.place, state.place(2))
        val result = state.result()!!
        assertEquals(mapOf(0 to topLeft, 4 to bottomRight), result.pagePlaces)
        assertEquals(middle.place, result.placeOn(2))
        assertEquals(listOf(4, 0, 2), result.stampedPages(5))

        // A page taken out of the list takes its place with it.
        assertEquals(mapOf(0 to topLeft), state.copy(pagesText = "1, 3").result()!!.pagePlaces)
        // One listed page is one place: that page's.
        val one = state.copy(pagesText = "5")
        assertFalse(one.onSeveralPages)
        assertEquals(bottomRight, one.place(4))
        assertEquals(noPlaces, one.result()!!.pagePlaces)
        assertEquals(bottomRight, one.result()!!.place)
        assertEquals(listOf(4), one.result()!!.stampedPages(5))
    }

    @Test fun placesFollowTheChoiceOfPages() {
        val own = opened(null, pages = 5).select(StampEditorState.Mode.ChosenPages).copy(pagesText = "1, 3").withSamePlace(false)
            .editPlace(0) { moved(0.05, 0.05) }.editPlace(2) { moved(0.65, 0.85) }

        // All pages: the pages that were moved stay, the others show the shared place.
        val all = own.select(StampEditorState.Mode.AllPages)
        assertFalse(all.samePlace)
        assertTrue(all.onSeveralPages)
        assertEquals(topLeft, all.place(0))
        assertEquals(middle.place, all.place(1))
        assertEquals(bottomRight, all.place(2))
        val everywhere = all.editPlace(1) { moved(0.1, 0.1) }
        assertEquals(PdfStampRect(0.1, 0.1, 0.3, 0.1), everywhere.place(1))
        assertEquals(topLeft, everywhere.place(0))
        assertEquals(middle.place, everywhere.place(4))
        val result = everywhere.result()!!
        assertTrue(result.allPages)
        assertEquals(mapOf(0 to topLeft, 1 to PdfStampRect(0.1, 0.1, 0.3, 0.1), 2 to bottomRight), result.pagePlaces)
        assertEquals(middle.place, result.place)
        // With the same place, all pages move together as before.
        val shared = everywhere.viewing(2).withSamePlace(true)
        assertEquals(bottomRight, shared.place(4))
        assertEquals(noPlaces, shared.result()!!.pagePlaces)
        assertEquals(PdfStampRect(0.1, 0.2, 0.3, 0.1), shared.editPlace(3) { moved(0.1, 0.2) }.place(0))

        // One page: the stamp follows the page on screen with the place it has there, and has one place.
        val one = own.viewing(2).select(StampEditorState.Mode.OnePage)
        assertTrue(one.samePlace)
        assertFalse(one.onSeveralPages)
        assertEquals(bottomRight, one.place(2))
        assertEquals(bottomRight, one.viewing(4).place(4))
        assertEquals(noPlaces, one.placement.pagePlaces)
        assertEquals(bottomRight, one.result()!!.place)
        assertEquals(listOf(2), one.result()!!.stampedPages(5))
        assertTrue("several pages again start with the same place", one.select(StampEditorState.Mode.AllPages).samePlace)

        // Without a stamp nothing is handed over; the places are there when it is turned on again.
        val off = own.select(StampEditorState.Mode.Off)
        assertNull(off.result())
        assertEquals(own, off.select(StampEditorState.Mode.ChosenPages))
    }

    /** "The same stamp for all" with places of their own, opened on documents of other lengths. */
    @Test fun aStampWithPlacesMadeOnAnotherDocumentOpensOnThePagesThisOneHas() {
        val copied = middle.copy(language = PdfStampLanguage.RO).selecting(listOf(0, 2), preferred = 0).placing(topLeft, 0).placing(bottomRight, 2)
        assertFalse("a placement with places opens with the switch off",
            StampEditorState.start(copied, PdfStampLanguage.RO) { error("unused") }.samePlace)
        assertTrue(StampEditorState.start(copied.sharingPlaceOf(0), PdfStampLanguage.RO) { error("unused") }.samePlace)

        // The pages are there: both places.
        var state = opened(copied, pages = 5)
        assertFalse(state.samePlace)
        assertEquals(StampEditorState.Mode.ChosenPages, state.mode)
        assertEquals("1, 3", state.pagesText)
        assertEquals(topLeft, state.place(0))
        assertEquals(bottomRight, state.place(2))
        assertEquals(copied.copy(documentSHA256 = "aa", preservesArtworkAspectRatio = true), state.result())

        // Two pages: page 1 alone, where it stood. One place, nothing to switch.
        state = opened(copied, pages = 2)
        assertEquals(StampEditorState.Mode.OnePage, state.mode)
        assertTrue(state.samePlace)
        assertFalse(state.onSeveralPages)
        assertEquals(topLeft, state.place(0))
        assertEquals(noPlaces, state.placement.pagePlaces)
        assertEquals(topLeft, state.result()!!.place)

        // None of its pages: the last page, where the stamp stood on the page it was made on.
        val far = middle.selecting(listOf(4, 6), preferred = 6).placing(topLeft, 4).placing(bottomRight, 6)
        state = opened(far, pages = 2)
        assertEquals(1, state.placement.page)
        assertEquals(bottomRight, state.place(1))
        assertTrue(state.samePlace)
        assertEquals(listOf(1), state.result()!!.stampedPages(2))

        // All pages: the places of the pages this document has.
        val every = middle.copy(page = 1, allPages = true).placing(topLeft, 0).placing(bottomRight, 4)
        state = opened(every, pages = 3)
        assertEquals(StampEditorState.Mode.AllPages, state.mode)
        assertFalse(state.samePlace)
        assertEquals(topLeft, state.place(0))
        assertEquals(middle.place, state.place(2))
        assertEquals(mapOf(0 to topLeft), state.result()!!.pagePlaces)

        // A stamp made on this very document opens as it is.
        val own = copied.copy(documentSHA256 = "aa", preservesArtworkAspectRatio = true)
        state = opened(own, pages = 3)
        assertEquals(own, state.placement)
        assertFalse(state.samePlace)
        assertEquals(own, state.result())
        // One page with a place of its own is one place.
        val single = PdfStampPlacement(page = 2, language = PdfStampLanguage.RO).placing(bottomRight, 2).copy(documentSHA256 = "aa")
        state = opened(single, pages = 3)
        assertTrue(state.samePlace)
        assertEquals(bottomRight, state.place(2))
        assertEquals(bottomRight, state.result()!!.place)
        assertEquals(noPlaces, state.result()!!.pagePlaces)
    }

    @Test fun aCustomReasonIsOneLineOfEightyCharacters() {
        assertEquals("Verificat de contabilitate", limitedReason("Verificat de contabilitate"))
        assertEquals("două rânduri", limitedReason("două\nrânduri"))
        assertEquals(80, limitedReason("ș".repeat(200)).length)
        // A letter and its combining accent count once and are never separated.
        val accented = "s\u0326"
        assertEquals(accented.repeat(80), limitedReason(accented.repeat(81)))
        // Two code units that are one character stay together.
        val face = "\uD83D\uDE00"
        assertEquals("x".repeat(79) + face, limitedReason("x".repeat(79) + face + "y"))
    }
}

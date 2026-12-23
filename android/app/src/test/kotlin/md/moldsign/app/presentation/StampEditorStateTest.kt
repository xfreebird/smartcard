package md.moldsign.app.presentation

import md.moldsign.core.PdfSignatureReason
import md.moldsign.core.PdfStampEmblem
import md.moldsign.core.PdfStampLanguage
import md.moldsign.core.PdfStampPlacement
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The stamp editor's choices without a screen: one page, all pages, a typed list, and what "Apply" hands over. */
class StampEditorStateTest {
    private fun editor(pages: Int = 9, placement: PdfStampPlacement = PdfStampPlacement()) =
        StampEditorState(placement, pageCount = pages)

    @Test fun aNewStampStartsFromTheRememberedLook() {
        val remembered = PdfStampPlacement(reason = PdfSignatureReason.Approved, emblem = PdfStampEmblem.None, showsAppName = false)
        val state = StampEditorState.start(null, PdfStampLanguage.RU) { remembered }
        assertEquals(remembered.copy(language = PdfStampLanguage.RU), state.placement)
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
        assertEquals("only the language of the app is put on it", own.copy(language = PdfStampLanguage.RO), state.placement)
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

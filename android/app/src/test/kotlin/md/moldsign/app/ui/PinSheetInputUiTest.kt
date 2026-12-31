package md.moldsign.app.ui

import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.*
import md.moldsign.app.R
import md.moldsign.app.ui.components.PinPromptContent
import md.moldsign.app.ui.components.PinSheet
import md.moldsign.app.ui.components.UsbTokenBrand
import md.moldsign.app.ui.theme.MoldSignTheme
import org.junit.Assert.*
import org.junit.Test
import org.robolectric.Robolectric

/** Synthetic input and local callbacks only: no vault, authentication, signing or hardware. */
class PinSheetInputUiTest : AppUiTest() {
    @Test fun safenetPasteIsKeptUntilCorrectedAndRememberReachesConfirmation() = checkInput(
        UsbTokenBrand.SAFENET, true, listOf("12a345", "12345678901234567", "123"), "12345678")

    @Test fun epassPasteIsNeitherNormalizedNorTrimmed() = checkInput(
        UsbTokenBrand.EPASS2003, false, listOf("123é56", "12345678901234567", "ab"), " ab 1234 ")

    @Test fun eidPasteIsNotSilentlyFilteredOrTruncated() = checkInput(
        null, false, listOf("12x3456789", "123456789", "123"), "12345678")

    private fun checkInput(brand: UsbTokenBrand?, signature: Boolean, invalid: List<String>, valid: String) {
        val request = PinPromptContent("Fictional full holder\nFictional organization · Certificate reference", "https://example.test",
            listOf("first-document.pdf", "second-document.pdf"), "PAdES-T", null, brand, signature)
        val activity = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        var submitted: String? = null
        var remembered = false
        var cancelled = false
        activity.get().setContent { MoldSignTheme { PinSheet(request, rememberAvailable = true,
            onConfirm = { pin, remember -> submitted = String(pin); remembered = remember; pin.fill('\u0000') },
            onDismiss = { cancelled = true }) } }
        try {
            compose.waitForIdle()
            val field = compose.onNodeWithTag("pin.field")
            val confirm = compose.onNodeWithTag("pin.confirm")
            assertTrue(SemanticsProperties.Password in field.fetchSemanticsNode().config)
            val identity = compose.onNodeWithTag("pin.identity").fetchSemanticsNode()
            assertTrue(identity.config.getOrNull(SemanticsProperties.Text).orEmpty().any { it.text.contains(request.holder) })
            assertEquals(identity.boundsInRoot.left, field.fetchSemanticsNode().boundsInRoot.left, 1f)
            for (value in invalid) {
                field.performTextReplacement(value)
                confirm.assertIsNotEnabled()
                compose.onNodeWithTag("pin.validation", useUnmergedTree = true).assertTextEquals(string(request.invalidInputHelp))
                // Password semantics intentionally expose bullets, preserving the original input length.
                assertEquals("•".repeat(value.length), field.fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
                assertNull(submitted)
            }
            field.performTextReplacement(valid)
            compose.onNodeWithTag("pin.validation", useUnmergedTree = true).assertDoesNotExist()
            confirm.assertIsEnabled()
            compose.onNodeWithTag("pin.remember").performClick()
            confirm.performClick()
            assertEquals(valid, submitted)
            assertTrue(remembered)
            assertEquals("", field.fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
            compose.onNodeWithTag("pin.cancel").performClick()
            assertTrue(cancelled)
        } finally { activity.pause().stop().destroy() }
    }
}

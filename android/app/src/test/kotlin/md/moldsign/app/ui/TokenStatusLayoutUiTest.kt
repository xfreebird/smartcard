package md.moldsign.app.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import md.moldsign.app.R
import md.moldsign.app.infrastructure.demo.DemoFixtures
import md.moldsign.app.presentation.cardContent
import md.moldsign.app.ui.components.UsbTokenFace
import md.moldsign.app.ui.components.FaceOptionsButton
import md.moldsign.app.ui.theme.MoldSignTheme
import md.moldsign.core.WalletCard
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.robolectric.Robolectric
import org.robolectric.annotation.Config
import java.io.File
import java.text.SimpleDateFormat
import java.util.Locale

/** Synthetic component captures; no USB, PIN, native accessibility or OS keyboard operation. */
class TokenStatusLayoutUiTest : AppUiTest() {
    @Test fun phoneFooterKeepsReadyAndExpiryInSeparateGroups() = face(true, "phone")
    @Test @Config(qualifiers = "ru-rRU-w320dp-h640dp-xhdpi")
    fun narrowRussianFooterKeepsItsDotWithTheReadyLabel() = face(true, "ru-320")
    @Test @Config(qualifiers = "en-rUS-w1280dp-h800dp-mdpi")
    fun tabletFooterUsesTheSameFullExpiry() = face(true, "tablet")
    @Test @Config(qualifiers = "ru-rRU-w320dp-h640dp-xhdpi")
    fun longDeviceAndCertificateCountRemainContextual() = face(false, "choose-ru-320")

    private fun face(selected: Boolean, name: String) {
        val certificate = DemoFixtures.certificates.first().copy(isIDPrime = true,
            commonName = "FICTIONAL HOLDER WITH A LONG NAME", organization = "Fictional organization with a long name")
        val readerName = "SafeNet eToken Fusion · Fictional long USB device name for layout review"
        val reader = WalletCard("fixture", readerName, 1, certificate = certificate.takeIf { selected },
            choices = if (selected) emptyList() else List(12) { certificate })
        val activity = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        activity.get().setContent { MoldSignTheme {
            Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
                Box(Modifier.widthIn(max = 442.dp).fillMaxWidth().padding(16.dp)) {
                    UsbTokenFace(cardContent(reader, reader.certificate, 0, 1), reserveOptions = true)
                    FaceOptionsButton(md.moldsign.app.R.string.token_options, enabled = true, modifier = Modifier.align(Alignment.TopEnd).padding(4.dp), onClick = {})
                }
            }
        } }
        try {
            drawAll()
            fun node(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true)
            val outer = node("signing.token.face").fetchSemanticsNode().boundsInRoot
            val panel = node("token.statusPanel").fetchSemanticsNode().boundsInRoot
            val button = node("sign.cardOptions").fetchSemanticsNode().boundsInRoot
            val art = node("token.artwork").fetchSemanticsNode().boundsInRoot
            assertTrue(button.left >= outer.left && button.right <= outer.right && button.top >= outer.top && button.bottom <= outer.bottom)
            assertTrue("Artwork leaves the options target clear", art.right <= button.left)
            val product = node("token.product").fetchSemanticsNode().boundsInRoot
            assertTrue("Clear space between the name and the tilted picture", art.left - product.right >= outer.width * .04f)
            assertFits(node("token.product"))
            assertTrue(panel.left >= outer.left && panel.right <= outer.right && panel.bottom <= outer.bottom)
            if (selected) {
                node("token.holder").assertTextEquals(certificate.commonName)
                node("token.organization").assertTextEquals(requireNotNull(certificate.organizationName))
                assertFits(node("token.holder"))
                node("token.organization").assertIsDisplayed()
                val organizationLayouts = mutableListOf<TextLayoutResult>()
                node("token.organization").performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(organizationLayouts) }
                assertEquals(1, organizationLayouts.single().lineCount)
                node("signing.token.face").assertContentDescriptionContains(requireNotNull(certificate.organizationName), substring = true)
                node("token.issuer").assertIsDisplayed().assertTextEquals(requireNotNull(certificate.issuerCommonName))
                assertFits(node("token.issuer"))
                assertTrue(node("token.organization").fetchSemanticsNode().boundsInRoot.bottom <=
                    node("token.issuer").fetchSemanticsNode().boundsInRoot.top)
                assertTrue(node("token.issuer").fetchSemanticsNode().boundsInRoot.bottom <= panel.top)
                val state = node("token.status").fetchSemanticsNode().boundsInRoot
                val expiry = node("token.expiry").fetchSemanticsNode().boundsInRoot
                assertTrue(state.right <= expiry.left)
                val expected = SimpleDateFormat("dd MM yyyy", Locale.ROOT).format(certificate.notAfter)
                node("token.expiry.value").assertTextEquals(expected)
                assertFits(node("token.status.label"))
                assertFits(node("token.expiry.value"))
            } else {
                node("token.certificateSummary").assertTextEquals(string(R.string.token_certificate_summary, 12))
                val layouts = assertFits(node("token.certificateSummary"))
                val text = layouts.layoutInput.text.text
                val lastLine = text.substring(layouts.getLineStart(layouts.lineCount - 1), layouts.getLineEnd(layouts.lineCount - 1)).trim()
                assertNotEquals("A number stays with its certificate label", "12", lastLine)
                assertTrue(node("token.deviceName").fetchSemanticsNode().boundsInRoot.bottom <= outer.bottom)
            }
            System.getenv("MSIGN_UI_AUDIT_DIR")?.let { directory ->
                val target = node("signing.token.face").fetchSemanticsNode()
                val output = File(directory).apply { mkdirs() }
                File(output, "$name.json").writeText(JSONObject().put("fixture", "Robolectric synthetic public metadata; no hardware/PIN/TalkBack")
                    .put("faceBounds", outer.toString()).put("statusBounds", panel.toString())
                    .put("expiryFormat", "dd MM yyyy").toString(2))
                compose.runOnIdle {
                    val view = (target.root as ViewRootForTest).view.rootView
                    val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
                    view.draw(Canvas(bitmap))
                    File(output, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
                    bitmap.recycle()
                }
            }
        } finally { activity.pause().stop().destroy() }
    }

    private fun assertFits(node: SemanticsNodeInteraction): TextLayoutResult {
        val bounds = node.fetchSemanticsNode().boundsInRoot
        val layouts = mutableListOf<TextLayoutResult>()
        node.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        val layout = layouts.single()
        assertFalse(layout.didOverflowHeight)
        for (line in 0 until layout.lineCount) {
            assertFalse(layout.isLineEllipsized(line))
            assertTrue(layout.getLineRight(line) - layout.getLineLeft(line) <= bounds.width + 1f)
        }
        return layout
    }
}

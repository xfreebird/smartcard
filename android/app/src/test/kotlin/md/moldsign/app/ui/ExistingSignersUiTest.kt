package md.moldsign.app.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.unit.dp
import md.moldsign.app.R
import md.moldsign.app.application.PickedDocument
import md.moldsign.app.ui.features.DocumentRow
import md.moldsign.app.ui.features.ExistingSigners
import md.moldsign.app.ui.theme.MoldSignTheme
import md.moldsign.core.*
import org.junit.Assert.*
import org.junit.Test
import org.robolectric.Robolectric
import org.robolectric.annotation.Config
import java.io.File
import java.util.Date

/** Who already signed the chosen PDF, with fictional people. */
@Config(qualifiers = "ro-rRO-w411dp-h891dp-xhdpi")
class ExistingSignersUiTest : AppUiTest() {
    private val me = CertificateSummary.parse(TestEidCard("MUNTEANU ION", "2000000000001").certificate)

    private fun report(name: String?, day: Int, sound: Boolean = true, chain: Boolean = true, company: String? = null, person: String? = null) =
        ValidationReport(name, Date(1_795_000_000_000L + day * 86_400_000L), null, "PAdES-T", true, sound, chain,
            certificateDetails = listOfNotNull(company?.let { "Subject · Organization" to it }, person?.let { "Subject · Personal identifier" to it }).toMap())

    private val many = listOf(report("RUSU ANA", 0, chain = false)) + (1..5).map { report("POPESCU MARIA $it", it) } +
        report("MUNTEANU ION", 6, company = "\"EXEMPLU\" S.R.L. 1000000000001", person = "2000000000001")

    private fun show(reports: List<ValidationReport>, name: String, dark: Boolean = false, check: (opened: () -> ValidationReport?) -> Unit = {}) {
        var opened: ValidationReport? = null
        val activity = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        activity.get().setContent { MoldSignTheme(darkTheme = dark) {
            var all by remember { mutableStateOf(false) }
            Surface(color = MaterialTheme.colorScheme.surfaceContainerLow) { Box(Modifier.fillMaxSize().padding(16.dp)) {
                ExistingSigners(reports, me, all, onShowAll = { all = true }) { opened = it }
            } }
        } }
        try { drawAll(); shot(name); check { opened } } finally { activity.pause().stop().destroy() }
    }

    @Test fun problemsStayVisibleAndTheRestOpensOnRequest() = show(many, "existing-many") { opened ->
        assertTrue(shows(string(R.string.file_signatures_existing)) && shows("7"))
        assertTrue(shows("RUSU ANA") && shows(string(R.string.verdict_unconfirmed)))
        assertTrue(shows("POPESCU MARIA 5") && shows("MUNTEANU ION"))
        assertFalse(shows("POPESCU MARIA 4"))
        assertTrue("The company without its number", shows("\"EXEMPLU\" S.R.L.") && !shows("1000000000001"))
        assertTrue(showsTag("sign.existing.you"))
        clickTag("sign.existing.signer.7")
        assertSame(many.last(), opened())
        clickTag("sign.existing.all")
        assertTrue(shows("POPESCU MARIA 1") && shows("POPESCU MARIA 4"))
        assertFalse(showsTag("sign.existing.all"))
        shot("existing-all")
    }

    @Test fun darkPicture() = show(many, "existing-many-dark", dark = true)

    @Test fun oneSignatureHasNoCountAndIsNotYouByNameAlone() = show(listOf(report("MUNTEANU ION", 0)), "existing-one") {
        assertFalse(shows("1", substring = false))
        assertFalse(showsTag("sign.existing.you"))
    }

    @Test fun noSignatureIsOneQuietLine() = show(emptyList(), "existing-none") {
        assertTrue(shows(string(R.string.file_no_signature)))
        assertFalse(shows(string(R.string.file_signatures_existing)))
    }

    @Test fun theBlockStandsBelowTheChoicesAndOpensTheVerificationDetails() = signedDocument("existing-row")
    @Test @Config(qualifiers = "ro-rRO-w800dp-h1120dp-mdpi")
    fun theSameOnATablet() = signedDocument("existing-row-tablet")

    private fun signedDocument(name: String) {
        // Signed by the simulated card: a real signature outside the MoldSign chain.
        val file = File(app.filesDir, "contract.pdf").apply { writeBytes(signedPdf()) }
        val document = PickedDocument(Uri.fromFile(file), "contract.pdf", file.length(), "application/pdf")
        val activity = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        activity.get().setContent { MoldSignTheme { Surface { Box(Modifier.fillMaxSize().padding(16.dp)) {
            DocumentRow(document, SignFormat.PadesT, {}, {}, onStamp = {}, stampSummary = string(R.string.file_stamp_off), certificate = me)
        } } } }
        try {
            awaitTag("sign.existing.signer.1")
            val block = tag("sign.existing").fetchSemanticsNode().boundsInRoot
            val format = text(string(R.string.format_pdf)).fetchSemanticsNode().boundsInRoot
            assertTrue("Below the format", block.top >= format.bottom)
            shot(name)
            clickTag("sign.existing.signer.1")
            awaitText(string(R.string.verdict_unconfirmed_chain))
            assertTrue(shows(string(R.string.sig_integrity)))
            shot("$name-details")
        } finally { activity.pause().stop().destroy() }
    }

    private fun signedPdf(): ByteArray {
        val card = TestEidCard("RUSU ANA")
        val pdf = StringBuilder("%PDF-1.4\n")
        val offsets = listOf("<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Kids[3 0 R]/Count 1>>", "<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]>>")
            .mapIndexed { i, body -> pdf.length.also { pdf.append("${i + 1} 0 obj\n$body\nendobj\n") } }
        val xref = pdf.length
        pdf.append("xref\n0 4\n0000000000 65535 f \n")
        offsets.forEach { pdf.append("%010d 00000 n \n".format(it)) }
        pdf.append("trailer\n<</Size 4/Root 1 0 R>>\nstartxref\n$xref\n%%EOF\n")
        val trust = object : TrustServices {
            // An empty SignedData: only its place in the file matters here.
            override fun timestamp(messageImprint: ByteArray) = "301206092A864886F70D010702A0053003020103".chunked(2).map { it.toInt(16).toByte() }.toByteArray()
            override fun fetchCrl(url: String): ByteArray = throw UnsupportedOperationException()
            override fun ocsp(certificateDer: ByteArray, issuerDer: ByteArray): ByteArray = throw UnsupportedOperationException()
        }
        return PadesCmsSigner(trust).sign(pdf.toString().toByteArray(), card.certificate, ChainCerts.chain, RawSigner(card::sign))
    }

    private fun shot(name: String) {
        val path = System.getenv("MSIGN_UI_AUDIT_DIR") ?: return
        drawAll()
        compose.runOnIdle {
            val view = (compose.onAllNodes(isRoot()).fetchSemanticsNodes().last().root as ViewRootForTest).view.rootView
            val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(bitmap))
            File(File(path).apply { mkdirs() }, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            bitmap.recycle()
        }
    }
}

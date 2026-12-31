package md.moldsign.app

import md.moldsign.app.application.AppContainer
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.presentation.appString

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import md.moldsign.app.bridge.BridgeService
import md.moldsign.app.phonesigner.PhoneSignerPhone
import md.moldsign.app.pin.identityStore
import md.moldsign.app.ui.screens.DemoIdentity
import md.moldsign.core.ActivityEntry
import md.moldsign.core.CardError
import md.moldsign.app.application.PinRequest
import md.moldsign.core.ConsentResult
import md.moldsign.core.CertificateSummary
import md.moldsign.core.IdentityDocument
import md.moldsign.core.ValidationReport
import md.moldsign.core.ReaderSlot
import md.moldsign.core.WalletCard
import md.moldsign.core.WalletState
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Calendar
import java.util.Date
import java.util.TimeZone

/**
 * DEBUG-ONLY demo mode: fake readers and cards so the wallet can be screenshotted on an emulator without
 * hardware. This file is in `src/debug`; release builds compile `src/release/.../ReleaseDemoMode.kt`, a no-op, so
 * neither the fake cards nor the intent extra exist there.
 *
 * ```
 * adb shell am start -n md.moldsign.app/.MainActivity --es demo cards
 * ```
 * Scenarios: `token-saved-documents` / `epass-saved-documents` (fictional USB token, saved eID and document), `cards` (2 ready cards, default for any other value), `saved-cards` (one ready and two saved), `one`, `reading`, `error`, `empty`
 * (reader without card), `permission` (USB access), `noreader`. The demo stops following the USB monitor until
 * the process restarts. "Recitește cardul" re-reads the fake cards with a short delay.
 *
 * User-guide scenes (`scripts/docs/capture-android-guide.py`, docs/user-guide/capture-contract.md): `one-document`, `signers`, `one-failure`,
 * `one-result`, `pin-one`, `pin-browser`, `browser-on`, `saved-documents`, `epass-tokens` and `card-records`. The script puts the
 * sample contract, two fictional certificates and the scanner's still picture in the app's private `cache/qa-capture`.
 */
internal object DemoMode {
    const val supportsResultPreview = true
    const val EXTRA = "demo"
    var stampPreview = false
        private set
    private const val TAG = "MoldSignDemo"
    private var guideScene = false

    /** The guides show the PIN sheet of a phone with a fingerprint set up. A demo request still never saves a PIN. */
    val showsRememberPin: Boolean get() = guideScene

    private var guideFiles: File? = null
    private var fictionalReports: List<ValidationReport>? = null

    /** What a check of the sample documents finds in the scenes about signatures; null checks the file itself. */
    fun signatureReports(name: String): List<ValidationReport>? = fictionalReports?.takeIf { name.endsWith(".pdf") }

    /** Stands in for the camera's picture of a computer's screen. */
    fun scannerStill(): Bitmap? = guideFile("scanner.jpg")?.let { BitmapFactory.decodeFile(it.path) }

    private fun guideFile(name: String): File? = guideFiles?.let { File(it, name) }?.takeIf { it.isFile }

    fun screenshotCapture(intent: Intent?): Boolean =
        intent?.hasExtra(EXTRA) == true && intent.getBooleanExtra("store_capture", false)

    // Fictional holders (no real person, no real certificate): SN / GN set like a real MDQSign certificate.
    private val ionPopescu = certificate("POPESCU ION", "POPESCU", "ION", "1A4C9E21B07D33F0A1C2E5D6B7F8091A2B3C4D5E", notAfterYear = 2030, month = 5)
    private val anaRusu = certificate("RUSU ANA", "RUSU", "ANA", "E47B02C9D1F0A3B5C6D7E8F9012345678ABCDEF0", notAfterYear = 2030, month = 11)
    private var fakePinJob: Job? = null
    private var fakePinRequest: PinRequest? = null

    fun apply(container: AppContainer, intent: Intent?, viewModel: MainViewModel) {
        NfcTestSetup.apply(container, intent, viewModel)
        val scenario = intent?.getStringExtra(EXTRA)
        stampPreview = screenshotCapture(intent) && intent?.getBooleanExtra("stamp_preview", false) == true
        guideScene = screenshotCapture(intent) && scenario in guideScenes
        guideFiles = File(container.app.cacheDir, "qa-capture").takeIf { screenshotCapture(intent) }
        fictionalReports = if (guideScene) guideReports(scenario) else null
        if (scenario == null) {
            cancelFakePin(container)
            return
        }
        if (scenario !in setOf("pin", "pin-warning", "pin-one", "pin-browser", "token-pin", "token-signature-pin", "epass-pin")) cancelFakePin(container)
        Log.i(TAG, "demo scenario: $scenario")
        if (guideScene && scenario == "card-records") {
            showCardRecords(container, intent, viewModel)
            return
        }
        val r1 = ReaderSlot("demo-1", "miniLector EVO", ReaderSlot.State.Card, generation = 1)
        val r2 = ReaderSlot("demo-2", "miniLector EVO #2", ReaderSlot.State.Card, generation = 2)
        val c1 = WalletCard(r1.id, r1.name, r1.generation, ionPopescu)
        val c2 = WalletCard(r2.id, r2.name, r2.generation, anaRusu)
        // Fictional mixed-wallet regression: the token and saved eID have no DER and never touch hardware/vaults.
        val mixedToken = scenario in setOf("token-saved-documents", "epass-saved-documents", "token-pin", "token-signature-pin", "epass-pin", "epass-tokens")
        val safeNet = scenario in setOf("token-saved-documents", "token-pin", "token-signature-pin")
        val tokenReader = r1.copy(name = if (safeNet) "SafeNet eToken Fusion" else "ePass2003", dedicatedToken = true)
        val tokenCertificate = ionPopescu.copy(der = "Fictional token certificate".toByteArray(), isIDPrime = safeNet, isEPass2003 = !safeNet, usesSignaturePin = scenario == "token-signature-pin", sha1Hex = "7".repeat(40))
        val demoToken = WalletCard(tokenReader.id, tokenReader.name, tokenReader.generation, tokenCertificate)
        val state = when (scenario) {
            "token-saved-documents", "epass-saved-documents", "token-pin", "token-signature-pin", "epass-pin", "epass-tokens" -> WalletState(listOf(tokenReader), listOf(demoToken), tokenReader.id)
            "one", "saved-cards", "one-document", "signers", "one-failure", "one-result", "pin-one", "pin-browser", "browser-on", "saved-documents" -> WalletState(listOf(r1), listOf(c1), r1.id)
            "reading" -> WalletState(listOf(r1), listOf(c1.copy(certificate = null)), r1.id)
            "error" -> WalletState(listOf(r1, r2), listOf(c1.copy(certificate = null, problem = CardError.CardStateStuck()), c2), r1.id)
            "empty" -> WalletState(listOf(r1.copy(state = ReaderSlot.State.Empty, generation = 0)))
            "permission" -> WalletState(listOf(r1.copy(state = ReaderSlot.State.PermissionRequired, generation = 0)))
            "noreader" -> WalletState()
            else -> WalletState(listOf(r1, r2), listOf(c1, c2), r1.id)
        }
        val saved = if (scenario == "epass-tokens") emptyList() else if (mixedToken) listOf(anaRusu) else if (scenario == "saved-cards") listOf(anaRusu,
            certificate("DAN MUNTEANU", "MUNTEANU", "DAN", "3".repeat(40), notAfterYear = 2035, month = 7)
        ) else emptyList()
        // The token list: this token's PIN is saved too, and another token's PIN without the token.
        val savedTokens = if (scenario == "epass-tokens") listOf(tokenCertificate) else if (mixedToken) listOf(tokenCertificate, anaRusu.copy(der = "Another fictional token".toByteArray(),
            isIDPrime = !safeNet, isEPass2003 = safeNet)) else emptyList()
        container.showDemo(state, saved, savedTokens) { card ->
            Thread.sleep(1_200)
            if (mixedToken) tokenCertificate else if (card.readerId == r2.id) anaRusu else ionPopescu
        }
        if (screenshotCapture(intent)) {
            if (intent?.getStringExtra("capture_dialog") == "browser-authentication") {
                viewModel.browserNfc.choose(ionPopescu)
            }
            when (intent?.getStringExtra("capture_method")) {
                "nfc" -> viewModel.selectSigningMethod(MainViewModel.SigningMethod.NFC)
                "reader" -> viewModel.selectSigningMethod(MainViewModel.SigningMethod.Reader)
            }
        }
        seedActivity(container, longNames = scenario == "history-review")
        viewModel.clearVerifyResults()
        viewModel.clearSignedResults()
        viewModel.signItems.value.toList().forEach(viewModel::remove)
        when (scenario) {
            "results" -> viewModel.previewCompletedResults()
            "activity-empty" -> container.activity.replaceForDemo(emptyList())
            "verify-review", "verify-valid", "verify-invalid", "verify-unconfirmed", "verify-none", "verify-xml-missing", "verify-xml-complete" -> {
                val date = Date(1_798_443_540_000L)
                val report = ValidationReport(
                    signerName = "POPESCU ION", signingTime = date, timestampTime = date,
                    level = if (scenario.contains("xml")) "XAdES-T" else "PAdES-B-T",
                    integrityOk = scenario != "verify-invalid" && scenario != "verify-xml-missing",
                    signatureOk = true, chainOk = scenario != "verify-unconfirmed",
                    missingDocuments = if (scenario == "verify-xml-missing") listOf("contract.pdf") else emptyList(),
                    certificateDetails = linkedMapOf("Subject · Name" to "POPESCU ION", "Issuer · Name" to "MDQSign", "Serial number" to ionPopescu.serialHex, "Public key" to "RSA 4096 bits", "SHA-256 fingerprint" to "A1B2C3D4 E5F60718 293A4B5C 6D7E8F90 A1B2C3D4 E5F60718 293A4B5C 6D7E8F90"),
                    details = if (guideFile("contract.pdf") != null) emptyList() else listOf("Offline verification", "Document digest checked", "Certificate chain checked"),
                )
                viewModel.previewVerification(if (scenario == "verify-review") "Municipal-library-renovation-agreement-final-signed.pdf" else if (scenario.contains("xml")) "contract-semnat.xml" else "contract-semnat.pdf", if (scenario == "verify-none") emptyList() else listOf(report))
            }
            "one-document", "signers", "epass-tokens" -> seedSigningDocuments(container, viewModel, batch = false)
            "one-failure" -> {
                seedSigningDocuments(container, viewModel, batch = false)
                viewModel.previewSigningFailure()
            }
            "one-result" -> viewModel.previewCompletedResults(listOf("contract-semnat.pdf" to samplePdf()))
            "pin-one" -> {
                seedSigningDocuments(container, viewModel, batch = false)
                showFakePin(container, documents = listOf("contract.pdf"))
            }
            "browser-on" -> BridgeService.previewRunning(true)
            "pin-browser" -> {
                BridgeService.previewRunning(true)
                showFakePin(container, documents = listOf("contract.pdf"), requester = "https://msign.gov.md")
            }
            "documents", "token-saved-documents", "epass-saved-documents" -> seedSigningDocuments(container, viewModel, batch = false)
            "batch" -> seedSigningDocuments(container, viewModel, batch = true)
            "sign-failure" -> {
                seedSigningDocuments(container, viewModel, batch = true)
                viewModel.previewSigningFailure()
            }
            "token-pin", "token-signature-pin", "epass-pin" -> {
                seedSigningDocuments(container, viewModel, batch = false)
                showFakePin(container, certificate = tokenCertificate)
            }
            "pin", "pin-warning" -> {
                seedSigningDocuments(container, viewModel, batch = true)
                showFakePin(container, if (scenario == "pin-warning") 2 else null)
            }
            else -> Unit
        }
    }

    /** Publishes a fictional consent request for UI evidence; no signing service or PIN vault is called. */
    private fun showFakePin(container: AppContainer, attemptsLeft: Int? = null, certificate: CertificateSummary = ionPopescu,
                            documents: List<String>? = null, requester: String? = null) {
        val previous = cancelFakePin(container)
        val request = PinRequest(
            requester = requester,
            documentNames = documents ?: if (certificate.isUsbToken) listOf("contract.pdf") else listOf("contract.pdf", "request.txt", "invoice.pdf"),
            format = if (certificate.isUsbToken || documents != null) "PAdES-T" else "PAdES-T / XAdES-T",
            certificate = certificate,
            attemptsLeft = attemptsLeft,
        )
        fakePinRequest = request
        val job = container.scope.launch(Dispatchers.IO) {
            previous?.join()
            val result = container.consentBroker.obtainPin(request, timeoutMs = 30_000)
            if (result is ConsentResult.Pin) result.pin.fill('\u0000')
        }
        fakePinJob = job
    }

    /** Cancel only the pending request this demo created, then let its job clear broker state. */
    private fun cancelFakePin(container: AppContainer): Job? {
        val request = fakePinRequest
        if (request != null) {
            container.consentBroker.pending.value
                ?.takeIf { it.request === request }
                ?.answer(ConsentResult.Cancelled)
        }
        fakePinRequest = null
        val previous = fakePinJob
        previous?.cancel()
        fakePinJob = null
        return previous
    }

    /** Fictional inputs in the app cache, added through the normal document queue. */
    private fun seedSigningDocuments(container: AppContainer, viewModel: MainViewModel, batch: Boolean) {
        val dir = File(container.app.cacheDir, "demo/signing").apply { mkdirs() }
        fun file(name: String, body: String) = File(dir, name).apply { writeText(body) }
        val uris = if (batch) {
            listOf(
                Uri.fromFile(file("contract.pdf", "%PDF-1.7\n% fictional demo document\n%%EOF\n")),
                Uri.fromFile(file("request.txt", "Document fictiv pentru testarea lotului.\n")),
                Uri.fromFile(file("invoice.pdf", "%PDF-1.7\n% fictional demo invoice\n%%EOF\n")),
            )
        } else {
            listOf(Uri.fromFile(file("contract.pdf", "%PDF-1.7\n% fictional demo document\n%%EOF\n")))
        }
        guideFile("contract.pdf")?.let { sample ->
            uris.filter { it.path?.endsWith(".pdf") == true }.forEach { sample.copyTo(File(requireNotNull(it.path)), overwrite = true) }
            viewModel.addForSigning(uris)
            return
        }
        // Renderable fictional pages exercise the native placement editor too.
        uris.filter { it.path?.endsWith(".pdf") == true }.forEach { uri ->
            val pdf = android.graphics.pdf.PdfDocument()
            try {
                repeat(3) { index ->
                    val page = pdf.startPage(android.graphics.pdf.PdfDocument.PageInfo.Builder(595, 842, index + 1).create())
                    val paint = android.graphics.Paint().apply { textSize = 22f; color = android.graphics.Color.BLACK }
                    page.canvas.drawText("Sample agreement", 48f, 72f, paint)
                    paint.textSize = 11f
                    page.canvas.drawText("Fictional document for reviewing signature placement", 48f, 102f, paint)
                    page.canvas.drawText("Choose a location, then apply it to one page or every page.", 48f, 170f, paint)
                    page.canvas.drawText("Preview only - Page ${index + 1} of 3", 48f, 790f, paint)
                    pdf.finishPage(page)
                }
                File(requireNotNull(uri.path)).outputStream().use { pdf.writeTo(it) }
            } finally { pdf.close() }
        }
        viewModel.addForSigning(uris)
    }

    /**
     * Fictional activity: two documents backed by small files in the app cache (so they pass the reachability check),
     * one whose file is gone (pruned right away, like a deleted document), and two browser requests (always kept).
     */
    private fun seedActivity(container: AppContainer, longNames: Boolean) {
        val dir = File(container.app.cacheDir, "demo/share").apply { mkdirs() }
        fun file(name: String, body: String) = File(dir, name).apply { writeText(body) }
        if (guideScene) return seedSavedDocuments(container, dir)
        val signed = file("contract-semnat.pdf", "%PDF-1.7\n% fictional demo document\n%%EOF\n")
        File(container.app.cacheDir, "qa-capture/signed.pdf").takeIf { it.isFile }?.copyTo(signed, overwrite = true)
        val verified = file("cerere-angajare.pdf", "%PDF-1.7\n% fictional demo document\n%%EOF\n")
        val gone = File(dir, "act-vechi.pdf").apply { delete() }
        val now = System.currentTimeMillis()
        fun entry(id: String, kind: ActivityEntry.Kind, title: String, subtitle: String, ok: Boolean, minutesAgo: Long, file: File? = null, signedOutput: Boolean = false) =
            ActivityEntry(id, kind, title, subtitle, ok, now - minutesAgo * 60_000, file?.let {
                if (it.exists()) androidx.core.content.FileProvider.getUriForFile(container.app, "${container.app.packageName}.protected-files", it).toString()
                else Uri.fromFile(it).toString()
            }, signedOutput = signedOutput)
        container.activity.replaceForDemo(
            listOf(
                entry("d1", ActivityEntry.Kind.Document, if (longNames) "Municipal-library-renovation-agreement-final-signed.pdf" else "contract-semnat.pdf", container.app.appString(R.string.activity_signed, "PAdES-T"), true, 2, signed, signedOutput = true),
                entry("b1", ActivityEntry.Kind.Browser, "msign.gov.md", container.app.appString(R.string.activity_signed, "XAdES-T (SHA-1) · cerere.xml"), true, 25),
                entry("d2", ActivityEntry.Kind.Document, if (longNames) "Accessibility-assessment-for-community-library-annex.pdf" else "cerere-angajare.pdf", container.app.appString(R.string.activity_verified), true, 70, verified),
                entry("d3", ActivityEntry.Kind.Document, "act-vechi.pdf", container.app.appString(R.string.activity_signed, "XAdES-C"), true, 3_000, gone, signedOutput = true),
                entry("b2", ActivityEntry.Kind.Browser, "msign.gov.md", container.app.appString(R.string.activity_failed, "PAdES-T", container.app.appString(R.string.protect_pin_failure)), false, 4_400),
            ),
        )
    }

    private val guideScenes = setOf("one-document", "signers", "one-failure", "one-result", "pin-one", "pin-browser", "browser-on", "saved-documents",
        "epass-tokens", "card-records")

    private fun samplePdf(): ByteArray = guideFile("contract.pdf")?.readBytes() ?: "%PDF-1.7\n% fictional demo document\n%%EOF\n".toByteArray()

    /** Two people who signed the sample contract, one after the other; the saved copy carries one signature. */
    private fun guideReports(scenario: String?): List<ValidationReport>? {
        fun signed(certificate: CertificateSummary, minutesAgo: Long): ValidationReport {
            val time = Date(System.currentTimeMillis() - minutesAgo * 60_000)
            return ValidationReport(certificate.commonName, time, time, "PAdES-B-T", integrityOk = true, signatureOk = true, chainOk = true,
                certificateDetails = linkedMapOf("Subject · Name" to certificate.commonName, "Issuer · Name" to "MDQSign",
                    "Serial number" to certificate.serialHex))
        }
        return when (scenario) {
            "signers" -> listOf(signed(anaRusu, 95), signed(ionPopescu, 40))
            "saved-documents" -> listOf(signed(ionPopescu, 2))
            else -> null
        }
    }

    /** Three signed documents that exist, so none of them is missing or pruned. */
    private fun seedSavedDocuments(container: AppContainer, dir: File) {
        val now = System.currentTimeMillis()
        container.activity.replaceForDemo(listOf("contract-semnat.pdf" to 2L, "cerere-semnat.pdf" to 26 * 60L, "anexa-semnat.pdf" to 74 * 60L)
            .map { (name, minutesAgo) ->
                val file = File(dir, name).apply { writeBytes(samplePdf()) }
                ActivityEntry(name, ActivityEntry.Kind.Document, name, container.app.appString(R.string.activity_signed, "PAdES-T"), true,
                    now - minutesAgo * 60_000,
                    androidx.core.content.FileProvider.getUriForFile(container.app, "${container.app.packageName}.protected-files", file).toString(),
                    signedOutput = true)
            })
    }

    /**
     * The app's own Saved cards and Sign on a computer pages, with two fictional identities in the stores of this
     * Debug install. Needs a fresh process: a wallet of fake cards turns these pages off until the restart.
     */
    private fun showCardRecords(container: AppContainer, intent: Intent?, viewModel: MainViewModel) {
        val cards = listOf("card-1.der", "card-2.der").mapNotNull { guideFile(it)?.readBytes() }.map(CertificateSummary::parse)
        cards.forEach(container.savedCardIdentities::save)
        cards.firstOrNull()?.let { first ->
            container.savedCardIdentities.selectDefault(first.sha1Hex)
            container.demoSavedTokens.value = listOf(first)
            // Only the account name is written: there is no encrypted record behind it.
            runBlocking { container.app.identityStore.edit { it[stringPreferencesKey(first.sha1Hex)] = "" } }
            val portrait = ByteArrayOutputStream().use { output ->
                DemoIdentity.sample(first.copy(der = null))?.portrait?.asAndroidBitmap()?.compress(Bitmap.CompressFormat.JPEG, 95, output)
                output.toByteArray()
            }
            viewModel.previewCardDetails(first.sha1Hex, IdentityDocument("A01234567", "POPESCU", "ION", "MDA", "MDA", "M", "900915", "350513",
                portrait, birthPlace = "Chișinău", address = "str. Florilor 12, Chișinău", personalNumber = "2001234567890"))
        }
        if (intent?.getStringExtra("capture_pairing") == "code") {
            // The step appears over the page it was started from, so the page opens first.
            Handler(Looper.getMainLooper()).postDelayed({
                viewModel.phoneSigner.previewPairing(PhoneSignerPhone.Pairing.Code("Laptop", null))
            }, 1_500)
        }
    }

    private fun certificate(holder: String, surname: String, given: String, sha1: String, notAfterYear: Int, month: Int): CertificateSummary {
        fun date(year: Int) = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply { set(year, month - 1, 15, 0, 0, 0) }.time
        return CertificateSummary(
            commonName = holder,
            subjectDn = "CN=$holder,C=MD",
            issuerDn = "CN=MDQSign,C=MD",
            issuerCommonName = "MDQSign",
            notBefore = date(notAfterYear - 5),
            notAfter = date(notAfterYear),
            serialHex = sha1.take(16),
            sha1Hex = sha1,
            surname = surname,
            givenNames = given,
        )
    }
}

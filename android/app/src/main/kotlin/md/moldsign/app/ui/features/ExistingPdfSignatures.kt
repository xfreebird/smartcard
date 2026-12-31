package md.moldsign.app.ui.features

import android.content.ContentResolver
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import md.moldsign.app.R
import md.moldsign.app.application.PickedDocument
import md.moldsign.app.application.VerifyOutcome
import md.moldsign.app.ui.screens.FocusedTaskSheet
import md.moldsign.app.ui.screens.SignatureCard
import md.moldsign.app.ui.screens.VerdictBadge
import md.moldsign.app.ui.theme.LocalStatusColors
import md.moldsign.core.CertificateSummary
import md.moldsign.core.PdfSignatureInspection
import md.moldsign.core.ValidationReport
import md.moldsign.core.Verdict
import java.io.ByteArrayOutputStream
import java.text.DateFormat

private val inspectionLock = Mutex()

private fun version(resolver: ContentResolver, document: PickedDocument): String? = runCatching {
    resolver.query(document.uri, arrayOf(DocumentsContract.Document.COLUMN_LAST_MODIFIED, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
        if (!cursor.moveToFirst()) return@use null
        val modified = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
        val size = cursor.getColumnIndex(OpenableColumns.SIZE)
        if (modified < 0 || cursor.isNull(modified) || cursor.getLong(modified) == 0L || size < 0) null
        else "${cursor.getLong(modified)}|${cursor.getLong(size)}"
    }
}.getOrNull()

private fun inspect(resolver: ContentResolver, document: PickedDocument): List<ValidationReport>? =
    md.moldsign.app.DemoMode.signatureReports(document.name) ?: read(resolver, document)

private fun read(resolver: ContentResolver, document: PickedDocument): List<ValidationReport>? = try {
    resolver.openInputStream(document.uri)?.use { source ->
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        while (true) {
            val read = source.read(buffer)
            if (read < 0) break
            require(output.size() <= 64 * 1024 * 1024 - read)
            output.write(buffer, 0, read)
        }
        PdfSignatureInspection.inspect(output.toByteArray())
    }
} catch (_: java.io.IOException) { null }
  catch (_: SecurityException) { null }
  catch (_: IllegalArgumentException) { null }
  catch (_: md.moldsign.core.CardError) { null }

/** Only a completed PDF inspection can produce the empty-signature label. Parsing stays off the UI thread. */
@Composable
internal fun ExistingPdfSignatures(document: PickedDocument, certificate: CertificateSummary? = null) {
    val resolver = LocalContext.current.contentResolver
    var reports by remember(document.uri) { mutableStateOf<List<ValidationReport>?>(null) }
    LaunchedEffect(document.uri) {
        var previous: String? = null
        var inspected = false
        var lastRead = 0L
        while (isActive) {
            val current = withContext(Dispatchers.IO) { version(resolver, document) }
            // Providers without revision metadata are refreshed on a bounded interval.
            if (!inspected || current != previous || current == null && android.os.SystemClock.elapsedRealtime() - lastRead > 10_000) {
                reports = null
                val result = inspectionLock.withLock { withContext(Dispatchers.IO) { inspect(resolver, document) } }
                val after = withContext(Dispatchers.IO) { version(resolver, document) }
                if (current == after) {
                    reports = result
                    previous = current
                    inspected = true
                    lastRead = android.os.SystemClock.elapsedRealtime()
                }
            }
            delay(2_000)
        }
    }
    var showsAll by remember(document.uri) { mutableStateOf(false) }
    var opened by remember(document.uri) { mutableStateOf<ValidationReport?>(null) }
    reports?.let { found -> ExistingSigners(found, certificate, showsAll, onShowAll = { showsAll = true }) { opened = it } }
    opened?.let { report ->
        FocusedTaskSheet(stringResource(R.string.file_signatures_existing), onDismiss = { opened = null }) {
            VerdictBadge(VerifyOutcome(listOf(report)))
            SignatureCard(report)
        }
    }
}

/** Below the choices for the new signature, so those are not read as belonging to an earlier one. */
@Composable
internal fun ExistingSigners(reports: List<ValidationReport>, certificate: CertificateSummary?, showsAll: Boolean, onShowAll: () -> Unit,
                             onOpen: (ValidationReport) -> Unit) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Column(Modifier.fillMaxWidth().testTag("sign.existing")) {
        HorizontalDivider(Modifier.padding(vertical = 8.dp), color = MaterialTheme.colorScheme.outlineVariant)
        if (reports.isEmpty()) {
            Text(stringResource(R.string.file_no_signature), style = MaterialTheme.typography.bodySmall, color = muted)
            return@Column
        }
        Row(Modifier.semantics(mergeDescendants = true) { heading() }, verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(R.string.file_signatures_existing), style = MaterialTheme.typography.labelLarge, color = muted)
            if (reports.size > 1) Surface(shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainerHighest) {
                Text("${reports.size}", Modifier.padding(horizontal = 8.dp, vertical = 1.dp), style = MaterialTheme.typography.labelMedium, color = muted)
            }
        }
        PdfSignatureInspection.visible(reports, showsAll).forEach { index -> ExistingSigner(reports[index], index) { onOpen(reports[index]) } }
        if (!showsAll && reports.size > PdfSignatureInspection.SHOWN_AT_FIRST) TextButton(onClick = onShowAll,
            contentPadding = PaddingValues(horizontal = 0.dp), modifier = Modifier.heightIn(min = 48.dp).testTag("sign.existing.all")) {
            Text(stringResource(R.string.file_signatures_all, reports.size))
        }
        if (PdfSignatureInspection.includes(certificate, reports)) Row(Modifier.padding(vertical = 4.dp).testTag("sign.existing.you"),
            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.Info, null, Modifier.size(18.dp), tint = muted)
            Text(stringResource(R.string.file_signed_by_you), style = MaterialTheme.typography.bodySmall, color = muted)
        }
    }
}

@Composable
private fun ExistingSigner(report: ValidationReport, index: Int, onOpen: () -> Unit) {
    val colors = LocalStatusColors.current
    val (icon, tint, title) = when (Verdict.of(listOf(report))) {
        Verdict.Valid -> Triple(Icons.Outlined.CheckCircle, colors.success, R.string.verdict_valid)
        Verdict.Invalid -> Triple(Icons.Outlined.ErrorOutline, colors.danger, R.string.verdict_invalid)
        else -> Triple(Icons.Outlined.WarningAmber, colors.warning, R.string.verdict_unconfirmed)
    }
    val sound = title == R.string.verdict_valid
    val status = stringResource(title)
    val locale = LocalConfiguration.current.locales.get(0)
    val dateTime = remember(locale) { DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT, locale) }
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onOpen)
        .semantics { if (sound) stateDescription = status }.testTag("sign.existing.signer.${index + 1}").padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(icon, null, Modifier.size(24.dp), tint = tint)
        Column(Modifier.weight(1f)) {
            Text(PdfSignatureInspection.signer(report) ?: stringResource(R.string.sig_unknown_signer),
                style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
            if (!sound) Text(status, style = MaterialTheme.typography.bodySmall, color = tint)
            PdfSignatureInspection.company(report)?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = muted) }
            (report.timestampTime ?: report.signingTime)?.let { Text(dateTime.format(it), style = MaterialTheme.typography.bodySmall, color = muted) }
        }
        Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, tint = muted)
    }
}

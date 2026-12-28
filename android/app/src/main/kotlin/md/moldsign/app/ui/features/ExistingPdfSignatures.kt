package md.moldsign.app.ui.features

import android.content.ContentResolver
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import md.moldsign.app.R
import md.moldsign.app.application.PickedDocument
import md.moldsign.core.PdfSignatureInspection
import md.moldsign.core.ValidationReport
import md.moldsign.core.Verdict
import java.io.ByteArrayOutputStream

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

private fun inspect(resolver: ContentResolver, document: PickedDocument): List<ValidationReport>? = try {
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
internal fun ExistingPdfSignatures(document: PickedDocument) {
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
    reports?.let { found ->
        Column {
            if (found.isEmpty()) Text(stringResource(R.string.file_no_signature), style = MaterialTheme.typography.bodySmall)
            found.forEach { report ->
                val status = stringResource(when (Verdict.of(listOf(report))) {
                    Verdict.Valid -> R.string.verdict_valid
                    Verdict.Invalid -> R.string.verdict_invalid
                    else -> R.string.verdict_unconfirmed
                })
                val signer = PdfSignatureInspection.signerLabel(report)
                Text(if (signer == null) status else stringResource(R.string.file_signed_by, signer) + " · " + status,
                    style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

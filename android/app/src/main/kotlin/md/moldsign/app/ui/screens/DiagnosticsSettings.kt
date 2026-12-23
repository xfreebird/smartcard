package md.moldsign.app.ui.screens

import android.content.ClipData
import android.content.ClipboardManager
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.FindInPage
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.launch
import md.moldsign.app.R
import md.moldsign.app.application.AppDiagnostics
import md.moldsign.app.presentation.MainViewModel

/**
 * Settings › Diagnostics: the log a person can send to the developer, and the report about a device the app does
 * not support yet (spec/diagnostics.md). Nothing leaves the phone unless the person shares it.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun DiagnosticsSettings(vm: MainViewModel, enabled: Boolean, onReport: () -> Unit) {
    val context = LocalContext.current
    val diagnostics = vm.diagnostics
    // The switch shows what is so: a log whose file could not be created is off, with the reason below it.
    var on by remember { mutableStateOf(diagnostics.isRecording) }
    var failed by remember { mutableStateOf(diagnostics.failedToStart) }
    var hasContent by remember { mutableStateOf(diagnostics.hasContent) }
    ListItem(
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        headlineContent = { Text(stringResource(R.string.diag_log)) },
        supportingContent = { Text(stringResource(R.string.diag_log_detail)) },
        trailingContent = {
            Switch(checked = on, enabled = enabled, modifier = Modifier.testTag("settings.diagnosticLog"), onCheckedChange = { value ->
                failed = !diagnostics.setEnabled(value)
                on = diagnostics.isRecording
                hasContent = diagnostics.hasContent
            })
        },
    )
    if (failed) Text(stringResource(R.string.diag_log_failed), style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.error,
        modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 8.dp).testTag("settings.diagnosticLog.failed"))
    // Only when there is a file to send or remove.
    if (hasContent) FlowRow(Modifier.padding(start = 8.dp, end = 8.dp, bottom = 8.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        TextButton(enabled = enabled, modifier = Modifier.testTag("settings.diagnosticLog.share"), onClick = {
            context.shareDocument(diagnostics.shareableLog(), AppDiagnostics.LOG_NAME, mime = "text/plain")
        }) {
            Icon(Icons.Outlined.Share, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.diag_share))
        }
        TextButton(enabled = enabled, modifier = Modifier.testTag("settings.diagnosticLog.delete"), onClick = {
            diagnostics.delete()
            hasContent = diagnostics.hasContent
            on = diagnostics.isRecording
            failed = diagnostics.failedToStart
        }) {
            Icon(Icons.Outlined.Delete, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.diag_delete))
        }
    }
    // Fictional cards have no device to read.
    if (vm.deviceReportAvailable) {
        SettingsDivider()
        ChoiceRow(Icons.Outlined.FindInPage, stringResource(R.string.diag_probe), modifier = Modifier.testTag("settings.deviceReport"), onClick = onReport)
    }
}

/** Reads the device in the reader with read-only commands and shows the report before anything is shared. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun DeviceReportContent(vm: MainViewModel, enabled: Boolean) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val report by vm.deviceReport.collectAsStateWithLifecycle()
    var failed by rememberSaveable { mutableStateOf(false) }
    var reading by remember { mutableStateOf(false) }
    Text(stringResource(R.string.diag_probe_detail), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    Button(enabled = enabled && !reading, modifier = Modifier.testTag("deviceReport.read"), onClick = {
        scope.launch {
            reading = true
            failed = false
            try {
                failed = vm.readDeviceReport() == null
            } finally {
                reading = false
            }
        }
    }) {
        if (reading) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp) else Text(stringResource(R.string.diag_probe_run))
    }
    if (failed) Text(stringResource(R.string.diag_probe_none), color = MaterialTheme.colorScheme.error,
        style = MaterialTheme.typography.bodyMedium, modifier = Modifier.testTag("deviceReport.failed"))
    report?.let { text ->
        // Long lines scroll sideways instead of wrapping: the report reads line by line.
        SelectionContainer {
            Text(text, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHighest, RoundedCornerShape(8.dp))
                    .horizontalScroll(rememberScrollState()).padding(12.dp).testTag("deviceReport.text"))
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilledTonalButton(modifier = Modifier.testTag("deviceReport.share"), onClick = {
                context.shareDocument(vm.diagnostics.shareableReport(text), AppDiagnostics.REPORT_NAME, mime = "text/plain")
            }) {
                Icon(Icons.Outlined.Share, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.diag_probe_share))
            }
            TextButton(modifier = Modifier.testTag("deviceReport.copy"), onClick = {
                context.getSystemService(ClipboardManager::class.java)
                    ?.setPrimaryClip(ClipData.newPlainText(AppDiagnostics.REPORT_NAME, text))
            }) {
                Icon(Icons.Outlined.ContentCopy, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.diag_copy))
            }
        }
    }
}

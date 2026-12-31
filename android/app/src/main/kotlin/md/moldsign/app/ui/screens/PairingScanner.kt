package md.moldsign.app.ui.screens

import android.Manifest
import android.content.pm.PackageManager
import android.view.TextureView
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.ContextCompat
import md.moldsign.app.R
import md.moldsign.app.phonesigner.PairingCodeCamera
import md.moldsign.app.ui.theme.LocalStatusColors

/**
 * Scans the connection code a computer shows (spec/phone-signer.md §3.1). The camera is asked for here, after
 * the screen said what it is used for; the phone's own Camera app opens the same code without it.
 *
 * @param onText the text of a code in view; false when it is not an eSemnBun connection code.
 */
@Composable
internal fun PairingScanner(onText: (String) -> Boolean, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val hasCamera = remember { context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY) }
    var granted by remember {
        mutableStateOf(ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED)
    }
    var refused by remember { mutableStateOf(false) }
    var unavailable by remember { mutableStateOf(!hasCamera) }
    var otherCode by remember { mutableStateOf(false) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        granted = allowed
        refused = !allowed
    }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize().testTag("scanner.screen"), color = MaterialTheme.colorScheme.surface) {
            Column(Modifier.safeDrawingPadding().verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally) {
                Row(Modifier.fillMaxWidth().padding(start = 24.dp, end = 12.dp, top = 8.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.computer_scan_title), style = MaterialTheme.typography.headlineSmall,
                        modifier = Modifier.weight(1f))
                    IconButton(onClick = onDismiss, modifier = Modifier.testTag("scanner.close")) {
                        Icon(Icons.Outlined.Close, stringResource(R.string.action_close))
                    }
                }
                Column(Modifier.widthIn(max = 560.dp).fillMaxWidth().padding(24.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    when {
                        unavailable -> Text(stringResource(R.string.computer_scan_unavailable), textAlign = TextAlign.Center,
                            modifier = Modifier.testTag("scanner.unavailable"))
                        granted -> {
                            CameraPreview(onText = { text -> if (!onText(text)) otherCode = true }, onFailure = { unavailable = true })
                            Text(stringResource(if (otherCode) R.string.computer_scan_other_code else R.string.computer_scan_hint),
                                textAlign = TextAlign.Center,
                                color = if (otherCode) LocalStatusColors.current.warning else MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        else -> {
                            Text(stringResource(R.string.computer_scan_camera_title), style = MaterialTheme.typography.titleMedium)
                            Text(stringResource(if (refused) R.string.computer_scan_camera_denied else R.string.computer_scan_camera_hint),
                                textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            if (refused) TextButton(onClick = { context.openAppSettings() }) { Text(stringResource(R.string.computer_open_settings)) }
                            else Button(onClick = { ask.launch(Manifest.permission.CAMERA) }, modifier = Modifier.testTag("scanner.allow")) {
                                Text(stringResource(R.string.action_allow))
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun CameraPreview(onText: (String) -> Unit, onFailure: () -> Unit) {
    val still = remember { md.moldsign.app.DemoMode.scannerStill() }
    if (still != null) return ScannerFrame { modifier ->
        androidx.compose.foundation.Image(still.asImageBitmap(), null, modifier,
            contentScale = androidx.compose.ui.layout.ContentScale.Crop)
    }
    val context = LocalContext.current
    val seen by rememberUpdatedState(onText)
    val failed by rememberUpdatedState(onFailure)
    val camera = remember { PairingCodeCamera(context, onText = { seen(it) }, onFailure = { failed() }) }
    DisposableEffect(camera) { onDispose { camera.close() } }
    ScannerFrame { modifier -> AndroidView(factory = { TextureView(it).also(camera::attach) }, modifier = modifier) }
}

@Composable
private fun ScannerFrame(content: @Composable (Modifier) -> Unit) {
    val window = LocalWindowInfo.current.containerSize
    val landscape = window.width > window.height
    // The sensor delivers 4:3 frames; on an upright phone they are shown turned, 3:4.
    Box(Modifier.fillMaxWidth().aspectRatio(if (landscape) 4f / 3f else 3f / 4f).clip(RoundedCornerShape(22.dp)).testTag("scanner.preview")) {
        content(Modifier.fillMaxSize())
    }
}

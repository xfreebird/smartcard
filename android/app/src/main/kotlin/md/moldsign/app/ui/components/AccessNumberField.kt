package md.moldsign.app.ui.components

import androidx.activity.result.PickVisualMediaRequest
import androidx.compose.foundation.layout.Row
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import md.moldsign.app.ui.screens.recognizeCAN
import md.moldsign.app.ui.screens.scanIdentityPhoto
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.PhotoCamera
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import md.moldsign.app.R

/**
 * The card access number (CAN) of a Romanian identity card: six digits printed on the front of the card. They
 * are typed, or read by the camera and shown for the person to check. [kept] says that this device keeps the
 * number with the saved card after the card accepted it.
 */
@Composable
internal fun AccessNumberField(number: String, onChange: (String) -> Unit, onScan: () -> Unit, modifier: Modifier = Modifier,
                               enabled: Boolean = true, kept: Boolean = false, imeAction: ImeAction = ImeAction.Next) {
    var refused by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var scanning by remember { mutableStateOf(false) }
    val photo = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            scanning = true
            try {
                val code = withTimeoutOrNull(15_000L) { recognizeCAN(scanIdentityPhoto(context, uri).orEmpty()) }
                refused = code == null
                if (code != null) onChange(code)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                refused = true
            } finally { scanning = false }
        }
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        refused = !granted
        if (granted) onScan()
    }
    val invalid = number.isNotEmpty() && !isSixDigits(number) && (number.length >= 6 || number.any { it !in '0'..'9' })
    OutlinedTextField(
        value = number,
        // Kept as typed or pasted: dropping characters could quietly change the number.
        onValueChange = { if (it.length <= 12) onChange(it) },
        singleLine = true, enabled = enabled && !scanning, isError = invalid,
        label = { Text(stringResource(R.string.ro_access_number)) },
        supportingText = {
            Text(stringResource(when {
                refused -> R.string.ro_can_manual
                kept && !invalid -> R.string.ro_access_number_kept
                else -> R.string.ro_access_number_format
            }), modifier = Modifier.testTag("pin.accessNumber.help"))
        },
        trailingIcon = {
            Row {
                IconButton(onClick = {
                    photo.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                }, enabled = enabled && !scanning, modifier = Modifier.testTag("pin.accessNumber.photo")) {
                    Icon(Icons.Outlined.PhotoLibrary, contentDescription = stringResource(R.string.eidui_choose))
                }
                IconButton(onClick = { refused = false; permission.launch(android.Manifest.permission.CAMERA) },
                    enabled = enabled && !scanning, modifier = Modifier.testTag("pin.accessNumber.scan")) {
                    Icon(Icons.Outlined.PhotoCamera, contentDescription = stringResource(R.string.ro_can_scan))
                }
            }
        },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = imeAction),
        modifier = modifier.fillMaxWidth().testTag("pin.accessNumber"),
    )
}

/** Six ASCII digits: the form of a Romanian card's access number. Its signing PIN has a rule of its own. */
internal fun isSixDigits(text: String) = text.length == 6 && text.all { it in '0'..'9' }

/** The most characters a Romanian card's signing PIN holds. */
internal const val ROMANIAN_PIN_MAXIMUM = 12

/**
 * The signing PIN of a Romanian identity card: six digits as the card is handed over, and as many as twelve
 * characters, letters and signs included, once its holder changed it. Printable ASCII only: that is what the
 * card is sent.
 */
internal fun isRomanianSigningPin(text: String) = text.length in 6..ROMANIAN_PIN_MAXIMUM && text.all { it.code in 0x20..0x7E }

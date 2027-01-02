package md.moldsign.app.ui.features

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import md.moldsign.app.presentation.MainViewModel
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import md.moldsign.app.R
import md.moldsign.app.application.StampPicture
import md.moldsign.app.application.StampPreferences
import md.moldsign.app.presentation.limitedReason
import md.moldsign.core.PdfSignatureReason
import md.moldsign.core.PdfStampEmblem

/** Standard, Approved, Endorsed, or the person's own words. */
@Composable
fun SignatureReasonPicker(reason: PdfSignatureReason, enabled: Boolean = true, onChange: (PdfSignatureReason) -> Unit) {
    var ownWords by rememberSaveable { mutableStateOf((reason as? PdfSignatureReason.Custom)?.text.orEmpty()) }
    PreferenceChoice(
        title = stringResource(R.string.stamp_reason),
        value = when (reason) {
            PdfSignatureReason.Standard -> "standard"
            PdfSignatureReason.Approved -> "approved"
            PdfSignatureReason.Endorsed -> "endorsed"
            is PdfSignatureReason.Custom -> "custom"
        },
        choices = listOf("standard" to stringResource(R.string.reason_standard), "approved" to stringResource(R.string.reason_approved),
            "endorsed" to stringResource(R.string.reason_endorsed), "custom" to stringResource(R.string.reason_custom)),
        enabled = enabled,
        modifier = Modifier.testTag("reason.kind"),
    ) { kind ->
        onChange(when (kind) {
            "approved" -> PdfSignatureReason.Approved
            "endorsed" -> PdfSignatureReason.Endorsed
            "custom" -> PdfSignatureReason.Custom(ownWords)
            else -> PdfSignatureReason.Standard
        })
    }
    if (reason is PdfSignatureReason.Custom) OutlinedTextField(
        value = ownWords,
        onValueChange = { typed ->
            ownWords = limitedReason(typed)
            onChange(PdfSignatureReason.Custom(ownWords))
        },
        label = { Text(stringResource(R.string.reason_custom_field)) },
        singleLine = true,
        enabled = enabled,
        modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 12.dp).testTag("reason.text"),
    )
}

/** The same file and single-photo pickers serve Settings and the per-document stamp editor. */
@Composable
fun StampPicturePicker(
    emblem: PdfStampEmblem,
    preferences: StampPreferences,
    enabled: Boolean = true,
    inSettings: Boolean = false,
    /** False for a Romanian identity card: its stamp never shows the Moldovan coat of arms. */
    arms: Boolean = true,
    onChange: (PdfStampEmblem) -> Unit,
) {
    val resolver = LocalContext.current.contentResolver
    val scope = rememberCoroutineScope()
    var refused by rememberSaveable { mutableStateOf(false) }
    var loading by remember { mutableStateOf(false) }
    var saved by remember(preferences) { mutableStateOf<PdfStampEmblem?>(null) }
    LaunchedEffect(preferences, emblem) {
        saved = withContext(Dispatchers.IO) { preferences.customPicture }
    }
    fun importPicture(uri: Uri?) {
        if (uri == null) return
        loading = true
        scope.launch {
            val selected = withContext(Dispatchers.IO) { StampPicture.read(resolver, uri) }
            refused = selected == null
            if (selected != null) onChange(selected)
            loading = false
        }
    }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument(), ::importPicture)
    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia(), ::importPicture)
    val custom = emblem is PdfStampEmblem.Svg || emblem is PdfStampEmblem.Raster
    val choices = mutableListOf("none" to stringResource(R.string.stamp_picture_none))
    if (arms) choices.add(0, "arms" to stringResource(R.string.stamp_picture_arms))
    if (custom || saved != null) choices += "custom" to stringResource(R.string.stamp_picture_file)
    choices += "file" to stringResource(R.string.stamp_picture_choose)
    choices += "photo" to stringResource(R.string.stamp_picture_photo)
    if (inSettings && saved != null) choices += "remove" to stringResource(R.string.stamp_picture_remove)
    PreferenceChoice(
        title = stringResource(R.string.stamp_picture),
        value = if (custom) "custom" else if (emblem == PdfStampEmblem.None || !arms) "none" else "arms",
        choices = choices,
        enabled = enabled && !loading,
        modifier = Modifier.testTag("stamp.picture"),
    ) { kind ->
        refused = false
        when (kind) {
            "none" -> onChange(PdfStampEmblem.None)
            "custom" -> saved?.let(onChange)
            "file" -> files.launch(StampPicture.mimeTypes)
            "photo" -> photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
            "remove" -> {
                loading = true
                scope.launch {
                    refused = !withContext(Dispatchers.IO) { preferences.removeCustomPicture() }
                    if (!refused) {
                        saved = null
                        if (custom) onChange(if (arms) PdfStampEmblem.CoatOfArms else PdfStampEmblem.None)
                    }
                    loading = false
                }
            }
            else -> onChange(if (arms) PdfStampEmblem.CoatOfArms else PdfStampEmblem.None)
        }
    }
    if (refused) Text(stringResource(R.string.stamp_picture_invalid), color = MaterialTheme.colorScheme.error,
        style = MaterialTheme.typography.bodySmall,
        modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp).testTag("stamp.picture.refused"))
}

/** The line "Signed with eSemnBun" at the bottom of the stamp. */
@Composable
fun StampAppLineSwitch(shown: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) {
    ListItem(
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        headlineContent = { Text(stringResource(R.string.stamp_app_line)) },
        trailingContent = { Switch(enabled = enabled, checked = shown, onCheckedChange = onChange, modifier = Modifier.testTag("stamp.appLine")) },
    )
}


/** Use the same preferences as the editor and website requests. Image validation touches disk. */
@Composable
fun StampImageSettings(vm: MainViewModel, enabled: Boolean) {
    val preferences = vm.stampPreferences
    val scope = rememberCoroutineScope()
    var emblem by remember(preferences) { mutableStateOf<PdfStampEmblem?>(null) }
    var showLine by remember(preferences) { mutableStateOf(preferences.showsAppName) }
    var saving by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    LaunchedEffect(preferences) {
        emblem = withContext(Dispatchers.IO) { preferences.emblem }
    }
    StampPicturePicker(emblem ?: PdfStampEmblem.CoatOfArms, preferences, enabled && !saving && emblem != null, inSettings = true) { selected ->
        saving = true
        scope.launch {
            val saved = withContext(Dispatchers.IO) {
                preferences.emblem = selected
                preferences.emblem
            }
            emblem = saved
            failed = saved != selected
            saving = false
        }
    }
    if (failed) Text(stringResource(R.string.stamp_picture_invalid), color = MaterialTheme.colorScheme.error,
        modifier = Modifier.padding(horizontal = 16.dp))
    StampAppLineSwitch(showLine, enabled) { checked ->
        preferences.showsAppName = checked
        showLine = checked
    }
}

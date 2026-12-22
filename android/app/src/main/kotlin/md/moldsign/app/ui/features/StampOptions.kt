package md.moldsign.app.ui.features

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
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

/** The coat of arms, nothing, or an SVG file of the person's own. */
@Composable
fun StampPicturePicker(emblem: PdfStampEmblem, preferences: StampPreferences, onChange: (PdfStampEmblem) -> Unit) {
    val resolver = LocalContext.current.contentResolver
    val scope = rememberCoroutineScope()
    var refused by rememberSaveable { mutableStateOf(false) }
    val chooser = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            // Size first, then the bytes, then the core's own check: off the main thread.
            val svg = withContext(Dispatchers.IO) { StampPicture.read(resolver, uri) }
            refused = svg == null
            if (svg != null) onChange(PdfStampEmblem.Svg(svg))
        }
    }
    val choose = { chooser.launch(arrayOf(StampPicture.MIME_TYPE)) }
    PreferenceChoice(
        title = stringResource(R.string.stamp_picture),
        value = when (emblem) {
            PdfStampEmblem.CoatOfArms -> "arms"
            PdfStampEmblem.None -> "none"
            is PdfStampEmblem.Svg -> "svg"
        },
        choices = listOf("arms" to stringResource(R.string.stamp_picture_arms), "none" to stringResource(R.string.stamp_picture_none),
            "svg" to stringResource(R.string.stamp_picture_file)),
        enabled = true,
        modifier = Modifier.testTag("stamp.picture"),
    ) { kind ->
        refused = false
        when (kind) {
            "none" -> onChange(PdfStampEmblem.None)
            // The file chosen last comes back without asking; the first time, the system's file picker opens.
            "svg" -> scope.launch {
                val saved = withContext(Dispatchers.IO) { preferences.pictureFile?.takeIf(PdfStampEmblem::canUse) }
                if (saved != null) onChange(PdfStampEmblem.Svg(saved)) else choose()
            }
            else -> onChange(PdfStampEmblem.CoatOfArms)
        }
    }
    if (emblem is PdfStampEmblem.Svg) TextButton(onClick = choose, modifier = Modifier.padding(horizontal = 8.dp).testTag("stamp.picture.choose")) {
        Text(stringResource(R.string.stamp_picture_choose))
    }
    if (refused) Text(stringResource(R.string.stamp_picture_invalid), color = MaterialTheme.colorScheme.error,
        style = MaterialTheme.typography.bodySmall,
        modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp).testTag("stamp.picture.refused"))
}

/** The line "Signed with eSemnBun" at the bottom of the stamp. */
@Composable
fun StampAppLineSwitch(shown: Boolean, onChange: (Boolean) -> Unit) {
    ListItem(
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        headlineContent = { Text(stringResource(R.string.stamp_app_line)) },
        trailingContent = { Switch(checked = shown, onCheckedChange = onChange, modifier = Modifier.testTag("stamp.appLine")) },
    )
}

package md.moldsign.app.ui.screens

import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.PersistableBundle
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import md.moldsign.app.R
import md.moldsign.core.IdentityDocument

/** Key the state, not only the job, so a changed or locked card never shows the old portrait. */
@Composable
internal fun rememberIdentityPortrait(document: IdentityDocument?): ImageBitmap? = key(document) {
    val context = LocalContext.current
    produceState<ImageBitmap?>(null) {
        if (document != null) value = withContext(Dispatchers.Default) {
            decodePortrait(context, document.portrait)?.asImageBitmap()
        }
    }.value
}

@Composable
internal fun IdentityValueRow(label: String, value: String, copyable: Boolean = true) {
    val context = LocalContext.current
    val copiedMessage = stringResource(R.string.eidui_copied, label)
    Row(
        Modifier.fillMaxWidth().padding(start = 16.dp, end = if (copyable) 4.dp else 16.dp).heightIn(min = 52.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(label, Modifier.weight(.42f).padding(vertical = 8.dp),
            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, Modifier.weight(.58f).padding(vertical = 8.dp), textAlign = TextAlign.End,
            style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
        if (copyable) IconButton(onClick = {
            val clip = ClipData.newPlainText(label, value)
            clip.description.extras = PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
            context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(clip)
            if (Build.VERSION.SDK_INT < 33) Toast.makeText(context,
                copiedMessage, Toast.LENGTH_SHORT).show()
        }) {
            Icon(Icons.Outlined.ContentCopy, stringResource(R.string.eidui_copy_value, label),
                Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
internal fun IdentityDialogBars() {
    val view = androidx.compose.ui.platform.LocalView.current
    val window = (view.parent as? androidx.compose.ui.window.DialogWindowProvider)?.window ?: return
    val light = MaterialTheme.colorScheme.surface.luminance() > 0.5f
    SideEffect {
        androidx.core.view.WindowCompat.getInsetsController(window, view).apply {
            isAppearanceLightStatusBars = light
            isAppearanceLightNavigationBars = light
        }
    }
}

@Composable
internal fun IdentityPreview(document: IdentityDocument, saved: Boolean, illustration: ImageBitmap? = null) {
    val portrait = illustration ?: rememberIdentityPortrait(document)
    val photo: @Composable ColumnScope.() -> Unit = {
        if (portrait != null) {
            Image(portrait, stringResource(R.string.eidui_photo_filename),
                Modifier.height(152.dp).aspectRatio(portrait.width.toFloat() / portrait.height).clip(RoundedCornerShape(14.dp)))
            if (saved) ExportPhoto(portrait)
        } else {
            Icon(Icons.Outlined.Portrait, null, Modifier.size(72.dp))
            Text(stringResource(R.string.eidui_photo_unavailable), style = MaterialTheme.typography.bodySmall)
        }
    }
    val details: @Composable () -> Unit = {
        val fields = listOfNotNull(
            R.string.eidui_name to (document.fullName ?: "${document.surname} ${document.givenNames}"),
            R.string.eidui_number to document.documentNumber,
            document.personalNumber?.let { (if (document.issuingState == "ROU") R.string.ro_cnp else R.string.eidui_personal) to it },
            R.string.eidui_birth to IdentityScan.displayDate(document.fullBirthDate ?: document.birthDate, birth = true),
            R.string.eidui_expiry to IdentityScan.displayDate(document.expiryDate),
            R.string.eidui_sex to document.sex,
            R.string.eidui_nationality to document.nationality,
            R.string.eidui_state to document.issuingState,
            document.birthPlace?.let { R.string.eidui_place to it },
            document.address?.let { R.string.eidui_address to it },
        ).filter { it.second.isNotBlank() }
        Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainerLow) {
            Column {
                fields.forEachIndexed { index, (label, value) ->
                    if (index > 0) HorizontalDivider(Modifier.padding(horizontal = 16.dp))
                    IdentityValueRow(stringResource(label), value, copyable = saved)
                }
            }
        }
    }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        if (maxWidth >= 520.dp) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                Column(Modifier.width(if (saved) 188.dp else 144.dp), horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(12.dp), content = photo)
                Box(Modifier.weight(1f)) { details() }
            }
        } else {
            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                photo()
                details()
            }
        }
    }
}

@Composable
private fun ExportPhoto(portrait: ImageBitmap) {
    var expanded by remember { mutableStateOf(false) }
    val name = stringResource(R.string.eidui_photo_filename) + ".png"
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    fun export(to: Uri?) {
        scope.launch {
            val success = withContext(Dispatchers.IO) {
                runCatching { savePortrait(context, portrait.asAndroidBitmap(), name, to) }.isSuccess
            }
            Toast.makeText(context, if (success) R.string.eidui_exported else R.string.eidui_export_error,
                Toast.LENGTH_SHORT).show()
        }
    }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("image/png")) {
        it?.let { uri -> export(uri) }
    }
    // Pre-Android 10, use a system save dialog starting in Pictures rather than requesting storage access.
    val pictures = rememberLauncherForActivityResult(remember {
        object : ActivityResultContracts.CreateDocument("image/png") {
            override fun createIntent(context: Context, input: String) =
                super.createIntent(context, input).putExtra(DocumentsContract.EXTRA_INITIAL_URI,
                    DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", "primary:Pictures"))
        }
    }) { it?.let { uri -> export(uri) } }
    Box {
        FilledTonalButton(
            onClick = { expanded = true },
            contentPadding = PaddingValues(horizontal = 14.dp, vertical = 10.dp),
        ) {
            Icon(Icons.Outlined.FileDownload, null, Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.eidui_export), textAlign = TextAlign.Center)
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            DropdownMenuItem(
                text = { Text(stringResource(R.string.eidui_export_files)) },
                leadingIcon = { Icon(Icons.Outlined.Folder, null) },
                onClick = { expanded = false; files.launch(name) },
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.eidui_export_photos)) },
                leadingIcon = { Icon(Icons.Outlined.PhotoLibrary, null) },
                onClick = {
                    expanded = false
                    if (Build.VERSION.SDK_INT >= 29) export(null) else pictures.launch(name)
                },
            )
        }
    }
}

private fun savePortrait(context: Context, bitmap: Bitmap, name: String, to: Uri?) {
    val resolver = context.contentResolver
    fun write(uri: Uri) {
        require(uri.scheme == "content")
        checkNotNull(resolver.openOutputStream(uri, "w")).use { check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
    }
    if (to != null) return write(to)
    check(Build.VERSION.SDK_INT >= 29)
    val values = ContentValues().apply {
        put(MediaStore.Images.Media.DISPLAY_NAME, name)
        put(MediaStore.Images.Media.MIME_TYPE, "image/png")
        put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/eSemnBun")
        put(MediaStore.Images.Media.IS_PENDING, 1)
    }
    val uri = checkNotNull(resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values))
    try {
        write(uri)
        values.clear()
        values.put(MediaStore.Images.Media.IS_PENDING, 0)
        check(resolver.update(uri, values, null, null) == 1)
    } catch (error: Exception) {
        resolver.delete(uri, null, null)
        throw error
    }
}

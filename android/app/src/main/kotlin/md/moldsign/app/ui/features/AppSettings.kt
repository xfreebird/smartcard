package md.moldsign.app.ui.features

import md.moldsign.app.ui.components.*

import md.moldsign.app.hostActivity

import androidx.appcompat.app.AppCompatDelegate
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.Icon
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.ui.Alignment
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.ui.graphics.Color
import androidx.compose.foundation.layout.padding
import androidx.compose.ui.unit.dp
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import md.moldsign.app.MainActivity
import md.moldsign.app.R
import md.moldsign.app.presentation.MainViewModel

/** Shared mobile preferences; locale and night mode apply to this application only. */
@Composable
fun AppearanceSettings(enabled: Boolean) {
    val activity = LocalContext.current.hostActivity() as? MainActivity
    val system = stringResource(R.string.settings_system)
    var language by remember { mutableStateOf(AppCompatDelegate.getApplicationLocales().get(0)?.language ?: "system") }
    val theme = activity?.themePreference ?: "system"
    PreferenceChoice(
        title = stringResource(R.string.settings_language),
        value = language,
        choices = listOf("system" to system, "ro" to "Română", "en" to "English", "ru" to "Русский"),
        enabled = enabled,
    ) { value ->
        language = value
        activity?.changeAppLanguage(value)
    }
    PreferenceChoice(
        title = stringResource(R.string.settings_theme),
        value = theme,
        choices = listOf("system" to system, "light" to stringResource(R.string.settings_light), "dark" to stringResource(R.string.settings_dark)),
        enabled = enabled,
    ) { activity?.changeAppTheme(it) }
}

@Composable
fun DocumentSettings(enabled: Boolean) {
    val context = LocalContext.current
    var widgetRecents by remember { mutableStateOf(md.moldsign.app.widget.DocumentsWidget.showsRecents(context)) }
    ListItem(
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        headlineContent = { Text(stringResource(R.string.widget_show_recents)) },
        supportingContent = { Text(stringResource(R.string.widget_recents_hint)) },
        trailingContent = { Switch(modifier = Modifier.testTag("settings.recents"), checked = widgetRecents, enabled = enabled, onCheckedChange = {
            widgetRecents = it
            context.getSharedPreferences("settings", android.content.Context.MODE_PRIVATE).edit()
                .putBoolean(md.moldsign.app.widget.DocumentsWidget.SHOW_RECENTS, it).apply()
            md.moldsign.app.widget.DocumentsWidget.refresh(context)
        }) },
    )
}

@Composable
fun BrowserSigningSettings(vm: MainViewModel, enabled: Boolean) {
    var browserStamps by remember { mutableStateOf(vm.browserStampsEnabled) }
    ListItem(
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        headlineContent = { Text(stringResource(R.string.stamp_browser)) },
        supportingContent = { Text(stringResource(R.string.stamp_batch_hint)) },
        trailingContent = {
            Switch(modifier = Modifier.testTag("settings.browserStamps"), checked = browserStamps, enabled = enabled, onCheckedChange = {
                browserStamps = it
                vm.browserStampsEnabled = it
            })
        },
    )

}

/** The reason for PDF signatures made without opening the stamp editor; a stamp carries its own. */
@Composable
fun SignatureReasonSettings(vm: MainViewModel, enabled: Boolean) {
    var reason by remember { mutableStateOf(vm.signatureReason) }
    SignatureReasonPicker(reason, enabled) {
        reason = it
        vm.signatureReason = it
    }
    Text(stringResource(R.string.reason_setting_detail), style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 14.dp))
}

/** Supported native token families keep a stable opt-out without an experimental label. */
@Composable
fun NativeTokenSettings(vm: MainViewModel, enabled: Boolean) {
    var tokens by remember { mutableStateOf(vm.nativeTokensEnabled) }
    ListItem(
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
        modifier = Modifier.testTag("settings.nativeTokens")
            .semantics(mergeDescendants = true) {}
            .toggleable(value = tokens, enabled = enabled, role = Role.Switch) {
                tokens = it
                vm.nativeTokensEnabled = it
            },
        headlineContent = { Text(stringResource(R.string.token_native_title)) },
        supportingContent = { Text(stringResource(R.string.token_native_detail), color = MaterialTheme.colorScheme.onSurface) },
        trailingContent = {
            Switch(checked = tokens, enabled = enabled, onCheckedChange = null)
        },
    )
}

@Composable
internal fun PreferenceChoice(title: String, value: String, choices: List<Pair<String, String>>, enabled: Boolean,
                              modifier: Modifier = Modifier, onSelect: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        ListItem(
        colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            modifier = modifier.fillMaxWidth().clickable(enabled = enabled) { expanded = true },
            headlineContent = { Text(title) },
            supportingContent = { Text(choices.firstOrNull { it.first == value }?.second ?: choices.first().second) },
        )
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            choices.forEach { (key, label) ->
                DropdownMenuItem(text = { Text(label) }, onClick = {
                    expanded = false
                    if (key != value) onSelect(key)
                })
            }
        }
    }
}


/** The current method is an icon, with a spoken name. The menu spells out each choice. */
@Composable
internal fun DefaultMethodSettings(vm: MainViewModel, enabled: Boolean) {
    val method by vm.signingMethod.collectAsStateWithLifecycle()
    val nfc = method == MainViewModel.SigningMethod.NFC
    var choosing by remember { mutableStateOf(false) }
    Box {
        ListItem(
            modifier = Modifier.testTag("settings.signingMethod")
                .clickable(enabled = enabled && vm.nfcAvailable) { choosing = true },
            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            leadingContent = { Icon(Icons.Outlined.Draw, null, tint = MaterialTheme.colorScheme.primary) },
            headlineContent = { Text(stringResource(R.string.home_signing_default_method)) },
            supportingContent = if (vm.nfcAvailable && !vm.demoMode) ({
                Text(stringResource(R.string.home_signing_shared_hint))
            }) else null,
            trailingContent = {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(if (nfc) Icons.Outlined.Nfc else Icons.Outlined.CreditCard,
                        stringResource(if (nfc) R.string.browser_nfc_method else R.string.browser_nfc_reader),
                        tint = MaterialTheme.colorScheme.primary)
                    if (vm.nfcAvailable) {
                        Spacer(Modifier.width(4.dp))
                        Icon(Icons.Outlined.UnfoldMore, null)
                    }
                }
            },
        )
        SigningMethodMenu(vm, enabled, choosing, "settings.method") { choosing = false }
    }
}

@Composable
internal fun SigningMethodMenu(vm: MainViewModel, enabled: Boolean, expanded: Boolean, tag: String, close: () -> Unit) {
    val selected by vm.signingMethod.collectAsStateWithLifecycle()
    DropdownMenu(expanded = expanded, onDismissRequest = close) {
        listOf(MainViewModel.SigningMethod.NFC, MainViewModel.SigningMethod.Reader).forEach { method ->
            val nfc = method == MainViewModel.SigningMethod.NFC
            DropdownMenuItem(
                text = { Text(stringResource(if (nfc) R.string.guided_contactless else R.string.guided_reader)) },
                leadingIcon = { Icon(if (nfc) Icons.Outlined.Nfc else Icons.Outlined.CreditCard, null) },
                trailingIcon = if (selected == method) ({ Icon(Icons.Outlined.Check, null) }) else null,
                enabled = enabled && (!nfc || vm.nfcAvailable),
                onClick = { vm.selectSigningMethod(method); close() },
                modifier = Modifier.testTag(if (nfc) "$tag.nfc" else "$tag.reader"),
            )
        }
    }
}

package md.moldsign.app.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Usb
import androidx.compose.material.icons.outlined.HelpOutline
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import md.moldsign.app.R
import md.moldsign.app.pin.TokenPinIdentity
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.presentation.tokenBrand
import md.moldsign.app.ui.features.NativeTokenSettings
import md.moldsign.app.ui.components.UsbTokenBrand

/** Native support has one setting; public saved identities stay removable with support off or no USB device. */
@Composable
internal fun UsbTokensScreen(vm: MainViewModel, enabled: Boolean, onBack: () -> Unit) {
    BackHandler(onBack = onBack)
    var pinHelp by remember { mutableStateOf(false) }
    if (pinHelp) TokenPinChangeHelp(onDismiss = { pinHelp = false })
    Column(Modifier.fillMaxSize().testTag("usb_tokens"), horizontalAlignment = Alignment.CenterHorizontally) {
        Row(Modifier.widthIn(max = 640.dp).fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack, modifier = Modifier.testTag("usb_tokens_back")) {
                Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.browser_back))
            }
            Text(stringResource(R.string.token_native_title), style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold)
        }
        Column(Modifier.widthIn(max = 640.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp)) {
            SettingsSection(stringResource(R.string.token_support_section)) {
                NativeTokenSettings(vm, enabled && !vm.demoMode)
                SettingsDivider()
                ChoiceRow(Icons.Outlined.HelpOutline, stringResource(R.string.token_pin_change_help_title),
                    caption = stringResource(R.string.token_pin_change_help_settings_detail),
                    onClick = { pinHelp = true }, modifier = Modifier.testTag("usb_tokens.pinChangeHelp"))
            }
            SettingsSection(stringResource(R.string.token_saved_pins_title)) {
                SavedTokenPinRows(vm, showEmpty = true)
            }
        }
    }
}

/** Shared by both management destinations; never contributes a USB identity to NFC/default-card choices. */
@Composable
internal fun SavedTokenPinRows(vm: MainViewModel, showEmpty: Boolean = false) {
    val pins by vm.savedPinIds.collectAsStateWithLifecycle()
    val certificates by vm.savedTokenCards.collectAsStateWithLifecycle()
    val tokens = remember(certificates) { certificates.associateBy { it.pinAccountId } }
    val accounts = remember(pins) { pins.mapNotNull { account -> TokenPinIdentity.parse(account)?.let { account to it } }.sortedBy { it.first } }
    var removing by remember { mutableStateOf<String?>(null) }
    var removingDescription by remember { mutableStateOf("") }
    if (showEmpty && accounts.isEmpty()) Text(stringResource(R.string.token_saved_pins_empty),
        style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(16.dp).testTag("usb_tokens_empty"))
    accounts.forEach { (account, identity) ->
        val token = tokens[account]
        val product = token?.tokenBrand?.product ?: (if (identity.family == "idprime") UsbTokenBrand.SAFENET else UsbTokenBrand.EPASS2003).product
        val title = token?.let { "$product · ${it.signingHolder}" } ?: product
        val role = stringResource(if (identity.role == "signature") R.string.token_saved_signature_pin else R.string.token_saved_user_pin)
        val detail = listOf(role, identity.certificateSha256.takeLast(8), stringResource(R.string.card_pin_saved)).joinToString(" · ")
        Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest,
            modifier = Modifier.fillMaxWidth().testTag("saved_token_$account")) {
            Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Icon(Icons.Outlined.Usb, null, tint = MaterialTheme.colorScheme.primary)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(title, style = MaterialTheme.typography.titleMedium)
                    Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                IconButton(onClick = { removingDescription = "$title\n$detail"; removing = account },
                    modifier = Modifier.testTag("saved_token_remove_$account")) {
                    Icon(Icons.Outlined.Delete, listOf(stringResource(R.string.eidui_pin_remove), title, role,
                        identity.certificateSha256.takeLast(8)).joinToString(" · "), tint = MaterialTheme.colorScheme.error)
                }
            }
        }
    }
    removing?.takeIf { it in pins }?.let { account ->
        ConfirmRemoval(Removal.Pin, enabled = true, hint = R.string.token_saved_pin_remove_hint,
            detail = removingDescription, onDismiss = { removing = null }) {
            vm.forgetPin(account)
        }
    }
}

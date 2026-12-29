package md.moldsign.app.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.Image
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Usb
import androidx.compose.material.icons.outlined.HelpOutline
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Badge
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontFamily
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
import md.moldsign.core.CertificateSummary
import md.moldsign.core.WalletCard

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
            ConnectedTokenRows(vm, enabled)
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
    accounts.forEachIndexed { index, (account, identity) ->
        if (index > 0) Spacer(Modifier.height(12.dp))
        val token = tokens[account]
        val product = token?.tokenBrand?.product ?: (if (identity.family == "idprime") UsbTokenBrand.SAFENET else UsbTokenBrand.EPASS2003).product
        val title = token?.let { "$product · ${it.signingHolder}" } ?: product
        val role = stringResource(if (identity.role == "signature") R.string.token_saved_signature_pin else R.string.token_saved_user_pin)
        val fingerprint = identity.certificateSha256.takeLast(8)
        val detail = listOf(role, fingerprint, stringResource(R.string.card_pin_saved)).joinToString(" · ")
        val brand = token?.tokenBrand ?: if (identity.family == "idprime") UsbTokenBrand.SAFENET else UsbTokenBrand.EPASS2003
        TokenRecordSurface(Modifier.testTag("saved_token_$account")) {
            TokenRecordHeader(brand, token?.signingHolder, Modifier.testTag("saved_token_header_$account"))
            Text(role, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium,
                color = MaterialTheme.colorScheme.onSurface)
            TokenFingerprint(fingerprint)
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Outlined.Lock, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(stringResource(R.string.card_pin_saved), style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f))
                IconButton(onClick = { removingDescription = "$title\n$detail"; removing = account },
                    modifier = Modifier.size(48.dp).testTag("saved_token_remove_$account")) {
                    Icon(Icons.Outlined.Delete, listOf(stringResource(R.string.eidui_pin_remove), title, role,
                        fingerprint).joinToString(" · "), tint = MaterialTheme.colorScheme.error)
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

/** Public metadata only. Reading this page never selects a signer, unlocks a PIN or touches the token. */
@Composable
private fun ConnectedTokenRows(vm: MainViewModel, enabled: Boolean) {
    val status by vm.status.collectAsStateWithLifecycle()
    val connected = status.wallet.cards.filter { card -> card.certificates.any { it.isUsbToken } }
    SettingsSection(stringResource(R.string.token_connected_devices_title)) {
        if (connected.isEmpty()) Text(stringResource(R.string.token_connected_devices_empty),
            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(16.dp).testTag("usb_tokens_connected_empty"))
        connected.forEachIndexed { index, card ->
            if (index > 0) Spacer(Modifier.height(12.dp))
            ConnectedTokenRecord(card, enabled && !status.busy)
        }
    }
}

@Composable
private fun ConnectedTokenRecord(card: WalletCard, enabled: Boolean) {
    val certificate = card.certificate?.takeIf { it.isUsbToken }
    val known = certificate ?: card.certificates.first { it.isUsbToken }
    val brand = known.tokenBrand ?: return
    var menu by remember(card.readerId, card.generation, certificate?.sha1Hex, enabled) { mutableStateOf(false) }
    var details by remember { mutableStateOf<CertificateSummary?>(null) }
    var help by remember { mutableStateOf<CertificateSummary?>(null) }
    TokenRecordSurface(Modifier.testTag("connected_token_${card.readerId}")) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
            TokenRecordHeader(brand, certificate?.signingHolder ?: card.readerName, Modifier.weight(1f))
            Box {
                IconButton(onClick = { menu = true }, enabled = enabled,
                    modifier = Modifier.size(48.dp).testTag("connected_token_options_${card.readerId}")) {
                    Icon(Icons.Outlined.MoreHoriz, stringResource(R.string.token_options))
                }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    if (certificate != null) DropdownMenuItem(
                        text = { Text(stringResource(R.string.token_details)) },
                        leadingIcon = { Icon(Icons.Outlined.Badge, null) }, enabled = enabled,
                        onClick = { menu = false; details = certificate })
                    DropdownMenuItem(text = { Text(stringResource(R.string.token_pin_change_not_implemented)) },
                        enabled = false, onClick = {})
                    if (certificate != null) DropdownMenuItem(
                        text = { Text(stringResource(R.string.token_pin_change_help_title)) },
                        leadingIcon = { Icon(Icons.Outlined.HelpOutline, null) }, enabled = enabled,
                        onClick = { menu = false; help = certificate })
                }
            }
        }
        if (certificate != null) {
            certificate.tokenPinHelpIdentity?.let { identity ->
                Text(stringResource(if (identity.role == "signature") R.string.token_saved_signature_pin else R.string.token_saved_user_pin),
                    style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
                TokenFingerprint(identity.certificateSha256.takeLast(8))
            }
        } else Text(stringResource(R.string.token_certificate_summary, card.certificates.size),
            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(card.readerName, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    details?.let { current ->
        FocusedTaskSheet(stringResource(R.string.token_details), onDismiss = { details = null }) { CardDetails(current) }
    }
    help?.let { current -> TokenPinChangeHelp(current, onDismiss = { help = null }) }
}

@Composable
private fun TokenRecordSurface(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant), modifier = modifier.fillMaxWidth()) {
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp), content = content)
    }
}

@Composable
private fun TokenRecordHeader(brand: UsbTokenBrand, holder: String?, modifier: Modifier = Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Surface(shape = RoundedCornerShape(12.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                Box(Modifier.size(76.dp, 52.dp).padding(8.dp), contentAlignment = Alignment.Center) {
                    Image(painterResource(brand.artwork), null, Modifier.fillMaxWidth().testTag("token.record.artwork"))
                }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text("${brand.maker} · ${stringResource(R.string.token_pin_scope_native)}", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(brand.product, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurface,
                    fontWeight = FontWeight.SemiBold)
            }
        }
        if (!holder.isNullOrBlank()) Text(holder, style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurface, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun TokenFingerprint(value: String) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Top) {
        Text(stringResource(R.string.cert_label_sha_256_fingerprint), style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f))
        Text(value.uppercase(), style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
            color = MaterialTheme.colorScheme.onSurface, softWrap = false)
    }
}

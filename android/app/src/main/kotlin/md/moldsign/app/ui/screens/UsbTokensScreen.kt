package md.moldsign.app.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Usb
import androidx.compose.material.icons.outlined.HelpOutline
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Password
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.LockOpen
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import md.moldsign.app.R
import md.moldsign.app.application.TokenPinTarget
import md.moldsign.app.pin.TokenPinIdentity
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.presentation.groupedFingerprint
import md.moldsign.app.presentation.tokenBrand
import md.moldsign.app.presentation.tokenPinReason
import md.moldsign.app.ui.theme.LocalStatusColors
import md.moldsign.app.ui.features.NativeTokenSettings
import md.moldsign.app.ui.components.UsbTokenBrand
import md.moldsign.core.CertificateSummary
import md.moldsign.core.WalletCard
import java.text.DateFormat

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
            Text(stringResource(R.string.token_list_title), style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.padding(horizontal = 16.dp))
            TokenRows(vm, enabled)
        }
    }
}

/** One physical token identity of the list: connected now, saved on this phone, or both. */
private data class TokenRow(val account: String?, val certificate: CertificateSummary?, val card: WalletCard?, val saved: Boolean) {
    val key = account ?: "${card?.readerId}:${certificate?.sha1Hex}"
}

/**
 * Connected tokens first, then those known only from a saved PIN. Reading the list never selects a signer, opens a
 * saved PIN or touches the token; a saved PIN stays removable with support off or no token connected.
 */
@Composable
private fun TokenRows(vm: MainViewModel, enabled: Boolean) {
    val pins by vm.savedPinIds.collectAsStateWithLifecycle()
    val certificates by vm.savedTokenCards.collectAsStateWithLifecycle()
    val status by vm.status.collectAsStateWithLifecycle()
    val rows = remember(pins, certificates, status.wallet) {
        val connected = status.wallet.cards.filter { it.problem == null }.flatMap { card -> card.certificates.filter { it.isUsbToken }
            .map { TokenRow(it.pinAccountId, it, card, it.pinAccountId in pins) } }.distinctBy { it.card?.readerId to it.key }
        val shown = connected.mapNotNull { it.account }.toSet()
        val known = certificates.associateBy { it.pinAccountId }
        val away = pins.filter { TokenPinIdentity.parse(it) != null && it !in shown }.sorted().map { TokenRow(it, known[it], null, true) }
        connected + away
    }
    var removing by remember { mutableStateOf<TokenRow?>(null) }
    val actions = rememberTokenPinActions()
    TokenPinActionSheets(vm, actions)
    if (rows.isEmpty()) Column(Modifier.fillMaxWidth().padding(24.dp).testTag("usb_tokens_empty"),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Outlined.Usb, null, Modifier.size(40.dp), tint = MaterialTheme.colorScheme.primary)
        Text(stringResource(R.string.token_list_empty_title), style = MaterialTheme.typography.titleMedium)
        Text(stringResource(R.string.token_list_empty), style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.Center,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        rows.forEach { row -> key(row.card?.readerId, row.key) { TokenRecord(vm, row, enabled, actions) { removing = row } } }
    }
    removing?.takeIf { it.account in pins }?.let { row ->
        val identity = TokenPinIdentity.parse(row.account!!)
        ConfirmRemoval(Removal.Pin, enabled = true, hint = R.string.token_saved_pin_remove_hint,
            detail = listOfNotNull(row.brand(identity)?.product, row.certificate?.signingHolder, identity?.let { stringResource(it.roleLabel) })
                .joinToString(" · "), onDismiss = { removing = null }) { vm.forgetPin(row.account) }
    }
}

private val TokenPinIdentity.roleLabel: Int
    get() = if (role == "signature") R.string.token_saved_signature_pin else R.string.token_saved_user_pin

private fun TokenRow.brand(identity: TokenPinIdentity?): UsbTokenBrand? = certificate?.tokenBrand
    ?: identity?.let { if (it.family == "idprime") UsbTokenBrand.SAFENET else UsbTokenBrand.EPASS2003 }

/** One token: who it belongs to, then its actions as ordinary rows. */
@Composable
private fun TokenRecord(vm: MainViewModel, row: TokenRow, enabled: Boolean, actions: TokenPinActions, onRemove: () -> Unit) {
    val identity = row.account?.let(TokenPinIdentity::parse)
    val brand = row.brand(identity) ?: return
    val certificate = row.certificate
    val target = if (row.card != null && certificate != null) TokenPinTarget(row.card, certificate) else null
    var more by remember(row.key) { mutableStateOf(false) }
    val signature = certificate?.usesSignaturePin ?: (identity?.role == "signature")
    val role = stringResource(if (signature) R.string.token_saved_signature_pin else R.string.token_saved_user_pin)
    Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        modifier = Modifier.fillMaxWidth().testTag(if (row.saved) "saved_token_${row.account}" else "connected_token_${row.key}")) {
        Column(Modifier.fillMaxWidth()) {
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                val until = certificate?.let { stringResource(R.string.token_valid_until, DateFormat.getDateInstance(DateFormat.MEDIUM).format(it.notAfter)) }
                TokenRecordHeader(brand, certificate?.signingHolder, role, until)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    TokenState(if (row.saved) Icons.Outlined.Lock else Icons.Outlined.LockOpen,
                        if (row.saved) R.string.card_pin_saved else R.string.token_pin_not_saved, if (row.saved) MaterialTheme.colorScheme.primary else null)
                    TokenState(Icons.Outlined.Usb, if (row.card != null) R.string.token_connected else R.string.token_not_connected,
                        if (row.card != null) LocalStatusColors.current.success else null)
                }
            }
            val reason = if (target != null) tokenPinReason(vm.tokenPinAvailability(target))
                else if (signature) R.string.token_change_signature_reason else R.string.token_change_connect
            SavedPinRow(Icons.Outlined.Password, R.string.token_change_pin_title, reason ?: R.string.token_change_pin_detail,
                enabled = enabled && target != null && reason == null, modifier = Modifier.testTag("token_change_pin_${row.key}")) {
                target?.let { actions.choose(TokenPinAction.Change, it) }
            }
            // An old record can lack its certificate. Its PIN can only be deleted.
            if (certificate != null && row.account != null) {
                val storable = vm.canSaveNewTokenPin
                if (row.saved) SavedPinRow(Icons.Outlined.Key, R.string.saved_pin_change_title,
                    if (storable) R.string.saved_pin_change_detail else R.string.eidui_biometric_setup, enabled = enabled && storable,
                    modifier = Modifier.testTag("saved_token_replace_${row.account}")) {
                    actions.open = TokenPinActions.Choice(TokenPinAction.Replace, certificate, row.card)
                } else SavedPinRow(Icons.Outlined.Key, R.string.token_save_pin, if (storable) null else R.string.eidui_biometric_setup,
                    enabled = enabled && storable, modifier = Modifier.testTag("token_save_pin_${row.key}")) {
                    actions.open = TokenPinActions.Choice(TokenPinAction.Save, certificate, row.card)
                }
            }
            if (row.saved) {
                // Tells two certificates of the same holder apart when the row is read aloud.
                val spoken = listOfNotNull(stringResource(R.string.pin_stored_delete), brand.product, certificate?.signingHolder, role,
                    identity?.certificateSha256?.takeLast(8)).joinToString(" · ")
                SavedPinRow(Icons.Outlined.Delete, R.string.pin_stored_delete, null, enabled = enabled, destructive = true,
                    modifier = Modifier.testTag("saved_token_remove_${row.account}").semantics { contentDescription = spoken }, onClick = onRemove)
            }
            SavedPinRow(Icons.Outlined.Info, R.string.token_more_details, null, enabled = true, modifier = Modifier.testTag("token_more_${row.key}"),
                trailing = if (more) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore) { more = !more }
            if (more) Column(Modifier.fillMaxWidth().padding(start = 56.dp, end = 16.dp, bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                identity?.let { TokenFingerprint(groupedFingerprint(it.certificateSha256)) }
                certificate?.let { DetailLine(R.string.card_issuer, it.issuerCommonName ?: it.issuerDn) }
                row.card?.let { DetailLine(R.string.card_reader, it.readerName) }
                if (row.saved) Text(stringResource(R.string.token_storage_details), style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

/** One full-width action of a saved PIN, below a divider. A row that is off says why in [detail]. */
@Composable
internal fun SavedPinRow(icon: ImageVector, title: Int, detail: Int?, enabled: Boolean, modifier: Modifier = Modifier,
                         destructive: Boolean = false, trailing: ImageVector? = null, onClick: () -> Unit) {
    val tint = (if (destructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary).copy(alpha = if (enabled) 1f else .45f)
    Column {
        SettingsDivider()
        ListItem(
            headlineContent = { Text(stringResource(title), color = if (destructive) tint
                else MaterialTheme.colorScheme.onSurface.copy(alpha = if (enabled) 1f else .45f)) },
            supportingContent = detail?.let { { Text(stringResource(it)) } },
            leadingContent = { Icon(icon, null, Modifier.size(24.dp), tint = tint) },
            trailingContent = trailing?.let { { Icon(it, null) } },
            colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            modifier = modifier.clickable(enabled = enabled, role = Role.Button, onClick = onClick))
    }
}

@Composable
private fun TokenState(icon: ImageVector, text: Int, active: Color?) {
    val color = active ?: MaterialTheme.colorScheme.onSurfaceVariant
    Surface(shape = CircleShape, color = color.copy(alpha = .12f), contentColor = color) {
        Row(Modifier.padding(horizontal = 10.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(icon, null, Modifier.size(14.dp))
            Text(stringResource(text), style = MaterialTheme.typography.labelMedium)
        }
    }
}

@Composable
private fun DetailLine(label: Int, value: String) = Text("${stringResource(label)}: $value", style = MaterialTheme.typography.bodySmall,
    color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
private fun TokenRecordHeader(brand: UsbTokenBrand, holder: String?, role: String, until: String?) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Surface(shape = RoundedCornerShape(12.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
            Box(Modifier.size(76.dp, 52.dp).padding(8.dp), contentAlignment = Alignment.Center) {
                Image(painterResource(brand.artwork), null, Modifier.fillMaxWidth().testTag("token.record.artwork"))
            }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(brand.product, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (!holder.isNullOrBlank()) Text(holder, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Text(role, style = MaterialTheme.typography.bodyMedium)
            until?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        }
    }
}

/** A certificate's whole SHA-256, already in groups. It can be selected and copied. */
@Composable
internal fun TokenFingerprint(value: String, modifier: Modifier = Modifier) {
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(stringResource(R.string.cert_label_sha_256_fingerprint), style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        SelectionContainer {
            Text(value, modifier = modifier, style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace))
        }
    }
}

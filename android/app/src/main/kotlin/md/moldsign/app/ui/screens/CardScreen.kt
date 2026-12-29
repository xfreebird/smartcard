package md.moldsign.app.ui.screens

import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import md.moldsign.app.R
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.ui.components.ConnectionGuide
import md.moldsign.app.ui.components.TokenOptionsButton
import md.moldsign.core.WalletCard
import md.moldsign.core.CertificateSummary

/** The action always belongs to the currently selected insertion, never an offline copy. */
@Composable
internal fun CardPinChangeAction(vm: MainViewModel, certificate: CertificateSummary?, enabled: Boolean, tag: String) {
    val status by vm.status.collectAsStateWithLifecycle()
    val cards by vm.signCards.collectAsStateWithLifecycle()
    val working by vm.working.collectAsStateWithLifecycle()
    val target = cards.selected.reader?.takeIf {
        certificate != null && it.certificate?.sha1Hex == certificate.sha1Hex &&
            it.certificate?.der.contentEquals(certificate.der) && vm.isCurrentPinChangeCard(it)
    }
    var changing by remember { mutableStateOf<WalletCard?>(null) }
    changing?.let {
        ChangePinSheet(vm, it, selected = it == target, idle = enabled && !working && !status.busy) { changing = null }
    }
    if (target != null) {
        OutlinedButton(onClick = { changing = target }, enabled = enabled && !working && !status.busy,
            modifier = Modifier.fillMaxWidth().testTag(tag)) {
            Icon(Icons.Outlined.Password, null)
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.pin_change_title))
        }
    }
}

/** The selected card owns secondary actions; changing a PIN is never a primary signing control. */
@Composable
internal fun SigningCardOptions(vm: MainViewModel, certificate: CertificateSummary?, enabled: Boolean,
                                onOpenTokenPins: () -> Unit = {}, onTokenFace: Boolean = false, modifier: Modifier = Modifier, onDetails: () -> Unit) {
    val cards by vm.signCards.collectAsStateWithLifecycle()
    val reader = cards.selected.reader
    val token = certificate?.isUsbToken == true || reader?.choices?.any { it.isUsbToken } == true
    val target = reader?.takeIf {
        certificate != null && it.certificate?.sha1Hex == certificate.sha1Hex &&
            it.certificate?.der.contentEquals(certificate.der) && vm.isCurrentPinChangeCard(it)
    }
    var expanded by remember(certificate?.sha1Hex, reader?.readerId, reader?.generation, enabled) { mutableStateOf(false) }
    var changing by remember { mutableStateOf<WalletCard?>(null) }
    var tokenHelp by remember { mutableStateOf<CertificateSummary?>(null) }
    changing?.let { ChangePinSheet(vm, it, selected = it == target, idle = enabled) { changing = null } }
    tokenHelp?.let { TokenPinChangeHelp(it, onDismiss = { tokenHelp = null }, onManageSavedPins = onOpenTokenPins) }
    if (certificate != null || reader != null) Box(
        modifier = modifier.then(if (onTokenFace) Modifier else Modifier.fillMaxWidth()), contentAlignment = Alignment.TopEnd) {
        Box {
            if (onTokenFace) TokenOptionsButton(enabled = enabled, onClick = { expanded = true })
            else IconButton(onClick = { expanded = true }, enabled = enabled, modifier = Modifier.testTag("sign.cardOptions")) {
                Icon(Icons.Outlined.MoreHoriz, stringResource(if (token) R.string.token_options else R.string.card_options))
            }
            DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                if (certificate != null) DropdownMenuItem(
                    text = { Text(stringResource(if (token) R.string.token_details else R.string.card_details_title)) },
                    leadingIcon = { Icon(Icons.Outlined.Badge, null) }, enabled = enabled,
                    onClick = { expanded = false; onDetails() }, modifier = Modifier.testTag("sign.cardDetails"))
                if (reader != null) DropdownMenuItem(
                    text = { Text(stringResource(if (token) R.string.token_reread else R.string.action_reread)) },
                    leadingIcon = { Icon(Icons.Outlined.Refresh, null) }, enabled = enabled,
                    onClick = { expanded = false; vm.rereadCards() }, modifier = Modifier.testTag("sign.reread"))
                if (target != null) DropdownMenuItem(
                    text = { Text(stringResource(R.string.pin_change_title)) },
                    leadingIcon = { Icon(Icons.Outlined.Password, null) }, enabled = enabled,
                    onClick = { expanded = false; changing = target }, modifier = Modifier.testTag("sign.changePin"))
                if (token) DropdownMenuItem(
                    text = { Text(stringResource(R.string.token_pin_change_not_implemented)) },
                    leadingIcon = { Icon(Icons.Outlined.Password, null) }, enabled = false,
                    onClick = {}, modifier = Modifier.testTag("sign.tokenChangePin.notImplemented"))
                if (certificate?.tokenPinHelpIdentity != null) DropdownMenuItem(
                    text = { Text(stringResource(R.string.token_pin_change_help_title)) },
                    leadingIcon = { Icon(Icons.Outlined.HelpOutline, null) }, enabled = enabled,
                    onClick = { expanded = false; tokenHelp = certificate }, modifier = Modifier.testTag("sign.tokenPinChangeHelp"))
            }
        }
    }
}

/** Help is shared between Sign and Settings and never requests an identity read. */
@Composable
internal fun SigningHelpContent(vm: MainViewModel, nfc: Boolean) {
    val status by vm.status.collectAsStateWithLifecycle()
    val signCards by vm.signCards.collectAsStateWithLifecycle()
    val working by vm.working.collectAsStateWithLifecycle()
    val reader = if (nfc) null else signCards.selected.reader
    val certificate = signCards.selected.certificate
    val detailsTitle = if (certificate?.isUsbToken == true) R.string.token_details else R.string.card_details_title
    var details by remember(certificate?.sha1Hex) { mutableStateOf(false) }
    val pinCard = reader?.takeIf(vm::isCurrentPinChangeCard)
    val idle = !working && !status.busy
    var changingPin by remember { mutableStateOf<WalletCard?>(null) }
    changingPin?.let { target ->
        ChangePinSheet(vm, target, selected = target == pinCard, idle = idle) { changingPin = null }
    }
    if (nfc) NfcHelpContent() else ConnectionGuide()
    HorizontalDivider()
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Text(stringResource(R.string.home_card_problems), style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.testTag("signing.help.cardProblems"))
        if (nfc) CardHelpTip(Icons.Outlined.Nfc, R.string.home_nfc_one_card)
        else CardHelpTip(Icons.Outlined.Refresh, R.string.home_reinsert)
        CardHelpTip(Icons.Outlined.Lock, R.string.home_pin_lock)
        CardHelpTip(Icons.Outlined.AccountBalance, R.string.home_pin_unblock)
        if (certificate != null) {
            TextButton(onClick = { details = true }, modifier = Modifier.testTag("help.cardDetails")) {
                Icon(Icons.Outlined.Badge, null)
                Spacer(Modifier.width(8.dp))
                Text(stringResource(detailsTitle))
            }
            // Over NFC the card could leave the field between commands.
            if (pinCard != null) {
                TextButton(onClick = { changingPin = pinCard }, enabled = idle,
                    modifier = Modifier.testTag("card.pin.change")) {
                    Icon(Icons.Outlined.Password, null)
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.pin_change_title))
                }
            }
            if (details) FocusedTaskSheet(stringResource(detailsTitle), onDismiss = { details = false }) {
                CardDetails(certificate, readerName = reader?.readerName)
            }
        }
    }
}

@Composable
private fun CardHelpTip(icon: ImageVector, text: Int) {
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(icon, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.primary)
        Text(stringResource(text), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

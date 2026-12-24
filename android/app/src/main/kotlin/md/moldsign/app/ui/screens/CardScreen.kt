package md.moldsign.app.ui.screens

import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import md.moldsign.app.R
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.ui.components.ConnectionGuide
import md.moldsign.core.WalletCard

/** Help is shared between Sign and Settings and never requests an identity read. */
@Composable
internal fun SigningHelpContent(vm: MainViewModel, nfc: Boolean) {
    val status by vm.status.collectAsStateWithLifecycle()
    val identity by vm.nfcIdentity.collectAsStateWithLifecycle()
    val working by vm.working.collectAsStateWithLifecycle()
    val reader = if (nfc) null else status.wallet.selectedCard
    val certificate = if (nfc) identity else reader?.certificate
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
                Text(stringResource(R.string.card_details_title))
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
            if (details) FocusedTaskSheet(stringResource(R.string.card_details_title), onDismiss = { details = false }) {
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

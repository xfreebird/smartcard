package md.moldsign.app.ui.screens

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import md.moldsign.app.R
import md.moldsign.app.pin.TokenPinIdentity
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.ui.components.UsbTokenBrand
import md.moldsign.core.CertificateSummary

/** Public identity only. Help neither changes a token nor removes or reads a saved credential. */
internal val CertificateSummary.tokenPinHelpIdentity: TokenPinIdentity?
    get() = pinAccountId?.let(TokenPinIdentity::parse)

@Composable
internal fun TokenPinChangeHelp(certificate: CertificateSummary? = null, onDismiss: () -> Unit,
                               onManageSavedPins: (() -> Unit)? = null) {
    val identity = certificate?.tokenPinHelpIdentity
    FocusedTaskSheet(stringResource(R.string.token_pin_change_help_title), scrollable = false, onDismiss = onDismiss) {
        Column(Modifier.fillMaxWidth().heightIn(max = (LocalConfiguration.current.screenHeightDp * .65f).dp)
            .testTag("token.pinChangeHelp")) {
            Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(24.dp)
                .testTag("token.pinChangeHelp.scroll"), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                if (identity != null) {
                    val product = if (identity.family == "idprime") UsbTokenBrand.SAFENET.product else UsbTokenBrand.EPASS2003.product
                    val role = stringResource(if (identity.role == "signature") R.string.token_saved_signature_pin else R.string.token_saved_user_pin)
                    Column(Modifier.testTag("token.pinChangeHelp.identity"), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("$product · $role", style = MaterialTheme.typography.titleMedium)
                        Text(certificate.signingHolder, style = MaterialTheme.typography.bodyMedium)
                        Text("${stringResource(R.string.cert_label_sha_256_fingerprint)} · ${identity.certificateSha256.takeLast(8)}",
                            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.testTag("token.pinChangeHelp.fingerprint"))
                    }
                }
                Text(stringResource(R.string.token_pin_change_help_detail))
                if (identity == null || identity.family == "epass2003") Text(stringResource(R.string.token_pin_change_help_epass))
                if (identity == null || identity.family == "idprime") {
                    Text(stringResource(when (identity?.role) {
                        "user" -> R.string.token_pin_change_help_safenet_user
                        "signature" -> R.string.token_pin_change_help_safenet_signature
                        else -> R.string.token_pin_change_help_safenet
                    }))
                    Text(stringResource(R.string.token_pin_change_help_linked))
                }
                Text(stringResource(R.string.token_pin_change_help_saved))
            }
            if (identity != null && onManageSavedPins != null) {
                HorizontalDivider()
                TextButton(onClick = { onDismiss(); onManageSavedPins() }, modifier = Modifier.fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 8.dp).testTag("token.pinChangeHelp.manage")) {
                    Text(stringResource(R.string.token_manage_saved_pins))
                }
            }
        }
    }
}

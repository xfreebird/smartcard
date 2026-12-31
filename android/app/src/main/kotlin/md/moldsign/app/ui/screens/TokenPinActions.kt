package md.moldsign.app.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.HelpOutline
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.LockReset
import androidx.compose.material.icons.outlined.Password
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import md.moldsign.app.R
import md.moldsign.app.application.TokenPinChangeAvailability
import md.moldsign.app.application.TokenPinChanger
import md.moldsign.app.application.TokenPinTarget
import md.moldsign.app.hostActivity
import md.moldsign.app.pin.pinAccountId
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.presentation.sha256Groups
import md.moldsign.app.presentation.tokenBrand
import md.moldsign.app.presentation.tokenPinReason
import md.moldsign.app.ui.components.PinVisibilityButton
import md.moldsign.app.ui.components.ProtectShownPin
import md.moldsign.app.ui.components.pinFieldSemantics
import md.moldsign.app.ui.components.pinTransformation
import md.moldsign.core.CertificateSummary
import md.moldsign.core.WalletCard

internal enum class TokenPinAction { Change, Save, Replace, Delete, Help }

/** What was chosen for a token. It outlives the menu or row, and stays with the insertion it was chosen for. */
internal class TokenPinActions {
    /** [card] is null for a token that is known only from its saved PIN. */
    data class Choice(val action: TokenPinAction, val certificate: CertificateSummary, val card: WalletCard?)
    var open by mutableStateOf<Choice?>(null)
    fun choose(action: TokenPinAction, target: TokenPinTarget) { open = Choice(action, target.certificate, target.card) }
}

@Composable
internal fun rememberTokenPinActions(): TokenPinActions = remember { TokenPinActions() }

/** The certificate whose PIN a token's menu is about: the chosen one, else one that uses the shared user PIN. */
internal fun WalletCard.tokenPinTarget(chosen: CertificateSummary?): TokenPinTarget? =
    (chosen?.takeIf { it.isUsbToken } ?: certificates.filter { it.isUsbToken }.let { all -> all.firstOrNull { !it.usesSignaturePin } ?: all.firstOrNull() })
        ?.let { TokenPinTarget(this, it) }

/** The PIN part of a token's "…" menu: the same items in the same order on the face, in lists and in the browser. */
@Composable
internal fun TokenPinMenuItems(vm: MainViewModel, target: TokenPinTarget, enabled: Boolean, onChoose: (TokenPinAction) -> Unit) {
    val pins by vm.savedPinIds.collectAsStateWithLifecycle()
    val account = target.certificate.pinAccountId
    val availability = vm.tokenPinAvailability(target)
    val reason = tokenPinReason(availability)
    DropdownMenuItem(
        text = {
            Column {
                Text(stringResource(R.string.token_change_pin))
                if (reason != null) Text(stringResource(reason), style = MaterialTheme.typography.bodySmall)
            }
        },
        leadingIcon = { Icon(Icons.Outlined.Password, null) }, enabled = enabled && availability == TokenPinChangeAvailability.Available,
        onClick = { onChoose(TokenPinAction.Change) }, modifier = Modifier.testTag("token.changePin"))
    PukMenuItem()
    if (account != null && account in pins) {
        DropdownMenuItem(
            text = { Text(stringResource(R.string.saved_pin_change)) }, leadingIcon = { Icon(Icons.Outlined.Key, null) },
            enabled = enabled && vm.canSaveNewTokenPin,
            onClick = { onChoose(TokenPinAction.Replace) }, modifier = Modifier.testTag("token.replacePin"))
        DropdownMenuItem(
            text = { Text(stringResource(R.string.pin_stored_delete)) }, leadingIcon = { Icon(Icons.Outlined.Delete, null) }, enabled = enabled,
            onClick = { onChoose(TokenPinAction.Delete) }, modifier = Modifier.testTag("token.deletePin"))
    } else DropdownMenuItem(
        text = { Text(stringResource(R.string.token_save_pin)) }, leadingIcon = { Icon(Icons.Outlined.Key, null) },
        enabled = enabled && account != null && vm.canSaveNewTokenPin,
        onClick = { onChoose(TokenPinAction.Save) }, modifier = Modifier.testTag("token.savePin"))
    DropdownMenuItem(
        text = { Text(stringResource(R.string.token_pin_help)) }, leadingIcon = { Icon(Icons.Outlined.HelpOutline, null) }, enabled = enabled,
        onClick = { onChoose(TokenPinAction.Help) }, modifier = Modifier.testTag("sign.tokenPinChangeHelp"))
}

/** A new PIN set with the PUK is planned for cards and tokens; the item says so and does nothing. */
@Composable
internal fun PukMenuItem() = DropdownMenuItem(
    text = { Text(stringResource(R.string.pin_puk_not_implemented)) }, leadingIcon = { Icon(Icons.Outlined.LockReset, null) },
    enabled = false, onClick = {}, modifier = Modifier.testTag("pin.puk.notImplemented"))

/** The sheets and dialogs of [actions]. Place it on the page: menus close and saved rows go away while a form is open. */
@Composable
internal fun TokenPinActionSheets(vm: MainViewModel, actions: TokenPinActions, onManageSavedPins: (() -> Unit)? = null) {
    val (action, certificate, card) = actions.open ?: return
    val close = { actions.open = null }
    val account = certificate.pinAccountId
    when (action) {
        TokenPinAction.Change -> if (card != null) ChangeTokenPinSheet(vm, remember(card, certificate) { TokenPinTarget(card, certificate) }, close)
        TokenPinAction.Save -> SaveTokenPinDialog(vm, certificate, replacing = false, close)
        TokenPinAction.Replace -> SaveTokenPinDialog(vm, certificate, replacing = true, close)
        TokenPinAction.Help -> TokenPinChangeHelp(certificate, onDismiss = close, onManageSavedPins = onManageSavedPins)
        TokenPinAction.Delete -> if (account != null) ConfirmRemoval(Removal.Pin, enabled = true, hint = R.string.token_saved_pin_remove_hint,
            detail = listOfNotNull(certificate.tokenBrand?.product, certificate.signingHolder).joinToString(" · "),
            onDismiss = close) { vm.forgetPin(account) }
    }
}

/**
 * Stores a typed PIN without signing. The token is not asked: the text says so. [replacing] writes over the PIN saved
 * for this certificate, which is never read or shown, and asks for the new one twice.
 */
@Composable
private fun SaveTokenPinDialog(vm: MainViewModel, certificate: CertificateSummary, replacing: Boolean, onDismiss: () -> Unit) {
    val activity = LocalContext.current.hostActivity() as? FragmentActivity
    val scope = rememberCoroutineScope()
    // Captured before the PIN is typed: a deletion or a device lock in between wins.
    val approval = remember(vm, certificate) { vm.unlockedPinSaveAuthority() }
    val lock by vm.identityLockGeneration.collectAsStateWithLifecycle()
    val openedAt = remember(vm) { vm.identityLockGeneration.value }
    val pins by vm.savedPinIds.collectAsStateWithLifecycle()
    val withdrawn = lock != openedAt || (replacing && certificate.pinAccountId !in pins)
    var repeated by remember { mutableStateOf("") }
    var pin by remember { mutableStateOf("") }
    var visible by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    DisposableEffect(Unit) { onDispose { pin = ""; repeated = "" } }
    LaunchedEffect(withdrawn, busy) { if (withdrawn && !busy) onDismiss() }
    val mismatch = replacing && repeated.length >= pin.length && repeated.isNotEmpty() && repeated != pin
    val valid = !busy && !withdrawn && activity != null && TokenPinChanger.acceptsFormat(certificate, pin.toCharArray()) &&
        (!replacing || repeated == pin)
    val help = if (certificate.isEPass2003) R.string.token_epass_pin_hint
        else if (certificate.usesSignaturePin) R.string.token_safenet_signature_pin_hint else R.string.token_safenet_pin_hint
    val keyboard = if (certificate.isEPass2003) KeyboardType.Password else KeyboardType.NumberPassword
    val save = {
        val host = activity
        if (valid && host != null) {
            val chars = pin.toCharArray()
            pin = ""
            repeated = ""
            visible = false
            busy = true
            scope.launch {
                val saved = try {
                    if (replacing) vm.replaceTokenPin(host, certificate, chars, approval) else vm.setTokenPin(host, certificate, chars, approval)
                } catch (error: CancellationException) { throw error } catch (_: Exception) { false }
                busy = false
                failed = !saved
                if (saved) onDismiss()
            }
        }
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        // As wide as the screen allows: the whole fingerprint is in here.
        properties = DialogProperties(securePolicy = SecureFlagPolicy.SecureOn, usePlatformDefaultWidth = false),
        modifier = Modifier.padding(horizontal = 24.dp).testTag("token.savePin.dialog"),
        title = { Text(stringResource(if (replacing) R.string.saved_pin_change_title else R.string.token_save_pin)) },
        text = {
            ProtectShownPin(visible)
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(listOfNotNull(certificate.tokenBrand?.product, certificate.signingHolder).joinToString(" · "),
                    style = MaterialTheme.typography.titleSmall)
                certificate.sha256Groups?.let { TokenFingerprint(it) }
                if (replacing) Text(stringResource(R.string.saved_pin_change_detail), fontWeight = FontWeight.SemiBold)
                Text(stringResource(R.string.token_save_pin_hint))
                OutlinedTextField(pin, { pin = it; failed = false }, singleLine = true, enabled = !busy,
                    label = { Text(stringResource(help)) }, isError = failed,
                    supportingText = if (failed) ({ Text(stringResource(R.string.token_save_pin_failed)) }) else null,
                    visualTransformation = pinTransformation(visible),
                    trailingIcon = { PinVisibilityButton(visible, !busy) { visible = !visible } },
                    keyboardOptions = KeyboardOptions(imeAction = if (replacing) ImeAction.Next else ImeAction.Done, keyboardType = keyboard),
                    keyboardActions = KeyboardActions(onDone = { save() }),
                    modifier = Modifier.fillMaxWidth().testTag("token.savePin.field").pinFieldSemantics(pin.length))
                if (replacing) OutlinedTextField(repeated, { repeated = it; failed = false }, singleLine = true, enabled = !busy,
                    label = { Text(stringResource(R.string.pin_new_repeat)) }, isError = mismatch,
                    supportingText = if (mismatch) ({ Text(stringResource(R.string.pin_change_mismatch)) }) else null,
                    visualTransformation = pinTransformation(visible),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done, keyboardType = keyboard),
                    keyboardActions = KeyboardActions(onDone = { save() }),
                    modifier = Modifier.fillMaxWidth().testTag("token.savePin.repeat").pinFieldSemantics(repeated.length))
            }
        },
        confirmButton = {
            TextButton(onClick = save, enabled = valid, modifier = Modifier.testTag("token.savePin.confirm")) {
                Text(stringResource(R.string.eidui_save))
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) } },
    )
}

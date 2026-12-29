package md.moldsign.app.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.launch
import md.moldsign.app.R
import md.moldsign.app.hostActivity
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.presentation.MainViewModel.PinChangeOutcome
import md.moldsign.app.presentation.isFinal
import md.moldsign.app.presentation.pinChangeLines
import md.moldsign.app.presentation.pinChangeStepText
import md.moldsign.core.CardPinRules
import md.moldsign.core.PinChangeError
import md.moldsign.core.PinChangeStep
import md.moldsign.core.WalletCard

/**
 * Change the PIN of the card in the reader: the current PIN, the new one twice, then the card's own steps.
 * The PINs live only in this sheet while it is open.
 */
@Composable
fun ChangePinSheet(vm: MainViewModel, card: WalletCard, selected: Boolean, idle: Boolean, onDismiss: () -> Unit) {
    val step by vm.pinChangeStep.collectAsStateWithLifecycle()
    val activity = LocalContext.current.hostActivity() as? FragmentActivity
    val scope = rememberCoroutineScope()
    val approval = remember(vm, card.readerId, card.generation) { vm.pinSaveAuthority() }
    var current by remember { mutableStateOf("") }
    var new by remember { mutableStateOf("") }
    var repeated by remember { mutableStateOf("") }
    var running by remember { mutableStateOf(false) }
    var outcome by remember { mutableStateOf<PinChangeOutcome?>(null) }
    val final = outcome?.isFinal == true || (!selected && !running)
    // Never move the typed PINs to a different reader or a newly inserted card.
    LaunchedEffect(selected, running) {
        if (!selected && !running) {
            current = ""
            new = ""
            repeated = ""
            if (outcome == null) outcome = PinChangeOutcome.Unavailable
        }
    }

    val hint = when {
        new.length == CardPinRules.LENGTH && new == current -> R.string.pin_change_same
        repeated.isNotEmpty() && repeated.length >= new.length && repeated != new -> R.string.pin_change_mismatch
        current.isNotEmpty() && current.length < CardPinRules.LENGTH && new.isNotEmpty() -> R.string.pin_change_current_length
        else -> null
    }
    val canSubmit = selected && idle && !running && activity != null && CardPinRules.isChangeableCurrent(current.toCharArray()) &&
        CardPinRules.isValidNew(new.toCharArray()) && new == repeated && new != current

    // The sheet stays while the card is at work: the change is never abandoned half-way by a swipe.
    FocusedTaskSheet(stringResource(R.string.pin_change_title), onDismiss = { if (!running) onDismiss() }) {
        Column(Modifier.fillMaxWidth().testTag("pinChange.sheet"), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            outcome?.let { PinChangeResult(it) }
            if (!final) {
                Text(stringResource(R.string.pin_change_intro), style = MaterialTheme.typography.bodyMedium)
                PinChangeField(current, R.string.pin_change_current, !running, "pinChange.current", digitsOnly = false) { current = it }
                PinChangeField(new, R.string.pin_change_new, !running, "pinChange.new", digitsOnly = true) { new = it }
                PinChangeField(repeated, R.string.pin_change_repeat, !running, "pinChange.repeat", digitsOnly = true) { repeated = it }
                hint?.let {
                    Text(stringResource(it), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall,
                        modifier = Modifier.testTag("pinChange.hint"))
                }
                if (running) Row(Modifier.semantics { liveRegion = LiveRegionMode.Polite }.testTag("pinChange.progress"),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                    Text(pinChangeStepText(step ?: PinChangeStep.CheckingCard))
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically) {
                if (final) {
                    Button(onClick = onDismiss, modifier = Modifier.testTag("pinChange.close")) { Text(stringResource(R.string.action_close)) }
                } else {
                    TextButton(onClick = onDismiss, enabled = !running, modifier = Modifier.testTag("pinChange.cancel")) {
                        Text(stringResource(R.string.action_cancel))
                    }
                    Button(enabled = canSubmit, modifier = Modifier.testTag("pinChange.submit"), onClick = {
                        val host = activity ?: return@Button
                        running = true
                        outcome = null
                        scope.launch {
                            val result = vm.changeCardPin(host, card, current.toCharArray(), new.toCharArray(), approval)
                            running = false
                            outcome = result
                            if (result.isFinal) { current = ""; new = ""; repeated = "" }
                            // The typed current PIN was refused: it is typed again, never sent again as it is.
                            else if (result is PinChangeOutcome.Stopped && result.error is PinChangeError.WrongPin) current = ""
                        }
                    }) { Text(stringResource(R.string.pin_change_title)) }
                }
            }
        }
    }
}

@Composable
private fun PinChangeField(value: String, label: Int, enabled: Boolean, tag: String, digitsOnly: Boolean, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = value,
        onValueChange = { typed ->
            if (typed.length <= CardPinRules.LENGTH && typed.all { if (digitsOnly) it in '0'..'9' else it.code in 0x21..0x7E }) onChange(typed)
        },
        enabled = enabled, singleLine = true, label = { Text(stringResource(label)) },
        visualTransformation = PasswordVisualTransformation(),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
        modifier = Modifier.fillMaxWidth().testTag(tag),
    )
}

@Composable
private fun PinChangeResult(outcome: PinChangeOutcome) {
    val changed = outcome is PinChangeOutcome.Changed
    val lines = pinChangeLines(LocalContext.current, outcome)
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }
        .testTag(if (changed) "pinChange.done" else "pinChange.stopped"),
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(if (changed) Icons.Outlined.CheckCircle else Icons.Outlined.WarningAmber, null,
            tint = if (changed) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error)
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            lines.forEachIndexed { index, line ->
                if (index == 0) Text(line, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold)
                else Text(line, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

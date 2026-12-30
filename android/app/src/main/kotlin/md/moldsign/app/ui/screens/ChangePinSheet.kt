package md.moldsign.app.ui.screens

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.CreditCard
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.launch
import md.moldsign.app.R
import md.moldsign.app.application.TokenPinChangeAvailability
import md.moldsign.app.application.TokenPinChangeEnd
import md.moldsign.app.application.TokenPinTarget
import md.moldsign.app.hostActivity
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.presentation.MainViewModel.PinChangeOutcome
import md.moldsign.app.presentation.isFinal
import md.moldsign.app.presentation.pinChangeLines
import md.moldsign.app.presentation.pinChangeStepText
import md.moldsign.app.presentation.sha256Groups
import md.moldsign.app.presentation.tokenAttemptsText
import md.moldsign.app.presentation.tokenBrand
import md.moldsign.app.presentation.tokenPinEndLines
import md.moldsign.app.presentation.tokenPinStep
import md.moldsign.app.presentation.tooFewToChange
import md.moldsign.app.ui.components.ProtectShownPin
import md.moldsign.app.ui.components.UsbTokenBrand
import md.moldsign.app.ui.components.pinFieldSemantics
import md.moldsign.app.ui.components.pinTransformation
import md.moldsign.app.ui.theme.LocalStatusColors
import md.moldsign.core.CardPinRules
import md.moldsign.core.CertificateSummary
import md.moldsign.core.PinChangeError
import md.moldsign.core.PinChangeStep
import md.moldsign.core.TokenPinChangeResultKind
import md.moldsign.core.TokenPinChangeStep
import md.moldsign.core.TokenPinRetries
import md.moldsign.core.WalletCard

/** Whose PIN is changed, in one glance: artwork, product, holder, reader and, for a token, its certificate. */
internal data class PinChangeSubject(val brand: UsbTokenBrand?, val holder: String, val reader: String, val fingerprint: String? = null)

/** One line of the checklist. [met] is null until there is something to judge. */
internal data class PinRule(val label: Int, val met: Boolean?)

internal data class PinChangeEndText(val done: Boolean, val lines: List<String>)

/** The typed PINs, in memory only while the sheet is open, and never in saved state. */
internal class PinChangeFields {
    var current by mutableStateOf("")
    var new by mutableStateOf("")
    var repeated by mutableStateOf("")
    var visible by mutableStateOf(false)
    fun wipe() { current = ""; new = ""; repeated = ""; visible = false }
}

/**
 * The one layout of a PIN change, for an ID card and for a USB token: whose PIN, the public status, the fields with
 * one Show/Hide, the checklist, the step at work and the result. It decides nothing and sends nothing.
 */
@Composable
internal fun PinChangeLayout(
    subject: PinChangeSubject, status: String?, warning: String?, intro: String, fields: PinChangeFields,
    newLength: IntRange, currentMaximum: Int, currentDigitsOnly: Boolean, currentAscii: IntRange, rules: List<PinRule>, hint: Int?,
    running: String?, cancellable: Boolean, final: Boolean, canSubmit: Boolean, end: PinChangeEndText?,
    onCancel: () -> Unit, onClose: () -> Unit, onSubmit: () -> Unit, submitLabel: Int, afterEnd: @Composable () -> Unit = {},
) {
    val idle = running == null
    ProtectShownPin(fields.visible)
    Column(Modifier.fillMaxWidth().testTag("pinChange.sheet"), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        PinChangeHeader(subject)
        subject.fingerprint?.let { TokenFingerprint(it, Modifier.testTag("pinChange.fingerprint")) }
        end?.let { PinChangeResult(it) }
        if (final) afterEnd() else {
            if (warning != null) Row(horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.testTag("pinChange.warning")) {
                Icon(Icons.Outlined.WarningAmber, null, tint = MaterialTheme.colorScheme.error)
                Text(warning, style = MaterialTheme.typography.bodyMedium)
            }
            if (status != null) Text(status, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium,
                modifier = Modifier.testTag("pinChange.status"))
            val field: @Composable (String, Int, String, Boolean, Int, IntRange?, Boolean, (String) -> Unit) -> Unit =
                { value, label, tag, digits, limit, ascii, last, change ->
                    PinChangeField(value, label, idle, tag, digits, limit, ascii, fields.visible, last,
                        onDone = { if (canSubmit) onSubmit() }, onChange = change)
                }
            field(fields.current, R.string.pin_current, "pinChange.current", currentDigitsOnly, currentMaximum, currentAscii, false) { fields.current = it }
            field(fields.new, R.string.pin_new, "pinChange.new", true, newLength.last, null, false) { fields.new = it }
            field(fields.repeated, R.string.pin_new_repeat, "pinChange.repeat", true, newLength.last, null, true) { fields.repeated = it }
            TextButton(onClick = { fields.visible = !fields.visible }, enabled = idle, modifier = Modifier.testTag("pinChange.show")) {
                Icon(if (fields.visible) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility, null, Modifier.size(20.dp))
                Text(stringResource(if (fields.visible) R.string.pin_hide else R.string.pin_show), Modifier.padding(start = 8.dp))
            }
            Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.testTag("pinChange.rules")) {
                rules.forEach { PinRuleRow(it) }
            }
            hint?.let {
                Text(stringResource(it), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall,
                    modifier = Modifier.testTag("pinChange.hint"))
            }
            Text(intro, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (running != null) Row(Modifier.semantics { liveRegion = LiveRegionMode.Polite }.testTag("pinChange.progress"),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                Text(running)
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End), verticalAlignment = Alignment.CenterVertically) {
            if (final) Button(onClick = onClose, modifier = Modifier.testTag("pinChange.close")) { Text(stringResource(R.string.action_close)) }
            else {
                TextButton(onClick = onCancel, enabled = idle || cancellable, modifier = Modifier.testTag("pinChange.cancel")) {
                    Text(stringResource(R.string.action_cancel))
                }
                Button(enabled = canSubmit, modifier = Modifier.testTag("pinChange.submit"), onClick = onSubmit) {
                    Text(stringResource(submitLabel))
                }
            }
        }
    }
}

/**
 * Change the PIN of the card in the reader: the current PIN, the new one twice, then the card's own steps.
 * The PINs live only in this sheet while it is open.
 */
@Composable
fun ChangePinSheet(vm: MainViewModel, card: WalletCard, selected: Boolean, idle: Boolean, onDismiss: () -> Unit) {
    val step by vm.pinChangeStep.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val activity = context.hostActivity() as? FragmentActivity
    val scope = rememberCoroutineScope()
    val approval = remember(vm, card.readerId, card.generation) { vm.pinSaveAuthority() }
    val fields = remember { PinChangeFields() }
    var running by remember { mutableStateOf(false) }
    var outcome by remember { mutableStateOf<PinChangeOutcome?>(null) }
    val final = outcome?.isFinal == true || (!selected && !running)
    // Never move the typed PINs to a different reader or a newly inserted card.
    LaunchedEffect(selected, running) {
        if (!selected && !running) {
            fields.wipe()
            if (outcome == null) outcome = PinChangeOutcome.Unavailable
        }
    }
    DisposableEffect(Unit) { onDispose { fields.wipe() } }

    val current = fields.current
    val new = fields.new
    val repeated = fields.repeated
    // What the checklist does not say by itself.
    val hint = when {
        repeated.isNotEmpty() && repeated.length >= new.length && repeated != new -> R.string.pin_change_mismatch
        current.isNotEmpty() && current.length < CardPinRules.LENGTH && new.isNotEmpty() -> R.string.pin_change_current_length
        else -> null
    }
    val canSubmit = selected && idle && !running && activity != null && CardPinRules.isChangeableCurrent(current.toCharArray()) &&
        CardPinRules.isValidNew(new.toCharArray()) && new == repeated && new != current

    // The sheet stays while the card is at work: the change is never abandoned half-way by a swipe.
    FocusedTaskSheet(stringResource(R.string.pin_change_title), dismissible = !running, onDismiss = { if (!running) onDismiss() }) {
        PinChangeLayout(
            subject = PinChangeSubject(null, card.certificate?.commonName.orEmpty(), card.readerName), status = null, warning = null,
            intro = stringResource(R.string.pin_change_intro), fields = fields,
            newLength = CardPinRules.LENGTH..CardPinRules.LENGTH, currentMaximum = CardPinRules.LENGTH, currentDigitsOnly = false,
            currentAscii = 0x21..0x7E,
            rules = pinRules(R.string.pin_rule_length_card, current, new, repeated, CardPinRules.isValidNew(new.toCharArray())),
            hint = hint, running = if (running) pinChangeStepText(step ?: PinChangeStep.CheckingCard) else null, cancellable = false,
            final = final, canSubmit = canSubmit,
            end = outcome?.let { PinChangeEndText(it is PinChangeOutcome.Changed, pinChangeLines(context, it)) },
            onCancel = onDismiss, onClose = onDismiss, submitLabel = R.string.pin_change_title,
            onSubmit = submit@{
                val host = activity ?: return@submit
                running = true
                outcome = null
                fields.visible = false
                scope.launch {
                    val result = vm.changeCardPin(host, card, current.toCharArray(), new.toCharArray(), approval)
                    running = false
                    outcome = result
                    if (result.isFinal) fields.wipe()
                    // The typed current PIN was refused: it is typed again, never sent again as it is.
                    else if (result is PinChangeOutcome.Stopped && result.error is PinChangeError.WrongPin) fields.current = ""
                }
            },
        )
    }
}

/** The same sheet for the user PIN of a USB token in a reader. Bound to one insertion and one certificate. */
@Composable
internal fun ChangeTokenPinSheet(vm: MainViewModel, target: TokenPinTarget, onDismiss: () -> Unit) {
    val step by vm.tokenPinStep.collectAsStateWithLifecycle()
    val status by vm.status.collectAsStateWithLifecycle()
    val working by vm.working.collectAsStateWithLifecycle()
    val consent by vm.pendingConsent.collectAsStateWithLifecycle()
    val activity = LocalContext.current.hostActivity() as? FragmentActivity
    val scope = rememberCoroutineScope()
    val fields = remember { PinChangeFields() }
    var running by remember { mutableStateOf(false) }
    var retries by remember { mutableStateOf<TokenPinRetries?>(null) }
    var end by remember { mutableStateOf<TokenPinChangeEnd?>(null) }
    var saving by remember { mutableStateOf(false) }
    var saved by remember { mutableStateOf<Boolean?>(null) }
    val present = remember(status.wallet, target) { vm.tokenPinAvailability(target) == TokenPinChangeAvailability.Available }
    LaunchedEffect(target) { retries = vm.tokenPinAttempts(target) }
    // Never move the typed PINs to a newly inserted token.
    LaunchedEffect(present, running) {
        if (!present && !running && end == null) { fields.wipe(); end = TokenPinChangeEnd.Unavailable }
    }
    DisposableEffect(Unit) { onDispose { vm.cancelTokenPinChange(); fields.wipe() } }
    val dismiss = {
        if (!running) onDismiss()
        else if (vm.cancelTokenPinChange()) onDismiss()
    }
    ChangeTokenPinContent(target.certificate, target.card.readerName, fields, retries, if (running) step ?: TokenPinChangeStep.CHECKING_CARD else null,
        end, acceptable = vm.tokenPinIssue(target.certificate, fields.current, fields.new, fields.repeated) == null,
        idle = present && activity != null && !status.busy && !working && consent == null, canSave = vm.canSaveNewTokenPin,
        saving = saving, saved = saved, onDismiss = dismiss,
        onSave = {
            val host = activity
            if (host != null && !saving) {
                saving = true
                scope.launch {
                    val ok = try { vm.saveNewTokenPin(host, target.certificate, fields.new.toCharArray()) }
                        catch (error: kotlinx.coroutines.CancellationException) { throw error }
                        catch (_: Exception) { false }
                    saving = false
                    saved = ok
                    if (ok) fields.wipe()
                }
            }
        },
        onSubmit = {
            running = true
            end = null
            fields.visible = false
            scope.launch {
                val result = vm.changeTokenPin(target, fields.current.toCharArray(), fields.new.toCharArray(), fields.repeated.toCharArray())
                running = false
                end = result
                when {
                    // The new PIN stays only for the holder's own "save" button.
                    result.changed -> { fields.current = ""; fields.repeated = "" }
                    result.isFinal -> fields.wipe()
                    // Typed again, never sent again as it is.
                    result is TokenPinChangeEnd.Finished && result.result.kind == TokenPinChangeResultKind.WRONG_CURRENT -> {
                        fields.current = ""
                        retries = result.result.remaining?.let { left ->
                            TokenPinRetries(md.moldsign.core.TokenPinCounterMeaning.REMAINING, left, retries?.maximum?.takeIf { it >= left })
                        } ?: retries
                    }
                }
            }
        })
}

/** Everything the token sheet shows, for the real change and for previews of its states. */
@Composable
internal fun ChangeTokenPinContent(
    certificate: CertificateSummary, reader: String, fields: PinChangeFields, retries: TokenPinRetries?, step: TokenPinChangeStep?,
    end: TokenPinChangeEnd?, acceptable: Boolean, idle: Boolean, canSave: Boolean, saving: Boolean, saved: Boolean?,
    onDismiss: () -> Unit, onSave: () -> Unit, onSubmit: () -> Unit,
) {
    val context = LocalContext.current
    val tooFew = retries?.tooFewToChange == true
    val validNew = fields.new.length in 8..16
    FocusedTaskSheet(stringResource(R.string.token_change_pin_title),
        dismissible = step != TokenPinChangeStep.CHANGING, onDismiss = onDismiss) {
        PinChangeLayout(
            subject = PinChangeSubject(certificate.tokenBrand, certificate.signingHolder, reader, certificate.sha256Groups),
            // After an answer from the token its own count is in the result line.
            status = retries?.takeIf { end == null }?.let { tokenAttemptsText(context, it) },
            warning = if (tooFew) stringResource(R.string.token_attempts_too_few) else null,
            intro = stringResource(R.string.token_change_consent), fields = fields,
            newLength = 8..16, currentMaximum = Int.MAX_VALUE, currentDigitsOnly = certificate.isIDPrime, currentAscii = 0x20..0x7E,
            rules = pinRules(R.string.pin_rule_length, fields.current, fields.new, fields.repeated, validNew),
            hint = if (fields.current.length > 16 || (fields.new.isNotEmpty() && fields.current.length in 1..3)) R.string.token_change_current_format else null,
            running = step?.let { stringResource(tokenPinStep(it)) },
            cancellable = step == TokenPinChangeStep.CHECKING_CARD || step == TokenPinChangeStep.READING_STATUS,
            final = end?.isFinal == true, canSubmit = idle && step == null && !tooFew && acceptable,
            end = end?.let { PinChangeEndText(it.changed, tokenPinEndLines(context, it)) },
            onCancel = onDismiss, onClose = onDismiss, onSubmit = onSubmit, submitLabel = R.string.token_change_pin_title,
            afterEnd = {
                if (end?.changed == true) when {
                    saved == true -> Text(stringResource(R.string.token_save_new_done), modifier = Modifier.testTag("pinChange.saved"))
                    canSave -> {
                        if (saved == false) Text(stringResource(R.string.token_save_pin_failed), color = MaterialTheme.colorScheme.error)
                        OutlinedButton(onClick = onSave, enabled = !saving, modifier = Modifier.fillMaxWidth().testTag("pinChange.saveNew")) {
                            Text(stringResource(R.string.token_save_new_pin))
                        }
                    }
                }
            },
        )
    }
}

private fun pinRules(length: Int, current: String, new: String, repeated: String, valid: Boolean) = listOf(
    PinRule(length, if (new.isEmpty()) null else valid),
    PinRule(R.string.pin_rule_different, if (new.isEmpty() || current.isEmpty()) null else new != current),
    PinRule(R.string.pin_rule_match, if (repeated.isEmpty()) null else new == repeated),
)

@Composable
private fun PinChangeHeader(subject: PinChangeSubject) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.testTag("pinChange.subject"), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Surface(shape = RoundedCornerShape(12.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
            Box(Modifier.size(76.dp, 52.dp).padding(8.dp), contentAlignment = Alignment.Center) {
                if (subject.brand != null) Image(painterResource(subject.brand.artwork), null, Modifier.fillMaxWidth())
                else Icon(Icons.Outlined.CreditCard, null, tint = MaterialTheme.colorScheme.primary)
            }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            subject.brand?.let { Text(it.product, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold) }
            Text(subject.holder, style = MaterialTheme.typography.bodyLarge)
            // A dedicated token's reader often has the product's own name.
            if (!subject.reader.equals(subject.brand?.product, ignoreCase = true)) Text(subject.reader,
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun PinRuleRow(rule: PinRule) {
    val state = stringResource(when (rule.met) { true -> R.string.pin_rule_met; false -> R.string.pin_rule_unmet; null -> R.string.pin_rule_pending })
    val color = when (rule.met) {
        true -> LocalStatusColors.current.success
        false -> MaterialTheme.colorScheme.error
        null -> MaterialTheme.colorScheme.onSurfaceVariant
    }
    Row(Modifier.semantics(mergeDescendants = true) { stateDescription = state }, verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(when (rule.met) { true -> Icons.Outlined.Check; false -> Icons.Outlined.Close; null -> Icons.Outlined.RadioButtonUnchecked }, null,
            Modifier.size(18.dp), tint = color)
        Text(stringResource(rule.label), style = MaterialTheme.typography.bodyMedium,
            color = if (rule.met == null) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface)
    }
}

@Composable
private fun PinChangeField(value: String, label: Int, enabled: Boolean, tag: String, digitsOnly: Boolean, maximum: Int, ascii: IntRange?,
                           visible: Boolean, last: Boolean, onDone: () -> Unit, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = value,
        // A PIN that is too long or has other characters is refused as a whole, never cut or cleaned.
        onValueChange = { typed ->
            if (typed.length <= maximum && typed.all { if (digitsOnly) it in '0'..'9' else ascii == null || it.code in ascii }) onChange(typed)
        },
        enabled = enabled, singleLine = true, label = { Text(stringResource(label)) },
        visualTransformation = pinTransformation(visible),
        keyboardOptions = KeyboardOptions(
            keyboardType = if (digitsOnly || maximum == CardPinRules.LENGTH) KeyboardType.NumberPassword else KeyboardType.Password,
            imeAction = if (last) ImeAction.Done else ImeAction.Next),
        keyboardActions = KeyboardActions(onDone = { onDone() }),
        modifier = Modifier.fillMaxWidth().testTag(tag).pinFieldSemantics(value.length),
    )
}

@Composable
private fun PinChangeResult(end: PinChangeEndText) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }
        .testTag(if (end.done) "pinChange.done" else "pinChange.stopped"),
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(if (end.done) Icons.Outlined.CheckCircle else Icons.Outlined.WarningAmber, null,
            tint = if (end.done) LocalStatusColors.current.success else MaterialTheme.colorScheme.error)
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            end.lines.forEachIndexed { index, line ->
                if (index == 0) Text(line, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold)
                else Text(line, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

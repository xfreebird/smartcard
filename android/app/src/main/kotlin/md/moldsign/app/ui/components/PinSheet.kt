package md.moldsign.app.ui.components

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CreditCard
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import md.moldsign.app.R
import md.moldsign.app.ui.theme.LocalStatusColors

/** Keyboard-aware consent dialog: scrollable details/field, with actions outside the scroll viewport. */
@Composable
fun PinSheet(
    request: PinPromptContent,
    rememberAvailable: Boolean,
    onConfirm: (pin: CharArray, remember: Boolean) -> Unit,
    onDismiss: () -> Unit,
    onUseSaved: (() -> Unit)? = null,
    loadingSaved: Boolean = false,
    /** What the PIN field starts with: the PIN typed a moment ago, when the sheet returns for the access number. */
    initialPin: String = "",
    /** The card access number of a Romanian identity card, given just before the confirmation or the saved PIN. */
    onAccessNumber: (String) -> Unit = {},
    /** "Remember" as it was on the sheet that returns for the access number. */
    initialRemember: Boolean = false,
    /** The camera that reads the access number from the card. The app supplies it; the sheet makes room for it. */
    accessNumberScanner: (@Composable (onScan: (String) -> Unit, onClose: () -> Unit) -> Unit)? = null,
) {
    var pin by remember(request) { mutableStateOf(initialPin) }
    var number by remember(request) { mutableStateOf("") }
    var scanning by remember(request) { mutableStateOf(false) }
    if (scanning && accessNumberScanner != null) {
        // The camera takes the place of the sheet and gives it back with the digits it read.
        accessNumberScanner({ number = it; scanning = false }, { scanning = false })
        return
    }
    val numberValid = request.acceptsAccessNumber(number)
    var validationRequested by remember(request) { mutableStateOf(false) }
    var rememberPin by remember(request) { mutableStateOf(initialRemember && rememberAvailable) }
    var visible by remember(request) { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    val field = remember { BringIntoViewRequester() }
    val token = request.tokenBrand
    val valid = !loadingSaved && request.accepts(pin) && numberValid
    val invalid = pin.isNotEmpty() && !request.accepts(pin) &&
        (validationRequested || request.hasInvalidCharactersOrLength(pin))
    val status = LocalStatusColors.current

    fun confirm() {
        if (!valid) { validationRequested = true; return }
        val chars = pin.toCharArray()
        pin = ""
        visible = false
        if (request.asksAccessNumber) onAccessNumber(number)
        onConfirm(chars, rememberPin)
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        ProtectShownPin(visible)
        val imeBottom = WindowInsets.ime.getBottom(LocalDensity.current)
        BoxWithConstraints(
            Modifier.fillMaxSize()
                .windowInsetsPadding(WindowInsets.safeDrawing.union(WindowInsets.ime))
                .semantics { testTagsAsResourceId = true },
            contentAlignment = Alignment.Center,
        ) {
            val shortViewport = maxHeight < 320.dp
            Surface(
                Modifier.padding(if (shortViewport) 8.dp else 16.dp)
                    .widthIn(max = 560.dp).fillMaxWidth().testTag("pin.dialog"),
                shape = RoundedCornerShape(24.dp),
                color = MaterialTheme.colorScheme.surfaceContainerHigh,
                tonalElevation = 6.dp,
            ) {
                Column(Modifier.padding(if (shortViewport) 8.dp else 20.dp)) {
                    Row(Modifier.fillMaxWidth().padding(bottom = 12.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        if (token != null) Surface(shape = RoundedCornerShape(12.dp), color = MaterialTheme.colorScheme.surfaceContainerHighest) {
                            Box(Modifier.size(if (shortViewport) 48.dp else 68.dp, if (shortViewport) 32.dp else 46.dp).padding(6.dp),
                                contentAlignment = Alignment.Center) {
                                Image(token.artworkPainter(), null, Modifier.fillMaxWidth().testTag("pin.artwork"))
                            }
                        } else Icon(Icons.Outlined.CreditCard, contentDescription = null,
                            tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(28.dp))
                        Column(Modifier.weight(1f)) {
                            if (token != null) Text(token.product, style = MaterialTheme.typography.labelLarge,
                                color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(stringResource(if (token != null) R.string.token_pin_title else if (request.romanian) R.string.ro_pin_title else R.string.pin_title),
                            style = MaterialTheme.typography.titleLarge)
                        }
                    }
                    Column(
                        Modifier.weight(1f, fill = false).fillMaxWidth()
                            .verticalScroll(rememberScrollState()).testTag("pin.details"),
                        horizontalAlignment = Alignment.Start,
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        if (request.announcesRomanianCard) Text(
                            stringResource(R.string.ro_access_number_needed) + " " + stringResource(R.string.ro_access_number_where),
                            modifier = Modifier.fillMaxWidth().testTag("pin.romanianCard"),
                            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
                        SelectionContainer {
                            Text(stringResource(R.string.pin_for, request.holder),
                                modifier = Modifier.fillMaxWidth().testTag("pin.identity"),
                                textAlign = TextAlign.Start, style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        Text(
                            stringResource(R.string.consent_title, request.requester ?: stringResource(R.string.consent_you)) +
                                "\n" + request.documentNames.joinToString() +
                                // A computer's request names its documents; the phone does not know their format.
                                (if (request.format.isBlank()) "" else " · " + signatureLabels(request.format)),
                            modifier = Modifier.fillMaxWidth().testTag("pin.request"),
                            style = MaterialTheme.typography.bodySmall, textAlign = TextAlign.Start,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Spacer(Modifier.height(4.dp))
                        if (request.asksAccessNumber) AccessNumberField(number, { number = it }, onScan = { scanning = true },
                            enabled = !loadingSaved, kept = true)
                        val description = request.pinHint?.let { stringResource(it) }
                            ?: stringResource(if (request.romanian && token == null) R.string.ro_pin_title else R.string.pin_title)
                        val fieldModifier = Modifier.focusRequester(focus).bringIntoViewRequester(field)
                            .testTag("pin.field").pinFieldSemantics(pin.length).semantics { contentDescription = description }
                        // Keep the exact input, including invalid paste, until the person corrects it.
                        OutlinedTextField(
                                value = pin, onValueChange = { value ->
                                    validationRequested = !request.accepts(value) &&
                                        (validationRequested || kotlin.math.abs(value.length - pin.length) > 1)
                                    pin = value
                                },
                                singleLine = true,
                                label = { Text(stringResource(request.pinLabel ?: R.string.pin_title)) },
                                isError = invalid,
                                supportingText = {
                                    Text(stringResource(if (invalid) request.invalidInputHelp else request.pinHelp),
                                        modifier = Modifier.testTag(if (invalid) "pin.validation" else "pin.help"))
                                },
                                visualTransformation = pinTransformation(visible),
                                trailingIcon = { PinVisibilityButton(visible, enabled = !loadingSaved) { visible = !visible } },
                                // Android has no password keyboard that opens on digits and still offers letters:
                                // a PIN that may hold letters gets the ordinary password keyboard.
                                keyboardOptions = KeyboardOptions(
                                    keyboardType = if (request.takesLetters) KeyboardType.Password else KeyboardType.NumberPassword,
                                    imeAction = ImeAction.Done,
                                ),
                                keyboardActions = KeyboardActions(onDone = { confirm() }),
                                modifier = fieldModifier.fillMaxWidth(),
                            )
                        request.attemptsLeft?.let { left ->
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                val color = if (left <= 2) status.warning else MaterialTheme.colorScheme.onSurfaceVariant
                                Icon(Icons.Outlined.WarningAmber, null, tint = color, modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(4.dp))
                                Text(stringResource(R.string.pin_attempts, left), color = color,
                                    style = MaterialTheme.typography.bodyMedium)
                            }
                        }
                        if (onUseSaved != null) {
                            TextButton(onClick = { if (request.asksAccessNumber) onAccessNumber(number); onUseSaved() },
                                enabled = !loadingSaved && numberValid, modifier = Modifier.testTag("pin.useSaved")) {
                                Text(stringResource(R.string.pin_use_saved))
                            }
                        }
                        if (rememberAvailable) {
                            Row(Modifier.fillMaxWidth().testTag("pin.remember")
                                .semantics(mergeDescendants = true) {}
                                .toggleable(rememberPin, enabled = !loadingSaved, role = Role.Switch) { rememberPin = it },
                                verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f).padding(end = 12.dp)) {
                                    Text(stringResource(R.string.pin_remember), style = MaterialTheme.typography.bodyLarge)
                                    Text(stringResource(R.string.pin_remember_hint), style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                Switch(checked = rememberPin, enabled = !loadingSaved, onCheckedChange = null)
                            }
                        }
                    }
                    Row(
                        Modifier.fillMaxWidth().padding(top = 8.dp).testTag("pin.actions"),
                        horizontalArrangement = Arrangement.End,
                    ) {
                        TextButton(onClick = onDismiss, modifier = Modifier.testTag("pin.cancel")) {
                            Text(stringResource(R.string.action_cancel))
                        }
                        Spacer(Modifier.width(8.dp))
                        Button(onClick = ::confirm, enabled = valid, modifier = Modifier.testTag("pin.confirm")) {
                            Text(stringResource(R.string.action_sign))
                        }
                    }
                }
            }
        }
        LaunchedEffect(Unit) {
            withFrameNanos { }
            // A sheet that came back for the access number keeps the PIN: the number is what is missing.
            if (!request.asksAccessNumber || initialPin.isEmpty()) focus.requestFocus()
        }
        // A short landscape viewport can scroll the explanation without losing the focused field/actions.
        LaunchedEffect(imeBottom) {
            if (imeBottom > 0) field.bringIntoView()
        }
    }
}

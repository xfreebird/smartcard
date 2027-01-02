package md.moldsign.app.ui.screens

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Bluetooth
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Computer
import androidx.compose.material.icons.outlined.CreditCard
import androidx.compose.material.icons.outlined.Nfc
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.QrCodeScanner
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import md.moldsign.app.R
import md.moldsign.app.hostActivity
import md.moldsign.app.phonesigner.PhoneSignerAvailability
import md.moldsign.app.phonesigner.PhoneSignerBluetoothAccess
import md.moldsign.app.phonesigner.PhoneSignerPhone
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.presentation.tokenBrand
import md.moldsign.app.ui.components.artworkPainter
import md.moldsign.app.ui.theme.LocalStatusColors
import md.moldsign.core.phonesigner.PhoneSigner
import md.moldsign.core.phonesigner.PhoneSignerPeer
import java.text.DateFormat
import java.util.Date

/**
 * "Sign on a computer" (spec/phone-signer.md §7, PS-09): what the phone does for a computer, the card it signs
 * with, the computers that may ask, and the way to connect another one.
 */
@Composable
fun ComputerSigningScreen(vm: MainViewModel, onReadCard: () -> Unit) {
    val phone = vm.phoneSigner
    val computers by phone.computers.collectAsStateWithLifecycle()
    val connected by phone.connected.collectAsStateWithLifecycle()
    val availability by phone.availability.collectAsStateWithLifecycle()
    val choices by vm.computerChoices.collectAsStateWithLifecycle()
    val busy by vm.working.collectAsStateWithLifecycle()
    val status by vm.status.collectAsStateWithLifecycle()
    val method by vm.signingMethod.collectAsStateWithLifecycle()
    var scanning by rememberSaveable { mutableStateOf(false) }
    var forgetting by remember { mutableStateOf<PhoneSignerPeer?>(null) }

    Column(Modifier.fillMaxWidth().testTag("computer.screen"), verticalArrangement = Arrangement.spacedBy(24.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(48.dp).background(MaterialTheme.colorScheme.primary.copy(alpha = 0.1f), CircleShape),
                contentAlignment = Alignment.Center) {
                Icon(Icons.Outlined.Computer, null, tint = MaterialTheme.colorScheme.primary)
            }
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(stringResource(R.string.computer_intro_title), style = MaterialTheme.typography.titleMedium)
                Text(stringResource(R.string.computer_intro_body), style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }

        if (computers.isNotEmpty()) ComputerStatus(availability, connected?.name, onBluetoothAllowed = phone::bluetoothChanged)

        ComputerSection(stringResource(R.string.computer_section_card)) {
            val chosen = choices.any { it.selected }
            val enabled = !busy && !status.busy
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (choices.isNotEmpty()) Column(Modifier.selectableGroup(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    choices.forEachIndexed { index, choice ->
                        ComputerChoiceRow(choice, connected?.name, enabled, Modifier.testTag("computer.choice.$index")) {
                            vm.selectComputerChoice(choice)
                        }
                    }
                }
                if (!chosen) Text(stringResource(R.string.computer_card_none), style = MaterialTheme.typography.bodyLarge,
                    fontWeight = FontWeight.Medium, modifier = Modifier.testTag("computer.card"))
                Hint(stringResource(R.string.computer_choice_hint))
                if (!chosen && choices.isEmpty()) {
                    val hint = if (method == MainViewModel.SigningMethod.NFC) R.string.computer_card_none_hint
                        else R.string.eidui_no_reader
                    Text(stringResource(hint), style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                OutlinedButton(onClick = onReadCard, enabled = vm.computerSigningAvailable && enabled,
                    modifier = Modifier.fillMaxWidth().testTag("computer.readCard")) {
                    Text(stringResource(R.string.computer_card_read))
                }
            }
        }

        if (computers.isNotEmpty()) {
            ComputerSection(stringResource(R.string.computer_section_computers)) {
                val dates = remember(LocalConfiguration.current) { DateFormat.getDateInstance(DateFormat.MEDIUM) }
                computers.forEachIndexed { index, computer ->
                    if (index > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.3f))
                    Row(Modifier.padding(start = 16.dp, end = 8.dp, top = 10.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(computer.name, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium)
                            Text(if (connected?.id == computer.id) stringResource(R.string.computer_connected_badge)
                                else stringResource(R.string.computer_paired_on, dates.format(Date(computer.pairedAt))),
                                style = MaterialTheme.typography.bodySmall,
                                color = if (connected?.id == computer.id) LocalStatusColors.current.success else MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        TextButton(onClick = { forgetting = computer }, modifier = Modifier.testTag("computer.forget.$index")) {
                            Text(stringResource(R.string.computer_forget))
                        }
                    }
                }
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                listOf(R.string.computer_step_open, R.string.computer_step_scan, R.string.computer_step_confirm).forEachIndexed { index, step ->
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(28.dp).background(MaterialTheme.colorScheme.surfaceContainerHighest, CircleShape),
                            contentAlignment = Alignment.Center) {
                            Text("${index + 1}", style = MaterialTheme.typography.labelLarge)
                        }
                        Text(stringResource(step), style = MaterialTheme.typography.bodyMedium)
                    }
                }
            }
        }

        Button(onClick = { scanning = true }, enabled = vm.computerSigningAvailable, modifier = Modifier.fillMaxWidth().testTag("computer.connect")) {
            Icon(Icons.Outlined.QrCodeScanner, null, Modifier.size(18.dp))
            Text(stringResource(R.string.computer_connect), Modifier.padding(start = 8.dp))
        }
    }

    if (scanning) {
        PairingScanner(onText = { text -> vm.receivePairingLink(text).also { if (it) scanning = false } },
            onDismiss = { scanning = false })
    }
    forgetting?.let { computer ->
        AlertDialog(onDismissRequest = { forgetting = null },
            title = { Text(stringResource(R.string.computer_forget_title, computer.name)) },
            text = { Text(stringResource(R.string.computer_forget_message)) },
            confirmButton = {
                TextButton(onClick = { phone.forget(computer); forgetting = null }, modifier = Modifier.testTag("computer.forget.confirm")) {
                    Text(stringResource(R.string.computer_forget), color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = { TextButton(onClick = { forgetting = null }) { Text(stringResource(R.string.action_cancel)) } })
    }
}

/** One thing this phone can sign with. A USB token looks like the token, and as chosen as a card. */
@Composable
private fun ComputerChoiceRow(choice: MainViewModel.ComputerChoice, computer: String?, enabled: Boolean, modifier: Modifier, onSelect: () -> Unit) {
    val brand = choice.certificate.tokenBrand
    val kind = stringResource(when {
        brand != null -> R.string.computer_choice_token
        choice.reader != null -> R.string.computer_choice_reader
        else -> R.string.computer_choice_nfc
    })
    Surface(shape = RoundedCornerShape(16.dp),
        color = if (choice.selected) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainerLow,
        border = BorderStroke(1.dp, if (choice.selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant)) {
        Row(modifier.fillMaxWidth().selectable(selected = choice.selected, enabled = enabled, role = Role.RadioButton, onClick = onSelect)
            .padding(12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Surface(shape = RoundedCornerShape(12.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                Box(Modifier.size(64.dp, 48.dp).padding(6.dp), contentAlignment = Alignment.Center) {
                    if (brand != null) Image(brand.artworkPainter(), null, Modifier.fillMaxWidth())
                    else Icon(if (choice.reader != null) Icons.Outlined.CreditCard else Icons.Outlined.Nfc, null,
                        tint = MaterialTheme.colorScheme.primary)
                }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(choice.certificate.signingHolder, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium,
                    modifier = if (choice.selected) Modifier.testTag("computer.card") else Modifier)
                Text(listOfNotNull(brand?.product, kind).joinToString(" · "), style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (choice.selected) Text(if (computer != null) stringResource(R.string.computer_ready_for, computer)
                    else stringResource(R.string.computer_ready), style = MaterialTheme.typography.labelLarge,
                    color = LocalStatusColors.current.success, modifier = Modifier.testTag("computer.ready"))
            }
            RadioButton(selected = choice.selected, onClick = null, enabled = enabled)
        }
    }
}

/** An explicit, single-use decision before a fresh device unlock, independent of signature approval. */
@Composable
fun ComputerPreviewSheet(vm: MainViewModel) {
    val phone = vm.phoneSigner
    val login = phone.hub.collectAsStateWithLifecycle().value
    if (login != null) {
        DisposableEffect(login) { onDispose { login.decision.cancel() } }
        HubLoginDialog(vm, computer = login.computer, onDismiss = { login.decision.cancel() }) {
            login.decision.complete(it)
        }
        return
    }
    val request = phone.preview.collectAsStateWithLifecycle().value ?: return
    if (request.cei) {
        DisposableEffect(request) { onDispose { phone.cancelPreview(request) } }
        ShareCeiDialog(vm, request.computer, request.certificate, { phone.cancelPreview(request) }) {
            request.images.complete(it)
        }
        return
    }
    val activity = LocalContext.current.hostActivity() as? FragmentActivity
    var unlocking by remember(request) { mutableStateOf(false) }
    val decline = { phone.declinePreview(request) }
    DisposableEffect(request) { onDispose { phone.cancelPreview(request) } }
    if (unlocking || activity == null) {
        LaunchedEffect(request) {
            if (activity == null) phone.cancelPreview(request)
            else phone.unlockComputerPreview(request) { der -> vm.loadComputerDocument(activity, der) }
        }
        return
    }
    AlertDialog(
        onDismissRequest = { phone.cancelPreview(request) },
        properties = DialogProperties(dismissOnClickOutside = false),
        modifier = Modifier.testTag("computer.preview"),
        icon = { Icon(Icons.Outlined.Computer, null) },
        title = { Text(stringResource(R.string.computer_preview_title), textAlign = TextAlign.Center) },
        text = {
            Text(stringResource(R.string.computer_preview_body, request.computer),
                modifier = Modifier.verticalScroll(rememberScrollState()))
        },
        confirmButton = {
            Button(onClick = { unlocking = true }, modifier = Modifier.testTag("computer.preview.share")) {
                Text(stringResource(R.string.computer_preview_share))
            }
        },
        dismissButton = { TextButton(onClick = decline) { Text(stringResource(R.string.action_cancel)) } },
    )
}

@Composable
private fun ComputerSection(title: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(title, style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(horizontal = 4.dp))
        Surface(shape = RoundedCornerShape(22.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest) {
            Column(Modifier.fillMaxWidth()) { content() }
        }
    }
}

/** One line on whether a computer can reach the phone, with the way out when it cannot. */
@Composable
private fun ComputerStatus(availability: PhoneSignerAvailability, connected: String?, onBluetoothAllowed: () -> Unit) {
    val context = LocalContext.current
    val status = LocalStatusColors.current
    var refused by remember { mutableStateOf(false) }
    val allow = rememberBluetoothAccess { granted -> refused = !granted; if (granted) onBluetoothAllowed() }
    Surface(shape = RoundedCornerShape(22.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest,
        modifier = Modifier.fillMaxWidth().testTag("computer.status")) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            when (availability) {
                PhoneSignerAvailability.NeedsPermission -> {
                    StatusLine(Icons.Outlined.Bluetooth, stringResource(R.string.computer_bluetooth_permission), status.warning)
                    Hint(stringResource(if (refused) R.string.computer_bluetooth_denied_hint else R.string.computer_bluetooth_permission_hint))
                    if (refused) TextButton(onClick = { context.openAppSettings() }) { Text(stringResource(R.string.computer_open_settings)) }
                    else TextButton(onClick = allow, modifier = Modifier.testTag("computer.allowBluetooth")) { Text(stringResource(R.string.action_allow)) }
                }
                PhoneSignerAvailability.Off -> {
                    StatusLine(Icons.Outlined.Bluetooth, stringResource(R.string.computer_bluetooth_off), status.warning)
                    Hint(stringResource(R.string.computer_bluetooth_hint))
                    TextButton(onClick = { context.openBluetoothSettings() }) { Text(stringResource(R.string.computer_open_settings)) }
                }
                PhoneSignerAvailability.Unsupported ->
                    StatusLine(Icons.Outlined.ErrorOutline, stringResource(R.string.computer_bluetooth_unsupported), status.warning)
                PhoneSignerAvailability.Ready, PhoneSignerAvailability.Unknown -> {
                    StatusLine(if (connected != null) Icons.Outlined.CheckCircle else Icons.Outlined.Bluetooth,
                        if (connected != null) stringResource(R.string.computer_status_connected, connected)
                        else stringResource(R.string.computer_status_ready),
                        if (connected != null) status.success else MaterialTheme.colorScheme.primary)
                    Hint(stringResource(R.string.computer_status_ready_hint))
                }
            }
        }
    }
}

@Composable
private fun StatusLine(icon: ImageVector, text: String, tint: androidx.compose.ui.graphics.Color) {
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(20.dp), tint = tint)
        Text(text, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun Hint(text: String) = Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)

/**
 * Asks for "Nearby devices" where Android wants it (12 and later). The screen says first what Bluetooth is used
 * for; the system's own question comes only after the owner chose to go on.
 */
@Composable
internal fun rememberBluetoothAccess(onResult: (granted: Boolean) -> Unit): () -> Unit {
    val context = LocalContext.current
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { answers ->
        onResult(answers.values.all { it })
    }
    return {
        if (PhoneSignerBluetoothAccess.granted(context)) onResult(true) else launcher.launch(PhoneSignerBluetoothAccess.permissions)
    }
}

internal fun Context.openAppSettings() {
    runCatching {
        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}

private fun Context.openBluetoothSettings() {
    runCatching { startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
}

/**
 * The connection sheet: one dialog whose content follows the pairing (confirm, connecting, the computer's six
 * digits, done or failed). It opens when a computer's code was scanned, here or with the phone's camera.
 */
@Composable
fun ComputerPairingSheet(phone: PhoneSignerPhone) {
    val step = phone.pairing.collectAsStateWithLifecycle().value ?: return
    val availability by phone.availability.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val status = LocalStatusColors.current
    var refused by remember { mutableStateOf(false) }
    val connect = rememberBluetoothAccess { granted -> refused = !granted; if (granted) phone.acceptPairing() }
    val close: @Composable (Int) -> Unit = { label ->
        TextButton(onClick = phone::endPairing, modifier = Modifier.testTag("pairing.close")) { Text(stringResource(label)) }
    }
    AlertDialog(
        onDismissRequest = phone::endPairing,
        properties = DialogProperties(dismissOnClickOutside = false),
        modifier = Modifier.testTag("pairing.sheet"),
        icon = {
            when (step) {
                is PhoneSignerPhone.Pairing.Connected -> Icon(Icons.Outlined.CheckCircle, null, tint = status.success)
                PhoneSignerPhone.Pairing.Failed -> Icon(Icons.Outlined.ErrorOutline, null, tint = status.warning)
                else -> Icon(Icons.Outlined.Computer, null)
            }
        },
        title = {
            Text(when (step) {
                is PhoneSignerPhone.Pairing.Confirm -> stringResource(R.string.computer_pair_title, step.offer.computerName)
                is PhoneSignerPhone.Pairing.Waiting -> stringResource(R.string.computer_pair_waiting_title)
                is PhoneSignerPhone.Pairing.Code -> stringResource(R.string.computer_pair_code_title, step.computer)
                is PhoneSignerPhone.Pairing.Connected -> stringResource(R.string.computer_status_connected, step.computer)
                PhoneSignerPhone.Pairing.Failed -> stringResource(R.string.computer_pair_failed_title)
            }, textAlign = TextAlign.Center)
        },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp), horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier.fillMaxWidth()) {
                when (step) {
                    is PhoneSignerPhone.Pairing.Confirm -> {
                        Text(stringResource(R.string.computer_pair_body))
                        Text(stringResource(R.string.computer_pair_warning), fontWeight = FontWeight.Medium)
                        // Why the system is about to ask for "Nearby devices", before it asks.
                        if (refused) {
                            Text(stringResource(R.string.computer_bluetooth_denied_hint), color = status.warning)
                            TextButton(onClick = { context.openAppSettings() }) { Text(stringResource(R.string.computer_open_settings)) }
                        } else if (!PhoneSignerBluetoothAccess.granted(context)) {
                            Hint(stringResource(R.string.computer_bluetooth_permission_hint))
                        }
                    }
                    is PhoneSignerPhone.Pairing.Waiting -> {
                        CircularProgressIndicator()
                        Text(stringResource(R.string.computer_pair_waiting_body, step.computer), textAlign = TextAlign.Center)
                        when (availability) {
                            PhoneSignerAvailability.Off -> Text(stringResource(R.string.computer_bluetooth_off), color = status.warning)
                            PhoneSignerAvailability.NeedsPermission ->
                                Text(stringResource(R.string.computer_bluetooth_denied_hint), color = status.warning, textAlign = TextAlign.Center)
                            PhoneSignerAvailability.Unsupported ->
                                Text(stringResource(R.string.computer_bluetooth_unsupported), color = status.warning, textAlign = TextAlign.Center)
                            else -> Unit
                        }
                    }
                    is PhoneSignerPhone.Pairing.Code -> {
                        Text(stringResource(R.string.computer_pair_code_body), textAlign = TextAlign.Center)
                        PairingCodeField(step, onComplete = phone::submitCode)
                        step.attemptsLeft?.let {
                            Text(stringResource(R.string.computer_pair_code_wrong, it), color = status.warning,
                                modifier = Modifier.testTag("pairing.wrong"))
                        }
                    }
                    is PhoneSignerPhone.Pairing.Connected -> Text(stringResource(R.string.computer_pair_done_body), textAlign = TextAlign.Center)
                    PhoneSignerPhone.Pairing.Failed -> Text(stringResource(R.string.computer_pair_failed_body), textAlign = TextAlign.Center)
                }
            }
        },
        confirmButton = {
            when (step) {
                is PhoneSignerPhone.Pairing.Confirm ->
                    Button(onClick = connect, modifier = Modifier.testTag("pairing.connect")) { Text(stringResource(R.string.computer_pair_connect)) }
                is PhoneSignerPhone.Pairing.Connected -> close(R.string.computer_done)
                PhoneSignerPhone.Pairing.Failed -> close(R.string.action_close)
                else -> Unit
            }
        },
        dismissButton = {
            when (step) {
                is PhoneSignerPhone.Pairing.Confirm -> close(R.string.computer_pair_not_now)
                is PhoneSignerPhone.Pairing.Waiting, is PhoneSignerPhone.Pairing.Code -> close(R.string.action_cancel)
                else -> Unit
            }
        })
}

/** Six boxes for the computer's digits; the code is sent when the last one is typed. */
@Composable
private fun PairingCodeField(step: PhoneSignerPhone.Pairing.Code, onComplete: (String) -> Unit) {
    var code by remember(step) { mutableStateOf("") }
    val focus = remember { FocusRequester() }
    val description = stringResource(R.string.computer_pair_code_field, code.length)
    BasicTextField(
        value = code,
        onValueChange = { typed ->
            val digits = typed.filter { it in '0'..'9' }.take(PhoneSigner.PAIRING_CODE_LENGTH)
            val complete = digits.length == PhoneSigner.PAIRING_CODE_LENGTH && code.length < PhoneSigner.PAIRING_CODE_LENGTH
            code = digits
            if (complete) onComplete(digits)
        },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
        modifier = Modifier.focusRequester(focus).testTag("pairing.code").semantics { contentDescription = description },
        decorationBox = {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                repeat(PhoneSigner.PAIRING_CODE_LENGTH) { index ->
                    Box(Modifier.size(width = 38.dp, height = 52.dp).border(
                        width = if (index == code.length) 2.dp else 1.dp,
                        color = if (index == code.length) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant,
                        shape = RoundedCornerShape(8.dp)), contentAlignment = Alignment.Center) {
                        Text(code.getOrNull(index)?.toString().orEmpty(), style = MaterialTheme.typography.titleLarge)
                    }
                }
            }
        })
    LaunchedEffect(step) {
        withFrameNanos { }
        runCatching { focus.requestFocus() }
    }
}

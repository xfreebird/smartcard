package md.moldsign.app.ui.screens

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.*
import md.moldsign.app.R
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.ui.components.AccessNumberField
import md.moldsign.core.*

@Composable
internal fun HubLoginDialog(vm: MainViewModel, computer: String? = null, onDismiss: () -> Unit, finished: (String) -> Unit) {
    val context = LocalContext.current
    val status by vm.status.collectAsStateWithLifecycle()
    val readers = status.wallet.cards.filter { it.isReady && it.certificate?.isRomanianCEI == true }
    val useNfc = vm.nfcAvailable && (readers.isEmpty() || vm.signingMethod.value == MainViewModel.SigningMethod.NFC)
    var reader by remember { mutableStateOf(if (useNfc) null else readers.firstOrNull()?.readerId) }
    val nfc = reader == null
    var number by remember { mutableStateOf("") }
    var scanning by remember { mutableStateOf(false) }
    var pin by remember { mutableStateOf("") }
    var identity by remember { mutableStateOf<CertificateSummary?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var submitted by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val deadline = remember { android.os.SystemClock.elapsedRealtime() + 300_000 }
    LaunchedEffect(Unit) { delay(300_000); onDismiss() }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { onDismiss() }
    LaunchedEffect(readers.map { it.readerId }, reader) {
        if (reader != null && readers.none { it.readerId == reader }) onDismiss()
    }
    fun select(id: String?) {
        reader = id
        identity = null
        number = ""
        pin = ""
        error = null
    }
    fun submit() {
        if (busy || submitted || android.os.SystemClock.elapsedRealtime() >= deadline) return
        val approved = identity
        val input = pin.toCharArray()
        pin = ""
        submitted = approved != null
        val can = number.takeIf { nfc }
        error = null
        busy = true
        scope.launch {
            try {
                if (approved == null) identity = vm.hubOperation(reader) { card, _ -> RomanianHub.identify(card, can) }
                else {
                    val result = vm.hubOperation(reader) { card, active ->
                        RomanianHub.login(card, can, approved, input) {
                            active()
                            check(android.os.SystemClock.elapsedRealtime() < deadline)
                        }
                    }
                    ensureActive()
                    if (android.os.SystemClock.elapsedRealtime() < deadline) finished(result)
                }
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                error = when (e) {
                    is CardError.WrongPin -> e.remaining?.let { context.getString(R.string.error_wrong_pin, it) }
                        ?: context.getString(R.string.error_wrong_pin_no_count)
                    is CardError.PinBlocked -> context.getString(R.string.hub_pin_blocked)
                    else -> context.getString(if (approved == null) R.string.hub_certificate_failed else R.string.hub_failed)
                }
            } finally { input.fill('\u0000'); busy = false }
        }
    }
    if (scanning) {
        AccessNumberScanner(onScan = { number = it; scanning = false }, onClose = { scanning = false })
        return
    }
    AlertDialog(onDismissRequest = onDismiss, title = { Text(stringResource(R.string.hub_cei_login)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                computer?.let {
                    Text(it, style = MaterialTheme.typography.titleMedium)
                    Text(stringResource(R.string.hub_computer_approval))
                }
                Text(RomanianHub.HOST)
                if (!busy && !submitted) {
                    if (vm.nfcAvailable && readers.isNotEmpty()) FilterChip(nfc, { select(null) }, { Text("NFC") })
                    readers.forEach { slot ->
                        FilterChip(reader == slot.readerId, { select(slot.readerId) }, {
                            Text(slot.certificate?.commonName ?: slot.readerId)
                        })
                    }
                }
                if (identity == null && nfc && vm.nfcAvailable) {
                    AccessNumberField(number, { number = it }, onScan = { scanning = true }, enabled = !busy, imeAction = ImeAction.Done)
                    Text(stringResource(R.string.hub_nfc_hint))
                } else if (identity == null && readers.isEmpty()) Text(stringResource(R.string.hub_reader_hint))
                identity?.let {
                    Text(it.commonName, style = MaterialTheme.typography.titleMedium)
                    if (!submitted) {
                        OutlinedTextField(value = pin, onValueChange = { s -> if (s.length <= 12 && s.all { c -> c in '0'..'9' }) pin = s },
                            label = { Text(stringResource(R.string.hub_pin)) }, singleLine = true,
                            visualTransformation = PasswordVisualTransformation(),
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword))
                        Text(stringResource(R.string.hub_pin_hint))
                    }
                }
                if (busy) CircularProgressIndicator()
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        }, confirmButton = {
            if (!submitted) Button(onClick = ::submit, enabled = !busy && !status.busy &&
                (if (identity == null) !nfc || vm.nfcAvailable && RomanianCEI.accepts(number) else pin.length in 4..12)) {
                Text(stringResource(if (identity == null) R.string.hub_identify else R.string.hub_cei_login))
            }
        }, dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) } })
}

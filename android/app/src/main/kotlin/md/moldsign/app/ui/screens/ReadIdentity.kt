package md.moldsign.app.ui.screens

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.sp
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import md.moldsign.app.R
import md.moldsign.app.hostActivity
import md.moldsign.app.nfc.*
import md.moldsign.app.presentation.CardPreview
import md.moldsign.app.presentation.IncompleteCardRead
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.presentation.MainViewModel.SigningMethod
import md.moldsign.core.*
import java.util.Locale

private enum class Entry { Choose, Camera, Scanning, Manual, Review, Reading }

@Composable
internal fun ColumnScope.ReadIdentity(vm: MainViewModel, expectedId: String?, onDismiss: () -> Unit, onSaved: (String) -> Unit) {
    val context = LocalContext.current
    val focus = LocalFocusManager.current
    val scope = rememberCoroutineScope()
    val status by vm.status.collectAsStateWithLifecycle()
    val phase by vm.detailNfcPhase.collectAsStateWithLifecycle()
    val connected = status.wallet.selectedCard
    // The choice here never changes the user's preferred signing method.
    val preferredMethod by vm.signingMethod.collectAsStateWithLifecycle()
    var method by remember { mutableStateOf(preferredMethod) }
    val nfc = method == SigningMethod.NFC
    var step by remember { mutableStateOf(Entry.Choose) }
    var error by remember { mutableIntStateOf(0) }
    var fields by remember { mutableStateOf(IdentityScan("", "", "")) }
    val signingCards by vm.signCards.collectAsStateWithLifecycle()
    val newCard = expectedId == null && nfc && preferredMethod == SigningMethod.NFC &&
        signingCards.selected.certificate == null
    var candidate by remember { mutableStateOf<String?>(null) }
    candidate?.let { code ->
        ReadRomanianCard(vm, null, onDismiss, initialCAN = code) { onDismiss() }
        return
    }
    var partial by remember { mutableStateOf<IdentityDocument?>(null) }
    var preview by remember { mutableStateOf<CardPreview?>(null) }
    var saving by remember { mutableStateOf(false) }

    fun scanned(result: IdentityScan?) {
        if (result == null) {
            error = R.string.eidui_scan_failed
            step = Entry.Choose
        } else {
            error = 0
            fields = result
            step = Entry.Review
        }
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        if (it) step = Entry.Camera else error = R.string.eidui_entry_camera_denied
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) {
            step = Entry.Scanning
            scope.launch {
                try {
                    val lines = withTimeoutOrNull(15_000L) { scanIdentityPhoto(context, uri) }.orEmpty()
                    val document = IdentityScan.recognize(lines)
                    val can = if (newCard && document == null) registrationCAN(lines) else null
                    if (can != null) candidate = can else scanned(document)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    scanned(null)
                }
            }
        }
    }
    fun read() {
        if (step == Entry.Reading || status.busy) return
        focus.clearFocus()
        val birth = IdentityScan.chipDate(fields.birth)
        val expiry = IdentityScan.chipDate(fields.expiry)
        if (birth == null || expiry == null || !TravelDocumentReader.validInput(fields.number, birth, expiry)) {
            error = R.string.eidui_invalid
            return
        }
        error = 0
        val previous = step
        step = Entry.Reading
        scope.launch {
            try {
                preview = partial?.let { vm.completeNfcRead(it, expectedId) }
                    ?: vm.readCardDetails(method, fields.number, birth, expiry, expectedId, expectedHolderId = fields.holderId)
                partial = null
            } catch (e: IncompleteCardRead) {
                partial = e.document
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = readError(e, nfc)
            } finally {
                step = previous
            }
        }
    }
    DisposableEffect(vm) {
        onDispose { if (step == Entry.Reading && vm.detailNfcPhase.value != null) vm.cancelNfc() }
    }

    val result = preview
    val document = result?.document ?: partial
    val waiting = step == Entry.Reading || step == Entry.Scanning
    val reviewing = document != null && !waiting
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(if (reviewing) R.string.eidui_details else R.string.eidui_title), Modifier.weight(1f),
            style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
        if (!reviewing) FilledTonalButton(onClick = {
            if (step == Entry.Camera) step = Entry.Choose else onDismiss()
        }) { Text(stringResource(R.string.action_cancel)) }
    }
    if (waiting) {
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(20.dp, Alignment.CenterVertically)) {
            CircularProgressIndicator()
            Text(stringResource(when {
                step == Entry.Scanning -> R.string.eidui_entry_scanning
                !nfc -> R.string.eidui_reading
                phase == NfcSigningController.Phase.Reading -> R.string.eidui_nfc_reading
                else -> R.string.eidui_hold
            }), textAlign = TextAlign.Center)
        }
        return
    }
    if (document != null) {
        val vaultAvailable = vm.identityVaultAvailable
        Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Icon(if (result == null) Icons.Outlined.Nfc else Icons.Outlined.CheckCircle, null,
                Modifier.size(32.dp), tint = MaterialTheme.colorScheme.primary)
            Text(stringResource(if (result == null) R.string.eidui_finish else R.string.eidui_save_explain),
                textAlign = TextAlign.Center)
            IdentityPreview(document, saved = false)
        }
        if (result != null && !vaultAvailable) {
            Text(stringResource(if (android.os.Build.VERSION.SDK_INT >= 30) R.string.eidui_secure_setup
                    else R.string.eidui_biometric_setup),
                style = MaterialTheme.typography.bodySmall, textAlign = TextAlign.Center)
        }
        if (error != 0) Text(stringResource(error), color = MaterialTheme.colorScheme.error)
        Button(
            onClick = {
                if (result == null) read()
                else {
                    error = 0
                    saving = true
                    scope.launch {
                        try {
                            val activity = context.hostActivity() as? FragmentActivity
                            if (activity != null && vm.saveCardDetails(activity, result)) onSaved(result.certificate.sha1Hex)
                            else error = R.string.eidui_failed_save
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Exception) {
                            error = R.string.eidui_failed_save
                        } finally {
                            saving = false
                        }
                    }
                }
            },
            enabled = !saving && !status.busy && (result == null || vaultAvailable),
            modifier = Modifier.padding(top = 8.dp).fillMaxWidth().heightIn(min = 52.dp).testTag("identity.save"),
        ) {
            if (saving) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            else Text(stringResource(if (result == null) R.string.eidui_read_certificate else R.string.eidui_save_card))
        }
        OutlinedButton(onClick = onDismiss, enabled = !saving,
            modifier = Modifier.padding(top = 8.dp).fillMaxWidth().heightIn(min = 48.dp)) {
            Text(stringResource(R.string.eidui_close))
        }
        return
    }

    key(step) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            if (step == Entry.Camera) {
                IdentityCamera(onScan = ::scanned, onCAN = if (newCard) ({ code -> candidate = code }) else null, onFailure = {
                    error = R.string.eidui_camera_failed
                    step = Entry.Choose
                })
                OutlinedButton(onClick = { step = Entry.Choose }) { Text(stringResource(R.string.eidui_entry_change)) }
                return@Column
            }
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                SigningMethod.entries.forEachIndexed { index, option ->
                    SegmentedButton(
                        selected = option == method, enabled = option != SigningMethod.NFC || vm.nfcAvailable,
                        onClick = { method = option; error = 0 },
                        shape = SegmentedButtonDefaults.itemShape(index, SigningMethod.entries.size),
                    ) { Text(stringResource(if (option == SigningMethod.NFC) R.string.sign_nfc else R.string.eidui_reader)) }
                }
            }
            if (step == Entry.Choose) {
                Text(stringResource(if (nfc) R.string.eidui_read_hint else R.string.eidui_usb_hint),
                    textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant)
                CardGuide(front = false)
                Text(stringResource(if (newCard) R.string.identity_scan_either else R.string.eidui_entry_intro), textAlign = TextAlign.Center,
                    style = MaterialTheme.typography.bodyMedium)
                if (error != 0) Text(stringResource(error), color = MaterialTheme.colorScheme.error)
                Button(
                    onClick = {
                        error = 0
                        if (context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED)
                            step = Entry.Camera else permission.launch(Manifest.permission.CAMERA)
                    },
                    modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp).testTag("identity.camera"),
                ) { ActionText(Icons.Outlined.DocumentScanner, R.string.eidui_entry_scan) }
                OutlinedButton(onClick = {
                    error = 0
                    picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                }, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp).testTag("identity.choose")) {
                    ActionText(Icons.Outlined.PhotoLibrary, R.string.eidui_choose)
                }
                if (newCard) OutlinedButton(onClick = { candidate = "" },
                    modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp).testTag("identity.can")) {
                    ActionText(Icons.Outlined.Edit, R.string.ro_access_number)
                }
                OutlinedButton(onClick = { error = 0; step = Entry.Manual },
                    modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp).testTag("identity.manual")) {
                    ActionText(Icons.Outlined.Edit, R.string.eidui_manual)
                }
                Text(stringResource(R.string.eidui_entry_photo_privacy), textAlign = TextAlign.Center,
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            } else {
                val manual = step == Entry.Manual
                Text(stringResource(if (manual) R.string.eidui_entry_front else R.string.eidui_entry_review),
                    textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant)
                var active by remember { mutableIntStateOf(0) }
                val highlight: (Int) -> Unit = { active = it }
                if (manual) {
                    CardGuide(front = true, focused = active)
                    Text(stringResource(R.string.eidui_example), style = MaterialTheme.typography.labelSmall)
                }
                InputRow(1, R.string.eidui_number, fields.number, R.string.eidui_number_hint, manual, highlight) {
                    fields = IdentityScan(it, fields.birth, fields.expiry)
                    error = 0
                }
                InputRow(2, R.string.eidui_birth, fields.birth, R.string.eidui_birth_hint, manual, highlight) {
                    fields = IdentityScan(fields.number, it, fields.expiry)
                    error = 0
                }
                InputRow(3, R.string.eidui_expiry, fields.expiry, R.string.eidui_expiry_hint, manual, highlight) {
                    fields = IdentityScan(fields.number, fields.birth, it)
                    error = 0
                }
                if (error != 0) Text(stringResource(error), color = MaterialTheme.colorScheme.error)
                if (!nfc && connected?.isReady != true) {
                    val permissionSlot = status.wallet.readers.firstOrNull { it.state == ReaderSlot.State.PermissionRequired }
                    if (permissionSlot != null) {
                        OutlinedButton(onClick = { vm.requestUsbPermission(permissionSlot.id) }) {
                            Text(stringResource(R.string.usb_permission_title))
                        }
                    } else Text(stringResource(R.string.eidui_no_reader), textAlign = TextAlign.Center)
                }
                Button(onClick = ::read, enabled = !status.busy && (nfc || connected?.isReady == true),
                    modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp).testTag("identity.read")) {
                    if (nfc) ActionText(Icons.Outlined.Nfc, R.string.eidui_entry_nfc)
                    else ActionText(Icons.Outlined.CreditCard, R.string.eidui_entry_reader)
                }
                Text(stringResource(R.string.eidui_entry_no_pin), style = MaterialTheme.typography.bodySmall)
                OutlinedButton(onClick = { error = 0; step = Entry.Choose }) { Text(stringResource(R.string.eidui_entry_change)) }
            }
        }
    }
}

private fun readError(error: Exception, nfc: Boolean) = when (error) {
    is TravelDocumentException -> when (error.reason) {
        TravelDocumentFailure.WRONG_CARD -> R.string.eidui_mismatch
        TravelDocumentFailure.INVALID_INPUT -> R.string.eidui_invalid
        TravelDocumentFailure.AUTHENTICATION_FAILED -> R.string.eidui_auth_failed
        TravelDocumentFailure.INTEGRITY_FAILED -> R.string.eidui_integrity
        TravelDocumentFailure.CONNECTION_LOST -> if (nfc) R.string.eidui_nfc_lost else R.string.eidui_failed
        else -> R.string.eidui_nfc_unavailable
    }
    is CardError.NoCard, is CardError.NoReader -> R.string.eidui_no_reader
    is CardError.Cancelled -> 0
    is NfcUnavailable -> R.string.nfc_enable
    is NfcConnectionLost, is NfcScanTimeout -> R.string.eidui_nfc_lost
    else -> if (nfc) R.string.eidui_nfc_unavailable else R.string.eidui_failed
}

@Composable
private fun ActionText(icon: ImageVector, text: Int) {
    Icon(icon, null, Modifier.size(22.dp))
    Spacer(Modifier.width(10.dp))
    Text(stringResource(text), textAlign = TextAlign.Center)
}

@Composable
private fun InputRow(index: Int, label: Int, value: String, hint: Int, showHint: Boolean, onFocus: (Int) -> Unit, onChange: (String) -> Unit) {
    val date = index != 1
    // Keep the IME's selection when separators are inserted. The String overload
    // cannot map its old cursor into rewritten text and can insert digits backwards.
    var editing by remember(index) { mutableStateOf(TextFieldValue(value, TextRange(value.length))) }
    OutlinedTextField(
        value = editing,
        onValueChange = { input ->
            editing = identityInput(input, date)
            if (editing.text != value) onChange(editing.text)
        },
        leadingIcon = { NumberBadge(index) },
        label = { Text(stringResource(label)) },
        placeholder = if (date) ({ Text(stringResource(R.string.eidui_date_hint)) }) else null,
        supportingText = if (showHint) ({ Text(stringResource(hint)) }) else null,
        keyboardOptions = KeyboardOptions(
            keyboardType = if (date) KeyboardType.Number else KeyboardType.Ascii,
            capitalization = if (date) KeyboardCapitalization.None else KeyboardCapitalization.Characters,
            imeAction = if (index == 3) ImeAction.Done else ImeAction.Next,
        ),
        modifier = Modifier.fillMaxWidth().testTag("identity.input.$index")
            .onFocusChanged { if (it.isFocused) onFocus(index) },
        singleLine = true,
    )
}

/** Map both ends of a selection through filtering and DD MM YYYY formatting. */
internal fun identityInput(input: TextFieldValue, date: Boolean): TextFieldValue {
    fun accepted(c: Char) = c in '0'..'9' || (!date && c.uppercaseChar() in 'A'..'Z')
    val limit = if (date) 8 else 9
    val raw = input.text.filter(::accepted).take(limit).uppercase(Locale.ROOT)
    val text = if (date) listOf(raw.take(2), raw.drop(2).take(2), raw.drop(4))
        .filter(String::isNotEmpty).joinToString(" ") else raw
    fun offset(position: Int): Int {
        val count = input.text.take(position).count(::accepted).coerceAtMost(limit)
        val afterSeparator = date && count in setOf(2, 4) && count < raw.length && position > 0 &&
            !accepted(input.text[position - 1])
        return (count + if (date) (if (count > 2) 1 else 0) + (if (count > 4) 1 else 0) +
            (if (afterSeparator) 1 else 0) else 0)
            .coerceAtMost(text.length)
    }
    return input.copy(text = text, selection = TextRange(offset(input.selection.start), offset(input.selection.end)),
        composition = input.composition?.let { TextRange(offset(it.start), offset(it.end)) })
}

@Composable
private fun NumberBadge(index: Int) {
    Box(Modifier.size(22.dp).background(MaterialTheme.colorScheme.primary, CircleShape), Alignment.Center) {
        Text(index.toString(), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onPrimary)
    }
}

/** Show the same numbered landmarks as the entry fields, with no real card data. */
@Composable
private fun CardGuide(front: Boolean, focused: Int = 0) {
    val shape = RoundedCornerShape(16.dp)
    val ink = Color(0xFF254174)
    val blue = Color(0xFF2350D8)
    val paper = Brush.linearGradient(listOf(Color(0xFFFAEAF2), Color(0xFFE0EAFC), Color(0xFFFAF5E9)))
    BoxWithConstraints(
        Modifier.widthIn(max = if (front) 300.dp else 216.dp).fillMaxWidth().aspectRatio(1.586f)
            .background(paper, shape).border(1.dp, ink.copy(alpha = .18f), shape).clearAndSetSemantics {},
    ) {
        val w = maxWidth
        val h = maxHeight
        @Composable
        fun rule(x: Float, y: Float, width: Float) {
            Box(Modifier.offset(w * x, h * y).size(w * width, 4.dp).background(ink.copy(alpha = .25f), CircleShape))
        }
        if (front) {
            rule(.06f, .1f, .87f)
            Icon(Icons.Outlined.AccountBox, null,
                Modifier.offset(w * .06f, h * .26f).size(w * .24f), tint = ink.copy(alpha = .60f))
            repeat(3) { rule(.36f, .25f + it * .11f, if (it == 0) .42f else .27f) }
            @Composable
            fun marker(index: Int, sample: String, x: Float, y: Float) {
                val active = index == focused
                val color = if (active) Color.White else blue
                Row(Modifier.offset(w * x, h * y).size(w * .345f, w * .096f)
                    .background(if (active) blue else Color.White, RoundedCornerShape(5.dp))
                    .padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                    Box(Modifier.size(w * .052f).background(color, CircleShape), Alignment.Center) {
                        Text(index.toString(), color = if (active) blue else Color.White, maxLines = 1,
                            autoSize = TextAutoSize.StepBased(5.sp, 11.sp))
                    }
                    Text(sample, color = color, maxLines = 1, fontFamily = FontFamily.Monospace,
                        fontWeight = FontWeight.Bold, autoSize = TextAutoSize.StepBased(5.sp, 13.sp))
                }
            }
            marker(1, "E12345678", .33f, .57f)
            marker(2, "14 06 1990", .63f, .4f)
            marker(3, "25 11 2035", .33f, .77f)
        } else {
            Icon(Icons.Outlined.Memory, null, Modifier.offset(w * .08f, h * .14f).size(w * .16f), tint = ink)
            repeat(4) { rule(.32f, .13f + it * .09f, if (it == 2) .38f else .55f) }
            Column(Modifier.offset(w * .06f, h * .56f).size(w * .88f, h * .33f)
                .background(Color.White, RoundedCornerShape(6.dp)).border(2.dp, blue, RoundedCornerShape(6.dp))
                .padding(4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                repeat(3) {
                    Text("<".repeat(30), Modifier.weight(1f), color = blue, maxLines = 1,
                        fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold,
                        autoSize = TextAutoSize.StepBased(4.sp, 11.sp))
                }
            }
        }
    }
}

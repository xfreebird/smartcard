package md.moldsign.app.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.TextObfuscationMode
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import md.moldsign.app.R
import md.moldsign.app.hostActivity
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.pin.TokenPinIdentity
import md.moldsign.core.CertificateSummary

@Composable
internal fun SavedCardsScreen(vm: MainViewModel, onBack: () -> Unit) {
    val demo = !vm.identityPreviewAvailable
    val samples = if (demo) {
        val status by vm.status.collectAsStateWithLifecycle()
        remember(status.wallet) { status.wallet.readyCards.mapNotNull { DemoIdentity.sample(it.certificate) } }
    } else emptyList()
    val cards = if (demo) samples.map { it.certificate } else vm.knownCards.collectAsStateWithLifecycle().value
    val primary = if (demo) cards.firstOrNull()?.sha1Hex else vm.defaultCardId.collectAsStateWithLifecycle().value
    val pins = if (demo) emptySet() else vm.savedPinIds.collectAsStateWithLifecycle().value
    val photos = if (demo) cards.map { it.sha1Hex }.toSet() else vm.savedDetailIds.collectAsStateWithLifecycle().value
    // USB tokens have their own page.
    val unmatched = (pins + photos).filter { TokenPinIdentity.parse(it) == null }.toSet() - cards.map { it.sha1Hex }.toSet()
    val empty = cards.isEmpty() && unmatched.isEmpty()
    var removeUnmatched by remember { mutableStateOf<String?>(null) }
    var selected by remember { mutableStateOf<String?>(null) }
    var open by remember { mutableStateOf(false) }
    BackHandler(enabled = !open, onBack = onBack)
    Column(Modifier.fillMaxSize().testTag("saved_cards"), horizontalAlignment = Alignment.CenterHorizontally) {
        Row(Modifier.widthIn(max = 608.dp).fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack, modifier = Modifier.testTag("saved_cards_back")) {
                Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.browser_back))
            }
            Text(stringResource(R.string.eidui_card_saved_identities_title), Modifier.weight(1f),
                style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            if (!demo && !empty) IconButton(onClick = { selected = null; open = true }) {
                Icon(Icons.Outlined.Add, stringResource(R.string.eidui_add), tint = MaterialTheme.colorScheme.primary)
            }
        }
        Column(Modifier.widthIn(max = 608.dp).verticalScroll(rememberScrollState()).padding(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (empty) {
                Spacer(Modifier.height(36.dp))
                Icon(Icons.Outlined.Badge, null, Modifier.size(60.dp), tint = MaterialTheme.colorScheme.primary)
                Text(stringResource(R.string.eidui_card_saved_empty), style = MaterialTheme.typography.titleMedium)
                if (!demo) {
                    Text(stringResource(R.string.eidui_save_explain), textAlign = TextAlign.Center,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Button(onClick = { selected = null; open = true }, Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
                        Icon(Icons.Outlined.Add, null)
                        Spacer(Modifier.width(8.dp))
                        Text(stringResource(R.string.eidui_add))
                    }
                }
            }
            cards.forEach { card ->
                val id = card.sha1Hex
                Surface(
                    onClick = { selected = id; open = true },
                    modifier = Modifier.fillMaxWidth().testTag("saved_card_$id"),
                    shape = RoundedCornerShape(20.dp),
                    color = MaterialTheme.colorScheme.surfaceContainerLowest,
                ) {
                    Row(Modifier.padding(16.dp), horizontalArrangement = Arrangement.spacedBy(14.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Icon(if (id == primary) Icons.Outlined.Verified else Icons.Outlined.Badge, null,
                            Modifier.size(30.dp), tint = MaterialTheme.colorScheme.primary)
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(card.commonName, style = MaterialTheme.typography.titleMedium)
                            val parts = listOfNotNull(
                                if (id == primary) stringResource(R.string.eidui_default_badge) else null,
                                id.takeLast(8),
                                if (id in photos) stringResource(R.string.eidui_photo) else null,
                                if (id in pins) stringResource(R.string.card_pin_saved) else null,
                            )
                            Text(parts.joinToString(" · "), style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null)
                    }
                }
            }
            // Older versions could save a PIN before the public certificate was recorded.
            // Keep it manageable until that same certificate is read through either transport.
            unmatched.forEach { id ->
                Surface(shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest) {
                    Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(Icons.Outlined.Lock, null)
                        Column(Modifier.weight(1f)) {
                            Text(stringResource(if (id in pins) R.string.card_pin_saved else R.string.eidui_photo))
                            Text(id.takeLast(8), style = MaterialTheme.typography.bodySmall)
                        }
                        IconButton(onClick = { removeUnmatched = id }) {
                            Icon(Icons.Outlined.Delete, stringResource(R.string.eidui_remove),
                                tint = MaterialTheme.colorScheme.error)
                        }
                    }
                }
            }
        }
    }
    removeUnmatched?.takeIf { it in unmatched }?.let { id ->
        ConfirmRemoval(Removal.Card, enabled = true, onDismiss = { removeUnmatched = null }) {
            vm.forgetCard(id)
        }
    }
    if (open) {
        if (demo) samples.firstOrNull { it.certificate.sha1Hex == selected }?.let { sample ->
            DemoIdentityDialog(sample) { open = false }
        } else CardDialog(vm, selected, startReading = selected == null) { open = false }
    }
}

@Composable
internal fun IdentityDetailsSheet(vm: MainViewModel, cardId: String?, onDismiss: () -> Unit) {
    val saved by vm.savedDetailIds.collectAsStateWithLifecycle()
    val ink by vm.savedInkIds.collectAsStateWithLifecycle()
    CardDialog(vm, cardId, startReading = cardId !in saved && cardId !in ink, onDismiss = onDismiss)
}

private val secureDialog = DialogProperties(
    securePolicy = SecureFlagPolicy.SecureOn,
    dismissOnClickOutside = false,
    usePlatformDefaultWidth = false,
    decorFitsSystemWindows = false,
)

@Composable
internal fun ShareCeiDialog(vm: MainViewModel, computer: String, der: ByteArray, dismiss: () -> Unit, share: (ByteArray) -> Unit) {
    val card = remember(der) { md.moldsign.core.CertificateSummary.eid(der) }
    Dialog(onDismissRequest = dismiss, properties = secureDialog) {
        IdentityDialogBars()
        Surface(Modifier.fillMaxSize()) {
            Box(Modifier.fillMaxSize().safeDrawingPadding().imePadding(), contentAlignment = Alignment.TopCenter) {
                Column(Modifier.widthIn(max = 608.dp).fillMaxSize().padding(horizontal = 16.dp)) {
                    ReadRomanianCard(vm, card, dismiss, computer = computer, share = share, onDone = dismiss)
                }
            }
        }
    }
}

@Composable
private fun CardDialog(vm: MainViewModel, initialId: String?, startReading: Boolean, onDismiss: () -> Unit) {
    // Discard transient scans and PIN fields on a device lock. An ordinary
    // detour through the photo picker or Files keeps the draft intact.
    val generation by vm.identityLockGeneration.collectAsStateWithLifecycle()
    val openedAt = remember(vm) { vm.identityLockGeneration.value }
    if (generation != openedAt) {
        LaunchedEffect(Unit) { onDismiss() }
        return
    }
    var selected by remember { mutableStateOf(initialId) }
    var reading by remember { mutableStateOf(startReading) }
    val cards by vm.knownCards.collectAsStateWithLifecycle()
    val card = cards.find { it.sha1Hex == selected }
    // A Romanian identity card is read with its access number: the card says which card it is.
    val romanian = (card ?: selected?.let(vm::signingCertificate))?.takeIf { it.isRomanianCEI }
    Dialog(onDismissRequest = onDismiss, properties = secureDialog) {
        IdentityDialogBars()
        Surface(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }) {
            Box(Modifier.fillMaxSize().safeDrawingPadding().imePadding(), contentAlignment = Alignment.TopCenter) {
                Column(Modifier.widthIn(max = 608.dp).fillMaxSize().padding(horizontal = 16.dp)) {
                    if (reading && romanian != null) {
                        ReadRomanianCard(vm, romanian, onDismiss) { if (card != null) reading = false else onDismiss() }
                    } else if (reading) {
                        ReadIdentity(vm, selected, onDismiss) { id ->
                            selected = id
                            reading = false
                        }
                    } else if (card != null) {
                        ManageCard(vm, card, onDismiss) { reading = true }
                    } else {
                        // A save can finish before lifecycle collection delivers the new list.
                        LaunchedEffect(selected, cards) {
                            if (vm.knownCards.value.none { it.sha1Hex == selected }) onDismiss()
                        }
                    }
                }
            }
        }
    }
}

internal enum class Removal(val label: Int, val hint: Int) {
    Card(R.string.eidui_remove, R.string.eidui_remove_hint),
    Photo(R.string.eidui_preview_delete, R.string.eidui_delete),
    Ink(R.string.ro_delete_ink, R.string.ro_remove_ink_hint),
    Pin(R.string.eidui_pin_remove, R.string.eidui_pin_remove_hint),
}

@Composable
private fun ColumnScope.ManageCard(vm: MainViewModel, card: CertificateSummary, onDismiss: () -> Unit, onRead: () -> Unit) {
    val id = card.sha1Hex
    val pins by vm.savedPinIds.collectAsStateWithLifecycle()
    val photos by vm.savedDetailIds.collectAsStateWithLifecycle()
    val inks by vm.savedInkIds.collectAsStateWithLifecycle()
    val images by vm.ceiImages.collectAsStateWithLifecycle()
    val ink = images?.takeIf { card.isRomanianCEI && it.handwriting != null && it.certificate.der.contentEquals(card.der) }
    val unlocked by vm.unlockedDetails.collectAsStateWithLifecycle()
    val primary by vm.defaultCardId.collectAsStateWithLifecycle()
    val status by vm.status.collectAsStateWithLifecycle()
    val activity = LocalContext.current.hostActivity() as? FragmentActivity
    val document = unlocked[id]
    var confirm by remember { mutableStateOf<Removal?>(null) }
    var certificate by remember { mutableStateOf(false) }
    /** True: another PIN in place of the saved one. */
    var pinPrompt by remember { mutableStateOf<Boolean?>(null) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableIntStateOf(0) }
    val enabled = !busy && !status.busy && !vm.demoMode
    val scope = rememberCoroutineScope()

    fun authenticate(pin: CharArray? = null, replacing: Boolean = false, inkOnly: Boolean = false, approval: (String) -> Boolean = { false }) {
        error = 0
        busy = true
        scope.launch {
            try {
                val ok = activity != null && if (inkOnly) vm.unlockInk(activity, card)
                    else if (pin == null) vm.unlockDetails(activity, id)
                    else vm.setCardPin(activity, id, pin, approval, replacing)
                if (!ok) error = if (pin == null) R.string.eidui_preview_failed else R.string.eidui_failed_save
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                error = if (pin == null) R.string.eidui_preview_failed else R.string.eidui_failed_save
            } finally {
                pin?.fill('\u0000')
                busy = false
            }
        }
    }
    LaunchedEffect(id) {
        if (document == null && id in photos && enabled) authenticate()
    }
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.card_details_title), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.Bold)
        CardCloseButton(onDismiss)
    }
    Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 16.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Text(card.commonName, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
        if (id == primary) {
            Text(stringResource(R.string.eidui_default_card), color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else {
            OutlinedButton(onClick = { vm.setDefaultCard(id) }, enabled = enabled) {
                Icon(Icons.Outlined.StarOutline, null, Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.eidui_make_default))
            }
        }
        if (busy) CircularProgressIndicator()
        if (error != 0) Text(stringResource(error), color = MaterialTheme.colorScheme.error)
        CardPinChangeAction(vm, card, enabled, "saved_card_change_pin")
        if (document != null) {
            IdentityPreview(document, saved = true)
        } else if (id !in photos) {
            Text(stringResource(R.string.eidui_signed_card_hint), color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.Center)
        }
        Surface(color = MaterialTheme.colorScheme.surfaceContainerLow, shape = RoundedCornerShape(20.dp)) {
            Column {
                if (card.isRomanianCEI) {
                    if (ink != null) {
                        Column(Modifier.fillMaxWidth().padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            RomanianImagesPreview(ink, showDocument = false)
                        }
                    }
                    if (id !in inks || ink == null) {
                        CardAction(Icons.Outlined.Edit, R.string.ro_handwriting,
                            if (id in inks) R.string.eidui_preview_open else R.string.ro_save_ink, enabled) {
                            if (id in inks) authenticate(inkOnly = true)
                            else {
                                if (ink == null) vm.lockCei()
                                onRead()
                            }
                        }
                        HorizontalDivider(Modifier.padding(horizontal = 16.dp))
                    }
                    if (id in inks) {
                        CardAction(Icons.Outlined.Delete, R.string.ro_custom, R.string.ro_delete_ink, enabled, removing = true) {
                            confirm = Removal.Ink
                        }
                        HorizontalDivider(Modifier.padding(horizontal = 16.dp))
                    }
                }
                // What a Romanian card showed is in memory until it is saved: the same row leads to saving it.
                if (document == null || card.isRomanianCEI && id !in photos) {
                    val saved = id in photos
                    CardAction(Icons.Outlined.Portrait, R.string.eidui_photo,
                        if (saved) R.string.eidui_preview_open else R.string.eidui_signed_card_add, enabled) {
                        if (saved) authenticate() else {
                            if (card.isRomanianCEI && document == null) vm.lockCei()
                            onRead()
                        }
                    }
                    HorizontalDivider(Modifier.padding(horizontal = 16.dp))
                }
                CardAction(Icons.Outlined.Key, R.string.eidui_pin,
                    if (id in pins) R.string.eidui_pin_remove else R.string.eidui_pin_set, enabled, removing = id in pins) {
                    when {
                        id in pins -> confirm = Removal.Pin
                        !vm.pinVaultAvailable -> error = R.string.eidui_biometric_setup
                        else -> pinPrompt = false
                    }
                }
                if (id in pins) SavedPinRow(Icons.Outlined.Key, R.string.saved_pin_change_title, R.string.saved_pin_change_detail,
                    enabled = enabled, modifier = Modifier.testTag("saved_card_replace_pin")) {
                    if (vm.pinVaultAvailable) pinPrompt = true else error = R.string.eidui_biometric_setup
                }
                HorizontalDivider(Modifier.padding(horizontal = 16.dp))
                Row(Modifier.fillMaxWidth().clickable { certificate = !certificate }.padding(16.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.Verified, null)
                    Text(stringResource(R.string.eidui_certificate_heading), Modifier.weight(1f))
                    Icon(if (certificate) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, null)
                }
                if (certificate) CardDetails(card)
            }
        }
        if (id in photos) {
            OutlinedButton(
                onClick = { confirm = Removal.Photo },
                enabled = enabled,
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.onSurfaceVariant),
            ) {
                Icon(Icons.Outlined.HideImage, null, Modifier.size(20.dp))
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.eidui_preview_delete), textAlign = TextAlign.Center)
            }
        }
    }
    HorizontalDivider()
    OutlinedButton(
        onClick = { confirm = Removal.Card },
        enabled = enabled,
        modifier = Modifier.padding(vertical = 12.dp).fillMaxWidth().heightIn(min = 48.dp).testTag("saved_card_remove"),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.error.copy(alpha = if (enabled) 0.45f else 0.12f)),
        colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error),
    ) {
        Icon(Icons.Outlined.Delete, null, Modifier.size(20.dp))
        Spacer(Modifier.width(8.dp))
        Text(stringResource(R.string.eidui_remove), textAlign = TextAlign.Center)
    }
    pinPrompt?.let { replacing ->
        val approval = remember(vm, id) { vm.unlockedPinSaveAuthority() }
        // Deleted while the form was open: there is nothing to replace.
        LaunchedEffect(id in pins) { if (replacing && id !in pins) pinPrompt = null }
        SavePinDialog(replacing, onDismiss = { pinPrompt = null }, romanian = card.isRomanianCEI) { pin ->
            pinPrompt = null
            authenticate(pin, replacing, approval = approval)
        }
    }
    confirm?.let { action ->
        ConfirmRemoval(action, enabled, onDismiss = { confirm = null }) {
            when (action) {
                Removal.Card -> { vm.forgetCard(id); onDismiss() }
                Removal.Photo -> vm.forgetDetails(id)
                Removal.Ink -> vm.forgetInk(id)
                Removal.Pin -> vm.forgetPin(id)
            }
        }
    }
}

@Composable
internal fun ConfirmRemoval(action: Removal, enabled: Boolean, detail: String? = null, hint: Int = action.hint,
                            onDismiss: () -> Unit, onConfirm: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(action.label)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                detail?.let { Text(it) }
                Text(stringResource(hint))
            }
        },
        confirmButton = {
            TextButton(onClick = {
                onDismiss()
                onConfirm()
            }, enabled = enabled, modifier = Modifier.testTag("saved_card_confirm_remove")) {
                Text(stringResource(action.label), color = MaterialTheme.colorScheme.error)
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) } },
    )
}

@Composable
internal fun CardCloseButton(onDismiss: () -> Unit, modifier: Modifier = Modifier) {
    FilledTonalButton(onClick = onDismiss, modifier = modifier, contentPadding = PaddingValues(horizontal = 16.dp)) {
        Text(stringResource(R.string.eidui_close))
    }
}

@Composable
private fun CardAction(
    icon: ImageVector, label: Int, action: Int, enabled: Boolean, removing: Boolean = false, onClick: () -> Unit,
) {
    FlowRow(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.End),
        verticalArrangement = Arrangement.spacedBy(8.dp),
        itemVerticalAlignment = Alignment.CenterVertically,
    ) {
        Row(Modifier.weight(1f).heightIn(min = 36.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null)
            Spacer(Modifier.width(12.dp))
            Text(stringResource(label))
        }
        FilledTonalButton(
            onClick = onClick, enabled = enabled, contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
            colors = ButtonDefaults.filledTonalButtonColors(
                containerColor = if (removing) MaterialTheme.colorScheme.surfaceContainerHigh else MaterialTheme.colorScheme.primaryContainer,
                contentColor = if (removing) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onPrimaryContainer,
            ),
        ) {
            Text(stringResource(action), textAlign = TextAlign.Center)
        }
    }
}

@Composable
private fun SavePinDialog(replacing: Boolean, onDismiss: () -> Unit, romanian: Boolean = false, onSave: (CharArray) -> Unit) {
    // A Romanian identity card's signing PIN: six to twelve characters, letters and signs included.
    val longest = if (romanian) md.moldsign.core.RomanianCEI.PIN_MAXIMUM else 8
    val shortest = if (romanian) md.moldsign.core.RomanianCEI.PIN_MINIMUM else 4
    // Keep only a composition-local buffer. Neither SavedState nor clipboard should contain the PIN.
    val pin = remember { TextFieldState() }
    val repeated = remember { TextFieldState() }
    val same = pin.text.contentEquals(repeated.text)
    val digits = InputTransformation {
        if (length > longest || asCharSequence().any { if (romanian) it.code !in 0x20..0x7E else it !in '0'..'9' }) revertAllChanges()
    }
    // Letters need the ordinary password keyboard; the other cards keep the digits.
    val keyboard = KeyboardOptions(keyboardType = if (romanian) KeyboardType.Password else KeyboardType.NumberPassword)
    AlertDialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(securePolicy = SecureFlagPolicy.SecureOn),
        title = { Text(stringResource(if (replacing) R.string.saved_pin_change_title else R.string.eidui_pin_set)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                if (replacing) Text(stringResource(R.string.saved_pin_change_detail), fontWeight = FontWeight.SemiBold)
                Text(stringResource(R.string.eidui_pin_hint))
                // The Romanian rule is a sentence: it goes under the field, where it has room. As the label it
                // wrapped inside the outline, and the dialog was laid out again without end.
                OutlinedSecureTextField(
                    state = pin, label = { Text(stringResource(if (romanian) R.string.ro_pin_title else R.string.pin_hint)) },
                    supportingText = if (romanian) ({ Text(stringResource(R.string.ro_pin_format)) }) else null,
                    inputTransformation = digits, textObfuscationMode = TextObfuscationMode.Hidden,
                    keyboardOptions = keyboard,
                    modifier = Modifier.testTag("saved_card_pin"),
                )
                if (replacing) {
                    val mismatch = repeated.text.isNotEmpty() && repeated.text.length >= pin.text.length && !same
                    OutlinedSecureTextField(
                        state = repeated, label = { Text(stringResource(R.string.pin_new_repeat)) }, isError = mismatch,
                        supportingText = if (mismatch) ({ Text(stringResource(R.string.pin_change_mismatch)) }) else null,
                        inputTransformation = digits, textObfuscationMode = TextObfuscationMode.Hidden,
                        keyboardOptions = keyboard,
                        modifier = Modifier.testTag("saved_card_pin_repeat"),
                    )
                }
            }
        },
        confirmButton = {
            TextButton(onClick = {
                val chars = CharArray(pin.text.length) { pin.text[it] }
                pin.edit { replace(0, length, "") }
                repeated.edit { replace(0, length, "") }
                onSave(chars)
            }, enabled = pin.text.length in shortest..longest && (!replacing || same), modifier = Modifier.testTag("saved_card_pin_save")) {
                Text(stringResource(R.string.eidui_save))
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) } },
    )
}

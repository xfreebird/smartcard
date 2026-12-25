package md.moldsign.app.ui.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import md.moldsign.app.R
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.presentation.toCardWalletContent
import md.moldsign.app.presentation.tokenDescription
import md.moldsign.app.presentation.tokenFingerprint
import md.moldsign.app.ui.components.CardWallet
import md.moldsign.app.ui.features.SigningMethodMenu
import md.moldsign.app.ui.theme.Tokens
import md.moldsign.core.WalletCard

/** NFC stays compact; reader setup and connected cards are visible where the user needs them. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SigningMethodPicker(vm: MainViewModel, onOpenCard: () -> Unit, compact: Boolean = false) {
    val method by vm.signingMethod.collectAsStateWithLifecycle()
    val status by vm.status.collectAsStateWithLifecycle()
    val working by vm.working.collectAsStateWithLifecycle()
    val identity by vm.nfcIdentity.collectAsStateWithLifecycle()
    val cards by vm.knownCards.collectAsStateWithLifecycle()
    val enabled = !working && !status.busy
    val nfc = method == MainViewModel.SigningMethod.NFC
    val phoneHome = !compact && androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp < 600
    var choosing by remember { mutableStateOf(false) }
    var methods by remember { mutableStateOf(false) }
    var readerCards by remember { mutableStateOf(false) }
    var help by remember { mutableStateOf(false) }
    var preview by remember { mutableStateOf<DemoIdentity?>(null) }
    preview?.let { sample -> DemoIdentityDialog(sample) { preview = null } }
    val window = androidx.compose.ui.platform.LocalConfiguration.current
    val sideBySide = !compact && window.screenWidthDp >= 680 && window.screenHeightDp < 500
    // Move the existing card and its dialog between layouts. Recreating it would
    // discard a scan in progress or repeat the biometric prompt on rotation.
    val identityHome = remember(vm) {
        movableContentOf { useNfc: Boolean, idle: Boolean, openCard: () -> Unit ->
            SigningIdentityHome(vm, useNfc, idle, openCard)
        }
    }
    val identityIdle = enabled && !help && !methods
    val token = status.wallet.selectedCard?.takeIf {
        !nfc && (it.needsCertificateChoice || it.certificate?.isEPass2003 == true)
    }
    val previewPane: @Composable () -> Unit = {
        Column(Modifier.widthIn(max = 442.dp).fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (!compact) identityHome(nfc, identityIdle, onOpenCard)
            else CardWallet(status.wallet.toCardWalletContent(status.busy), onSelect = vm::selectCard,
                onReread = vm::rereadCards, onAllowUsb = vm::requestUsbPermission,
                selectionEnabled = identityIdle, modifier = Modifier.testTag("reader.cards"))
            if (token != null && token.choices.isNotEmpty()) TokenCertificatePicker(vm, token, enabled)
        }
    }
    val controls: @Composable () -> Unit = {
        if (!compact) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(stringResource(R.string.guided_start),
                    style = if (sideBySide) MaterialTheme.typography.titleLarge else MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                if (!phoneHome && !sideBySide) Text(stringResource(R.string.guided_start_body),
                    style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            }
        }
        Surface(shape = RoundedCornerShape(22.dp), color = MaterialTheme.colorScheme.surfaceContainerLowest) {
            Column {
                Box {
                    ChoiceRow(if (nfc) Icons.Outlined.Nfc else Icons.Outlined.CreditCard,
                        stringResource(if (nfc) R.string.guided_contactless else R.string.guided_reader),
                        caption = stringResource(R.string.guided_method_caption), enabled = enabled,
                        modifier = Modifier.heightIn(min = if (!compact) 88.dp else 0.dp).testTag("sign.method"), onClick = { methods = true })
                    SigningMethodMenu(vm, enabled, methods, "sign") { methods = false }
                }
                if (!nfc && compact && token == null) {
                    HorizontalDivider(Modifier.padding(start = 56.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.3f))
                    ChoiceRow(Icons.Outlined.PersonOutline,
                        status.wallet.selectedCard?.certificate?.commonName
                            ?: md.moldsign.app.presentation.statusLabel(androidx.compose.ui.platform.LocalContext.current, status),
                        caption = status.wallet.selectedCard?.readerName,
                        enabled = enabled, onClick = { readerCards = true }, modifier = Modifier.testTag("signing.reader.cards"))
                }
                if (nfc && compact && vm.demoMode) {
                    val certificate = status.wallet.selectedCard?.certificate
                    remember(certificate) { DemoIdentity.sample(certificate) }?.let { sample ->
                        HorizontalDivider(Modifier.padding(start = 56.dp))
                        ChoiceRow(Icons.Outlined.PersonOutline, sample.certificate.commonName,
                            enabled = enabled, onClick = { preview = sample }, modifier = Modifier.testTag("demo.identity.view"))
                    }
                } else if (nfc && cards.isNotEmpty() && compact) {
                    HorizontalDivider(Modifier.padding(start = 56.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.3f))
                    ChoiceRow(Icons.Outlined.PersonOutline, identity?.commonName ?: stringResource(R.string.nfc_card_any),
                        enabled = enabled, onClick = { choosing = true }, modifier = Modifier.testTag("nfc.card"))
                }
            }
        }
        TextButton(onClick = { help = true }, modifier = Modifier.testTag("nfc.help.open")) {
            Icon(Icons.Outlined.HelpOutline, null, Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.nfc_how_it_works))
        }
    }
    val bodyModifier = Modifier.widthIn(max = 560.dp).fillMaxWidth()
    if (sideBySide) {
        Row(bodyModifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.weight(1.12f)) { previewPane() }
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(4.dp)) { controls() }
        }
    } else {
        Column(bodyModifier, horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(if (compact) 12.dp else if (phoneHome) 8.dp else 24.dp)) {
            if (!compact || token != null) previewPane()
            controls()
        }
    }
    if (readerCards) ModalBottomSheet(onDismissRequest = { readerCards = false },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.verticalScroll(rememberScrollState()).navigationBarsPadding().padding(24.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            Text(stringResource(R.string.settings_card_reader), style = MaterialTheme.typography.headlineSmall)
            if (vm.demoMode) SigningIdentityHome(vm, nfc = false, idle = enabled, onOpenCard = onOpenCard)
            else CardWallet(status.wallet.toCardWalletContent(status.busy), onSelect = vm::selectCard, onReread = vm::rereadCards,
                onAllowUsb = vm::requestUsbPermission, selectionEnabled = enabled, modifier = Modifier.testTag("reader.cards"))
            if (token != null && token.choices.isNotEmpty()) TokenCertificatePicker(vm, token, enabled)
            if (status.wallet.cards.size > 1) Text(stringResource(R.string.guided_reader_swipe))
            TextButton(onClick = { readerCards = false }, modifier = Modifier.fillMaxWidth()) { Text(stringResource(R.string.action_close)) }
        }
    }
    if (help) SigningHelpDialog(vm, nfc) { help = false }
    if (choosing) ModalBottomSheet(onDismissRequest = { choosing = false }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(R.string.nfc_choose_card), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
            TextButton(onClick = { vm.selectNfcCard(null); choosing = false }, modifier = Modifier.fillMaxWidth().testTag("nfc.another")) {
                Text(stringResource(R.string.nfc_another_card))
            }
            cards.forEach { card ->
                TextButton(onClick = { vm.selectNfcCard(card); choosing = false }, modifier = Modifier.fillMaxWidth()) {
                    Text(card.commonName, Modifier.weight(1f))
                    Text(card.serialHex.takeLast(8), style = MaterialTheme.typography.bodySmall)
                }
            }
        }
    }
}

/** Keep the reader carousel independent of the signing certificate selected on each token. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun TokenCertificatePicker(vm: MainViewModel, card: WalletCard, enabled: Boolean) {
    var open by remember(card.readerId, card.generation, card.choices) { mutableStateOf(false) }
    val title = stringResource(R.string.token_choose_certificate)
    val fingerprint = card.certificate?.tokenFingerprint()
    // Match the face inside the carousel, including its selection ring.
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Surface(onClick = { open = true }, enabled = enabled, shape = RoundedCornerShape(Tokens.RadiusControl),
            color = MaterialTheme.colorScheme.surfaceContainerLow,
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            modifier = Modifier.widthIn(max = 452.dp).fillMaxWidth().padding(horizontal = Tokens.S4 + 5.dp)
                .testTag("token.certificate.choose")) {
            Row(Modifier.heightIn(min = 48.dp).padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Outlined.Verified, contentDescription = null, tint = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.size(20.dp))
                if (fingerprint == null) {
                    Text(title, modifier = Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                } else {
                    Text(fingerprint, modifier = Modifier.weight(1f), maxLines = 1, softWrap = false,
                        fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Medium,
                        autoSize = TextAutoSize.StepBased(with(LocalDensity.current) { 7.dp.toSp() }, 16.sp))
                }
                Icon(Icons.Outlined.UnfoldMore, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(18.dp))
            }
        }
    }
    if (open) ModalBottomSheet(onDismissRequest = { open = false },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.verticalScroll(rememberScrollState()).navigationBarsPadding().padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(title, style = MaterialTheme.typography.headlineSmall)
            Text(card.readerName, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Column(Modifier.selectableGroup(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                card.choices.forEachIndexed { index, certificate ->
                    AuthenticationOption(certificate.commonName,
                        selected = card.certificate?.der.contentEquals(certificate.der), enabled = enabled,
                        detail = certificate.tokenDescription(), modifier = Modifier.testTag("token.certificate.$index"),
                        onClick = { vm.selectCertificate(card, certificate); open = false })
                }
            }
            TextButton(onClick = { open = false }, modifier = Modifier.fillMaxWidth()) {
                Text(stringResource(R.string.action_close))
            }
        }
    }
}

@Composable
fun ChoiceRow(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, modifier: Modifier = Modifier,
              caption: String? = null, enabled: Boolean = true, onClick: () -> Unit) {
    Surface(onClick = onClick, enabled = enabled, color = Color.Transparent, modifier = modifier.fillMaxWidth()) {
        Row(Modifier.padding(18.dp).heightIn(min = 28.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Icon(icon, null, Modifier.size(24.dp), tint = MaterialTheme.colorScheme.primary)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                if (caption != null) Text(caption, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(title, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium)
            }
            Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
internal fun SigningCardIllustration(locked: Boolean = false, choose: Boolean = false, enabled: Boolean = true, onRead: (() -> Unit)? = null) {
    val brand = MaterialTheme.colorScheme.primary
    Box(Modifier.width(240.dp).height(214.dp)) {
        Box(Modifier.size(230.dp, 175.dp), contentAlignment = Alignment.Center) {
            Box(Modifier.size(210.dp, 140.dp).rotate(7f).background(brand.copy(alpha = 0.07f), RoundedCornerShape(22.dp)))
            Row(Modifier.size(192.dp, 122.dp).rotate(-6f)
                .background(Brush.linearGradient(listOf(brand, brand.copy(alpha = 0.78f))), RoundedCornerShape(20.dp)),
                horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.Badge, null, Modifier.size(46.dp), tint = Color.White.copy(alpha = 0.9f))
                Spacer(Modifier.width(16.dp))
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Box(Modifier.size(48.dp, 5.dp).background(Color.White.copy(alpha = 0.9f), CircleShape))
                    Box(Modifier.size(34.dp, 5.dp).background(Color.White.copy(alpha = 0.45f), CircleShape))
                }
            }
        }
        val tap = if (onRead == null) Modifier else Modifier.testTag("sign.readCard")
            .clickable(enabled = enabled, role = Role.Button, onClick = onRead)
        Column(Modifier.align(Alignment.TopEnd).padding(top = 110.dp).then(tap),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Surface(Modifier.size(64.dp), shape = CircleShape,
                color = MaterialTheme.colorScheme.surfaceContainerLowest, shadowElevation = 3.dp) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(when {
                        locked -> Icons.Outlined.Fingerprint
                        choose -> Icons.Outlined.Style
                        else -> Icons.Outlined.Nfc
                    }, null, Modifier.size(32.dp), tint = brand)
                }
            }
            if (onRead != null) Text(stringResource(when {
                choose -> R.string.nfc_choose_card
                locked -> R.string.home_card_short_unlock
                else -> R.string.home_identity_read
            }), color = brand, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SigningHelpDialog(vm: MainViewModel, nfc: Boolean, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, modifier = Modifier.testTag("nfc.help")) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(24.dp)) {
            Text(stringResource(R.string.nfc_how_it_works), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
            SigningHelpContent(vm, nfc)
            TextButton(onClick = onDismiss, modifier = Modifier.fillMaxWidth().testTag("nfc.help.close")) { Text(stringResource(R.string.action_close)) }
        }
    }
}

@Composable
fun NfcHelpContent() {
    Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { SigningCardIllustration() }
            listOf(R.string.nfc_guide_document to R.string.nfc_guide_document_body,
                R.string.nfc_guide_pin to R.string.nfc_guide_pin_body,
                R.string.nfc_guide_tap to R.string.nfc_guide_tap_android).forEachIndexed { index, (title, detail) ->
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    Text((index + 1).toString(), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(stringResource(title), style = MaterialTheme.typography.titleMedium)
                        Text(stringResource(detail), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
            Text(stringResource(R.string.nfc_guide_result), style = MaterialTheme.typography.bodyMedium)
    }
}

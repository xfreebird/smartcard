package md.moldsign.app.ui.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Badge
import androidx.compose.material.icons.outlined.Fingerprint
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.max
import androidx.compose.ui.unit.sp
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.delay
import md.moldsign.app.R
import md.moldsign.app.hostActivity
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.presentation.toCardWalletContent
import md.moldsign.app.ui.components.CardWallet
import md.moldsign.app.ui.components.IdCardFace
import md.moldsign.app.ui.components.UsbTokenFace
import md.moldsign.app.ui.components.UsbStatusFace
import md.moldsign.app.presentation.cardContent
import md.moldsign.app.ui.components.SigningCardPager
import md.moldsign.app.ui.components.EmptyWalletContent
import md.moldsign.app.ui.theme.Tokens
import md.moldsign.core.CertificateSummary
import md.moldsign.core.WalletCard

/** Only the empty Sign page offers an optional preview. Signing never requests document data. */
@Composable
internal fun SigningIdentityHome(vm: MainViewModel, nfc: Boolean, idle: Boolean, onOpenCard: () -> Unit,
                                 onOpenTokenPins: () -> Unit = {}) {
    val status by vm.status.collectAsStateWithLifecycle()
    val cards = vm.signCards.collectAsStateWithLifecycle().value
    val saved by vm.savedDetailIds.collectAsStateWithLifecycle()
    val known by vm.knownCards.collectAsStateWithLifecycle()
    val primary by vm.defaultCardId.collectAsStateWithLifecycle()
    val unlocked by vm.unlockedDetails.collectAsStateWithLifecycle()
    val consent by vm.pendingConsent.collectAsStateWithLifecycle()
    val pairing by vm.phoneSigner.pairing.collectAsStateWithLifecycle()
    val stamp by vm.pendingStamp.collectAsStateWithLifecycle()
    val selected = cards.selected.certificate
    val sample = if (!vm.identityPreviewAvailable && cards.selected.reader != null) remember(selected) { DemoIdentity.sample(selected) } else null
    val id = selected?.sha1Hex
    val der = selected?.der
    // The reader may have been swapped since another identity was unlocked.
    val hasSaved = selected?.isUsbToken != true && id != null && id in saved && der != null &&
        known.any { it.sha1Hex == id && it.der.contentEquals(der) }
    // What a Romanian card showed when it was read is there for this session, saved or not.
    val read = if (selected?.isRomanianCEI == true && id != null && vm.identityPreviewAvailable) unlocked[id] else null
    val document = sample?.document ?: read ?: if (id != null && hasSaved && vm.identityPreviewAvailable) unlocked[id] else null
    val portrait = sample?.portrait ?: rememberIdentityPortrait(document)
    val expiry = document?.let { IdentityScan.displayDate(it.expiryDate) }
    val activity = LocalContext.current.hostActivity() as? FragmentActivity
    var showing by remember { mutableStateOf(false) }
    var requestedId by remember { mutableStateOf<String?>(null) }
    var publicDetails by remember { mutableStateOf<CertificateSummary?>(null) }
    var tokenDetails by remember { mutableStateOf<CertificateSummary?>(null) }
    val tokenPins = rememberTokenPinActions()
    var changingPin by remember { mutableStateOf<WalletCard?>(null) }
    val certificateOnly = (cards.waitingForCard && !hasSaved) ||
        (!vm.identityPreviewAvailable && cards.selected.saved != null && sample == null)
    val canOffer = selected?.isUsbToken != true && (nfc || sample != null || certificateOnly || (vm.identityPreviewAvailable && id != null))
    val enabled = idle && consent == null && pairing == null && stamp == null && !showing
    val eligible = canOffer && enabled
    // Let incoming files, browser requests, and navigation settle. A declined prompt is
    // never retried on recomposition. The badge remains available for manual unlock.
    val eligibleNow by rememberUpdatedState(eligible)
    // Unlock on initial entry only. Browsing neighboring cards is always silent.
    val initialId = remember(vm) { id }
    var browsed by remember(vm) { mutableStateOf(false) }
    LaunchedEffect(id, hasSaved, browsed) {
        if (browsed || id != initialId || id == null || !hasSaved || document != null || activity == null) return@LaunchedEffect
        delay(350)
        if (eligibleNow && activity.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
            vm.unlockDetails(activity, id)
        }
    }
    val open = {
        requestedId = id
        publicDetails = selected.takeIf { certificateOnly }
        showing = true
    }

    val wallet = status.wallet.toCardWalletContent(status.busy)
    val other = stringResource(if (nfc) R.string.nfc_another_card else R.string.guided_reader)
    val choosePage: (Int) -> Unit = { index ->
        if (enabled && index != cards.index) {
            browsed = true
            vm.selectSigningCard(cards.pages[index])
        }
    }
    val deviceOnly = cards.selected.reader?.problem is md.moldsign.core.UnsupportedTokenException || selected == null && status.wallet.readers.any { it.id == cards.selected.reader?.readerId && it.dedicatedToken }
    val token = selected?.isUsbToken == true || cards.selected.reader?.choices?.any { it.isUsbToken } == true
    TokenPinActionSheets(vm, tokenPins, onManageSavedPins = onOpenTokenPins)
    changingPin?.let {
        ChangePinSheet(vm, it, selected = it == cards.selected.reader && vm.isCurrentPinChangeCard(it), idle = enabled) { changingPin = null }
    }
    Column(Modifier.fillMaxWidth().then(if (nfc) Modifier else Modifier.testTag("reader.cards")),
        horizontalAlignment = Alignment.CenterHorizontally) {
        SigningCardPager(
            keys = cards.pages.map { it.key },
            labels = cards.pages.map { it.certificate?.commonName ?: it.reader?.readerName ?: other },
            selectedIndex = cards.index, enabled = enabled, onChoose = choosePage,
            action = {
                // A card's options stand on its face. A device without a face yet keeps them here.
                if (!nfc && !token && deviceOnly) SigningCardOptions(vm, selected, enabled, tokenPins, onChangePin = { changingPin = it }) { open() }
            },
        ) { index, active ->
            val page = cards.pages[index]
            val certificate = page.certificate
            // Every page is as tall as a card, so what is below stays where it is.
            CardSlot(minHeight = if (nfc) ILLUSTRATION_HEIGHT else 0.dp) {
                if (page.reader == null && certificate == null) {
                    if (nfc) {
                        val choose = primary == null && known.count { it.sha1Hex in saved } > 1
                        SigningCardIllustration(choose = choose, enabled = enabled && active,
                            onRead = if (!active) null else if (choose) onOpenCard else open)
                    } else {
                        CardWallet(wallet, onSelect = vm::selectCard, onReread = vm::rereadCards,
                            onAllowUsb = vm::requestUsbPermission, selectionEnabled = enabled && active)
                    }
                } else {
                    val base = cardContent(page.reader, certificate, index, cards.pages.size, busy = active && status.busy,
                        dedicatedToken = status.wallet.readers.any { it.id == page.reader?.readerId && it.dedicatedToken })
                    val face = if (active && base.tokenBrand == null && base.usbStatus == null && document != null && expiry != null) base.copy(
                        surname = document.surname, givenNames = document.givenNames,
                        portrait = portrait, validUntil = expiry, documentExpiry = true,
                        issuer = if (nfc || page.reader == null) document.issuingState else base.issuer,
                        savedCopy = nfc || page.reader == null,
                    ) else base
                    val label = if (face.savedCopy) face.description + ", " + stringResource(R.string.home_card_saved)
                        else face.description
                    val action = active && canOffer && certificate != null && face.tokenBrand == null && face.usbStatus == null
                    val reread = if (certificate?.isUsbToken == true || page.reader?.choices?.any { it.isUsbToken } == true)
                        R.string.token_reread else R.string.action_reread
                    val tap = when {
                        !active -> Modifier.clickable(enabled = enabled) { choosePage(index) }
                        page.reader?.problem != null -> Modifier.clickable(enabled = enabled,
                            onClickLabel = stringResource(reread), onClick = vm::rereadCards)
                        action -> Modifier.combinedClickable(enabled = eligible, onClick = open,
                            onLongClick = if (page.reader != null && !nfc) vm::rereadCards else null,
                            onLongClickLabel = stringResource(reread))
                        else -> Modifier
                    }
                    BoxWithConstraints(Modifier.fillMaxWidth()) {
                        if (face.usbStatus != null) UsbStatusFace(face, tap.semantics { contentDescription = label })
                        else if (face.tokenBrand != null) {
                            UsbTokenFace(face, tap.semantics { contentDescription = label }, reserveOptions = !nfc)
                            if (!nfc && active) SigningCardOptions(vm, certificate, enabled, tokenPins, onChangePin = { changingPin = it },
                                onFace = true, modifier = Modifier.align(Alignment.TopEnd).padding(4.dp)) {
                                tokenDetails = certificate
                            }
                        }
                        else IdCardFace(face, showReader = !face.savedCopy && maxWidth >= 330.dp,
                            reserveDisclosure = action,
                            modifier = tap.semantics { contentDescription = label }
                                .then(if (active && face.savedCopy) Modifier.testTag("sign.savedFace") else Modifier))
                        if (!nfc && active && face.tokenBrand == null && face.usbStatus == null) {
                            // In the free column over the chip: the names end before it and the status is below.
                            val height = maxWidth / Tokens.IdCardRatio
                            SigningCardOptions(vm, certificate, enabled, tokenPins, onChangePin = { changingPin = it }, onFace = true,
                                modifier = Modifier.align(Alignment.TopEnd)
                                    .offset(x = -(maxWidth * .095f - 24.dp).coerceAtLeast(0.dp), y = height * .315f - 24.dp)) { open() }
                        }
                        if (action) DetailsBadge(viewing = document != null || certificateOnly, saved = hasSaved,
                            enabled = eligible, onClick = open, readNfc = nfc && document == null && !hasSaved)
                    }
                }
            }
        }
        // Tokens, ID cards and saved cards have different rows here, or none. The room is always the same.
        val room = (if (nfc) 24.dp else 64.dp) * LocalDensity.current.fontScale.coerceAtLeast(1f)
        Box(Modifier.fillMaxWidth().heightIn(min = room).testTag("sign.underCard"), contentAlignment = Alignment.TopCenter) {
            if (nfc && selected == null && cards.pages.size > 1) Text(other, style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (cards.waitingForCard) {
                val empty = wallet.empty
                when {
                    empty is EmptyWalletContent.Permission -> TextButton(enabled = enabled,
                        onClick = { vm.requestUsbPermission(empty.id) }) { Text(stringResource(R.string.usb_permission_title)) }
                    else -> Text(stringResource(when {
                        empty is EmptyWalletContent.Error -> R.string.wallet_reader_error_title
                        status.wallet.readers.isEmpty() -> R.string.wallet_connect_title
                        else -> R.string.home_card_insert
                    }), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.testTag("sign.insertCard"))
                }
            }
            cards.selected.reader?.takeIf { !nfc && token && it.choices.isNotEmpty() }?.let {
                TokenCertificatePicker(vm, it, enabled, signing = true)
            }
        }
    }
    tokenDetails?.let { certificate ->
        FocusedTaskSheet(stringResource(R.string.token_details), onDismiss = { tokenDetails = null }) {
            CardDetails(certificate)
        }
    }
    // Freeze the requested identity while the sheet is open, including while a reader is removed.
    if (showing) {
        if (publicDetails != null) FocusedTaskSheet(stringResource(R.string.card_details_title), onDismiss = { showing = false }) {
            CardDetails(publicDetails, copyable = vm.identityPreviewAvailable)
        } else if (vm.identityPreviewAvailable) IdentityDetailsSheet(vm, requestedId) { showing = false }
        else {
            // A demo NFC tap can only open a fictional identity, even with no reader attached.
            val preview = sample ?: remember { DemoIdentity.sample(md.moldsign.app.infrastructure.demo.DemoFixtures.certificates.first()) }
            if (preview != null) DemoIdentityDialog(preview) { showing = false }
        }
    }
}

@Composable
private fun CardSlot(minHeight: Dp, content: @Composable () -> Unit) = BoxWithConstraints(Modifier.fillMaxWidth()) {
    Box(Modifier.fillMaxWidth().height(max(minHeight, maxWidth / Tokens.IdCardRatio)), contentAlignment = Alignment.Center) { content() }
}

@Composable
private fun BoxWithConstraintsScope.DetailsBadge(viewing: Boolean, saved: Boolean, enabled: Boolean, onClick: () -> Unit, readNfc: Boolean) {
    val label = stringResource(when {
        viewing -> R.string.home_card_short_view
        saved -> R.string.home_card_short_unlock
        else -> R.string.home_card_short_read
    })
    val icon = when {
        viewing -> Icons.Outlined.Info
        saved -> Icons.Outlined.Fingerprint
        else -> Icons.Outlined.Badge
    }
    val width = maxWidth * .275f
    val tint = Tokens.BrandLight
    // Centre the 48 dp touch target on the status line (87.5% of the card height).
    Box(Modifier.align(Alignment.BottomEnd).offset(y = 24.dp - maxWidth / Tokens.IdCardRatio * .125f)
        .padding(end = maxWidth * .03f)
        .width(width).heightIn(min = 48.dp).testTag(if (readNfc) "sign.readCard" else "sign.identity")
        .clickable(enabled = enabled, role = Role.Button, onClick = onClick), contentAlignment = Alignment.Center) {
        Surface(shape = CircleShape, color = Color.White, contentColor = tint,
            border = BorderStroke(1.dp, tint.copy(alpha = .3f))) {
            Row(Modifier.padding(horizontal = 6.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                Icon(icon, null, Modifier.size(15.dp))
                Text(label, fontWeight = FontWeight.SemiBold, maxLines = 1,
                    autoSize = TextAutoSize.StepBased(minFontSize = 8.sp, maxFontSize = 13.sp))
            }
        }
    }
}

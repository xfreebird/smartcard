package md.moldsign.app.ui.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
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
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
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
import md.moldsign.app.ui.components.IdentityCardContent
import md.moldsign.app.ui.theme.Tokens

/** Only the empty Sign page offers an optional preview. Signing never requests document data. */
@Composable
internal fun SigningIdentityHome(vm: MainViewModel, nfc: Boolean, idle: Boolean, onOpenCard: () -> Unit) {
    val status by vm.status.collectAsStateWithLifecycle()
    val identity by vm.nfcIdentity.collectAsStateWithLifecycle()
    val saved by vm.savedDetailIds.collectAsStateWithLifecycle()
    val known by vm.knownCards.collectAsStateWithLifecycle()
    val primary by vm.defaultCardId.collectAsStateWithLifecycle()
    val unlocked by vm.unlockedDetails.collectAsStateWithLifecycle()
    val consent by vm.pendingConsent.collectAsStateWithLifecycle()
    val pairing by vm.phoneSigner.pairing.collectAsStateWithLifecycle()
    val stamp by vm.pendingStamp.collectAsStateWithLifecycle()
    val reader = status.wallet.selectedCard?.takeIf { it.isReady }
    val sample = if (!vm.identityPreviewAvailable) remember(reader?.certificate) {
        DemoIdentity.sample(reader?.certificate)
    } else null
    val selected = if (nfc) identity else reader?.certificate
    val id = selected?.sha1Hex
    val der = selected?.der
    // The reader may have been swapped since another identity was unlocked.
    val hasSaved = selected?.isEPass2003 != true && id != null && id in saved && der != null &&
        known.any { it.sha1Hex == id && it.der.contentEquals(der) }
    val document = sample?.document ?: if (id != null && hasSaved && vm.identityPreviewAvailable) unlocked[id] else null
    val portrait = sample?.portrait ?: rememberIdentityPortrait(document)
    val expiry = document?.let { IdentityScan.displayDate(it.expiryDate) }
    val activity = LocalContext.current.hostActivity() as? FragmentActivity
    var showing by remember { mutableStateOf(false) }
    var requestedId by remember { mutableStateOf<String?>(null) }
    val canOffer = nfc || sample != null || (vm.identityPreviewAvailable && id != null && selected?.isEPass2003 != true)
    val eligible = canOffer && idle && consent == null && pairing == null && stamp == null && !showing
    // Let incoming files, browser requests, and navigation settle. A declined prompt is
    // never retried on recomposition. The badge remains available for manual unlock.
    val eligibleNow by rememberUpdatedState(eligible)
    LaunchedEffect(id, hasSaved) {
        if (id == null || !hasSaved || document != null || activity == null) return@LaunchedEffect
        delay(350)
        if (eligibleNow && activity.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
            vm.unlockDetails(activity, id)
        }
    }
    val open = {
        requestedId = id
        showing = true
    }
    val action: (@Composable BoxWithConstraintsScope.() -> Unit)? = if (canOffer) ({
        DetailsBadge(viewing = document != null, saved = hasSaved, enabled = eligible, onClick = open)
    }) else null

    BoxWithConstraints(Modifier.widthIn(max = 442.dp).fillMaxWidth(), contentAlignment = Alignment.Center) {
        // Reserve the reader face footprint while showing the NFC illustration, too.
        val cardHeight = (maxWidth - Tokens.S4 * 2 - 10.dp) / Tokens.IdCardRatio + 10.dp
        val shortWindow = androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp < 500
        val token = !nfc && (reader?.certificate?.isEPass2003 == true || status.wallet.selectedCard?.needsCertificateChoice == true)
        Spacer(Modifier.height(if (shortWindow || token) cardHeight else cardHeight.coerceAtLeast(244.dp)))
        if (!nfc) {
            val wallet = status.wallet.toCardWalletContent(status.busy)
            val content = if (expiry == null || reader == null) wallet else wallet.copy(
                cards = wallet.cards.map { card ->
                    if (card.readerId == reader.readerId) card.copy(portrait = portrait,
                        validUntil = expiry, documentExpiry = true) else card
                }
            )
            CardWallet(content, onSelect = vm::selectCard, onReread = vm::rereadCards,
                onAllowUsb = vm::requestUsbPermission, selectionEnabled = idle, selectedAction = action,
                modifier = Modifier.testTag("reader.cards"))
        } else if (document != null && expiry != null) {
            val source = stringResource(R.string.home_identity_preview_source)
            val content = IdentityCardContent("", "", "", document.surname, document.givenNames, expiry,
                document.issuingState, true, null, 0f, source, portrait, documentExpiry = true, savedCopy = true)
            BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = Tokens.S4).padding(5.dp)) {
                IdCardFace(content, showReader = false, reserveDisclosure = action != null,
                    modifier = Modifier.semantics { contentDescription = source }.testTag("sign.savedFace"))
                action?.invoke(this)
            }
        } else {
            // Older installations with several profiles may not yet have a default.
            // Let the person choose one in Saved cards rather than picking by serial number.
            val choose = id == null && primary == null && known.count { it.sha1Hex in saved } > 1
            SigningCardIllustration(locked = hasSaved, choose = choose, enabled = eligible, onRead = when {
                !canOffer -> null
                choose -> onOpenCard
                else -> open
            })
        }
    }
    // Freeze the requested identity while the sheet is open, including while a reader is removed.
    if (showing) {
        if (vm.identityPreviewAvailable) IdentityDetailsSheet(vm, requestedId) { showing = false }
        else {
            // A demo NFC tap can only open a fictional identity, even with no reader attached.
            val preview = sample ?: remember { DemoIdentity.sample(md.moldsign.app.infrastructure.demo.DemoFixtures.certificates.first()) }
            if (preview != null) DemoIdentityDialog(preview) { showing = false }
        }
    }
}

@Composable
private fun BoxWithConstraintsScope.DetailsBadge(viewing: Boolean, saved: Boolean, enabled: Boolean, onClick: () -> Unit) {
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
        .width(width).heightIn(min = 48.dp).testTag("sign.identity")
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

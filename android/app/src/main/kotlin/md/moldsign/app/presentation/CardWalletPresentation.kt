package md.moldsign.app.presentation

import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import md.moldsign.app.R
import md.moldsign.app.ui.components.CardWalletContent
import md.moldsign.app.ui.components.EmptyWalletContent
import md.moldsign.app.ui.components.IdentityCardContent
import md.moldsign.app.ui.components.UsbTokenBrand
import md.moldsign.core.CertificateSummary
import md.moldsign.core.ReaderSlot
import md.moldsign.core.WalletCard
import md.moldsign.core.WalletState
import md.moldsign.core.UnsupportedTokenException
import java.text.SimpleDateFormat
import java.util.Locale

internal val CertificateSummary.tokenBrand: UsbTokenBrand?
    get() = when {
        isIDPrime -> UsbTokenBrand.SAFENET
        isEPass2003 -> UsbTokenBrand.EPASS2003
        else -> null
    }

@Composable
fun WalletState.toCardWalletContent(busy: Boolean = false): CardWalletContent {
    val content = cards.mapIndexed { index, card ->
        cardContent(card, card.certificate, index, cards.size, busy && card.readerId == selectedCard?.readerId,
            dedicatedToken = readers.any { it.id == card.readerId && it.dedicatedToken })
    }
    val permission = readers.firstOrNull { it.state == ReaderSlot.State.PermissionRequired }
    val empty = readers.firstOrNull { it.state == ReaderSlot.State.Empty }
    val broken = readers.firstOrNull { it.state == ReaderSlot.State.Error }
    val placeholder = when {
        permission != null -> EmptyWalletContent.Permission(permission.id, permission.name)
        empty != null -> EmptyWalletContent.Insert(empty.name)
        broken != null -> EmptyWalletContent.Error(broken.name)
        else -> EmptyWalletContent.Connect
    }
    return CardWalletContent(content, selectedCard?.readerId, placeholder)
}

@Composable
internal fun cardContent(reader: WalletCard?, cert: CertificateSummary?, index: Int, count: Int,
                         busy: Boolean = false, dedicatedToken: Boolean = false): IdentityCardContent {
    val problem = reader?.problem?.let { errorText(it) }
    val name = reader?.readerName.orEmpty()
    val (surname, given) = cert?.nameParts ?: ("" to "")
    // Resolve the product from all eligible credentials, before a local choice.
    val token = reader?.certificates?.map { it.tokenBrand }?.distinct()?.singleOrNull()
    val tokenCount = if (token != null) reader?.certificates?.size ?: 0 else 0
    val tokenBusy = token != null && busy
    val expiry = cert?.let { SimpleDateFormat("dd MM yyyy", Locale.ROOT).format(it.notAfter) }.orEmpty()
    val usbStatus = when {
        reader?.problem is UnsupportedTokenException -> problem
        dedicatedToken && token == null && cert == null -> problem ?: stringResource(R.string.token_reading)
        else -> null
    }
    val description = when {
        usbStatus != null -> if (usbStatus.contains(name, ignoreCase = true)) usbStatus else "$name. $usbStatus"
        problem != null -> stringResource(R.string.wallet_problem_description, name, problem, index + 1, count)
        reader?.needsCertificateChoice == true -> "${stringResource(R.string.token_certificate_summary, tokenCount)}. ${stringResource(R.string.token_choose_certificate)}"
        cert == null -> stringResource(R.string.wallet_reading_description, name, index + 1, count)
        token != null -> listOf(cert.signingHolder, cert.issuerCommonName ?: "MDQSign",
            "${stringResource(R.string.cert_label_valid_until)} $expiry",
            stringResource(if (tokenBusy) R.string.step_signing else R.string.card_ready_to_sign)).joinToString(". ")
        else -> stringResource(R.string.wallet_card_description, cert.commonName, expiry, index + 1, count)
    }
    val readerName = when {
        token == null || name.contains(token.product, ignoreCase = true) -> name
        token == UsbTokenBrand.SAFENET -> "${token.product} · $name"
        else -> "Feitian ${token.product} · $name"
    }
    return IdentityCardContent(reader?.readerId.orEmpty(), readerName, cert?.commonName ?: name,
        surname, given, expiry, cert?.issuerCommonName ?: if (cert?.isRomanianCEI == true) "CEI" else "MDQSign", cert != null, problem,
        cardHueShift(cert?.sha1Hex), if (token != null) "$readerName. $description" else description,
        romanian = cert?.isRomanianCEI == true, savedCopy = reader == null, tokenCertificateCount = tokenCount, tokenBusy = tokenBusy, tokenBrand = token, usbStatus = usbStatus,
        tokenOrganization = cert?.organizationName?.trim()?.takeIf { token != null && it.isNotEmpty() })
}

internal fun cardHueShift(sha1: String?): Float =
    sha1?.takeIf { it.length >= 2 }?.take(2)?.toIntOrNull(16)?.let { it / 255f * 40f - 20f } ?: 0f

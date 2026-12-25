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
        val cert = card.certificate
        val problem = card.problem?.let { errorText(it) }
        val (surname, given) = cert?.nameParts ?: ("" to "")
        // A token with several certificates has one brand before a credential is selected.
        val token = card.certificates.map { it.tokenBrand }.distinct().singleOrNull()
        val count = if (token != null) card.certificates.size else 0
        val tokenBusy = token != null && busy && card.readerId == selectedCard?.readerId
        val expiry = cert?.let { SimpleDateFormat(if (token != null) "dd.MM.yyyy" else "dd MM yyyy", Locale.ROOT).format(it.notAfter) }.orEmpty()
        val usbStatus = when {
            card.problem is UnsupportedTokenException -> problem
            token == null && cert == null && readers.any { it.id == card.readerId && it.dedicatedToken } ->
                problem ?: stringResource(R.string.status_reading)
            else -> null
        }
        val description = when {
            usbStatus != null -> if (usbStatus.contains(card.readerName, ignoreCase = true)) usbStatus
                else "${card.readerName}. $usbStatus"
            problem != null -> stringResource(R.string.wallet_problem_description, card.readerName, problem, index + 1, cards.size)
            card.needsCertificateChoice -> "$count ${stringResource(R.string.token_signing_certificates)}. ${stringResource(R.string.token_choose_certificate)}"
            cert == null -> stringResource(R.string.wallet_reading_description, card.readerName, index + 1, cards.size)
            token != null -> listOf(cert.commonName, cert.issuerCommonName ?: "MDQSign",
                "${stringResource(R.string.cert_label_valid_until)} $expiry",
                stringResource(if (tokenBusy) R.string.step_signing else R.string.card_ready_to_sign)).joinToString(". ")
            else -> stringResource(R.string.wallet_card_description, cert.commonName, expiry, index + 1, cards.size)
        }
        val reader = when {
            token == null || card.readerName.contains(token.product, ignoreCase = true) -> card.readerName
            token == UsbTokenBrand.SAFENET -> "${token.product} · ${card.readerName}"
            else -> "Feitian ${token.product} · ${card.readerName}"
        }
        IdentityCardContent(card.readerId, reader, cert?.commonName ?: card.readerName,
            surname, given, expiry,
            cert?.issuerCommonName ?: "MDQSign", cert != null, problem, cardHueShift(cert?.sha1Hex),
            if (token != null) "$reader. $description" else description,
            tokenCertificateCount = count, tokenBusy = tokenBusy, tokenBrand = token, usbStatus = usbStatus)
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

internal fun cardHueShift(sha1: String?): Float =
    sha1?.takeIf { it.length >= 2 }?.take(2)?.toIntOrNull(16)?.let { it / 255f * 40f - 20f } ?: 0f

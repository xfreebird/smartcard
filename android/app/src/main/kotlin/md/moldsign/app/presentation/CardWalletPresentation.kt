package md.moldsign.app.presentation

import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import md.moldsign.app.R
import md.moldsign.app.ui.components.CardWalletContent
import md.moldsign.app.ui.components.EmptyWalletContent
import md.moldsign.app.ui.components.IdentityCardContent
import md.moldsign.core.ReaderSlot
import md.moldsign.core.CertificateSummary
import md.moldsign.core.WalletCard
import md.moldsign.core.WalletState
import java.text.SimpleDateFormat
import java.util.Locale

@Composable
fun WalletState.toCardWalletContent(): CardWalletContent {
    val content = cards.mapIndexed { index, card ->
        cardContent(card, card.certificate, index, cards.size)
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
internal fun cardContent(reader: WalletCard?, cert: CertificateSummary?, index: Int, count: Int): IdentityCardContent {
    val problem = reader?.problem?.let { errorText(it) }
    val name = reader?.readerName.orEmpty()
    val (surname, given) = cert?.nameParts ?: ("" to "")
    val expiry = cert?.let { SimpleDateFormat("dd MM yyyy", Locale.ROOT).format(it.notAfter) }.orEmpty()
    val description = when {
        problem != null -> stringResource(R.string.wallet_problem_description, name, problem, index + 1, count)
        cert == null -> stringResource(R.string.wallet_reading_description, name, index + 1, count)
        else -> stringResource(R.string.wallet_card_description, cert.commonName, expiry, index + 1, count)
    }
    return IdentityCardContent(reader?.readerId.orEmpty(), name, cert?.commonName ?: name,
        surname, given, expiry, cert?.issuerCommonName ?: "MDQSign", cert != null, problem,
        cardHueShift(cert?.sha1Hex), description, savedCopy = reader == null)
}

internal fun cardHueShift(sha1: String?): Float =
    sha1?.takeIf { it.length >= 2 }?.take(2)?.toIntOrNull(16)?.let { it / 255f * 40f - 20f } ?: 0f

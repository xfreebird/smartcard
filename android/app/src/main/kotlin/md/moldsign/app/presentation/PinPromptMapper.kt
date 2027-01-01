package md.moldsign.app.presentation

import md.moldsign.app.ui.components.PinPromptContent
import md.moldsign.core.CertificateSummary
import md.moldsign.core.ConsentRequest
import md.moldsign.core.Sha
import md.moldsign.core.toHex
import java.text.DateFormat

/** All of a SHA-256 in groups a person can compare. A line breaks only between two groups. */
internal fun groupedFingerprint(hex: String): String = hex.uppercase().chunked(8).joinToString(" ")

internal val CertificateSummary.sha256Groups: String?
    get() = der?.let { groupedFingerprint(Sha.sha256(it).toHex()) }

/** For reading only. Selection and approval use the full DER. */
internal fun CertificateSummary.tokenFingerprint(): String = sha256Groups?.let { "SHA-256 $it" }.orEmpty()

/** Match the picker and the native approval sheet, even for two certificates with the same name. */
internal fun CertificateSummary.tokenDescription(): String {
    val date = DateFormat.getDateInstance(DateFormat.MEDIUM)
    return listOfNotNull(organizationName, "${date.format(notBefore)} – ${date.format(notAfter)}\n${tokenFingerprint()}").joinToString("\n")
}

private fun CertificateSummary.approvalName(): String =
    if (isUsbToken) "$commonName\n${tokenDescription()}" else commonName

fun ConsentRequest.toPinPromptContent() =
    PinPromptContent(certificate.approvalName(), requester, documentNames, format, attemptsLeft,
        certificate.tokenBrand, certificate.usesSignaturePin, romanian = certificate.isRomanianCEI)

fun md.moldsign.app.application.PinRequest.toPinPromptContent(unknownHolder: String) =
    PinPromptContent(certificate?.approvalName() ?: unknownHolder, requester, documentNames, format, attemptsLeft,
        certificate?.tokenBrand, certificate?.usesSignaturePin == true, romanian = isRomanian,
        asksAccessNumber = asksAccessNumber && isRomanian && !isUsbToken,
        announcesRomanianCard = expectsRomanianCard && certificate == null)

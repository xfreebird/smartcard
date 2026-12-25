package md.moldsign.app.presentation

import md.moldsign.app.ui.components.PinPromptContent
import md.moldsign.core.CertificateSummary
import md.moldsign.core.ConsentRequest
import md.moldsign.core.Sha
import md.moldsign.core.toHex
import java.text.DateFormat

/** Match the picker and the native approval sheet, even for two certificates with the same name. */
internal fun CertificateSummary.tokenDescription(): String {
    val date = DateFormat.getDateInstance(DateFormat.MEDIUM)
    val fingerprint = der?.let { Sha.sha256(it).toHex().take(16) } ?: return ""
    return "${date.format(notBefore)} – ${date.format(notAfter)} · SHA-256 $fingerprint…"
}

private fun CertificateSummary.approvalName(): String =
    if (isEPass2003) "$commonName\n${tokenDescription()}" else commonName

fun ConsentRequest.toPinPromptContent() =
    PinPromptContent(certificate.approvalName(), requester, documentNames, format, attemptsLeft, certificate.isEPass2003)

fun md.moldsign.app.application.PinRequest.toPinPromptContent(unknownHolder: String) =
    PinPromptContent(certificate?.approvalName() ?: unknownHolder, requester, documentNames, format, attemptsLeft, isEPass2003)

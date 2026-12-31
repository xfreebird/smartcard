package md.moldsign.core

import java.security.SecureRandom
import java.util.concurrent.CancellationException

enum class TravelDocumentFailure {
    INVALID_INPUT, APPLICATION_UNAVAILABLE, CONNECTION_LOST, AUTHENTICATION_FAILED, INVALID_RESPONSE,
    FILE_UNAVAILABLE, INVALID_DOCUMENT, WRONG_CARD, INTEGRITY_FAILED,
}

/** Deliberately excludes document contents, APDU bytes, identifiers and underlying provider messages. */
class TravelDocumentException(val reason: TravelDocumentFailure) : Exception(reason.name)

internal fun checkDocumentCancellation() {
    if (Thread.currentThread().isInterrupted) throw CancellationException()
}

internal inline fun <T> documentStep(failure: TravelDocumentFailure, block: () -> T): T {
    checkDocumentCancellation()
    return try {
        block().also { checkDocumentCancellation() }
    } catch (e: CancellationException) {
        throw e
    } catch (e: TravelDocumentException) {
        throw e
    } catch (_: InterruptedException) {
        Thread.currentThread().interrupt()
        throw CancellationException()
    } catch (_: Exception) {
        checkDocumentCancellation()
        throw TravelDocumentException(failure)
    }
}

/** One explicitly requested document read on a caller-owned IsoDep or CCID connection.
 * Never enters the signing protocol, asks for a PIN, retries authentication or closes the connection.
 */
object TravelDocumentReader {
    private val weights = intArrayOf(7, 3, 1)

    fun checkDigit(field: String): Char {
        var sum = 0
        field.forEachIndexed { index, c ->
            val value = when (c) {
                '<' -> 0
                in '0'..'9' -> c - '0'
                in 'A'..'Z' -> c - 'A' + 10
                else -> throw IllegalArgumentException()
            }
            sum += value * weights[index % 3]
        }
        return '0' + (sum % 10)
    }

    fun validInput(documentNumber: String, birthDate: String, expiryDate: String): Boolean {
        if (documentNumber.length !in 1..9 || birthDate.length != 6 || expiryDate.length != 6) return false
        val number = documentNumber.trimEnd('<')
        return number.isNotEmpty() && number.all { it in 'A'..'Z' || it in '0'..'9' } &&
            IdentityDocument.validDate(birthDate) && IdentityDocument.validDate(expiryDate)
    }

    internal fun accessSeed(documentNumber: String, birthDate: String, expiryDate: String): ByteArray {
        require(validInput(documentNumber, birthDate, expiryDate))
        val fields = listOf(documentNumber.padEnd(9, '<'), birthDate, expiryDate)
        return Sha.sha1(fields.joinToString("") { it + checkDigit(it) }.encodeToByteArray()).copyOf(16)
    }

    /** Bind a scanned holder to the selected certificate before reading the document. NFC
     * can finish the public certificate check on a second tap, after the DG11 comparison. */
    fun boundHolderID(expectedCertificate: CertificateSummary?, expectedHolderID: String?): String? {
        if (expectedHolderID != null && !IdentityDocument.validHolderID(expectedHolderID))
            throw TravelDocumentException(TravelDocumentFailure.INVALID_INPUT)
        if (expectedCertificate == null) return expectedHolderID
        if (expectedCertificate.isUsbToken) throw TravelDocumentException(TravelDocumentFailure.APPLICATION_UNAVAILABLE)
        return documentStep(TravelDocumentFailure.WRONG_CARD) {
            val holder = requireNotNull(IdentityDocument.holderID(requireNotNull(expectedCertificate.der)))
            require(IdentityDocument.validHolderID(holder) && (expectedHolderID == null || expectedHolderID == holder))
            holder
        }
    }

    fun read(
        transport: ApduTransport,
        documentNumber: String,
        birthDate: String,
        expiryDate: String,
        expectedCertificate: CertificateSummary? = null,
        expectedHolderID: String? = null,
    ): IdentityDocument {
        val seed = documentStep(TravelDocumentFailure.INVALID_INPUT) { accessSeed(documentNumber, birthDate, expiryDate) }
        val boundHolder = boundHolderID(expectedCertificate, expectedHolderID)
        val session = documentStep(TravelDocumentFailure.INVALID_RESPONSE) {
            BacSession.open(transport, seed, ByteArray(24).also { SecureRandom().nextBytes(it) })
        }
        val sod = session.file(BacSession.File.SOD)
        val dg1 = session.file(BacSession.File.DG1)
        val dg2 = session.file(BacSession.File.DG2)
        val dg11 = session.file(BacSession.File.DG11)
        documentStep(TravelDocumentFailure.INTEGRITY_FAILED) {
            IdentityDocumentIntegrity.verify(sod, dg1, dg2, dg11)
        }
        val document = documentStep(TravelDocumentFailure.INVALID_DOCUMENT) {
            val result = IdentityDocument.parse(dg1, dg2, dg11)
            require(result.documentNumber == documentNumber.trimEnd('<') && result.issuingState == "MDA")
            require(result.birthDate == birthDate && result.expiryDate == expiryDate)
            val holder = result.personalNumber ?: throw TravelDocumentException(TravelDocumentFailure.FILE_UNAVAILABLE)
            require(IdentityDocument.validHolderID(holder))
            if (boundHolder != null && holder != boundHolder)
                throw TravelDocumentException(TravelDocumentFailure.WRONG_CARD)
            result
        }
        if (expectedCertificate != null) readCertificate(transport, document, requireNotNull(expectedCertificate.der))
        return document
    }

    /** The public signing certificate is optional when adding a new document by NFC. */
    fun readCertificate(transport: ApduTransport, document: IdentityDocument): CertificateSummary =
        readCertificate(transport, document, null)

    private fun readCertificate(transport: ApduTransport, document: IdentityDocument, expectedDER: ByteArray?) =
        documentStep(TravelDocumentFailure.APPLICATION_UNAVAILABLE) {
            val checked = object : ApduTransport by transport {
                override fun transmit(apdu: ByteArray) = documentStep(TravelDocumentFailure.CONNECTION_LOST) {
                    transport.transmit(apdu)
                }
            }
            val certificate = try {
                ContactlessCertificateReader.readIdentity(checked, expectedDER)
            } catch (_: CardError.CardChanged) {
                throw TravelDocumentException(TravelDocumentFailure.WRONG_CARD)
            }
            if (!document.matchesSigningCertificate(certificate)) throw TravelDocumentException(TravelDocumentFailure.WRONG_CARD)
            certificate
        }
}

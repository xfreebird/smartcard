package md.moldsign.core

import java.nio.charset.StandardCharsets.ISO_8859_1
import java.time.Clock
import java.time.ZoneOffset
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * PAdES-T as the MoldSign / iText app writes it (docs/02), ported from Swift `PAdESSigner`: an incremental update
 * appended after the file (signature dictionary with a fixed-width `/Contents` placeholder, AcroForm, field and
 * widget, the original catalog updated), then a detached CAdES CMS with the signing-certificate-v2 attribute, the
 * CA chain and an RFC 3161 token as unsigned attribute.
 *
 * The file's objects are found through [PdfStructure] (cross-reference tables and streams, object streams,
 * linearized files), never by searching its text, and the update is written by [PdfIncrement] in the form the file
 * already uses. A file that cannot be signed fails with one of the [PdfSigningFailure] messages before the card is
 * asked for anything.
 */
class PadesCmsSigner(
    private val trust: TrustServices,
    private val clock: Clock = Clock.systemDefaultZone(),
) : PadesSigner {

    override fun sign(pdf: ByteArray, certificateDer: ByteArray, chainDer: List<ByteArray>, signer: RawSigner): ByteArray =
        signPdf(pdf, certificateDer, chainDer, signer, null, PdfSignatureReason.Standard)

    override fun signVisible(pdf: ByteArray, certificateDer: ByteArray, chainDer: List<ByteArray>, signer: RawSigner, placement: PdfStampPlacement): ByteArray =
        signPdf(pdf, certificateDer, chainDer, signer, placement, PdfSignatureReason.Standard)

    override fun sign(pdf: ByteArray, certificateDer: ByteArray, chainDer: List<ByteArray>, signer: RawSigner, reason: PdfSignatureReason, placement: PdfStampPlacement?): ByteArray =
        signPdf(pdf, certificateDer, chainDer, signer, placement, reason)

    override fun signRomanian(pdf: ByteArray, certificateDer: ByteArray, signer: RawSigner, reason: PdfSignatureReason,
                              placement: PdfStampPlacement?): ByteArray =
        signRomanian(pdf, certificateDer, signer, reason, placement, timestamp = null)

    /**
     * [timestamp] answers with an RFC 3161 token for the signature value it is given; without it the signature
     * has none. This app asks for none for a Romanian card (spec/country-profiles.md, "No timestamp"): the
     * parameter makes the signature another program would write, which the validator still reads.
     */
    internal fun signRomanian(pdf: ByteArray, certificateDer: ByteArray, signer: RawSigner, reason: PdfSignatureReason,
                              placement: PdfStampPlacement?, timestamp: ((ByteArray) -> ByteArray)?): ByteArray {
        if (!RomanianCEI.issued(certificateDer)) throw CardError.Format("Not a Romanian identity-card certificate")
        val language = placement?.language ?: PdfStampLanguage.fromLocale(Locale.getDefault())
        // The stamp of a CEI names no Moldovan place and never shows the Moldovan coat of arms.
        val stamp = placement?.let {
            it.copy(romanian = true, reason = it.reason?.forRomania(language),
                emblem = if (it.emblem == PdfStampEmblem.CoatOfArms) PdfStampEmblem.None else it.emblem)
        }
        return signPdf(pdf, certificateDer, emptyList(), signer, stamp, reason.forRomania(language), romanian = true, timestamp = timestamp)
    }

    /** Appends one signature to [pdf]. The original bytes are never changed. */
    private fun signPdf(pdf: ByteArray, certificateDer: ByteArray, chainDer: List<ByteArray>, signer: RawSigner,
                        chosen: PdfStampPlacement?, reason: PdfSignatureReason, romanian: Boolean = false,
                        timestamp: ((ByteArray) -> ByteArray)? = null): ByteArray {
        // The look of the stamp follows the card that signs, whatever card the stamp was placed for.
        val placement = if (chosen != null && chosen.romanian != romanian) chosen.copy(romanian = romanian) else chosen
        // A handwritten signature is the picture of one card's holder: it is drawn for that card only.
        if (placement != null && placement.isHandwritten &&
            (!romanian || !placement.handwritingCertificate.equals(Sha.sha256(certificateDer).toHex(), ignoreCase = true)))
            throw CardError.Format("The signature image belongs to another card")
        placement?.validate(pdf)
        val signingDate = ZonedDateTime.now(clock)
        val update = try {
            prepare(pdf, certificateDer, placement, reason, signingDate, romanian)
        } catch (error: RuntimeException) {
            // Reading went wrong in a way no rule foresaw: the file is not one this signer supports.
            throw CardError.Format(PdfSigningFailure.DAMAGED, error)
        } catch (error: OutOfMemoryError) {
            // A small file can unpack into more cross-reference data than a phone has memory for.
            throw CardError.Format(PdfSigningFailure.DAMAGED)
        } catch (error: StackOverflowError) {
            // The reader bounds its own depth; this is for a thread with a small stack, so the app never ends here.
            throw CardError.Format(PdfSigningFailure.DAMAGED)
        }
        val signed = pdf + update.bytes

        // --- ByteRange around the /Contents hex (the angle brackets are excluded too) ---
        val appendOffset = pdf.size
        val hexStart = appendOffset + update.contentsAt + CONTENTS_MARKER.length // first hex character
        val hexEnd = hexStart + PLACEHOLDER_HEX_LENGTH // byte after the last hex character
        val total = signed.size
        val byteRange = "/ByteRange [0 ${pad10(hexStart - 1)} ${pad10(hexEnd + 1)} ${pad10(total - hexEnd - 1)} ]".toByteArray(ISO_8859_1)
        val rangeStart = appendOffset + update.rangeAt
        val dummy = BYTE_RANGE_DUMMY.toByteArray(ISO_8859_1)
        if (byteRange.size != dummy.size || !signed.copyOfRange(rangeStart, rangeStart + dummy.size).contentEquals(dummy) ||
            signed[hexStart - 1] != '<'.code.toByte() || signed[hexEnd] != '>'.code.toByte()) throw CardError.Format("Signature placeholder not found")
        System.arraycopy(byteRange, 0, signed, rangeStart, byteRange.size)

        val hash = java.security.MessageDigest.getInstance(if (romanian) "SHA-384" else "SHA-256")
        hash.update(signed, 0, hexStart - 1)
        hash.update(signed, hexEnd + 1, total - hexEnd - 1)
        val contentDigest = hash.digest()

        // --- CMS, then hex into the placeholder ---
        val cms = if (romanian) romanianCms(contentDigest, certificateDer, signer, signingDate, timestamp)
            else buildCms(contentDigest, certificateDer, chainDer, signer, signingDate)
        val cmsHex = cms.toHex().lowercase()
        if (cmsHex.length > PLACEHOLDER_HEX_LENGTH) throw CardError.Format("CMS does not fit the signature placeholder")
        System.arraycopy(cmsHex.toByteArray(ISO_8859_1), 0, signed, hexStart, cmsHex.length)
        return signed
    }

    /** The bytes to append, and where the two placeholders of the signature dictionary are inside them. */
    private class Update(val bytes: ByteArray, val contentsAt: Int, val rangeAt: Int)

    private fun prepare(pdf: ByteArray, certificateDer: ByteArray, placement: PdfStampPlacement?, reason: PdfSignatureReason, signingDate: ZonedDateTime, romanian: Boolean): Update {
        val document = PdfStructure(pdf)
        if (document.isEncrypted) throw CardError.Format(PdfSigningFailure.ENCRYPTED)
        val root = document.root()
        var catalog = document.catalog()
        DiagnosticLog.shared.record("pdf.sign", "bytes" to DiagnosticValue.int(pdf.size),
            "xref" to DiagnosticValue.code(if (document.usesXRefStream) "stream" else "table"),
            "rebuilt" to DiagnosticValue.bool(document.rebuilt), "before-header" to DiagnosticValue.int(document.origin),
            "stamp" to DiagnosticValue.bool(placement != null))

        val update = PdfIncrement(document)
        val sigNum = update.allocate()
        val acroNum = update.allocate()
        val fieldNum = update.allocate()
        val language = placement?.language ?: PdfStampLanguage.fromLocale(Locale.getDefault())
        // A stamp that names its own reason overrides the call's.
        val reasonText = (placement?.reason ?: reason).text(language)
        val location = if (romanian) "" else "/Location(Moldova) "

        // --- signature dictionary (ByteRange and Contents use fixed-width placeholders) ---
        val sigDict = "<</Type/Sig /Filter/Adobe.PPKLite /SubFilter/ETSI.CAdES.detached $BYTE_RANGE_DUMMY " +
            "$CONTENTS_MARKER${"0".repeat(PLACEHOLDER_HEX_LENGTH)}> /M(${signingDate.format(PDF_DATE).replace(":00", "'00'")}) " +
            "/Reason${PdfValue.text(reasonText).serialized} ${location}/ContactInfo() /Prop_Build<</App<</Name/>>>>>>"

        // --- form: a new one, or the existing one with our field appended (counter-signature) ---
        var existingFields: List<PdfValue> = emptyList()
        fun extended(form: PdfDict): PdfDict {
            existingFields = when (val fields = document.resolve(form["/Fields"])) {
                is PdfValue.Arr -> fields.items
                null, PdfValue.Null -> emptyList()
                else -> throw CardError.Format("Cannot resolve AcroForm /Fields safely")
            }
            val flags = document.resolve(form["/SigFlags"])?.intValue ?: 0
            return form.with("/Fields", PdfValue.Arr(existingFields + PdfValue.Ref(fieldNum, 0)))
                .with("/SigFlags", PdfValue.Num((flags or 3).toString()))
        }
        // (object number, body) written after the signature dictionary and the field
        val formObject: Pair<Long, String>
        var newForm: String? = null
        when (val form = catalog["/AcroForm"]) {
            is PdfValue.Ref -> {
                // counter-sign: the catalog keeps pointing at the form, which gets a new version
                val existing = document.obj(form.number).dictValue ?: throw CardError.Format("AcroForm object not found")
                formObject = form.number to extended(existing).serialized
            }
            is PdfValue.Dict -> {
                catalog = catalog.with("/AcroForm", PdfValue.Dict(extended(form.dict)))
                formObject = root.number to addingEsic(catalog).serialized
            }
            null, PdfValue.Null -> {
                newForm = "<</Fields[$fieldNum 0 R]/SigFlags 3>>"
                catalog = catalog.with("/AcroForm", PdfValue.Ref(acroNum, 0))
                formObject = root.number to addingEsic(catalog).serialized
            }
            else -> throw PdfStructure.damaged()
        }
        val highest = highestSignatureIndex(document, existingFields)
        // A field named with the largest number leaves no next name (the Swift core would stop the program here).
        if (highest == Long.MAX_VALUE) throw PdfStructure.damaged()
        val name = "Signature${highest + 1}"

        val field: String
        var extra: List<Pair<Long, String>> = emptyList()
        if (placement != null) {
            val visible = StampPdf.appearance(document, catalog, update, fieldNum, sigNum, name, placement, reasonText,
                CertificateSummary.parse(certificateDer).commonName, signingDate)
            field = visible.field
            extra = visible.chunks
        } else {
            // first page for the widget's /P (optional)
            val page = firstPage(document, catalog)?.let { "/P ${it.number} ${it.generation} R" } ?: ""
            field = "<</FT/Sig /T($name) /Type/Annot /Subtype/Widget /Rect[0 0 0 0] /F 0 $page /V $sigNum 0 R>>"
        }
        update.put(sigNum, sigDict)
        newForm?.let { update.put(acroNum, it) }
        update.put(fieldNum, field)
        for ((number, body) in listOf(formObject) + extra) update.put(number, body)

        // --- cross-reference section in the form the file already uses; offsets count from the %PDF- header ---
        val contentsAt = update.position(CONTENTS_MARKER, sigNum)
        val rangeAt = update.position(BYTE_RANGE_DUMMY, sigNum)
        if (contentsAt == null || rangeAt == null) throw CardError.Format("Signature placeholder not found")
        return Update(update.finish(pdf.size - document.origin), contentsAt, rangeAt)
    }

    /**
     * CAdES CMS for a Romanian CEI: ecdsa-with-SHA384 over the signed attributes (a SET, in DER order), and next
     * to the signer the two CEI authorities when they issued it. No timestamp, and nothing is sent to a timestamp
     * service, unless [timestamp] supplies a token: it then covers the signature value, as for the Moldovan card.
     */
    private fun romanianCms(digest: ByteArray, der: ByteArray, signer: RawSigner, date: ZonedDateTime,
                            timestamp: ((ByteArray) -> ByteArray)?): ByteArray {
        if (digest.size != 48) throw CardError.Format("Not a SHA-384 digest")
        val (issuer, serial) = issuerAndSerial(der)
        val sha384 = Der.seq(Der.oid(OID_SHA384))
        // ESSCertIDv2's default hash is SHA-256, whatever the document and signature digest are.
        val certHash = Der.seq(Der.seq(Der.seq(Der.octetString(Sha.sha256(der)))))
        val attributes = Der.concat(*listOf(
            Der.seq(Der.oid(OID_CONTENT_TYPE), Der.set(Der.oid(OID_ID_DATA))),
            Der.seq(Der.oid(OID_SIGNING_TIME), Der.set(Der.tlv(0x17, UTC_TIME.format(date).toByteArray(ISO_8859_1)))),
            Der.seq(Der.oid(OID_MESSAGE_DIGEST), Der.set(Der.octetString(digest))),
            Der.seq(Der.oid(OID_SIGNING_CERTIFICATE_V2), Der.set(certHash)),
        ).sortedWith(::compareUnsigned).toTypedArray())
        val attributesDigest = java.security.MessageDigest.getInstance("SHA-384").digest(Der.set(attributes))
        val signature = signer.sign(attributesDigest)
        if (!CeiSignature.verify(signature, attributesDigest, der)) throw CardError.Format("The card returned an invalid signature")
        val unsigned = timestamp?.let { Der.tlv(0xA1, Der.seq(Der.oid(OID_TIMESTAMP_TOKEN), Der.set(it(signature)))) } ?: ByteArray(0)
        val info = Der.seq(Der.integer(1), Der.seq(issuer, serial), sha384, Der.tlv(0xA0, attributes),
            Der.seq(Der.oid(OID_ECDSA_SHA384)), Der.octetString(signature), unsigned)
        val certificates = Der.concat(der, *RomanianTrust.issuers(der).toTypedArray())
        val data = Der.seq(Der.integer(1), Der.set(sha384), Der.seq(Der.oid(OID_ID_DATA)), Der.tlv(0xA0, certificates), Der.set(info))
        return Der.seq(Der.oid(OID_ID_SIGNED_DATA), Der.tlv(0xA0, data))
    }

    /** DER orders the members of a SET by their encodings, byte by byte. */
    private fun compareUnsigned(a: ByteArray, b: ByteArray): Int {
        for (i in 0 until minOf(a.size, b.size)) {
            val difference = (a[i].toInt() and 255) - (b[i].toInt() and 255)
            if (difference != 0) return difference
        }
        return a.size - b.size
    }

    internal fun buildCms(contentDigest: ByteArray, certificateDer: ByteArray, chainDer: List<ByteArray>, signer: RawSigner, signingDate: ZonedDateTime = ZonedDateTime.now(clock)): ByteArray {
        val (issuer, serial) = issuerAndSerial(certificateDer)
        val signedAttributes = Der.concat(
            Der.seq(Der.oid(OID_CONTENT_TYPE), Der.set(Der.oid(OID_ID_DATA))),
            Der.seq(Der.oid(OID_SIGNING_TIME), Der.set(Der.tlv(0x17, UTC_TIME.format(signingDate).toByteArray(ISO_8859_1)))),
            Der.seq(Der.oid(OID_MESSAGE_DIGEST), Der.set(Der.octetString(contentDigest))),
            // signingCertificateV2: SET { SEQ { SEQ { SEQ { OCTET STRING sha256(cert) } } } }
            Der.seq(Der.oid(OID_SIGNING_CERTIFICATE_V2), Der.set(Der.seq(Der.seq(Der.seq(Der.octetString(Sha.sha256(certificateDer))))))),
        )
        // the signature covers the attributes as a SET, not with the [0] tag they carry inside SignerInfo
        val digestInfo = DigestInfo.forSha256Digest(Sha.sha256(Der.set(signedAttributes)))
        val signature = signer.sign(digestInfo)
        if (signature.isEmpty()) throw CardError.Format("The card returned an empty signature")

        val token = trust.timestamp(Sha.sha256(signature))
        val unsignedAttributes = Der.seq(Der.oid(OID_TIMESTAMP_TOKEN), Der.set(token))

        val sha256Algorithm = Der.seq(Der.oid(OID_SHA256), Der.NULL)
        val signerInfo = Der.seq(
            Der.integer(1),
            Der.seq(issuer, serial),
            sha256Algorithm,
            Der.tlv(0xA0, signedAttributes),
            Der.seq(Der.oid(OID_SHA256_WITH_RSA), Der.NULL),
            Der.octetString(signature),
            Der.tlv(0xA1, unsignedAttributes),
        )
        val signedData = Der.seq(
            Der.integer(1),
            Der.set(sha256Algorithm),
            Der.seq(Der.oid(OID_ID_DATA)),
            Der.tlv(0xA0, Der.concat(certificateDer, *chainDer.toTypedArray())),
            Der.set(signerInfo),
        )
        return Der.seq(Der.oid(OID_ID_SIGNED_DATA), Der.tlv(0xA0, signedData))
    }

    /** Raw TLVs of the issuer Name and the serial INTEGER, copied from the certificate as is. */
    private fun issuerAndSerial(certificateDer: ByteArray): Pair<ByteArray, ByteArray> {
        val tbs = Der.read(certificateDer).children().firstOrNull() ?: throw CardError.Format("Not an X.509 certificate")
        val fields = tbs.children()
        val first = if (fields.firstOrNull()?.tag == 0xA0) 1 else 0 // optional [0] version
        if (fields.size < first + 3) throw CardError.Format("Not an X.509 certificate")
        return fields[first + 2].encoded to fields[first].encoded // issuer, serial (signature algorithm sits between)
    }

    private fun pad10(value: Int) = value.toString().padStart(10, '0')

    internal companion object {
        /** Same reserve as the MoldSign Java app: the offsets never move, whatever the CMS size. */
        const val PLACEHOLDER_HEX_LENGTH = 37960
        private const val BYTE_RANGE_DUMMY = "/ByteRange [0 0000000000 0000000000 0000000000 ]"
        private const val CONTENTS_MARKER = "/Contents<"

        /** PAdES needs the ESIC extension level in the catalog. An /Extensions entry kept in another object is left alone. */
        fun addingEsic(catalog: PdfDict): PdfDict {
            val esic = PdfValue.Dict(PdfDict(listOf("/BaseVersion" to PdfValue.Name("/1.7"), "/ExtensionLevel" to PdfValue.Num("2"))))
            return when (val extensions = catalog["/Extensions"]) {
                null, PdfValue.Null -> catalog.with("/Extensions", PdfValue.Dict(PdfDict(listOf("/ESIC" to esic))))
                is PdfValue.Dict -> if (extensions.dict["/ESIC"] == null) catalog.with("/Extensions", PdfValue.Dict(extensions.dict.with("/ESIC", esic))) else catalog
                else -> catalog
            }
        }

        /** The highest N among fields named "SignatureN", whatever object or object stream holds them. */
        fun highestSignatureIndex(document: PdfStructure, fields: List<PdfValue>): Long {
            var highest = 0L
            val visited = HashSet<Long>()
            val pending = ArrayList(fields)
            var steps = 0
            while (pending.isNotEmpty() && steps < 50_000) {
                val item = pending.removeAt(pending.size - 1)
                steps++
                if (item is PdfValue.Ref && !visited.add(item.number)) continue
                val field = document.resolveOrNull(item)?.dictValue ?: continue
                document.resolveOrNull(field["/T"])?.textValue?.let { title ->
                    // iText writes "/T (Signature1)" and some writers pad the name.
                    val trimmed = title.trimStart(' ')
                    if (trimmed.startsWith("Signature")) {
                        trimmed.substring(9).takeWhile { it in '0'..'9' }.toLongOrNull()?.let { highest = maxOf(highest, it) }
                    }
                }
                document.resolveOrNull(field["/Kids"])?.arrayValue?.let { pending += it }
            }
            return highest
        }

        /** The first leaf of the page tree. */
        fun firstPage(document: PdfStructure, catalog: PdfDict): PdfValue.Ref? {
            var node = catalog["/Pages"]
            repeat(64) {
                val reference = node as? PdfValue.Ref ?: return null
                val dict = document.objOrNull(reference.number)?.dictValue ?: return null
                val kids = document.resolveOrNull(dict["/Kids"])?.arrayValue ?: return reference
                node = kids.firstOrNull()
            }
            return null
        }

        val UTC_TIME: DateTimeFormatter = DateTimeFormatter.ofPattern("yyMMddHHmmss'Z'").withZone(ZoneOffset.UTC)
        val PDF_DATE: DateTimeFormatter = DateTimeFormatter.ofPattern("'D:'yyyyMMddHHmmssXXX")

        val OID_SHA256 = byteArrayOf(0x60, 0x86.toByte(), 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01)
        val OID_SHA384 = byteArrayOf(0x60, 0x86.toByte(), 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x02)
        val OID_ECDSA_SHA384 = byteArrayOf(0x2A, 0x86.toByte(), 0x48, 0xCE.toByte(), 0x3D, 0x04, 0x03, 0x03)
        val OID_SHA256_WITH_RSA = pkcs(1, 1, 11)
        val OID_ID_DATA = pkcs(1, 7, 1)
        val OID_ID_SIGNED_DATA = pkcs(1, 7, 2)
        val OID_CONTENT_TYPE = pkcs(1, 9, 3)
        val OID_SIGNING_TIME = pkcs(1, 9, 5)
        val OID_MESSAGE_DIGEST = pkcs(1, 9, 4)
        val OID_SIGNING_CERTIFICATE_V2 = pkcs(1, 9, 16, 2, 47)
        val OID_TIMESTAMP_TOKEN = pkcs(1, 9, 16, 2, 14)

        /** DER content of 1.2.840.113549.<arcs> (all arcs used here are below 128). */
        fun pkcs(vararg arcs: Int): ByteArray =
            byteArrayOf(0x2A, 0x86.toByte(), 0x48, 0x86.toByte(), 0xF7.toByte(), 0x0D) + ByteArray(arcs.size) { arcs[it].toByte() }
    }
}

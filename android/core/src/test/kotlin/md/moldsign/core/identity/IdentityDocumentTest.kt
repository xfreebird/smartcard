package md.moldsign.core

import org.junit.Assert.*
import org.junit.Test
import java.nio.ByteBuffer
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.Base64

/** Synthetic ICAO 9303-5 Appendix A TD1 example, matching the Swift reader fixtures. */
class IdentityDocumentTest {
    private val mrz = "I<MDAD231458907<<<<<<<<<<<<<<<" +
        "7408122F1204159MDA<<<<<<<<<<<6" + "ERIKSSON<<ANNA<MARIA<<<<<<<<<<"
    private val id = "0000000000001"
    // Two by two pixels, encoded as JPEG and JPEG 2000.
    private val jpeg = Base64.getDecoder().decode(
        "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgICAgMCAgIDAwMDBAYEBAQEBAgGBgUGCQgKCgkICQkKDA8MCgsOCwkJDRENDg8QEBEQCgwSExIQEw8QEBD/wAALCAACAAIBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAACf/EABcQAQADAAAAAAAAAAAAAAAAAAEAETH/2gAIAQEAAD8ALECsJ//Z")
    private val jp2 = Base64.getDecoder().decode(
        "AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAAAtanAyaAAAABZpaGRyAAAAAgAAAAIAAQcHAAAAAAAPY29scgEAAAAAABEAAACJanAyY/9P/1EAKQAAAAAAAgAAAAIAAAAAAAAAAAAAAAIAAAACAAAAAAAAAAAAAQcBAf9SAAwAAAABAAAEBAAB/1wABEBA/2QAJQABQ3JlYXRlZCBieSBPcGVuSlBFRyB2ZXJzaW9uIDIuNS40/5AACgAAAAAAFwAB/5PfgDAHgVdZN6f/2Q==")

    private fun tlv(tag: Int, bytes: ByteArray) = bytesOf(tag ushr 8) + Der.tlv(tag, bytes)
    private fun size(n: Int): ByteArray = ByteBuffer.allocate(4).putInt(n).array()
    private fun dg1(zone: String = mrz) = Der.tlv(0x61, tlv(0x5F1F, zone.encodeToByteArray()))
    private fun face(image: ByteArray, format: Int, height: Int = 2, points: ByteArray = ByteArray(0)) =
        size(32 + points.size + image.size) + bytesOf(0, points.size / 8) + ByteArray(14) + points +
            bytesOf(1, format, 0, 2, 0, height) + ByteArray(6) + image

    private fun template(faces: ByteArray, count: Int = 1, tag: Int = 0x5F2E, header: String = "8101028702010188020008"): ByteArray {
        val record = "4641430030313000".decodeHex() + size(14 + faces.size) + bytesOf(0, count) + faces
        return tlv(0x7F60, Der.tlv(0xA1, header.decodeHex()) + tlv(tag, record))
    }

    private fun portraits(templates: ByteArray, count: Int = 1) =
        Der.tlv(0x75, tlv(0x7F61, Der.integer(count) + templates))
    private fun dg2(image: ByteArray = jpeg, format: Int = 0, height: Int = 2) =
        portraits(template(face(image, format, height)))
    private fun dg11() = Der.tlv(0x6B,
        Der.tlv(0x5C, "5F105F2B5F0E5F115F42".decodeHex()) +
            tlv(0x5F10, id.encodeToByteArray()) + tlv(0x5F2B, "19740812".decodeHex()) +
            tlv(0x5F0E, "ERIKSSON<<ANNA<MARIA".encodeToByteArray()) +
            tlv(0x5F11, "Orhei<MDA".encodeToByteArray()) + tlv(0x5F42, "Test<1".encodeToByteArray()))

    @Test fun parsesFaceAndHolderInformationAndRestoresProtectedPreview() {
        for (image in listOf(jpeg, jp2)) {
            val document = IdentityDocument.parse(dg1(), dg2(image, if (image === jpeg) 0 else 1), dg11())
            assertFalse(document.toString().contains(document.documentNumber))
            val saved = document.mobilePreview()
            val restored = IdentityDocument.fromMobilePreview(saved, document.documentReference)
            assertArrayEquals(image, restored.portrait)
            assertEquals("D23145890", restored.documentNumber)
            assertEquals("ERIKSSON", restored.surname)
            assertEquals("ANNA MARIA", restored.givenNames)
            assertEquals("ERIKSSON ANNA MARIA", restored.fullName)
            assertEquals("19740812", restored.fullBirthDate)
            assertEquals("Orhei, MDA", restored.birthPlace)
            assertEquals("Test, 1", restored.address)
            assertEquals(id, restored.personalNumber)
            assertArrayEquals(saved, restored.mobilePreview())
        }
    }

    @Test fun acceptsExtendedTd1NumberLeapDayAndUnspecifiedSex() {
        val extended = "I<UTOABCDE0123<456786<<<<<<<<<" + "0002299<3902286UTO<<<<<<<<<<<4" +
            "ERIKSSON".padEnd(30, '<')
        val details = Der.tlv(0x6B, tlv(0x5F2B, "20000229".encodeToByteArray()) +
            tlv(0x5F12, bytesOf(0xFF)) + tlv(0x5F42, "<<<".encodeToByteArray()))
        val chip = IdentityDocument.parse(dg1(extended), dg2(), details)
        val saved = IdentityDocument.fromMobilePreview(chip.mobilePreview(), chip.documentReference)
        assertEquals("ABCDE012345678", saved.documentNumber)
        assertEquals("20000229", saved.fullBirthDate)
        assertEquals("<", saved.sex)
        assertEquals("", saved.givenNames)
        assertNull(saved.address)
        assertNull(saved.personalNumber)
        for (invalid in listOf(extended.replace("456786", "<<<<<<"), extended.replace("456786", "456789"),
            extended.replace("ERIKSSON", "<<<<<<<<"), extended.replace("UTO", "<<<"))) {
            assertThrows(IllegalArgumentException::class.java) { IdentityDocument.parse(dg1(invalid), dg2(), details) }
        }
    }

    @Test fun rejectsMalformedDetailsAndExcessiveFieldLengths() {
        val name = tlv(0x5F0E, "SAMPLE".encodeToByteArray())
        val list = Der.tlv(0x5C, "5F0E".decodeHex())
        for (fields in listOf(name + list, Der.tlv(0x5C, "5F0E5F0E".decodeHex()) + name,
            tlv(0x5F0E, ByteArray(100) { 65 }), tlv(0x5F2B, "00000812".encodeToByteArray()),
            tlv(0x5F2B, "197408".encodeToByteArray()), tlv(0x5F2B, "19741312".encodeToByteArray()))) {
            assertThrows(IllegalArgumentException::class.java) {
                IdentityDocument.parse(dg1(), dg2(), Der.tlv(0x6B, fields))
            }
        }
        for (groups in listOf(Triple(ByteArray(129), dg2(), dg11()), Triple(dg1(), dg2(), ByteArray(16385)),
            Triple(dg1(), ByteArray(IdentityDocument.PORTRAIT_LIMIT + 1), dg11()))) {
            assertThrows(IllegalArgumentException::class.java) {
                IdentityDocument.parse(groups.first, groups.second, groups.third)
            }
        }
    }

    @Test fun firstPortraitIsSelectedAndAllFaceRecordsMustBeValid() {
        // A JPEG marker inside an ISO feature point is metadata, not a portrait.
        val first = face(jp2, 1, points = "FFD8FF0000000000".decodeHex())
        val second = face(jpeg, 0)
        val combined = template(first + second, count = 2, tag = 0x7F2E)
        assertArrayEquals(jp2, ChipPortrait.parse(portraits(combined)))
        assertArrayEquals(jp2, ChipPortrait.parse(portraits(template(first) + template(second), 2)))
        val badFace = face(jpeg, 0, height = 3)
        for (invalid in listOf(portraits(template(first + badFace, count = 2)),
            portraits(template(first) + template(badFace), 2), portraits(combined, 2),
            portraits(template(first, count = 0)), portraits(template(first, tag = 0x5F40)),
            portraits(template(first, header = "8101038702010188020008")),
            portraits(template(first, header = "870201018702010188020008")))) {
            assertThrows(IllegalArgumentException::class.java) { ChipPortrait.parse(invalid) }
        }
    }

    @Test fun acceptsRawJpeg2000AndBoxExtendingToEndOfFile() {
        // This 2×2 fixture's jp2c box starts at 77 and its codestream begins eight bytes later.
        val raw = jp2.copyOfRange(85, jp2.size)
        val toEnd = jp2.clone().also { it.fill(0, 77, 81) }
        for (image in listOf(raw, toEnd)) {
            assertEquals(2 to 2, ChipPortrait.dimensions(image))
            assertArrayEquals(image, IdentityDocument.parse(dg1(), dg2(image, 1), dg11()).portrait)
        }
    }

    @Test fun rejectsInvalidImageFramingDimensionsAndComponentCounts() {
        fun ByteArray.changed(offset: Int, value: Int) = clone().also { it[offset] = value.toByte() }
        // JPEG SOF0 starts at 89. JP2 ihdr starts at 40 and the SIZ marker starts at 87.
        val invalid = listOf(
            jpeg.changed(93, 12), jpeg.changed(95, 0), jpeg.changed(96, 17), jpeg.changed(98, 5),
            jpeg.copyOf(102) + jpeg.copyOfRange(89, jpeg.size), jpeg.changed(152, 7),
            jp2.changed(0, 1), jp2.changed(43, 21), jp2.changed(51, 1), jp2.changed(55, 0),
            jp2.changed(88, 0), jp2.changed(96, 3), jp2.changed(126, 0), jp2.changed(jp2.lastIndex, 0),
            jp2.copyOf(77), jp2 + jp2.copyOfRange(77, jp2.size), ByteArray(IdentityDocument.PORTRAIT_LIMIT + 1),
        )
        for (image in invalid) assertThrows(IllegalArgumentException::class.java) { ChipPortrait.dimensions(image) }
        val group = dg2()
        for (end in group.indices) {
            assertThrows(IllegalArgumentException::class.java) { ChipPortrait.parse(group.copyOf(end)) }
        }
    }

    @Test fun matchesIDPVersionOneBytesAndRejectsWrongBindingAndCorruption() {
        val document = IdentityDocument.parse(dg1(), dg2(), dg11())
        val reference = "e13aacdee319aa00508ae6966af10082811efebbd9e6fdb1633dceee90575551"
        assertEquals(reference, document.documentReference)
        val mobile = document.mobilePreview()
        val desktop = document.savedPreview("test certificate".encodeToByteArray())
        assertEquals(349, mobile.size)
        assertEquals("D1983F765B7DBFE3E52ABDA2477D62924D9E9C3227C233A60F9DBB58B5C5E81B", mobile.copyOfRange(317, 349).toHex())
        assertEquals("FCB9B147F05BAAD7DC8A6C32FAED1F6A654F4792F68C39C55D74E88F3EEA9A91", desktop.copyOfRange(317, 349).toHex())
        assertThrows(IllegalArgumentException::class.java) { IdentityDocument.fromMobilePreview(mobile, "0".repeat(64)) }
        assertThrows(IllegalArgumentException::class.java) { IdentityDocument.fromMobilePreview(desktop, reference) }
        for (i in mobile.indices) {
            val changed = mobile.clone().also { it[i] = (it.u8(i) xor 1).toByte() }
            assertThrows(IllegalArgumentException::class.java) { IdentityDocument.fromMobilePreview(changed, reference) }
        }
    }

    @Test fun refusesInvalidFieldsEvenInAnIntactPreview() {
        fun sample(surname: String = "SAMPLE", names: String = "ANNA", sex: String = "F",
                   birth: String? = null, image: ByteArray = jpeg) =
            IdentityDocument("D23145890", surname, names, "MDA", "MDA", sex, "740812", "120415", image,
                fullBirthDate = birth)
        for (invalid in listOf(sample(""), sample(" SAMPLE"), sample("A  B"), sample("A1"),
            sample("A".repeat(31)), sample(names = "A".repeat(23)), sample(sex = "X"),
            sample(birth = "19740813"), sample(birth = "19741312"), sample(image = ByteArray(4)))) {
            val bytes = invalid.mobilePreview()
            assertThrows(IllegalArgumentException::class.java) {
                IdentityDocument.fromMobilePreview(bytes, invalid.documentReference)
            }
        }
        for (size in listOf(0, 4097)) {
            assertThrows(IllegalArgumentException::class.java) { sample().savedPreview(ByteArray(size)) }
        }
        assertThrows(IllegalArgumentException::class.java) { sample("A".repeat(256)).mobilePreview() }
        assertThrows(IllegalArgumentException::class.java) { sample("A\u200B").mobilePreview() }
        assertThrows(IllegalArgumentException::class.java) {
            sample(image = ByteArray(IdentityDocument.PORTRAIT_LIMIT + 1)).mobilePreview()
        }
    }

    @Test fun chipAndProtectedPreviewRejectControlAndFormatScalars() {
        val document = IdentityDocument.parse(dg1(), dg2(), dg11())
        val preview = document.mobilePreview()
        val addressStart = preview.toString(Charsets.ISO_8859_1).indexOf("Test, 1")
        assertTrue(addressStart > 0)
        // Include supplementary U+E0001, which a UTF-16 Char comparison would miss.
        for (character in listOf("\u0001", "\u00AD", "\u200B", "\u202E", "\uDB40\uDC01")) {
            val address = tlv(0x5F42, ("Test" + character + "1").encodeToByteArray())
            assertThrows(IllegalArgumentException::class.java) {
                IdentityDocument.parse(dg1(), dg2(), Der.tlv(0x6B, address))
            }
            val content = preview.copyOf(preview.size - 32)
            character.encodeToByteArray().copyInto(content, addressStart)
            assertThrows(IllegalArgumentException::class.java) {
                IdentityDocument.fromMobilePreview(content + Sha.sha256(content), document.documentReference)
            }
        }
    }

    @Test fun malformedGroupsAreRefused() {
        val badNumber = mrz.replace("D2314", "D2394")
        val badDate = mrz.replace("740812", "740230")
        val badComposite = mrz.replace("6ERIK", "7ERIK")
        for (zone in listOf(badNumber, badDate, badComposite, mrz.dropLast(1)))
            assertThrows(IllegalArgumentException::class.java) { IdentityDocument.parse(dg1(zone), dg2(), dg11()) }
        for (group in listOf(dg2(height = 3), dg2(jp2), dg2(jpeg.copyOf(jpeg.size - 1)),
            dg2() + bytesOf(0), "7583800000".decodeHex(), "758100".decodeHex()))
            assertThrows(IllegalArgumentException::class.java) { IdentityDocument.parse(dg1(), group, dg11()) }
        val birth = tlv(0x5F2B, "19740812".decodeHex())
        for (fields in listOf(birth + birth, tlv(0x5F2B, "19740811".decodeHex()),
            Der.tlv(0x5C, "5F10".decodeHex()) + birth, tlv(0x5F0E, bytesOf(1))))
            assertThrows(IllegalArgumentException::class.java) { IdentityDocument.parse(dg1(), dg2(), Der.tlv(0x6B, fields)) }
    }

    @Test fun registrationUsesOnlyPublicCertificateAndMatchesSubjectSerial() {
        val document = IdentityDocument.parse(dg1(), dg2(), dg11())
        assertNull(TravelDocumentReader.boundHolderID(null, null))
        assertEquals(id, TravelDocumentReader.boundHolderID(null, id))
        for (serial in listOf(id, "0000000000002", null)) {
            val card = TestEidCard(subjectSerial = serial)
            val certificate = CertificateSummary.parse(card.certificate)
            if (serial == id) {
                assertEquals(id, TravelDocumentReader.boundHolderID(certificate, null))
                assertEquals(id, TravelDocumentReader.boundHolderID(certificate, id))
                assertFalse(document.matchesSigningCertificate(certificate.copy(der = null)))
                assertFalse(document.matchesSigningCertificate(certificate.copy(der = bytesOf(1))))
                val foreign = IdentityDocument.parse(dg1(mrz.replace("MDA", "UTO")), dg2(), dg11())
                assertFalse(foreign.matchesSigningCertificate(certificate))
                for (value in listOf("", "0001", "000000000000A")) {
                    val group = Der.tlv(0x6B, tlv(0x5F10, value.encodeToByteArray()))
                    assertFalse(IdentityDocument.parse(dg1(), dg2(), group).matchesSigningCertificate(certificate))
                }
            } else {
                val failure = assertThrows(TravelDocumentException::class.java) {
                    TravelDocumentReader.boundHolderID(certificate, id)
                }
                assertEquals(TravelDocumentFailure.WRONG_CARD, failure.reason)
            }
            card.transport().use { transport ->
                if (serial == id) {
                    val identity = TravelDocumentReader.readCertificate(transport, document)
                    assertArrayEquals(card.certificate, identity.der)
                    assertTrue(document.matchesSigningCertificate(identity))
                } else {
                    val failure = assertThrows(TravelDocumentException::class.java) {
                        TravelDocumentReader.readCertificate(transport, document)
                    }
                    assertEquals(TravelDocumentFailure.WRONG_CARD, failure.reason)
                }
            }
            assertEquals(0, card.pinAttempts)
            assertEquals(0, card.signatures)
        }
    }

    private val keys by lazy { KeyPairGenerator.getInstance("RSA").run { initialize(2048); generateKeyPair() } }
    private fun sod(
        duplicateGroup: Boolean = false, wrongDigest: Boolean = false, duplicateSigner: Boolean = false,
        versions: Pair<String, String>? = null, extraAttribute: ByteArray = ByteArray(0),
        useSubjectKeyId: Boolean = false,
    ): ByteArray {
        val certificate = TestCertificates.selfSigned(keys)
        val cert = CertificateFactory.getInstance("X.509").generateCertificate(certificate.inputStream()) as X509Certificate
        val signerId = if (useSubjectKeyId) Der.tlv(0x80, bytesOf(1, 2, 3))
            else Der.seq(cert.issuerX500Principal.encoded, Der.tlv(2, cert.serialNumber.toByteArray()))
        val ldsOID = Der.oid("678108010101".decodeHex())
        val sha = Der.seq(Der.oid("608648016503040201".decodeHex()), Der.NULL)
        val rsa = Der.seq(Der.oid("2A864886F70D010101".decodeHex()), Der.NULL)
        fun group(number: Int, bytes: ByteArray) = Der.seq(Der.integer(number), Der.octetString(Sha.sha256(bytes)))
        val groups = Der.seq(group(1, dg1()), group(2, dg2()), group(11, dg11()),
            if (duplicateGroup) group(11, dg11()) else ByteArray(0))
        val lds = if (versions == null) Der.seq(Der.integer(0), sha, groups) else {
            val info = Der.seq(Der.tlv(0x13, versions.first.encodeToByteArray()), Der.tlv(0x13, versions.second.encodeToByteArray()))
            Der.seq(Der.integer(1), sha, groups, info)
        }
        val digest = if (wrongDigest) ByteArray(32) else Sha.sha256(lds)
        val attrs = extraAttribute + Der.seq(Der.oid("2A864886F70D010903".decodeHex()), Der.set(ldsOID)) +
            Der.seq(Der.oid("2A864886F70D010904".decodeHex()), Der.set(Der.octetString(digest)))
        val signature = Signature.getInstance("SHA256withRSA").run {
            initSign(keys.private)
            update(Der.set(attrs))
            sign()
        }
        val signer = Der.seq(Der.integer(if (useSubjectKeyId) 3 else 1), signerId, sha, Der.tlv(0xA0, attrs), rsa, Der.octetString(signature))
        val signed = Der.seq(Der.integer(3), Der.set(sha), Der.seq(ldsOID, Der.tlv(0xA0, Der.octetString(lds))),
            Der.tlv(0xA0, if (duplicateSigner) certificate + certificate else certificate), Der.set(signer))
        return Der.tlv(0x77, Der.seq(Der.oid("2A864886F70D010702".decodeHex()), Der.tlv(0xA0, signed)))
    }

    @Test fun verifiesVersionedLdsAndAdditionalSignedAttributes() {
        val attribute = Der.seq(Der.oid("2A0304".decodeHex()), Der.set(Der.integer(1), Der.integer(2)))
        val valid = sod(versions = "0107" to "040000", extraAttribute = attribute)
        IdentityDocumentIntegrity.verify(valid, dg1(), dg2(), dg11())
        val emptyValues = Der.seq(Der.oid("2A0304".decodeHex()), Der.set())
        // The fixture certificate has no subject key identifier, so it cannot identify a version 3 signer.
        val invalid = listOf(sod(versions = "107" to "040000"), sod(versions = "0107" to "04A000"),
            sod(useSubjectKeyId = true), sod(extraAttribute = emptyValues), sod(extraAttribute = attribute + attribute),
            ByteArray(65537))
        for (bytes in invalid) {
            assertThrows(IllegalArgumentException::class.java) { IdentityDocumentIntegrity.verify(bytes, dg1(), dg2(), dg11()) }
        }
    }

    @Test fun requiresUniqueSignerAndSignedDigestForEveryGroup() {
        val valid = sod()
        IdentityDocumentIntegrity.verify(valid, dg1(), dg2(), dg11())
        fun ByteArray.changed() = clone().also { it[lastIndex] = (it.u8(lastIndex) xor 1).toByte() }
        for (bad in listOf(valid.changed(), valid + bytesOf(0), sod(duplicateGroup = true),
            sod(wrongDigest = true), sod(duplicateSigner = true)))
            assertThrows(IllegalArgumentException::class.java) { IdentityDocumentIntegrity.verify(bad, dg1(), dg2(), dg11()) }
        assertThrows(IllegalArgumentException::class.java) { IdentityDocumentIntegrity.verify(valid, dg1().changed(), dg2(), dg11()) }
        assertThrows(IllegalArgumentException::class.java) { IdentityDocumentIntegrity.verify(valid, dg1(), dg2().changed(), dg11()) }
        assertThrows(IllegalArgumentException::class.java) { IdentityDocumentIntegrity.verify(valid, dg1(), dg2(), dg11().changed()) }
    }
}

package md.moldsign.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

/**
 * A device described by spec/diagnostics/vectors.json: files by identifier, exact answers, and a status for
 * everything else. It records every command, so a test can prove what never reached it.
 */
private class ScriptedDevice(entry: Map<String, Any?>) : ApduTransport {
    override val readerName = "Scripted reader"
    private val atr: ByteArray? = (entry["atr"] as? String).orEmpty().takeIf { it.isNotEmpty() }?.decodeHex()

    @Suppress("UNCHECKED_CAST")
    private val files = entry["files"] as? Map<String, Map<String, Any?>> ?: emptyMap()

    @Suppress("UNCHECKED_CAST")
    private val answers = entry["answers"] as? Map<String, String> ?: emptyMap()
    private val otherwise = entry["otherwise"] as? String ?: "6A82"
    private val canPowerCycle = entry["powerCycle"] as? Boolean ?: false
    private var current: ByteArray? = null
    val commands = mutableListOf<ByteArray>()
    var powerCycles = 0

    override fun answerToReset(): ByteArray? = atr
    override fun close() {}
    override fun powerCycle(): Boolean { powerCycles++; return canPowerCycle }

    override fun transmit(apdu: ByteArray): ByteArray {
        commands += apdu
        answers[apdu.toHex()]?.let { exact ->
            if (exact.isEmpty()) throw CardError.CardNotResponding()
            return exact.decodeHex()
        }
        if (apdu.size >= 7 && apdu.u8(1) == 0xA4 && apdu.u8(2) == 0x00 && apdu.u8(4) == 2) {
            files[apdu.copyOfRange(5, 7).toHex()]?.let { file ->
                current = (file["content"] as? String)?.decodeHex()
                return if (apdu.u8(3) == 0x0C) bytesOf(0x90, 0x00) else (file["select"] as? String ?: "9000").decodeHex()
            }
        }
        val content = current
        if (apdu.size == 5 && apdu.u8(1) == 0xB0 && content != null) {
            val offset = (apdu.u8(2) shl 8) or apdu.u8(3)
            if (offset >= content.size) return bytesOf(0x6B, 0x00)
            return content.copyOfRange(offset, minOf(content.size, offset + apdu.u8(4))) + bytesOf(0x90, 0x00)
        }
        return otherwise.decodeHex()
    }
}

/**
 * spec/diagnostics.md and spec/diagnostics/vectors.json: the log that cannot hold a name, and the probe that
 * cannot change a device. The vectors are recorded from the Swift core; this port reproduces them.
 */
class DiagnosticsTest {
    private val vectors = MiniJson.parse(SpecFiles.read("spec/diagnostics/vectors.json"))

    @Suppress("UNCHECKED_CAST")
    private fun entries(key: String) = vectors.list(key) as List<Map<String, Any?>>

    private fun value(field: List<Any?>): DiagnosticValue = when (field[1]) {
        "int" -> DiagnosticValue.int((field[2] as Number).toLong())
        "bool" -> DiagnosticValue.bool(field[2] as Boolean)
        "hex" -> DiagnosticValue.hex((field[2] as String).decodeHex())
        else -> DiagnosticValue.code(field[2] as String)
    }

    @Test
    fun codesReadersAndCommandsFollowTheVectors() {
        for (entry in entries("codes")) assertEquals(entry["code"], DiagnosticLog.clean(entry["text"] as String))
        for (entry in entries("readers")) assertEquals(entry["code"], DiagnosticLog.readerCode(entry["name"] as String))
        for (entry in entries("allowed")) {
            val apdu = entry["apdu"] as String
            assertEquals(apdu, entry["allowed"], DeviceProbe.allows(apdu.decodeHex()))
        }
    }

    @Test
    fun timesAndLinesFollowTheVectors() {
        for (entry in entries("stamps")) {
            assertEquals(entry["text"], DiagnosticLog.stamp((entry["milliseconds"] as Number).toLong()))
        }
        for (entry in entries("lines")) {
            @Suppress("UNCHECKED_CAST")
            val fields = (entry["fields"] as List<List<Any?>>).map { (it[0] as String) to value(it) }
            assertEquals(entry["line"], DiagnosticLog.line(entry["event"] as String, fields))
        }
    }

    @Test
    fun masksAndPathsFollowTheVectors() {
        for (entry in entries("masks")) {
            val mode = assertNotNullValue(DeviceProbe.Mode.of(entry["mode"] as String))
            assertEquals(entry["name"] as? String, entry["text"], DeviceProbe.mask((entry["data"] as String).decodeHex(), mode))
        }
        for (entry in entries("paths")) {
            assertEquals(entry["paths"], DeviceProbe.paths((entry["data"] as String).decodeHex()).map { it.toHex() })
        }
    }

    @Test
    fun probesFollowTheVectorsAndSendOnlyAllowedCommands() {
        for (entry in entries("probes")) {
            val device = ScriptedDevice(entry)
            val report = DeviceProbe.run(device)
            assertTrue("a command outside the rules was sent", device.commands.all(DeviceProbe::allows))
            assertTrue(device.commands.size <= DeviceProbe.COMMAND_LIMIT)
            assertEquals(1, device.powerCycles)
            assertEquals(entry["name"] as? String, entry["report"], report)
        }
    }

    @Test
    fun cryptoMate64ProbeUsesOnlyTheMaskedAtrEvenWhenPowerCyclingIsAvailable() {
        val device = ScriptedDevice(mapOf("atr" to "3BBE18000041052000A1B2C3D4E5F600009000", "powerCycle" to true))
        val report = DeviceProbe.run(device)
        assertEquals("""eSemnBun device probe 1
atr 3BBE0000004105200000000000000000009000
family cryptomate64
# summary
atr-match masked
token-signing unsupported
applications -
result complete
# end
commands 0
power-cycle no
""", report)
        assertEquals(0, device.powerCycles)
        assertTrue(device.commands.isEmpty())
    }

    @Test
    fun probeDistinguishesExactAndMaskedRecognitionFromUnknownOrMissingAtr() {
        for ((atr, match, signing) in listOf(
            Triple("3BD518008131FE7D8073C82110F4", "exact", "unsupported"),
            Triple("3B9F958131FE9F006646530500000071DF000000000000", "masked", "unsupported"),
            Triple("3B9F958131FE9F006646530540081871DF000000000053", "masked", "experimental"),
            Triple("3BFF9600008131FE4380318065B085A1B2C3120178829000AC", "masked", "experimental"),
            Triple("3B7F96000080318065B0850300EF120FFE829000", "masked", "unsupported"),
            Triple("3B00", "unknown", "not-tested"),
            Triple("", "unavailable", "not-tested"),
        )) {
            val device = ScriptedDevice(emptyMap())
            val report = DeviceProbe.run(object : ApduTransport by device {
                override fun answerToReset() = atr.decodeHex()
            })
            assertTrue(report, report.contains("# summary\natr-match $match\ntoken-signing $signing\n"))
            assertTrue(report, report.contains("\nresult complete\n# end\n"))
            assertEquals(DeviceProbe.dataObjects.size + 1 + DeviceProbe.applications.size, device.commands.size)
        }
    }

    @Test
    fun applicationSummaryUsesFinalStatusAndSkipsAnUnansweredSelection() {
        val answers = mapOf(
            "00A404000CA000000063504B43532D313500" to "6102",
            "00C0000002" to "6982",
            "00A404000BA00000030800001000010000" to "9000",
            "00A4040006D2760001240100" to "",
        )
        val device = ScriptedDevice(mapOf("answers" to answers))
        val report = DeviceProbe.run(device)
        assertTrue(report, report.contains("\napplications pkcs15:6982,piv:9000\nresult no-answer\n# end\n"))
        assertEquals(DeviceProbe.dataObjects.size + 1 + 4, device.commands.size)
    }

    @Test
    fun continuationCeilingMarksTheReportIncompleteUnlessTheProbeStops() {
        val unfinished = mapOf("00CA018600" to "6110", "00C0000010" to "6110")
        val device = ScriptedDevice(mapOf("answers" to unfinished))
        val report = DeviceProbe.run(device)
        assertTrue(report, report.contains("\nresult incomplete\n# end\n"))
        assertEquals(8, device.commands.count { it.u8(1) == 0xC0 })
        val stopped = ScriptedDevice(mapOf("answers" to unfinished + ("80CA018600" to "")))
        val stoppedReport = DeviceProbe.run(stopped)
        assertTrue(stoppedReport, stoppedReport.contains("\napplications -\nresult no-answer\n# end\n"))
        assertEquals(10, stopped.commands.size)
    }

    /** Nothing invented for the vectors survives the mask: not a name, not a label, not a long value. */
    @Test
    fun noTextOfTheDeviceReachesTheReport() {
        val report = DeviceProbe.run(ScriptedDevice(entries("probes")[0]))
        for (secret in listOf("Ion Exemplu", "Example Maker", "User PIN", "Example Signing", "Example applet", "Second certificate")) {
            assertFalse(secret, report.uppercase().contains(secret.toByteArray().toHex()))
            assertFalse(secret, report.contains(secret))
        }
        assertFalse(report.contains("0102030405060708090A"))
        assertFalse(report.contains("A1B2C3D4E5F60718293A4B5C6D7E8F9001122334"))
        assertTrue(report, report.contains("04[6]=3F0050154B01"))
        assertTrue(report, report.contains("80[1]=01"))
        assertTrue(report, report.contains("4F[12]=A000000063504B43532D3135"))
    }

    @Test
    fun theEidCardIsProbedWithoutAuthenticationOrPin() {
        val card = TestEidCard()
        val report = DeviceProbe.run(card.transport())
        assertTrue(report, report.startsWith("eSemnBun device probe 1\natr -\nfamily -\n"))
        assertEquals(0, card.pinAttempts)
        assertEquals(0, card.signatures)
        assertTrue(report, report.endsWith("power-cycle no\n"))
    }

    // ---------------------------------------------------------------- log file

    private fun temporaryFile(): File = File(Files.createTempDirectory("diag").toFile(), "nested/log.jsonl")

    @Test
    fun theLogRecordsACardSessionWithoutPinNameOrCertificate() {
        val file = temporaryFile()
        val log = DiagnosticLog.shared
        assertTrue(log.start(file, "tests", "1.2.3", "Android-14", "ro"))
        try {
            val eid = TestEidCard(holder = "Test Semnatar")
            CosmoXCard(eid.transport()).apply {
                authenticate()
                val certificate = prepareForSigning(eid.pin.toCharArray(), null)
                assertTrue(certificate.contentEquals(eid.certificate))
                sign(DigestInfo.sha256("abc".toByteArray()))
            }
            CosmoXCard(eid.transport()).apply {
                authenticate()
                try {
                    prepareForSigning("0000".toCharArray(), null)
                } catch (_: CardError.WrongPin) {
                }
            }
        } finally {
            log.stop()
        }
        val text = file.readText()
        val lines = text.trim().split("\n")
        assertTrue(lines[0], lines[0].contains("\"e\":\"log.start\",\"schema\":1,\"app\":\"tests\",\"version\":\"1.2.3\""))
        for (line in lines) assertTrue(line, MiniJson.parse(line) is Map<*, *>)
        for (event in listOf("card.authenticated", "card.exchange", "\"card.pin\",\"result\":\"accepted\"",
            "\"card.pin\",\"result\":\"wrong\",\"left\":2")) {
            assertTrue(event, text.contains(event))
        }
        // Not the PIN in any form, not the holder, not the certificate.
        val eidPin = SimulatedCard.PIN
        for (secret in listOf(eidPin, eidPin.toByteArray().toHex(), "\"0000\"", "30303030", "SEMNATAR")) {
            assertFalse(secret, text.uppercase().contains(secret.uppercase()))
        }
        file.parentFile.parentFile.deleteRecursively()
    }

    @Test
    fun theLogIsSilentUntilStartedAndGoneWhenDeleted() {
        val file = temporaryFile()
        val log = DiagnosticLog()
        log.record("card.authenticated")
        assertFalse(file.exists())
        assertTrue(log.start(file, "tests", "1", "p", "en"))
        log.record("card.authenticated")
        log.stop()
        log.record("card.recovered")
        assertEquals(2, file.readText().trim().split("\n").size)
        // A second start continues the same file.
        assertTrue(log.start(file, "tests", "1", "p", "en"))
        assertEquals(3, file.readText().trim().split("\n").size)
        log.delete(file)
        assertFalse(log.isEnabled)
        assertFalse(file.exists())
        file.parentFile.parentFile.deleteRecursively()
    }

    @Test
    fun theLogKeepsItsNewestHalfAtTheSizeLimit() {
        val file = temporaryFile()
        val log = DiagnosticLog()
        assertTrue(log.start(file, "tests", "1", "p", "en"))
        val filler = ByteArray(64) { 0xAB.toByte() }
        for (index in 0 until 9000) log.record("card.exchange", "n" to DiagnosticValue.int(index), "atr" to DiagnosticValue.hex(filler))
        log.stop()
        val data = file.readBytes()
        assertTrue(data.size <= DiagnosticLog.SIZE_LIMIT)
        val lines = String(data, Charsets.UTF_8).trim().split("\n")
        assertTrue(lines[0], lines[0].contains("log.trimmed"))
        assertTrue(lines.last(), lines.last().contains("\"n\":8999"))
        for (line in lines) assertTrue(line.take(80), MiniJson.parse(line) is Map<*, *>)
        file.parentFile.parentFile.deleteRecursively()
    }

    @Test
    fun errorsBecomeCodesNotDescriptions() {
        assertEquals("card.sw.6985", DiagnosticLog.codeFor(CardError.fromStatusWord(0x6985)))
        assertEquals("card.sw.6988", DiagnosticLog.codeFor(CardError.fromStatusWord(0x6988)))
        assertEquals("card.sw.0061", DiagnosticLog.codeFor(CardError.fromStatusWord(0x0061)))
        assertEquals("card.mac", DiagnosticLog.codeFor(CardError.SmOutOfSync("response MAC")))
        assertEquals("card.pin-blocked", DiagnosticLog.codeFor(CardError.fromStatusWord(0x6983)))
        assertEquals("card.wrong-pin.1", DiagnosticLog.codeFor(CardError.WrongPin(1)))
        assertEquals("sign.failed", DiagnosticLog.codeFor(CardError.Format("contract of Ion.pdf is broken")))
        assertEquals("pdf.encrypted", DiagnosticLog.codeFor(CardError.Format(PdfSigningFailure.ENCRYPTED)))
        assertEquals("pdf.damaged", DiagnosticLog.codeFor(CardError.Format(PdfSigningFailure.DAMAGED)))
        assertEquals("pdf.emblem", DiagnosticLog.codeFor(CardError.Format(PdfSigningFailure.EMBLEM)))
        assertEquals("net.transport", DiagnosticLog.codeFor(CardError.Network("MDQTSA (http://tsp.pki.gov.md)")))
        class Odd : Exception("/Users/ion/contract.pdf")
        assertEquals("other.Odd", DiagnosticLog.codeFor(Odd()))
        assertEquals("other.IllegalStateException", DiagnosticLog.codeFor(IllegalStateException("/Users/ion")))
    }

    private fun <T> assertNotNullValue(value: T?): T {
        assertNotNull(value)
        return value!!
    }
}

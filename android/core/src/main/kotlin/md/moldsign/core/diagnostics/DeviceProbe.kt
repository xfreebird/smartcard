package md.moldsign.core

/**
 * A report about the device in the reader for people who help us support more devices: the Feitian ePass2003
 * and SafeNet tokens the vendor suite supports and we do not drive yet (spec/diagnostics.md §2). Port of the
 * Swift `DeviceProbe`; `spec/diagnostics/vectors.json` holds what both must write.
 *
 * The probe is read-only by construction. Every command passes [allows], which knows SELECT, READ BINARY,
 * GET RESPONSE and GET DATA and nothing else: no PIN command, no authentication, no signature, no write.
 * A device that refuses a command is recorded as it answered and is not asked again in another way.
 * What a device returns is printed through [mask]: the layout stays, text and long values do not.
 */
object DeviceProbe {
    const val VERSION = 1

    /** The whole probe sends at most this many commands. */
    const val COMMAND_LIMIT = 120

    /**
     * Applications asked for by name. A five-byte name is a registered owner's prefix: a device that selects
     * by prefix answers with the full name of its first application under that owner.
     */
    val applications: List<Pair<String, String>> = listOf(
        "pkcs15" to "A000000063504B43532D3135",
        "piv" to "A000000308000010000100",
        "openpgp" to "D27600012401",
        "gids" to "A000000397425446590201",
        "idprime" to "A000000018800000000662",
        "isd" to "A000000151000000",
        "iasecc" to "A000000077030C60000000FE00000500",
        "owner-gemalto" to "A000000018",
        "owner-microsoft" to "A000000397",
        "owner-pkcs15" to "A000000063",
        "owner-globalplatform" to "A000000151",
    )

    /**
     * GET DATA objects that describe a device: the ePass2003 token information, the chip's production data,
     * the card data of GlobalPlatform, an applet version.
     */
    val dataObjects: List<String> = listOf("00CA018600", "80CA018600", "00CA9F7F00", "80CA9F7F00", "00CA006600", "00CADF3000")

    /** True for the commands the probe may send. Everything else never reaches a device. */
    fun allows(apdu: ByteArray): Boolean {
        if (apdu.size < 5 || apdu.size > 22) return false
        val cla = apdu.u8(0)
        val ins = apdu.u8(1)
        if (cla == 0x00 && ins == 0xA4) {
            // SELECT by file identifier or by name, with or without the answer.
            if (apdu.u8(2) != 0x00 && apdu.u8(2) != 0x04) return false
            if (apdu.u8(3) != 0x00 && apdu.u8(3) != 0x0C) return false
            val length = apdu.u8(4)
            val validLength = if (apdu.u8(2) == 0) length == 2 else length in 1..16
            if (!validLength) return false
            return (apdu.size == 5 + length || apdu.size == 6 + length)
        }
        if ((cla == 0x00 && (ins == 0xB0 || ins == 0xC0 || ins == 0xCA)) || (cla == 0x80 && ins == 0xCA)) return apdu.size == 5
        return false
    }

    /** Runs the probe and returns the report: plain text, one fact per line. */
    fun run(transport: ApduTransport): String {
        val session = Session(transport)
        val atr = transport.answerToReset()?.takeIf { it.isNotEmpty() }
        val token = atr?.let { bytes -> TokenRecognizer.patterns.firstOrNull { it.second.matches(bytes) } }
        session.lines += "eSemnBun device probe $VERSION"
        session.lines += "atr " + (atr?.let(TokenRecognizer::diagnosticAtr)?.toHex() ?: "-")
        session.lines += "family " + (token?.first?.id ?: "-")
        val atrOnly = token?.first == TokenFamily.CRYPTOMATE64
        if (!atrOnly) {
            session.dataObjects()
            session.fileSystem()
            session.applications()
        }
        val match = when {
            atr == null -> "unavailable"
            token == null -> "unknown"
            token.second.mask.all { it == 0xFF.toByte() } -> "exact"
            else -> "masked"
        }
        session.lines += "# summary"
        session.lines += "atr-match $match"
        session.lines += "token-signing " + when {
            EPass2003Card.matches(atr) || IDPrimeCard.matches(atr) -> "experimental"
            token != null -> "unsupported"
            else -> "not-tested"
        }
        session.lines += "applications " + session.applicationStatuses.joinToString(",").ifEmpty { "-" }
        session.lines += "result ${session.result}"
        session.lines += "# end"
        session.lines += "commands ${session.sent}"
        session.lines += "power-cycle " + (if (!atrOnly && transport.powerCycle()) "yes" else "no")
        DiagnosticLog.shared.record("device.probe",
            "family" to DiagnosticValue.code(token?.first?.id ?: "unknown"),
            "result" to DiagnosticValue.code(session.result), "commands" to DiagnosticValue.int(session.sent))
        return session.lines.joinToString("\n") + "\n"
    }

    private class Answer(val data: ByteArray, val status: Int)

    private class Session(private val transport: ApduTransport) {
        val lines = mutableListOf<String>()
        val applicationStatuses = mutableListOf<String>()
        var sent = 0
        private var stopReason: String? = null
        private val stopped get() = stopReason != null
        private var incomplete = false
        val result get() = stopReason ?: if (incomplete) "incomplete" else "complete"

        /** One command and its answer. null when the probe has stopped. */
        private fun exchange(apdu: ByteArray): Answer? {
            if (stopped) return null
            if (!allows(apdu)) return stop("refused")
            if (sent >= COMMAND_LIMIT) return stop("limit")
            sent++
            lines += "> " + apdu.toHex()
            val answer = try { transport.transmit(apdu) } catch (_: Exception) { null }
            if (answer == null || answer.size < 2) return stop("no-answer")
            val status = (answer.u8(answer.size - 2) shl 8) or answer.u8(answer.size - 1)
            val data = answer.copyOf(answer.size - 2)
            lines += "< " + DiagnosticLog.statusHex(status) + " [${data.size}]"
            return Answer(data, status)
        }

        private fun stop(reason: String): Answer? {
            lines += "! " + reason.replace('-', ' ')
            stopReason = reason
            return null
        }

        /** A command with what ISO 7816-4 asks next: the corrected length (6Cxx), the rest (61xx). */
        private fun command(apdu: ByteArray): Answer? {
            var answer = exchange(apdu) ?: return null
            if (answer.status shr 8 == 0x6C && apdu.size == 5) {
                answer = exchange(apdu.copyOf(4) + bytesOf(answer.status and 0xFF)) ?: return null
            }
            var rounds = 0
            while (answer.status shr 8 == 0x61 && rounds < 8) {
                val more = exchange(bytesOf(0x00, 0xC0, 0x00, 0x00, answer.status and 0xFF)) ?: return null
                answer = Answer(answer.data + more.data, more.status)
                rounds++
            }
            if (answer.status shr 8 == 0x61) incomplete = true
            return answer
        }

        private fun selected(status: Int) = status == 0x9000 || status shr 8 == 0x62

        fun dataObjects() {
            lines += "# data objects"
            for (item in dataObjects) {
                val answer = command(item.decodeHex()) ?: return
                if (answer.data.isEmpty()) continue
                // Token information and production data can contain serials, even in untagged replies.
                lines += if (item.endsWith("9F7F00") || item.endsWith("018600")) "= raw[${answer.data.size}]*"
                    else "= " + mask(answer.data, Mode.CONTROL)
            }
        }

        /**
         * SELECT by file identifier: first with the file's description, then without it for a device that
         * refuses the first form. A file that is not there (6A82) is not asked for twice.
         */
        private fun select(file: ByteArray): Boolean {
            val answer = command(bytesOf(0x00, 0xA4, 0x00, 0x00, 0x02) + file + bytesOf(0x00)) ?: return false
            if (answer.data.isNotEmpty()) lines += "= " + mask(answer.data, Mode.CONTROL)
            if (selected(answer.status)) return true
            if (answer.status == 0x6A82) return false
            val plain = command(bytesOf(0x00, 0xA4, 0x00, 0x0C, 0x02) + file) ?: return false
            return selected(plain.status)
        }

        /** The selected file's content, at most 1024 bytes, printed once through the mask. */
        private fun read(): ByteArray {
            var content = ByteArray(0)
            while (content.size < 1024) {
                val answer = command(bytesOf(0x00, 0xB0, content.size shr 8, content.size and 0xFF, 0x80)) ?: break
                if (answer.status != 0x9000 && answer.status shr 8 != 0x62) break
                content += answer.data
                if (answer.data.size < 0x80) break
            }
            if (content.isNotEmpty()) lines += "= " + mask(content, Mode.CONTENT)
            return content
        }

        /**
         * The master file, the application list, and the PKCS#15 directory with every directory file its
         * object directory names. Certificates, keys and data objects themselves are not read.
         */
        fun fileSystem() {
            lines += "# files"
            val master = bytesOf(0x3F, 0x00)
            val directory = bytesOf(0x50, 0x15)
            if (!select(master)) return
            if (select(bytesOf(0x2F, 0x00))) read()
            if (stopped || !select(master) || !select(directory)) return
            var paths: List<ByteArray> = emptyList()
            if (select(bytesOf(0x50, 0x31))) paths = paths(read())
            if (!stopped && select(master) && select(directory) && select(bytesOf(0x50, 0x32))) read()
            val seen = mutableSetOf((master + directory + bytesOf(0x50, 0x31)).toHex(), (master + directory + bytesOf(0x50, 0x32)).toHex())
            for (path in paths.take(12)) {
                if (stopped) break
                val startsAtMaster = path.size >= 2 && path.u8(0) == 0x3F && path.u8(1) == 0x00
                val absolute = if (startsAtMaster) path else master + directory + path
                if (absolute.size < 4 || absolute.size > 10 || !seen.add(absolute.toHex())) continue
                var reached = true
                var index = 0
                while (index < absolute.size && reached) {
                    reached = select(absolute.copyOfRange(index, index + 2))
                    index += 2
                }
                if (reached) read()
            }
        }

        fun applications() {
            lines += "# applications"
            for ((id, aid) in applications) {
                val name = aid.decodeHex()
                val answer = command(bytesOf(0x00, 0xA4, 0x04, 0x00, name.size) + name + bytesOf(0x00)) ?: return
                applicationStatuses += "$id:${DiagnosticLog.statusHex(answer.status)}"
                if (answer.data.isNotEmpty()) lines += "= " + mask(answer.data, Mode.CONTROL)
            }
        }
    }

    // ---------------------------------------------------------------- mask

    enum class Mode(val id: String) {
        /** What SELECT and GET DATA return: descriptions of files and of the device. */
        CONTROL("control"),

        /** What a file holds. */
        CONTENT("content");

        companion object {
            fun of(id: String): Mode? = entries.firstOrNull { it.id == id }
        }
    }

    /** [children] is null for a primitive value, or a constructed one that is not made of well-formed objects. */
    private class Node(val tag: ByteArray, val value: ByteArray, val children: List<Node>?)

    private class Parsed(val nodes: List<Node>, val padding: Int)

    /**
     * The layout of [data] with values kept only where they cannot name a person.
     *
     * `tag[length]=HEX` is a kept value, `tag[length]*` a hidden one, `tag[length]{…}` a constructed one,
     * `pad[n]` filler at the end of a file. Text of any kind is always hidden. In a file's content a value is
     * kept only when it is a flag, a small number, an object identifier, a short path or an application name.
     * In a description the values of a file's or the device's own tags stay when they are short; the tags
     * that carry a holder's data (application class) do not. A kept value that spells five letters in a row
     * is hidden all the same. Bytes that are not BER-TLV are counted (`opaque[n]`) for a file and shown up to
     * 64 bytes (`raw[n]=…`) for a description.
     */
    fun mask(data: ByteArray, mode: Mode): String {
        val parsed = parse(data, 0, data.size, 0, true)
        if (parsed == null) {
            if (mode == Mode.CONTENT) return "opaque[${data.size}]"
            val shown = data.copyOf(minOf(64, data.size))
            if (spellsText(shown, 5)) return "raw[${data.size}]*"
            return "raw[${data.size}]=" + shown.toHex() + (if (data.size > 64) "+" else "")
        }
        val parts = parsed.nodes.map { text(it, mode) }.toMutableList()
        if (parsed.padding > 0) parts += "pad[${parsed.padding}]"
        return parts.joinToString(" ")
    }

    private fun text(node: Node, mode: Mode): String {
        val head = node.tag.toHex() + "[${node.value.size}]"
        node.children?.let { children -> return head + "{" + children.joinToString(" ") { text(it, mode) } + "}" }
        return if (keeps(node, mode)) head + "=" + node.value.toHex() else "$head*"
    }

    private fun keeps(node: Node, mode: Mode): Boolean {
        val count = node.value.size
        val first = node.tag.u8(0)
        val single: Int? = if (node.tag.size == 1) first else null
        // An application's name is never text about a person, whatever its bytes spell ("PKCS-15").
        if (single == 0x4F || single == 0x84) return count <= 16
        val kept: Boolean = when (mode) {
            Mode.CONTROL -> when (first and 0xC0) {
                0x00 -> single != null && single in intArrayOf(0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x0A) && count <= 16
                0x40 -> single == 0x51 && count <= 8   // a path; names, dates and numbers of a holder live here
                0x80 -> count <= 16                     // what describes a file or the device
                else -> count <= 8                      // a maker's own short values: versions, flags
            }
            Mode.CONTENT -> when (single) {
                null -> return false
                0x01, 0x02, 0x03, 0x05, 0x0A -> count <= 4
                0x06 -> count <= 32
                0x04, 0x51 -> count <= 8
                else -> single and 0xE0 == 0x80 && count <= 2
            }
        }
        if (single == 0x06) return kept
        return kept && !spellsText(node.value, if (mode == Mode.CONTENT) 3 else 5)
    }

    /**
     * Letters or spaces in a row: a value that may be a word is hidden even where its tag is kept. Three are
     * enough in a file's content, five in a description (versions and names of chips are short codes).
     */
    internal fun spellsText(bytes: ByteArray, letters: Int): Boolean {
        var run = 0
        for (b in bytes) {
            val c = b.toInt() and 0xFF
            run = if (c in 0x41..0x5A || c in 0x61..0x7A || c == 0x20) run + 1 else 0
            if (run >= letters) return true
        }
        return false
    }

    private fun parse(bytes: ByteArray, start: Int, end: Int, depth: Int, padding: Boolean): Parsed? {
        val nodes = mutableListOf<Node>()
        var position = start
        while (position < end) {
            val first = bytes.u8(position)
            if (first == 0x00 || first == 0xFF) {
                if (!padding) return null
                for (index in position until end) if (bytes.u8(index) != first) return null
                return Parsed(nodes, end - position)
            }
            val tagStart = position
            position++
            if (first and 0x1F == 0x1F) {
                do {
                    if (position >= end || position - tagStart >= 3) return null
                    position++
                } while (bytes.u8(position - 1) and 0x80 != 0)
            }
            val tag = bytes.copyOfRange(tagStart, position)
            if (position >= end) return null
            var length = bytes.u8(position)
            position++
            if (length == 0x81) {
                if (position >= end) return null
                length = bytes.u8(position)
                position++
            } else if (length == 0x82) {
                if (position + 1 >= end) return null
                length = (bytes.u8(position) shl 8) or bytes.u8(position + 1)
                position += 2
            } else if (length >= 0x80) {
                return null
            }
            if (length > end - position) return null
            val valueStart = position
            position += length
            var children: List<Node>? = null
            if (first and 0x20 != 0 && depth < 8) children = parse(bytes, valueStart, position, depth + 1, false)?.nodes
            nodes += Node(tag, bytes.copyOfRange(valueStart, position), children)
        }
        return Parsed(nodes, 0)
    }

    /** Paths named by a PKCS#15 object directory: every OCTET STRING of 2, 4, 6 or 8 bytes in it. */
    internal fun paths(content: ByteArray): List<ByteArray> {
        val parsed = parse(content, 0, content.size, 0, true) ?: return emptyList()
        val found = mutableListOf<ByteArray>()
        fun walk(nodes: List<Node>) {
            for (node in nodes) {
                val children = node.children
                if (children != null) {
                    walk(children)
                } else if (node.tag.size == 1 && node.tag.u8(0) == 0x04 && node.value.size in 2..8 && node.value.size % 2 == 0 &&
                    found.none { it.contentEquals(node.value) }) {
                    found += node.value
                }
            }
        }
        walk(parsed.nodes)
        return found
    }
}

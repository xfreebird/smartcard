package md.moldsign.core

import java.io.File
import java.io.FileOutputStream

/**
 * What one field of a diagnostic event may hold (spec/diagnostics.md §1). There is no free text: a name, a
 * path or a document cannot be written by mistake, because nothing here takes a sentence.
 */
sealed class DiagnosticValue {
    class Number(val value: Long) : DiagnosticValue()
    class Flag(val value: Boolean) : DiagnosticValue()

    /** Card bytes that say nothing about a person: an ATR, a status word, an application id. At most 64. */
    class Bytes(val value: ByteArray) : DiagnosticValue()

    /** A word from the program itself: letters, digits and `._:+-`, at most 64. Anything else is `invalid`. */
    class Code(val value: String) : DiagnosticValue()

    companion object {
        fun int(value: Int): DiagnosticValue = Number(value.toLong())
        fun int(value: Long): DiagnosticValue = Number(value)
        fun bool(value: Boolean): DiagnosticValue = Flag(value)
        fun hex(value: ByteArray): DiagnosticValue = Bytes(value)
        fun code(value: String): DiagnosticValue = Code(value)
    }
}

/**
 * The log a person turns on in Settings to send to the developer (spec/diagnostics.md §1). Port of the Swift
 * `DiagnosticLog`; `spec/diagnostics/vectors.json` holds what both must write.
 *
 * Off by default. It records what the app did and how the card or the network answered: the kind of each card
 * command with its status word, sizes, timings, error codes. It never receives a PIN, a key, a certificate, a
 * holder's name, a document, a file name or a web address. Nothing is sent anywhere: the file stays on the
 * device until its owner shares it.
 */
class DiagnosticLog {
    private val lock = Any()
    private var target: File? = null
    private var stream: FileOutputStream? = null
    private var size = 0L

    /** Tests fix the time (milliseconds since 1970). */
    internal var now: () -> Long = System::currentTimeMillis

    val isEnabled: Boolean get() = synchronized(lock) { stream != null }
    val file: File? get() = synchronized(lock) { target }

    /** Starts writing to [file] (continuing what is there) with one `log.start` line. */
    fun start(file: File, app: String, version: String, platform: String, language: String): Boolean = synchronized(lock) {
        closeLocked()
        val opened = try {
            file.parentFile?.mkdirs()
            FileOutputStream(file, true)
        } catch (_: Exception) {
            return false
        }
        size = file.length()
        stream = opened
        target = file
        writeLocked("log.start", listOf(
            "schema" to DiagnosticValue.int(SCHEMA), "app" to DiagnosticValue.code(app),
            "version" to DiagnosticValue.code(version), "platform" to DiagnosticValue.code(platform),
            "language" to DiagnosticValue.code(language)))
        true
    }

    fun stop() = synchronized(lock) { closeLocked() }

    /** Stops and removes the file. */
    fun delete(file: File) = synchronized(lock) {
        if (target == file) closeLocked()
        file.delete()
        Unit
    }

    fun record(event: String, vararg fields: Pair<String, DiagnosticValue>) = synchronized(lock) {
        if (stream != null) writeLocked(event, fields.asList())
    }

    /** An error as its code, never as its description (descriptions carry paths and names). */
    fun record(event: String, error: Throwable) = record(event, "error" to DiagnosticValue.code(codeFor(error)))

    private fun writeLocked(event: String, fields: List<Pair<String, DiagnosticValue>>) {
        val out = stream ?: return
        val data = ("{\"t\":\"" + stamp(now()) + "\"," + line(event, fields) + "}\n").toByteArray(Charsets.UTF_8)
        try {
            out.write(data)
            out.flush()
        } catch (_: Exception) {
            closeLocked()
            return
        }
        size += data.size
        if (size > SIZE_LIMIT) trimLocked()
    }

    /** Keeps the newest half, from the start of a line. */
    private fun trimLocked() {
        val file = target ?: return
        try {
            val all = file.readBytes()
            var tail = all.copyOfRange(maxOf(0, all.size - SIZE_LIMIT / 2), all.size)
            val newline = tail.indexOf(0x0A.toByte())
            if (newline >= 0) tail = tail.copyOfRange(newline + 1, tail.size)
            val head = "{\"t\":\"${stamp(now())}\",\"e\":\"log.trimmed\"}\n".toByteArray(Charsets.UTF_8)
            stream?.close()
            stream = null
            val temporary = File(file.parentFile, file.name + ".tmp")
            temporary.writeBytes(head + tail)
            if (!temporary.renameTo(file)) {
                file.delete()
                check(temporary.renameTo(file))
            }
            stream = FileOutputStream(file, true)
            size = file.length()
        } catch (_: Exception) {
            closeLocked()
        }
    }

    private fun closeLocked() {
        try { stream?.close() } catch (_: Exception) {}
        stream = null
        target = null
        size = 0
    }

    companion object {
        val shared = DiagnosticLog()
        const val SCHEMA = 1

        /** The file never grows past this: the oldest half goes first. */
        const val SIZE_LIMIT = 1 shl 20

        private fun isWord(c: Int) = c in 0x30..0x39 || c in 0x41..0x5A || c in 0x61..0x7A

        /** A word that is safe to write, or `invalid`. */
        fun clean(code: String): String {
            val bytes = code.toByteArray(Charsets.UTF_8)
            val allowed = bytes.all { b ->
                val c = b.toInt() and 0xFF
                isWord(c) || c == 0x2E || c == 0x5F || c == 0x3A || c == 0x2B || c == 0x2D
            }
            return if (allowed && bytes.isNotEmpty() && bytes.size <= 64) code else "invalid"
        }

        /**
         * A reader's product name as a code: every other character becomes `-`. Product names come from the
         * reader's driver, not from the person.
         */
        fun readerCode(name: String): String {
            val out = StringBuilder()
            var index = 0
            var taken = 0
            while (index < name.length && taken < 48) {
                val point = name.codePointAt(index)
                index += Character.charCount(point)
                taken++
                out.append(if (isWord(point) || point == 0x2E || point == 0x5F) point.toChar() else '-')
            }
            // Some PC/SC names include a serial number alongside the reader model.
            return if (out.isEmpty()) "unknown" else readerSerial.replace(out, "redacted")
        }

        private val readerSerial = Regex("(?i)(?:serial|s-n|sn)[-_.]+[a-z0-9_.-]+|[a-f0-9]{8,}")

        /** The code of an error: its kind and, for a card, the status word. */
        fun codeFor(error: Throwable): String = when (error) {
            is UnsupportedTokenException -> "card.unsupported-token"
            is CardError.NoReader -> "card.no-reader"
            is CardError.NoCard -> "card.no-card"
            is CardError.CardNotResponding -> "card.not-responding"
            is CardError.WrongPin -> "card.wrong-pin.${error.remaining ?: "unknown"}"
            is CardError.PinBlocked -> "card.pin-blocked"
            is CardError.CardStateStuck -> "card.sw.6985"
            is CardError.CardChanged -> "card.changed"
            is CardError.SmOutOfSync -> if (error.statusWord != null) "card.sw." + statusHex(error.statusWord) else "card.mac"
            is CardError.UnexpectedStatus -> "card.sw." + statusHex(error.sw)
            is CardError.Protocol -> "card.protocol"
            is CardError.Network -> "net.transport"
            is CardError.Cancelled -> "cancelled"
            is CardError.Format -> when (error.message) {
                PdfSigningFailure.ENCRYPTED -> "pdf.encrypted"
                PdfSigningFailure.DAMAGED -> "pdf.damaged"
                PdfSigningFailure.EMBLEM -> "pdf.emblem"
                else -> "sign.failed"
            }
            else -> clean("other." + error.javaClass.simpleName.filter { isWord(it.code) }.take(40))
        }

        internal fun statusHex(status: Int): String = "%04X".format(java.util.Locale.ROOT, status and 0xFFFF)

        /** One line of the file, without the time (the form the cross-platform vectors compare). */
        internal fun line(event: String, fields: List<Pair<String, DiagnosticValue>>): String {
            val out = StringBuilder("\"e\":\"").append(clean(event)).append('"')
            for ((key, value) in fields) {
                out.append(",\"").append(clean(key)).append("\":")
                when (value) {
                    is DiagnosticValue.Number -> out.append(value.value)
                    is DiagnosticValue.Flag -> out.append(if (value.value) "true" else "false")
                    is DiagnosticValue.Bytes -> {
                        val bytes = if (key == "atr") TokenRecognizer.diagnosticAtr(value.value) else value.value
                        out.append('"').append(bytes.copyOf(minOf(64, bytes.size)).toHex()).append('"')
                    }
                    is DiagnosticValue.Code -> out.append('"').append(clean(value.value)).append('"')
                }
            }
            return out.toString()
        }

        /** UTC, to the millisecond: `2026-12-22T19:58:48.337Z`. */
        internal fun stamp(milliseconds: Long): String {
            val millis = Math.floorMod(milliseconds, 1000L)
            var seconds = Math.floorDiv(milliseconds, 1000L)
            val second = Math.floorMod(seconds, 60L); seconds = Math.floorDiv(seconds, 60L)
            val minute = Math.floorMod(seconds, 60L); seconds = Math.floorDiv(seconds, 60L)
            val hour = Math.floorMod(seconds, 24L)
            // Days since 1970-01-01 to a civil date (proleptic Gregorian).
            val days = Math.floorDiv(seconds, 24L) + 719_468
            val era = Math.floorDiv(days, 146_097L)
            val dayOfEra = days - era * 146_097
            val yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
            val dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
            val shifted = (5 * dayOfYear + 2) / 153
            val day = dayOfYear - (153 * shifted + 2) / 5 + 1
            val month = if (shifted < 10) shifted + 3 else shifted - 9
            val year = yearOfEra + era * 400 + (if (month <= 2) 1 else 0)
            return "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ".format(java.util.Locale.ROOT, year, month, day, hour, minute, second, millis)
        }
    }
}

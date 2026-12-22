package md.moldsign.core

import java.nio.charset.StandardCharsets.ISO_8859_1
import java.nio.charset.StandardCharsets.UTF_8

/**
 * One PDF object as written in the file (ISO 32000-1 §7.3), ported from Swift `PDFValue`. Numbers, strings and
 * names keep their source bytes, so a dictionary that is written again says exactly what it said before; only the
 * entries the signer changes are new.
 *
 * Text here is Latin-1: one character per byte of the file. Integers are 64-bit, as in the Swift core.
 */
internal sealed class PdfValue {
    object Null : PdfValue()
    class Bool(val value: Boolean) : PdfValue()

    /** The number's source text ("12", "-0.5", "612.00"). */
    class Num(val text: String) : PdfValue()

    /** The string's source bytes with its delimiters: `(…)` or `<…>`. */
    class Str(val raw: ByteArray) : PdfValue()

    /** The name's source text with the leading slash and any `#xx` escapes. */
    class Name(val raw: String) : PdfValue()
    class Arr(val items: List<PdfValue>) : PdfValue()
    class Dict(val dict: PdfDict) : PdfValue()
    class Ref(val number: Long, val generation: Long) : PdfValue()

    val intValue: Long? get() = (this as? Num)?.let { asciiLong(it.text) }

    val doubleValue: Double? get() = (this as? Num)?.let { it.text.toDoubleOrNull() ?: asciiLong(it.text)?.toDouble() }

    /** The name without escapes, with its slash ("/Type"). */
    val nameValue: String? get() = (this as? Name)?.let { PdfDict.decodedName(it.raw) }

    val dictValue: PdfDict? get() = (this as? Dict)?.dict

    val arrayValue: List<PdfValue>? get() = (this as? Arr)?.items

    /** The characters of a string object: literal or hexadecimal, PDFDocEncoding (read as Latin-1) or UTF-16BE. */
    val textValue: String?
        get() {
            val bytes = (this as? Str)?.let { stringBytes(it.raw) } ?: return null
            if (bytes.size >= 2 && bytes.u8(0) == 0xFE && bytes.u8(1) == 0xFF) {
                val units = StringBuilder()
                var index = 2
                while (index + 1 < bytes.size) {
                    units.append(((bytes.u8(index) shl 8) or bytes.u8(index + 1)).toChar())
                    index += 2
                }
                return units.toString()
            }
            return String(bytes, ISO_8859_1)
        }

    /** The object in PDF syntax, with only the white space the syntax needs. */
    fun write(out: StringBuilder) {
        fun token(text: String) {
            // Two regular tokens need white space between them; a delimiter separates by itself.
            if (out.isNotEmpty() && text.isNotEmpty()) {
                val last = out[out.length - 1].code
                if (!PdfParser.isSpace(last) && !PdfParser.isDelimiter(last) && !PdfParser.isDelimiter(text[0].code)) out.append(' ')
            }
            out.append(text)
        }
        when (this) {
            Null -> token("null")
            is Bool -> token(if (value) "true" else "false")
            is Num -> token(text)
            is Str -> for (byte in raw) out.append((byte.toInt() and 0xFF).toChar())
            is Name -> out.append(raw)
            is Ref -> token("$number $generation R")
            is Arr -> {
                out.append('[')
                for (item in items) item.write(out)
                out.append(']')
            }
            is Dict -> {
                out.append("<<")
                for ((key, value) in dict.entries) {
                    out.append(key)
                    value.write(out)
                }
                out.append(">>")
            }
        }
    }

    /** Latin-1 text: one character per byte to write. */
    val serialized: String get() = StringBuilder().also(::write).toString()

    companion object {
        /** A decimal integer in ASCII digits with an optional sign that fits 64 bits, or null. */
        fun asciiLong(text: String): Long? {
            val digits = if (text.startsWith("+") || text.startsWith("-")) text.substring(1) else text
            if (digits.isEmpty() || !digits.all { it in '0'..'9' }) return null
            return text.toLongOrNull()
        }

        private fun stringBytes(raw: ByteArray): ByteArray? {
            if (raw.size < 2) return null
            val out = java.io.ByteArrayOutputStream(raw.size)
            if (raw.u8(0) == '<'.code) {
                val digits = ArrayList<Int>()
                for (index in 1 until raw.size - 1) {
                    val byte = raw.u8(index)
                    if (PdfParser.isSpace(byte)) continue
                    digits += PdfParser.hexValue(byte) ?: return null
                }
                if (digits.size % 2 == 1) digits += 0
                for (index in digits.indices step 2) out.write((digits[index] shl 4) or digits[index + 1])
                return out.toByteArray()
            }
            var index = 1
            val end = raw.size - 1
            while (index < end) {
                val byte = raw.u8(index)
                index++
                if (byte != '\\'.code || index >= end) {
                    // A bare end of line inside a literal string is one line feed.
                    if (byte == 0x0D) {
                        if (index < end && raw.u8(index) == 0x0A) index++
                        out.write(0x0A)
                    } else {
                        out.write(byte)
                    }
                    continue
                }
                val escaped = raw.u8(index)
                index++
                when (escaped) {
                    'n'.code -> out.write(0x0A)
                    'r'.code -> out.write(0x0D)
                    't'.code -> out.write(0x09)
                    'b'.code -> out.write(0x08)
                    'f'.code -> out.write(0x0C)
                    0x0D -> if (index < end && raw.u8(index) == 0x0A) index++ // line continuation
                    0x0A -> Unit
                    in '0'.code..'7'.code -> {
                        var value = escaped - '0'.code
                        var digits = 1
                        while (digits < 3 && index < end && raw.u8(index) in '0'.code..'7'.code) {
                            value = (value shl 3) or (raw.u8(index) - '0'.code)
                            index++
                            digits++
                        }
                        out.write(value and 0xFF)
                    }
                    else -> out.write(escaped)
                }
            }
            return out.toByteArray()
        }

        /** A string for text the signer writes itself: a literal for ASCII, UTF-16BE in hex for anything else. */
        fun text(value: String): PdfValue {
            val raw = StringBuilder()
            if (value.any { it.code >= 0x80 }) {
                raw.append("<FEFF")
                for (unit in value) raw.append("%04X".format(java.util.Locale.ROOT, unit.code))
                raw.append('>')
            } else {
                raw.append('(')
                for (char in value) {
                    when (char) {
                        '(', ')', '\\' -> raw.append('\\').append(char)
                        '\r' -> raw.append("\\r")
                        '\n' -> raw.append("\\n")
                        else -> raw.append(char)
                    }
                }
                raw.append(')')
            }
            return Str(raw.toString().toByteArray(ISO_8859_1))
        }
    }
}

/**
 * A dictionary with its entries in source order. Keys are compared without `#xx` escapes; the last of two equal
 * keys counts, as it does for the readers that accept such a file. Never changed in place: [with] gives a copy, so
 * a dictionary read from the document stays what the file says.
 */
internal class PdfDict(val entries: List<Pair<String, PdfValue>> = emptyList()) {
    operator fun get(key: String): PdfValue? = entries.lastOrNull { decodedName(it.first) == key }?.second

    /** A copy with [key] set to [value], or without [key] when [value] is null. */
    fun with(key: String, value: PdfValue?): PdfDict {
        if (value == null) return PdfDict(entries.filter { decodedName(it.first) != key })
        val first = entries.indexOfFirst { decodedName(it.first) == key }
        if (first < 0) return PdfDict(entries + (key to value))
        // The first of several equal keys keeps its place and its spelling; the others go.
        val kept = ArrayList<Pair<String, PdfValue>>(entries.size)
        entries.forEachIndexed { index, entry ->
            if (index == first) kept += entry.first to value
            else if (decodedName(entry.first) != key) kept += entry
        }
        return PdfDict(kept)
    }

    val serialized: String get() = PdfValue.Dict(this).serialized

    companion object {
        fun decodedName(raw: String): String {
            if (!raw.contains('#')) return raw
            val bytes = raw.toByteArray(UTF_8)
            val out = java.io.ByteArrayOutputStream(bytes.size)
            var index = 0
            while (index < bytes.size) {
                val high = if (bytes.u8(index) == '#'.code && index + 2 < bytes.size) PdfParser.hexValue(bytes.u8(index + 1)) else null
                val low = if (high != null) PdfParser.hexValue(bytes.u8(index + 2)) else null
                if (high != null && low != null) {
                    out.write((high shl 4) or low)
                    index += 3
                } else {
                    out.write(bytes.u8(index))
                    index++
                }
            }
            return String(out.toByteArray(), UTF_8)
        }
    }
}

/** A place where the bytes are not PDF syntax. Cheap to throw: the reader tries and falls back often. */
internal class PdfSyntaxError(val offset: Int) : Exception("PDF syntax error at $offset", null, false, false)

/** `N G obj` and the object after it; [stream] is the offset of the first byte of stream data, if any. */
internal class PdfIndirectObject(val number: Long, val generation: Long, val value: PdfValue, val stream: Int?)

/** Reads PDF objects from bytes. [position] moves past what was read. Ported from Swift `PDFParser`. */
internal class PdfParser(val bytes: ByteArray, var position: Int = 0) {
    companion object {
        /** Bytes as text, one character per byte. */
        fun latin1(bytes: ByteArray, from: Int = 0, to: Int = bytes.size): String = String(bytes, from, to - from, ISO_8859_1)

        fun isSpace(byte: Int): Boolean = byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 || byte == 0x0C || byte == 0x00

        fun isDelimiter(byte: Int): Boolean = when (byte) {
            '('.code, ')'.code, '<'.code, '>'.code, '['.code, ']'.code, '{'.code, '}'.code, '/'.code, '%'.code -> true
            else -> false
        }

        fun hexValue(byte: Int): Int? = when (byte) {
            in '0'.code..'9'.code -> byte - '0'.code
            in 'a'.code..'f'.code -> byte - 'a'.code + 10
            in 'A'.code..'F'.code -> byte - 'A'.code + 10
            else -> null
        }

        private fun isNumber(token: String): Boolean {
            var digits = 0
            token.forEachIndexed { index, char ->
                when (char) {
                    in '0'..'9' -> digits++
                    '+', '-' -> if (index != 0) return false
                    '.' -> Unit
                    else -> return false
                }
            }
            return digits > 0
        }
    }

    private fun failure() = PdfSyntaxError(position)

    private fun at(index: Int): Int = bytes[index].toInt() and 0xFF

    /** White space and comments. */
    fun skipSpace() {
        while (position < bytes.size) {
            val byte = at(position)
            if (isSpace(byte)) {
                position++
            } else if (byte == '%'.code) {
                while (position < bytes.size && at(position) != 0x0A && at(position) != 0x0D) position++
            } else {
                return
            }
        }
    }

    /** The characters up to the next white space or delimiter. */
    fun regularToken(): String {
        val start = position
        while (position < bytes.size && !isSpace(at(position)) && !isDelimiter(at(position))) position++
        return latin1(bytes, start, position)
    }

    /** True, and past it, when the next token is exactly [keyword]. */
    fun take(keyword: String): Boolean {
        val save = position
        skipSpace()
        if (position + keyword.length > bytes.size || !keyword.indices.all { at(position + it) == keyword[it].code }) {
            position = save
            return false
        }
        val after = position + keyword.length
        if (after < bytes.size && !isSpace(at(after)) && !isDelimiter(at(after))) {
            position = save
            return false
        }
        position = after
        return true
    }

    /** The next token as an unsigned integer, or null with [position] left after the white space before it. */
    fun unsignedIntegerOrNull(): Long? {
        skipSpace()
        val save = position
        val token = regularToken()
        val value = if (token.isNotEmpty() && token.all { it in '0'..'9' }) token.toLongOrNull() else null
        if (value == null) position = save
        return value
    }

    fun unsignedInteger(): Long = unsignedIntegerOrNull() ?: throw failure()

    fun value(depth: Int = 0): PdfValue {
        if (depth >= 200) throw failure()
        skipSpace()
        if (position >= bytes.size) throw failure()
        when (at(position)) {
            '<'.code -> {
                if (position + 1 < bytes.size && at(position + 1) == '<'.code) {
                    position += 2
                    val entries = ArrayList<Pair<String, PdfValue>>()
                    while (true) {
                        skipSpace()
                        if (position >= bytes.size) throw failure()
                        if (at(position) == '>'.code) {
                            if (position + 1 >= bytes.size || at(position + 1) != '>'.code) throw failure()
                            position += 2
                            return PdfValue.Dict(PdfDict(entries))
                        }
                        if (at(position) != '/'.code) throw failure()
                        position++
                        val key = "/" + regularToken()
                        entries += key to value(depth + 1)
                    }
                }
                val start = position
                position++
                while (position < bytes.size && at(position) != '>'.code) {
                    if (hexValue(at(position)) == null && !isSpace(at(position))) throw failure()
                    position++
                }
                if (position >= bytes.size) throw failure()
                position++
                return PdfValue.Str(bytes.copyOfRange(start, position))
            }
            '('.code -> {
                val start = position
                var open = 0
                while (position < bytes.size) {
                    val byte = at(position)
                    position++
                    if (byte == '\\'.code) {
                        position++
                    } else if (byte == '('.code) {
                        open++
                    } else if (byte == ')'.code) {
                        open--
                        if (open == 0) return PdfValue.Str(bytes.copyOfRange(start, minOf(position, bytes.size)))
                    }
                }
                throw failure()
            }
            '/'.code -> {
                position++
                return PdfValue.Name("/" + regularToken())
            }
            '['.code -> {
                position++
                val items = ArrayList<PdfValue>()
                while (true) {
                    skipSpace()
                    if (position >= bytes.size) throw failure()
                    if (at(position) == ']'.code) {
                        position++
                        return PdfValue.Arr(items)
                    }
                    items += value(depth + 1)
                }
            }
            else -> {
                val token = regularToken()
                when (token) {
                    "" -> throw failure()
                    "true" -> return PdfValue.Bool(true)
                    "false" -> return PdfValue.Bool(false)
                    "null" -> return PdfValue.Null
                }
                if (!isNumber(token)) throw failure()
                // "12 0 R" is a reference; "12 0" followed by anything else is two numbers.
                val number = PdfValue.asciiLong(token)
                if (number != null && number >= 0 && !token.startsWith("+")) {
                    val save = position
                    val generation = unsignedIntegerOrNull()
                    if (generation != null && take("R")) return PdfValue.Ref(number, generation)
                    position = save
                }
                return PdfValue.Num(token)
            }
        }
    }

    fun valueOrNull(): PdfValue? = try {
        value()
    } catch (error: PdfSyntaxError) {
        null
    }

    /** The caller finds the end of stream data from /Length. */
    fun indirectObject(): PdfIndirectObject {
        val number = unsignedInteger()
        val generation = unsignedInteger()
        if (!take("obj")) throw failure()
        val value = value()
        val save = position
        if (!take("stream")) {
            position = save
            return PdfIndirectObject(number, generation, value, null)
        }
        // The keyword is followed by CR LF or LF; the data starts right after it.
        if (position < bytes.size && at(position) == 0x0D) position++
        if (position < bytes.size && at(position) == 0x0A) position++
        return PdfIndirectObject(number, generation, value, position)
    }

    fun indirectObjectOrNull(): PdfIndirectObject? = try {
        indirectObject()
    } catch (error: PdfSyntaxError) {
        null
    }
}

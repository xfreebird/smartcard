package md.moldsign.core

import java.nio.charset.StandardCharsets.ISO_8859_1
import java.util.zip.DataFormatException
import java.util.zip.Inflater

/**
 * Why a PDF cannot be signed, as the message of the [CardError.Format] the signer throws. Apps compare with these
 * to show their own wording. The texts equal Swift's `PDFSigningFailure`.
 */
object PdfSigningFailure {
    /**
     * The file has an /Encrypt entry: a password, or restrictions on printing and editing. The vendor suite refuses
     * these too. A signature written without encrypting its own objects would break the file.
     */
    const val ENCRYPTED = "The PDF is protected with a password or restrictions and cannot be signed"
    const val DAMAGED = "The PDF is damaged or has a structure that is not supported"

    /** The picture chosen for the stamp is not an SVG file the stamp can draw (see [SvgEmblem]). */
    const val EMBLEM = "The stamp picture is not a supported SVG file"
}

/**
 * Where the objects of a PDF are (ISO 32000-1 §7.5), ported from Swift `PDFStructure`: classic cross-reference
 * tables, cross-reference streams, object streams, hybrid files, incremental updates and linearized files, whose
 * last trailer in the file is not the one that names the catalog. Objects are read on request.
 *
 * A file whose cross-reference data cannot be followed is read once from start to end instead, as viewers do, and
 * counts as [rebuilt].
 */
internal class PdfStructure(data: ByteArray) {
    sealed class Location {
        class Free(val next: Long) : Location()
        class Offset(val offset: Long, val generation: Long) : Location()
        class Compressed(val stream: Long, val index: Long) : Location()
    }

    /**
     * Bytes before `%PDF-`. Readers count every offset from the header, so [bytes] starts there and the offsets of
     * an update are written the same way. Zero in an ordinary file.
     */
    val origin: Int
    val bytes: ByteArray
    private val located = HashMap<Long, Location>()
    val locations: Map<Long, Location> get() = located

    /** The newest value of each trailer entry along the chain of cross-reference sections. */
    var trailer = PdfDict()
        private set

    /** The number after the file's last `startxref`: what `/Prev` of an update names. */
    val lastXRefOffset: Long?

    /** The newest cross-reference section is a stream, so an update is written as one too. */
    var usesXRefStream = false
        private set
    var rebuilt = false
        private set
    var nextObjectNumber = 1L
        private set

    private class ObjectStream(val data: ByteArray, val index: List<Pair<Long, Long>>)

    private val objectStreams = HashMap<Long, ObjectStream>()

    /**
     * How many objects a file of this size is believed to list, and how many bytes its object streams may unpack
     * to in all. A few kilobytes of compressed zeros can otherwise claim millions of table entries or gigabytes of
     * objects. Past either limit the table is not believed (the file is then read by scanning it) or the file is
     * refused as damaged. The limits are far above what a writer produces; the Swift and C# readers have the same.
     */
    val entryLimit: Int get() = minOf(8_388_608L, 65_536L + bytes.size).toInt()
    val unpackedLimit: Long get() = 8L * 1_048_576 + 64L * bytes.size
    private var unpacked = 0L
    private val cache = HashMap<Long, PdfValue>()

    init {
        val header = find("%PDF-", data, 0, minOf(data.size, 1024)) ?: throw damaged()
        origin = header
        bytes = if (header == 0) data else data.copyOfRange(header, data.size)
        lastXRefOffset = findLast("startxref", bytes)?.let { PdfParser(bytes, it + 9).unsignedIntegerOrNull() }
        try {
            loadChain(lastXRefOffset ?: throw damaged())
            // An encrypted file is refused by the signer; its objects cannot be read here.
            if (!isEncrypted) catalog()
        } catch (error: CardError) {
            rebuild()
            if (!isEncrypted) catalog()
        }
    }

    val isEncrypted: Boolean get() = trailer["/Encrypt"] != null

    fun root(): PdfValue.Ref = trailer["/Root"] as? PdfValue.Ref ?: throw damaged()

    fun catalog(): PdfDict = obj(root().number).dictValue?.takeIf { it["/Pages"] != null } ?: throw damaged()

    fun generation(number: Long): Long = (located[number] as? Location.Offset)?.generation ?: 0

    // ---------------------------------------------------------------- objects

    /** The object, or null when the file does not define it (§7.3.10). */
    fun obj(number: Long, depth: Int = 0): PdfValue {
        cache[number]?.let { return it }
        if (depth >= 32) throw damaged()
        var value: PdfValue = PdfValue.Null
        when (val location = located[number]) {
            null, is Location.Free -> Unit
            is Location.Offset -> {
                if (location.offset < 0 || location.offset >= bytes.size) throw damaged()
                val found = PdfParser(bytes, location.offset.toInt()).indirectObjectOrNull()
                if (found == null || found.number != number) throw damaged()
                value = found.value
            }
            is Location.Compressed -> {
                val container = objectStream(location.stream, depth + 1)
                val direct = if (location.index >= 0 && location.index < container.index.size) container.index[location.index.toInt()] else null
                val slot = direct?.takeIf { it.first == number } ?: container.index.firstOrNull { it.first == number }
                if (slot == null || slot.second < 0 || slot.second >= container.data.size) throw damaged()
                value = PdfParser(container.data, slot.second.toInt()).valueOrNull() ?: throw damaged()
            }
        }
        cache[number] = value
        return value
    }

    /** [obj] for a file that may be broken there: null instead of a failure. */
    fun objOrNull(number: Long): PdfValue? = try {
        obj(number)
    } catch (error: CardError) {
        null
    }

    /** Follows references until an object that is not one. */
    fun resolve(value: PdfValue?, depth: Int = 0): PdfValue? {
        if (value !is PdfValue.Ref) return value
        if (depth >= 16) throw damaged()
        return resolve(obj(value.number, depth + 1), depth + 1)
    }

    /** [resolve] for a file that may be broken there: null instead of a failure. */
    fun resolveOrNull(value: PdfValue?): PdfValue? = try {
        resolve(value)
    } catch (error: CardError) {
        null
    }

    private fun objectStream(number: Long, depth: Int): ObjectStream {
        objectStreams[number]?.let { return it }
        val location = located[number] as? Location.Offset ?: throw damaged()
        if (location.offset < 0 || location.offset >= bytes.size) throw damaged()
        val found = PdfParser(bytes, location.offset.toInt()).indirectObjectOrNull()
        val dict = found?.value?.dictValue
        val start = found?.stream
        val count = dict?.get("/N")?.intValue
        val first = dict?.get("/First")?.intValue
        if (found == null || found.number != number || dict == null || start == null || count == null || first == null ||
            count < 0 || count > 1_000_000 || first < 0) throw damaged()
        val data = decodedStream(dict, start, depth)
        if (first > data.size || data.size > unpackedLimit - unpacked) throw damaged()
        unpacked += data.size
        val header = PdfParser(data, 0)
        val index = ArrayList<Pair<Long, Long>>()
        for (i in 0 until count) {
            val member = header.unsignedIntegerOrNull() ?: throw damaged()
            val relative = header.unsignedIntegerOrNull() ?: throw damaged()
            if (member > OBJECT_NUMBER_LIMIT || relative > data.size) throw damaged()
            index += member to first + relative
        }
        return ObjectStream(data, index).also { objectStreams[number] = it }
    }

    // ---------------------------------------------------------------- streams

    private fun rawStream(dict: PdfDict, start: Int, depth: Int): ByteArray {
        if (start > bytes.size) throw damaged()
        val length = when (val entry = dict["/Length"]) {
            is PdfValue.Num -> entry.intValue
            is PdfValue.Ref -> try {
                obj(entry.number, depth + 1).intValue
            } catch (error: CardError) {
                null
            }
            else -> null
        }
        if (length != null && length >= 0 && length <= bytes.size - start) {
            if (PdfParser(bytes, start + length.toInt()).take("endstream")) return bytes.copyOfRange(start, start + length.toInt())
        }
        // /Length is missing or wrong: the data ends before the next "endstream".
        var end = find("endstream", bytes, start, bytes.size) ?: throw damaged()
        if (end > start && bytes.u8(end - 1) == 0x0A) end--
        if (end > start && bytes.u8(end - 1) == 0x0D) end--
        return bytes.copyOfRange(start, end)
    }

    private fun decodedStream(dict: PdfDict, start: Int, depth: Int): ByteArray {
        var data = rawStream(dict, start, depth)
        // The depth goes along: a filter kept in the very object stream it describes ends as "damaged", not as
        // a call that never returns (a StackOverflowError here).
        val filters: List<String> = when (val filter = resolve(dict["/Filter"], depth + 1)) {
            is PdfValue.Name -> listOf(filter.nameValue ?: "")
            is PdfValue.Arr -> filter.items.mapNotNull { it.nameValue }
            else -> emptyList()
        }
        val parameters: List<PdfDict?> = when (val entry = resolve(dict["/DecodeParms"], depth + 1)) {
            is PdfValue.Dict -> listOf(entry.dict)
            is PdfValue.Arr -> entry.items.map { resolve(it, depth + 1)?.dictValue }
            else -> emptyList()
        }
        filters.forEachIndexed { position, filter ->
            when (filter) {
                "/FlateDecode", "/Fl" -> {
                    val inflated = inflate(data) ?: throw damaged()
                    data = withoutPredictor(inflated, parameters.getOrNull(position))
                }
                "/ASCIIHexDecode", "/AHx" -> {
                    val digits = ArrayList<Int>()
                    for (byte in data) {
                        val code = byte.toInt() and 0xFF
                        if (code == '>'.code) break
                        PdfParser.hexValue(code)?.let { digits += it }
                    }
                    if (digits.size % 2 == 1) digits += 0
                    data = ByteArray(digits.size / 2) { ((digits[it * 2] shl 4) or digits[it * 2 + 1]).toByte() }
                }
                else -> throw damaged()
            }
        }
        return data
    }

    // ---------------------------------------------------------------- cross-reference chain

    private class Section(val entries: HashMap<Long, Location>, val trailer: PdfDict, val isStream: Boolean)

    private fun loadChain(first: Long) {
        val pending = ArrayDeque(listOf(first))
        val seen = HashSet<Long>()
        var newest = true
        val sizes = ArrayList<Long>()
        while (pending.isNotEmpty()) {
            val offset = pending.removeFirst()
            if (!seen.add(offset)) continue
            if (seen.size > 4096) throw damaged()
            val section = readSection(offset)
            if (newest) {
                usesXRefStream = section.isStream
                newest = false
            }
            // Hybrid file: the stream named by /XRefStm supplies what this table lists as free.
            val hybrid = if (section.isStream) null else section.trailer["/XRefStm"]?.intValue
            if (hybrid != null && seen.add(hybrid)) {
                for ((number, location) in readSection(hybrid).entries) {
                    if (section.entries[number] is Location.Offset || location is Location.Free) continue
                    section.entries[number] = location
                }
            }
            for ((number, location) in section.entries) if (!located.containsKey(number)) located[number] = location
            if (located.size > entryLimit) throw damaged()
            for ((rawKey, value) in section.trailer.entries) {
                val key = PdfDict.decodedName(rawKey)
                if (key == "/Size") value.intValue?.takeIf { it <= OBJECT_NUMBER_LIMIT }?.let { sizes += it }
                if (key in TRAILER_KEYS && trailer[key] == null) trailer = trailer.with(key, value)
            }
            section.trailer["/Prev"]?.intValue?.let { pending.addLast(it) }
        }
        nextObjectNumber = maxOf(sizes.maxOrNull() ?: 1, (located.keys.maxOrNull() ?: 0) + 1)
    }

    private fun readSection(offset: Long): Section {
        if (offset < 0 || offset >= bytes.size) throw damaged()
        val parser = PdfParser(bytes, offset.toInt())
        try {
            val entries = HashMap<Long, Location>()
            if (parser.take("xref")) {
                while (!parser.take("trailer")) {
                    var start = parser.unsignedInteger()
                    val count = parser.unsignedInteger()
                    if (count > 8_388_608 || start > OBJECT_NUMBER_LIMIT) throw damaged()
                    for (index in 0 until count) {
                        val position = parser.unsignedInteger()
                        val generation = parser.unsignedInteger()
                        val free = if (parser.take("n")) false else if (parser.take("f")) true else throw damaged()
                        // Some writers number the first subsection from 1 although it starts with the free head.
                        if (index == 0L && start == 1L && free && generation == 65535L) start = 0
                        val number = start + index
                        if (entries.containsKey(number)) continue
                        entries[number] = if (free || position == 0L) Location.Free(position) else Location.Offset(position, generation)
                    }
                }
                val trailer = parser.value().dictValue ?: throw damaged()
                return Section(entries, trailer, false)
            }
            val found = parser.indirectObject()
            val dict = found.value.dictValue
            val start = found.stream
            val widths = dict?.get("/W")?.arrayValue?.mapNotNull { it.intValue }
            if (dict == null || start == null || dict["/Type"]?.nameValue != "/XRef" || widths == null || widths.size != 3 ||
                widths.any { it !in 0..8 } || widths[1] <= 0) throw damaged()
            val data = decodedStream(dict, start, 0)
            val size = dict["/Size"]?.intValue ?: 0
            val ranges = dict["/Index"]?.arrayValue?.mapNotNull { it.intValue } ?: listOf(0L, size)
            if (ranges.size % 2 != 0) throw damaged()
            val width = (widths[0] + widths[1] + widths[2]).toInt()
            if (data.size / width > entryLimit) throw damaged()
            var position = 0
            fun field(length: Long): Long {
                var value = 0L
                for (i in 0 until length) {
                    value = (value shl 8) or (data[position].toLong() and 0xFF)
                    position++
                }
                return value
            }
            for (pair in ranges.indices step 2) {
                val first = ranges[pair]
                val count = ranges[pair + 1]
                if (first < 0 || count < 0 || first > OBJECT_NUMBER_LIMIT || count > OBJECT_NUMBER_LIMIT) throw damaged()
                var index = 0L
                while (index < count) {
                    if (position + width > data.size) break
                    val kind = if (widths[0] == 0L) 1L else field(widths[0])
                    val second = field(widths[1])
                    val third = field(widths[2])
                    val number = first + index
                    index++
                    if (entries.containsKey(number)) continue
                    when (kind) {
                        0L -> entries[number] = Location.Free(second)
                        1L -> entries[number] = if (second == 0L) Location.Free(0) else Location.Offset(second, third)
                        2L -> entries[number] = Location.Compressed(second, third)
                        else -> Unit // an unknown type is a reference to the null object
                    }
                }
            }
            return Section(entries, dict, true)
        } catch (error: PdfSyntaxError) {
            throw damaged()
        }
    }

    // ---------------------------------------------------------------- reading the whole file when the cross-reference data is unusable

    private class Found(val number: Long, val generation: Long, val offset: Int)

    private fun rebuild() {
        located.clear()
        trailer = PdfDict()
        cache.clear()
        objectStreams.clear()
        unpacked = 0
        rebuilt = true
        usesXRefStream = false

        fun space(index: Int) = PdfParser.isSpace(bytes.u8(index))
        fun digit(index: Int) = bytes.u8(index) in '0'.code..'9'.code
        var found = ArrayList<Found>()
        var index = 0
        while (true) {
            val at = find("obj", bytes, index, bytes.size) ?: break
            index = at + 3
            if (index < bytes.size && !space(index) && !PdfParser.isDelimiter(bytes.u8(index))) continue
            var cursor = at - 1
            if (cursor < 0 || !space(cursor)) continue
            while (cursor >= 0 && space(cursor)) cursor--
            val generationEnd = cursor
            while (cursor >= 0 && digit(cursor)) cursor--
            if (cursor >= generationEnd || cursor < 0 || !space(cursor)) continue
            val generationStart = cursor + 1
            while (cursor >= 0 && space(cursor)) cursor--
            val numberEnd = cursor
            while (cursor >= 0 && digit(cursor)) cursor--
            if (cursor >= numberEnd || !(cursor < 0 || space(cursor) || PdfParser.isDelimiter(bytes.u8(cursor)))) continue
            val number = PdfParser.latin1(bytes, cursor + 1, numberEnd + 1).toLongOrNull()?.takeIf { it <= OBJECT_NUMBER_LIMIT } ?: continue
            val generation = PdfParser.latin1(bytes, generationStart, generationEnd + 1).toLongOrNull() ?: continue
            found += Found(number, generation, cursor + 1)
        }
        // Text inside a stream can look like an object header: skip what lies inside stream data.
        val outside = ArrayList<Found>()
        var dataEnd = 0
        for (candidate in found) {
            if (candidate.offset < dataEnd) continue
            outside += candidate
            val parsed = PdfParser(bytes, candidate.offset).indirectObjectOrNull() ?: continue
            val start = parsed.stream ?: continue
            val length = (parsed.value.dictValue?.get("/Length") as? PdfValue.Num)?.intValue
            if (length != null && length >= 0 && start <= bytes.size && length <= bytes.size - start && PdfParser(bytes, start + length.toInt()).take("endstream")) {
                dataEnd = start + length.toInt()
                continue
            }
            dataEnd = find("endstream", bytes, start, bytes.size) ?: start
        }
        found = outside
        if (found.isEmpty()) throw damaged()
        // Later in the file is newer.
        for (candidate in found) located[candidate.number] = Location.Offset(candidate.offset.toLong(), candidate.generation)

        val trailers = ArrayList<Pair<Int, PdfDict>>()
        var search = 0
        while (true) {
            val at = find("trailer", bytes, search, bytes.size) ?: break
            search = at + 7
            PdfParser(bytes, search).valueOrNull()?.dictValue?.let { trailers += at to it }
        }
        class Member(val stream: Long, val index: Long, val offset: Int)
        val compressed = HashMap<Long, Member>()
        for (candidate in found) {
            val current = located[candidate.number] as? Location.Offset
            if (current == null || current.offset != candidate.offset.toLong()) continue
            val parsed = PdfParser(bytes, candidate.offset).indirectObjectOrNull() ?: continue
            val dict = parsed.value.dictValue ?: continue
            if (parsed.stream == null) continue
            when (dict["/Type"]?.nameValue) {
                "/XRef" -> trailers += candidate.offset to dict
                "/ObjStm" -> {
                    val members = try {
                        objectStream(candidate.number, 0).index
                    } catch (error: CardError) {
                        continue
                    }
                    members.forEachIndexed { position, member ->
                        val known = compressed[member.first]
                        if (known == null || known.offset <= candidate.offset) compressed[member.first] = Member(candidate.number, position.toLong(), candidate.offset)
                        if (compressed.size > entryLimit) throw damaged()
                    }
                }
            }
        }
        for ((number, member) in compressed) {
            val current = located[number] as? Location.Offset
            if (current != null && current.offset > member.offset) continue
            located[number] = Location.Compressed(member.stream, member.index)
            usesXRefStream = true
        }
        for ((_, dict) in trailers.sortedBy { it.first }) {
            for (key in TRAILER_KEYS) dict[key]?.let { trailer = trailer.with(key, it) }
        }
        nextObjectNumber = (located.keys.maxOrNull() ?: 0) + 1
    }

    companion object {
        private val TRAILER_KEYS = listOf("/Root", "/Info", "/ID", "/Encrypt")

        /**
         * No file has more objects than this. A larger number in a table, a size or an object's header is not
         * believed, so sums of such numbers stay far inside a Long and the numbers of new objects cannot wrap.
         */
        const val OBJECT_NUMBER_LIMIT = Int.MAX_VALUE.toLong()

        /** Decompressed size past which a stream of the structure is not read (the Swift limit). */
        private const val INFLATE_LIMIT = 128 shl 20

        fun damaged(): CardError = CardError.Format(PdfSigningFailure.DAMAGED)

        /**
         * A zlib stream (2-byte header + deflate data), or null when it is not one or grows past [limit]. As in the
         * Swift decoder the checksum at the end is not read, so a stream cut after its data still counts.
         */
        fun inflate(input: ByteArray, limit: Int = INFLATE_LIMIT): ByteArray? {
            if (input.size < 2 || (input.u8(0) and 0x0F) != 8 || ((input.u8(0) shl 8) or input.u8(1)) % 31 != 0 || (input.u8(1) and 0x20) != 0) return null
            val inflater = Inflater(true)
            try {
                inflater.setInput(input, 2, input.size - 2)
                var out = ByteArray(minOf(limit.toLong(), maxOf(4096L, input.size * 3L)).toInt())
                var count = 0
                while (!inflater.finished()) {
                    if (count == out.size) {
                        if (out.size >= limit) {
                            // Full: one more byte of output means the stream is larger than the limit.
                            return if (inflater.inflate(ByteArray(1)) == 0 && inflater.finished()) out else null
                        }
                        out = out.copyOf(minOf(limit.toLong(), out.size * 2L).toInt())
                    }
                    val produced = inflater.inflate(out, count, out.size - count)
                    count += produced
                    // There was room and nothing came: the data ended before the stream did.
                    if (produced == 0 && !inflater.finished()) return null
                }
                return if (count == out.size) out else out.copyOf(count)
            } catch (error: DataFormatException) {
                return null
            } finally {
                inflater.end()
            }
        }

        /** PNG predictors (10–15), the ones cross-reference and object streams use. */
        private fun withoutPredictor(data: ByteArray, parameters: PdfDict?): ByteArray {
            val predictor = parameters?.get("/Predictor")?.intValue ?: 1
            if (predictor == 1L) return data
            val colors = parameters?.get("/Colors")?.intValue ?: 1
            val bits = parameters?.get("/BitsPerComponent")?.intValue ?: 8
            val columns = parameters?.get("/Columns")?.intValue ?: 1
            // Bounds first: the three numbers come from the file, and neither their product nor the row buffer may be huge.
            if (predictor < 10 || colors !in 1..32 || bits !in 1..16 || columns <= 0 || columns > data.size) throw damaged()
            val pixel = maxOf(1L, colors * bits / 8).toInt()
            val wide = (colors * bits * columns + 7) / 8
            if (wide > data.size) throw damaged()
            val row = wide.toInt()
            val out = java.io.ByteArrayOutputStream(data.size)
            var previous = ByteArray(row)
            var position = 0
            while (position + 1 + row <= data.size) {
                val kind = data.u8(position)
                val current = data.copyOfRange(position + 1, position + 1 + row)
                when (kind) {
                    0 -> Unit
                    1 -> for (index in pixel until row) current[index] = (current[index] + current[index - pixel]).toByte()
                    2 -> for (index in 0 until row) current[index] = (current[index] + previous[index]).toByte()
                    3 -> for (index in 0 until row) {
                        val left = if (index >= pixel) current.u8(index - pixel) else 0
                        current[index] = (current[index] + (left + previous.u8(index)) / 2).toByte()
                    }
                    4 -> for (index in 0 until row) {
                        val left = if (index >= pixel) current.u8(index - pixel) else 0
                        val up = previous.u8(index)
                        val corner = if (index >= pixel) previous.u8(index - pixel) else 0
                        val estimate = left + up - corner
                        val toLeft = Math.abs(estimate - left)
                        val toUp = Math.abs(estimate - up)
                        val toCorner = Math.abs(estimate - corner)
                        val chosen = if (toLeft <= toUp && toLeft <= toCorner) left else if (toUp <= toCorner) up else corner
                        current[index] = (current[index] + chosen).toByte()
                    }
                    else -> throw damaged()
                }
                out.write(current)
                previous = current
                position += 1 + row
            }
            return out.toByteArray()
        }

        // ------------------------------------------------------------ byte search

        fun find(text: String, bytes: ByteArray, from: Int, to: Int): Int? {
            val pattern = text.toByteArray(ISO_8859_1)
            if (pattern.isEmpty() || from < 0) return null
            val last = minOf(to, bytes.size) - pattern.size
            var index = from
            while (index <= last) {
                if (bytes[index] == pattern[0]) {
                    var offset = 1
                    while (offset < pattern.size && bytes[index + offset] == pattern[offset]) offset++
                    if (offset == pattern.size) return index
                }
                index++
            }
            return null
        }

        fun findLast(text: String, bytes: ByteArray): Int? {
            val pattern = text.toByteArray(ISO_8859_1)
            var index = bytes.size - pattern.size
            while (index >= 0) {
                if (pattern.indices.all { bytes[index + it] == pattern[it] }) return index
                index--
            }
            return null
        }
    }
}

/**
 * The objects one signature adds to a PDF, and the cross-reference section that makes them part of it. The original
 * bytes stay as they are; everything is appended (§7.5.6). Ported from Swift `PDFIncrement`.
 */
internal class PdfIncrement(private val document: PdfStructure) {
    private class Written(val number: Long, val generation: Long, val bytes: ByteArray)

    private val objects = ArrayList<Written>()
    var next: Long = document.nextObjectNumber
        private set

    /**
     * The number of a new object. The reader believes no number above [PdfStructure.OBJECT_NUMBER_LIMIT], so none
     * is written: a file whose /Size leaves no room below it is refused instead of signed into one this reader
     * could not follow.
     */
    fun allocate(): Long {
        if (next > PdfStructure.OBJECT_NUMBER_LIMIT) throw PdfStructure.damaged()
        return next++
    }

    /**
     * [body] is what stands between `obj` and `endobj`, as Latin-1 text: one character per byte, as the values
     * copied from the file were read. An object number that exists keeps its generation.
     */
    fun put(number: Long, body: String) {
        val generation = document.generation(number)
        objects += Written(number, generation, "$number $generation obj\n$body\nendobj\n".toByteArray(ISO_8859_1))
    }

    /** Offset, from the start of the appended bytes, of the first occurrence of [marker] inside object [number]. */
    fun position(marker: String, number: Long): Int? {
        var offset = 1
        for (written in objects) {
            if (written.number == number) return PdfStructure.find(marker, written.bytes, 0, written.bytes.size)?.let { offset + it }
            offset += written.bytes.size
        }
        return null
    }

    /** Everything to append after the original file, which ends at [appendOffset] (counted from the header). */
    fun finish(appendOffset: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        out.write(0x0A)
        val listed = HashMap<Long, PdfStructure.Location>()
        // A rebuilt file gets a section that lists every object, so the result has sound cross-references.
        if (document.rebuilt) {
            for ((number, location) in document.locations) if (number > 0 && location !is PdfStructure.Location.Free) listed[number] = location
        }
        for (written in objects) {
            listed[written.number] = PdfStructure.Location.Offset((appendOffset + out.size()).toLong(), written.generation)
            out.write(written.bytes)
        }
        val root = document.root()
        var tail = "/Root ${root.number} ${root.generation} R"
        if (!document.rebuilt) document.lastXRefOffset?.let { tail += " /Prev $it" }
        (document.trailer["/Info"] as? PdfValue.Ref)?.let { tail += " /Info ${it.serialized}" }
        document.trailer["/ID"]?.arrayValue?.takeIf { it.size == 2 }?.let { tail += " /ID ${PdfValue.Arr(it).serialized}" }
        val numbers = listed.keys.sorted()

        val start = appendOffset.toLong() + out.size()
        if (start >= 0xFFFFFFFFL) throw PdfStructure.damaged()
        fun text(value: String) = out.write(value.toByteArray(ISO_8859_1))
        if (document.usesXRefStream) {
            val stream = allocate()
            listed[stream] = PdfStructure.Location.Offset(start, 0)
            val rows = java.io.ByteArrayOutputStream()
            fun row(kind: Int, second: Long, third: Long) {
                rows.write(kind)
                for (shift in intArrayOf(24, 16, 8, 0)) rows.write((second shr shift).toInt() and 0xFF)
                rows.write((third shr 8).toInt() and 0xFF)
                rows.write(third.toInt() and 0xFF)
            }
            val index = ArrayList<String>()
            var first = 0L
            var count = 0L
            for (number in numbers + stream) {
                if (count > 0 && first + count == number) {
                    count++
                } else {
                    if (count > 0) index += "$first $count"
                    first = number
                    count = 1
                }
                when (val location = listed[number]) {
                    is PdfStructure.Location.Offset -> row(1, location.offset, location.generation)
                    is PdfStructure.Location.Compressed -> row(2, location.stream, location.index)
                    else -> row(0, 0, 0xFFFF)
                }
            }
            if (count > 0) index += "$first $count"
            text("$stream 0 obj\n<</Type/XRef /Size $next $tail /W[1 4 2] /Index[${index.joinToString(" ")}] /Length ${rows.size()}>>\nstream\n")
            out.write(rows.toByteArray())
            text("\nendstream\nendobj\nstartxref\n$start\n%%EOF\n")
        } else {
            fun padded(value: Long, width: Int) = value.toString().padStart(width, '0')
            val free = if (document.rebuilt) 0L else (document.locations[0L] as? PdfStructure.Location.Free)?.next ?: 0L
            val table = StringBuilder("xref\n0 1\n${padded(free, 10)} 65535 f \n")
            for (number in numbers) {
                val location = listed[number] as? PdfStructure.Location.Offset ?: continue
                table.append("$number 1\n${padded(location.offset, 10)} ${padded(location.generation, 5)} n \n")
            }
            table.append("trailer\n<</Size $next $tail>>\nstartxref\n$start\n%%EOF\n")
            text(table.toString())
        }
        return out.toByteArray()
    }
}

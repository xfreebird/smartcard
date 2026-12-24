package md.moldsign.core

/** ICAO 9303-10 §4.7.2.1. Follow CBEFF lengths rather than searching the chip for JPEG markers. */
internal object ChipPortrait {
    fun parse(dg2: ByteArray): ByteArray {
        val group = ChipReader(dg2).onlyChild(0x75).onlyChild(0x7F61)
        val instances = group.smallNumber()
        require(instances in 1..9)
        var first: ByteArray? = null
        repeat(instances) {
            val template = group.child(0x7F60)
            val header = template.child(0xA1)
            val fields = mutableMapOf<Int, ByteArray>()
            while (!header.done) {
                val tag = header.tag()
                val bytes = header.value()
                require(tag in 0x80..0x88 && bytes.size <= 8 && fields.put(tag, bytes) == null)
            }
            fields[0x81]?.let { require(it.size in 1..3 && ChipReader(it).int(it.size) == 2) }
            require(fields[0x87].contentEquals(bytesOf(1, 1)) && fields[0x88].contentEquals(bytesOf(0, 8)))
            val tag = template.tag()
            require(tag == 0x5F2E || tag == 0x7F2E)
            val image = face(template.value())
            template.finish()
            if (first == null) first = image
        }
        group.finish()
        return requireNotNull(first)
    }

    // ISO/IEC 19794-5:2005. Record and face lengths include their own length fields.
    private fun face(bytes: ByteArray): ByteArray {
        val record = ChipReader(bytes)
        require(record.take(8).contentEquals("FAC\u0000010\u0000".encodeToByteArray()))
        require(record.int(4) == bytes.size)
        val count = record.int(2)
        require(count in 1..9)
        var first: ByteArray? = null
        repeat(count) {
            val face = ChipReader(record.take(record.int(4) - 4))
            val features = face.int(2)
            face.take(14 + 8 * features)
            require(face.int(1) <= 2)
            val format = face.int(1)
            val width = face.int(2)
            val height = face.int(2)
            face.take(6)
            val image = face.take(face.remaining)
            require(dimensions(image, format) == (width to height))
            if (first == null) first = image
        }
        record.finish()
        return requireNotNull(first)
    }

    private fun bounded(width: Int, height: Int): Pair<Int, Int> {
        require(width in 1..4096 && height in 1..4096)
        return width to height
    }

    /** Bound dimensions before the platform decoder sees the image. Pixel decoding is a UI operation. */
    fun dimensions(image: ByteArray, format: Int? = null): Pair<Int, Int> {
        require(image.size in 4..IdentityDocument.PORTRAIT_LIMIT)
        val jpeg = image.u8(0) == 0xFF && image.u8(1) == 0xD8
        require(format == null || format == (if (jpeg) 0 else 1))
        if (!jpeg) return jpeg2000(image)
        require(endsWithEOI(image))
        val reader = ChipReader(image)
        reader.take(2)
        var dimensions: Pair<Int, Int>? = null
        repeat(128) {
            val marker = reader.int(2)
            require(marker in 0xFF01..0xFFFE)
            val size = reader.int(2)
            val segment = ChipReader(reader.take(size - 2))
            when (marker) {
                in 0xFFC0..0xFFC2 -> {
                    require(dimensions == null && segment.int(1) == 8)
                    val height = segment.int(2)
                    dimensions = bounded(segment.int(2), height)
                    val channels = segment.int(1)
                    require(channels in 1..4 && segment.remaining == channels * 3)
                }
                0xFFDA -> {
                    require(size >= 8 && reader.remaining > 2)
                    return requireNotNull(dimensions)
                }
            }
        }
        throw IllegalArgumentException()
    }

    private fun endsWithEOI(bytes: ByteArray) = bytes.size >= 2 &&
        bytes.u8(bytes.size - 2) == 0xFF && bytes.u8(bytes.size - 1) == 0xD9

    private fun jpeg2000(image: ByteArray): Pair<Int, Int> {
        var dimensions: Pair<Int, Int>? = null
        var stream: ByteArray? = null
        if (image.u8(0) == 0xFF && image.u8(1) == 0x4F) {
            stream = image
        } else {
            val reader = ChipReader(image)
            require(reader.take(12).contentEquals("0000000C6A5020200D0A870A".decodeHex()))
            var boxes = 0
            while (!reader.done) {
                require(++boxes <= 64)
                val size = reader.int(4)
                val type = reader.int(4)
                val value = reader.take(if (size == 0) reader.remaining else size - 8)
                when (type) {
                    0x6A703268 -> { // jp2h, with ihdr as its first box
                        val header = ChipReader(value)
                        require(dimensions == null && header.int(4) == 22 && header.int(4) == 0x69686472)
                        require(header.remaining >= 14)
                        val height = header.int(4)
                        dimensions = bounded(header.int(4), height)
                    }
                    0x6A703263 -> {
                        require(dimensions != null && stream == null)
                        stream = value
                    }
                }
            }
        }
        val data = requireNotNull(stream)
        val code = ChipReader(data)
        require(code.int(2) == 0xFF4F && code.int(2) == 0xFF51 && endsWithEOI(data))
        val siz = ChipReader(code.take(code.int(2) - 2))
        siz.take(2)
        val x = siz.int(4)
        val y = siz.int(4)
        val actual = bounded(x - siz.int(4), y - siz.int(4))
        require(dimensions == null || dimensions == actual)
        siz.take(16)
        val channels = siz.int(2)
        require(channels in 1..4 && siz.remaining == channels * 3 && code.remaining > 2)
        return actual
    }
}

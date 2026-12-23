package md.moldsign.core

/** Forward-only cursor for bounded ICAO files. Every child is confined to its parent's value. */
internal class ChipReader(private val bytes: ByteArray) {
    private var position = 0
    val remaining get() = bytes.size - position
    val done get() = remaining == 0

    fun finish() = require(done)

    fun take(count: Int): ByteArray {
        require(count in 0..remaining)
        val start = position
        position += count
        return bytes.copyOfRange(start, position)
    }

    fun int(width: Int): Int {
        require(width in 1..4 && width <= remaining)
        var result = 0
        repeat(width) { result = (result shl 8) or bytes.u8(position++) }
        require(result >= 0)
        return result
    }

    fun tag(): Int {
        val first = int(1)
        require(first in 1..254)
        if (first and 31 != 31) return first
        val second = int(1)
        require(second in 1..127)
        return (first shl 8) or second
    }

    fun length(): Int {
        val first = int(1)
        if (first < 128) return first
        require(first in 129..131 && !done && bytes.u8(position) != 0)
        return int(first - 128).also { require(it >= 128) }
    }

    fun value() = take(length())

    fun read(expected: Int): ByteArray {
        require(tag() == expected)
        return value()
    }

    fun encoded(expected: Int): ByteArray {
        val start = position
        require(tag() == expected)
        val size = length()
        require(size <= remaining)
        position += size
        return bytes.copyOfRange(start, position)
    }

    fun child(expected: Int) = ChipReader(read(expected))
    fun only(expected: Int) = read(expected).also { finish() }
    fun onlyChild(expected: Int) = ChipReader(only(expected))

    fun smallNumber() = read(2).let { require(it.size == 1); it.u8(0) }
}

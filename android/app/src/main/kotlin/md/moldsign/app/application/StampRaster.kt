package md.moldsign.app.application

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ColorSpace
import android.graphics.Matrix
import android.media.ExifInterface
import md.moldsign.core.PdfStampEmblem.Raster
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.zip.CRC32
import kotlin.math.roundToInt

/** Keep original photos and metadata out of the preferences and the PDF. */
internal object StampRaster {
    const val MAX_INPUT = 4 * 1024 * 1024
    private val pngHeader = byteArrayOf(-119, 80, 78, 71, 13, 10, 26, 10)
    private val jpegHeader = byteArrayOf(-1, -40, -1)
    private fun ByteArray.starts(header: ByteArray) = size >= header.size && header.indices.all { this[it] == header[it] }
    fun recognizes(bytes: ByteArray) = bytes.starts(pngHeader) || bytes.starts(jpegHeader)

    fun decode(bytes: ByteArray): Raster? = runCatching {
        require(bytes.size in 8..MAX_INPUT)
        val png = bytes.starts(pngHeader)
        if (png) checkPng(bytes) else require(bytes.starts(jpegHeader) &&
            bytes[bytes.lastIndex - 1] == (-1).toByte() && bytes.last() == (-39).toByte())
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        require(options.outMimeType == if (png) "image/png" else "image/jpeg")
        val width = options.outWidth
        val height = options.outHeight
        require(width in 1..8192 && height in 1..8192 && width * height <= 16_000_000)
        val longest = maxOf(width, height)
        val scale = minOf(1.0, Raster.MAX_SIDE.toDouble() / longest)
        options.apply {
            inJustDecodeBounds = false
            inPreferredConfig = Bitmap.Config.ARGB_8888
            inPreferredColorSpace = ColorSpace.get(ColorSpace.Named.SRGB)
            inSampleSize = 1
            while (longest >= 2 * inSampleSize * Raster.MAX_SIDE) inSampleSize *= 2
        }
        val decoded = requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options))
        val reduced = Bitmap.createScaledBitmap(decoded, (width * scale).roundToInt().coerceAtLeast(1),
            (height * scale).roundToInt().coerceAtLeast(1), true)
        val transform = orientation(bytes)
        val image = if (transform.isIdentity) reduced
            else Bitmap.createBitmap(reduced, 0, 0, reduced.width, reduced.height, transform, true)
        val pixels = IntArray(image.width * image.height)
        image.getPixels(pixels, 0, image.width, 0, 0, image.width, image.height)
        Raster(image.width, image.height, pixels)
    }.getOrNull()

    private fun orientation(bytes: ByteArray): Matrix {
        val value = runCatching {
            ExifInterface(bytes.inputStream()).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)
        return Matrix().apply {
            when (value) {
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> setScale(-1f, 1f)
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> setScale(1f, -1f)
                ExifInterface.ORIENTATION_ROTATE_90 -> setRotate(90f)
                ExifInterface.ORIENTATION_ROTATE_180 -> setRotate(180f)
                ExifInterface.ORIENTATION_ROTATE_270 -> setRotate(270f)
                ExifInterface.ORIENTATION_TRANSPOSE -> { setRotate(90f); postScale(-1f, 1f) }
                ExifInterface.ORIENTATION_TRANSVERSE -> { setRotate(90f); postScale(1f, -1f) }
            }
        }
    }

    fun encode(image: Raster): ByteArray {
        val bitmap = Bitmap.createBitmap(image.pixels, image.width, image.height, Bitmap.Config.ARGB_8888)
        val output = ByteArrayOutputStream()
        check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, output))
        val cleaned = ByteArrayOutputStream()
        checkPng(output.toByteArray(), cleaned)
        require(cleaned.size() <= StampPicture.MAXIMUM_SIZE)
        return cleaned.toByteArray()
    }

    /** Reject animation, malformed lengths, truncation and corrupt chunks before decoding.
     * Only copy pixel-related chunks from our own newly encoded bitmap. */
    private fun checkPng(bytes: ByteArray, clean: ByteArrayOutputStream? = null) {
        require(bytes.starts(pngHeader))
        clean?.write(pngHeader)
        val buffer = ByteBuffer.wrap(bytes)
        buffer.position(8)
        var pixels = false
        repeat(4096) { index ->
            val start = buffer.position()
            require(buffer.remaining() >= 12)
            val length = buffer.int
            require(length in 0..buffer.remaining() - 8)
            val type = String(bytes, start + 4, 4, Charsets.US_ASCII)
            require((index == 0) == (type == "IHDR"))
            val crc = CRC32().apply { update(bytes, start + 4, length + 4) }
            buffer.position(start + 8 + length)
            require(buffer.int == crc.value.toInt())
            when (type) {
                "IHDR" -> require(length == 13)
                "IDAT" -> if (length > 0) pixels = true
                "acTL", "fcTL", "fdAT" -> throw IllegalArgumentException()
                "IEND" -> {
                    require(length == 0 && !buffer.hasRemaining() && pixels)
                    clean?.write(bytes, start, 12)
                    return
                }
                "PLTE", "tRNS" -> Unit
                else -> return@repeat
            }
            clean?.write(bytes, start, length + 12)
        }
        throw IllegalArgumentException()
    }
}

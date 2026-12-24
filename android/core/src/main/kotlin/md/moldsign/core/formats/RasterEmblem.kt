package md.moldsign.core

import java.io.ByteArrayOutputStream
import java.util.zip.DeflaterOutputStream

/** One shared image for every stamped page, with a gray soft mask only when transparency is used. */
internal fun PdfStampEmblem.Raster.objects(number: Long, allocate: () -> Long): List<Pair<Long, String>> {
    val rgb = ByteArray(width * height * 3)
    val alpha = ByteArray(width * height)
    pixels.forEachIndexed { i, pixel ->
        alpha[i] = (pixel ushr 24).toByte()
        if (alpha[i].toInt() != 0) {
            rgb[3 * i] = (pixel ushr 16).toByte()
            rgb[3 * i + 1] = (pixel ushr 8).toByte()
            rgb[3 * i + 2] = pixel.toByte()
        }
    }
    fun image(bytes: ByteArray, space: String, mask: String = ""): String {
        val compressed = ByteArrayOutputStream()
        DeflaterOutputStream(compressed).use { it.write(bytes) }
        val fields = "/Type /XObject /Subtype /Image /Width $width /Height $height /BitsPerComponent 8 /ColorSpace /$space$mask"
        return StampPdf.stream(compressed.toByteArray(), fields, "[/ASCIIHexDecode /FlateDecode]")
    }
    if (alpha.all { it == 0xFF.toByte() }) return listOf(number to image(rgb, "DeviceRGB"))
    val mask = allocate()
    return listOf(number to image(rgb, "DeviceRGB", " /SMask $mask 0 R"), mask to image(alpha, "DeviceGray"))
}

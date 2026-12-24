package md.moldsign.app

import android.content.Context
import android.graphics.Color
import kotlinx.coroutines.runBlocking
import md.moldsign.app.ui.screens.decodePortrait
import md.moldsign.core.IdentityDocument
import md.moldsign.core.phonesigner.PhoneSignerDigestPolicy
import md.moldsign.core.phonesigner.PhoneSignerMessage
import java.util.Base64

/** No card, camera, vault, or radio. Exercise the installed decoder and the real phone preview format. */
internal class IdentityPortraitIntegration(private val context: Context) {
    fun run(): String = runBlocking {
        val jp2 = Base64.getDecoder().decode(SAMPLE)
        val document = IdentityDocument("TEST1", "TEST", "SAMPLE", "MDA", "MDA", "<", "000101", "350101", jp2)
        val restored = IdentityDocument.fromMobilePreview(document.mobilePreview(), document.documentReference)
        val binding = "sample certificate".encodeToByteArray()
        val preview = restored.savedPreview(binding)
        val hash = PhoneSignerDigestPolicy.certificateHash(binding)
        val message = PhoneSignerMessage.PreviewChunk("sample", hash, 0, preview.size, preview)
        val received = PhoneSignerMessage.decode(message.encode()) as PhoneSignerMessage.PreviewChunk
        // IDP v1 keeps the original compressed portrait immediately before the 32-byte checksum.
        val end = received.chunk.size - 32
        val portrait = received.chunk.copyOfRange(end - jp2.size, end)
        check(received.certificateSHA256 == hash && portrait.contentEquals(jp2)) { "Preview changed the JP2 bytes" }

        val bitmap = checkNotNull(decodePortrait(context, portrait)) { "Valid JP2 failed to decode" }
        try {
            check(bitmap.width == 2 && bitmap.height == 3) { "Incorrect JP2 dimensions" }
            val pixels = IntArray(6)
            bitmap.getPixels(pixels, 0, 2, 0, 0, 2, 3)
            val expected = intArrayOf(Color.BLACK, Color.RED, Color.GREEN, Color.BLUE, Color.rgb(128, 128, 128), Color.WHITE)
            check(pixels.contentEquals(expected)) {
                "Incorrect JP2 color or orientation"
            }
        } finally {
            bitmap.recycle()
        }
        check(decodePortrait(context, jp2.copyOf(32)) == null) { "JP2 without a codestream was accepted" }
        "PASS: identity-portrait. JP2 survived mobile and BLE preview encoding, decoded all six pixels, and rejected truncated input."
    }

    private companion object {
        // Lossless 2 × 3 RGB color swatches. opj_compress -i colors.ppm -o colors.jp2 -n 1 -C Synthetic
        const val SAMPLE = "AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAAAtanAyaAAAABZpaGRyAAAAAwAAAAIAAwcHAAAAAAAPY29scgEA" +
            "AAAAABAAAACFanAyY/9P/1EALwAAAAAAAgAAAAMAAAAAAAAAAAAAAAIAAAADAAAAAAAAAAAAAwcBAQcBAQcBAf9SAAwAAAAB" +
            "AQAEBAAB/1wABEBA/2QADQABU3ludGhldGlj/5AACgAAAAAAJQAB/5PfgDgGoI5/SxWB34AYDFBH34AgC/cBe//Z"
    }
}

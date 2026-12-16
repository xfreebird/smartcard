package md.moldsign.app.phonesigner

import android.app.Application
import android.util.Size
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import md.moldsign.core.phonesigner.PhoneSignerPairingOffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The in-app scanner without a camera: frames are drawn here the way a monitor would show a connection code. */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class)
class PairingCodeDecoderTest {
    /**
     * One fixed connection code (a throwaway key). ZXing misreads about two in a hundred perfect, synthetic frames of
     * freshly made codes at one given size; a camera just looks at the next frame, a test must not depend on luck.
     */
    private val url = "esemnbun://pair?v=1&k=A5Xrn4S4q1v5GltX279ZFu95Vymylp4mfC3n2Tbsbrld&s=KqAj0tei5aNqYCNtKwjg0w&n=Birou%20%E2%80%93%20%C8%98tefan"
    private val decoder = PairingCodeDecoder()

    /** A [width] × [height] brightness plane with the code for [text] in it, off centre, dark on light or [inverted]. */
    private fun frame(text: String, width: Int = 640, height: Int = 480, inverted: Boolean = false): ByteArray {
        val code = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0, mapOf(EncodeHintType.MARGIN to 4, EncodeHintType.CHARACTER_SET to "UTF-8"))
        val scale = (minOf(width, height) * 8 / 10) / code.width
        assertTrue("the frame is large enough for the code", scale >= 2)
        val light = if (inverted) 0x18 else 0xE6
        val dark = if (inverted) 0xE6 else 0x18
        val plane = ByteArray(width * height) { light.toByte() }
        val left = (width - code.width * scale) / 3
        val top = (height - code.height * scale) / 2
        for (y in 0 until code.height * scale) for (x in 0 until code.width * scale) {
            if (code.get(x / scale, y / scale)) plane[(top + y) * width + left + x] = dark.toByte()
        }
        return plane
    }

    @Test fun aConnectionCodeInAFrameIsRead() {
        assertEquals(url, decoder.decode(frame(url), 640, 480))
        // What was read is a code this app accepts, name included.
        assertTrue(PhoneSignerPairingOffer.isPairingLink(url))
        assertEquals("Birou – Ștefan", PhoneSignerPairingOffer.parse(decoder.decode(frame(url, 1280, 960), 1280, 960)!!)?.computerName)
    }

    @Test fun aCodeShownLightOnDarkIsRead() {
        assertEquals(url, decoder.decode(frame(url, inverted = true), 640, 480))
    }

    @Test fun anyOtherCodeIsReturnedForTheCallerToRefuse() {
        val other = "https://example.org/menu"
        assertEquals(other, decoder.decode(frame(other), 640, 480))
        assertTrue(!PhoneSignerPairingOffer.isPairingLink(other))
    }

    @Test fun framesWithoutACodeAreNothing() {
        assertNull(decoder.decode(ByteArray(640 * 480) { 0x80.toByte() }, 640, 480))
        assertNull(decoder.decode(ByteArray(640 * 480) { (it * 31 % 251).toByte() }, 640, 480))
        // A frame that is not what it says: no size, or fewer bytes than its size needs.
        assertNull(decoder.decode(ByteArray(0), 0, 0))
        assertNull(decoder.decode(frame(url), 640, -1))
        assertNull(decoder.decode(frame(url).copyOf(1000), 640, 480))
        // The decoder is as good as new after a frame it could not read.
        assertEquals(url, decoder.decode(frame(url), 640, 480))
    }

    @Test fun theFrameSizeSuitsACodeOnAMonitor() {
        fun sizes(vararg values: String) = values.map(Size::parseSize)
        val phone = sizes("4000x3000", "1920x1080", "1600x1200", "1280x960", "1280x720", "640x480")
        assertEquals(Size(1600, 1200), PairingCodeCamera.frameSize(phone, phone))
        // Only sizes that both the preview and the decoder can have.
        assertEquals(Size(1280, 960), PairingCodeCamera.frameSize(phone, sizes("1280x960", "640x480", "1920x1080")))
        // No moderate 4:3 size: the 4:3 size nearest to it, then any size nearest to it.
        val large = sizes("4000x3000", "2048x1536", "1920x1080")
        assertEquals(Size(2048, 1536), PairingCodeCamera.frameSize(large, large))
        val wide = sizes("1920x1080", "1280x720")
        assertEquals(Size(1280, 720), PairingCodeCamera.frameSize(wide, wide))
        assertNull(PairingCodeCamera.frameSize(sizes("1280x960"), sizes("640x480")))
        assertNull(PairingCodeCamera.frameSize(emptyList(), emptyList()))
    }
}

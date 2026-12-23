package md.moldsign.app.ui.screens

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import dev.keiji.jp2k.Config
import dev.keiji.jp2k.Jp2kDecoder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

// Android permits one JavaScript sandbox per process. Decode one portrait at a time, then
// dispose of the isolate. Never keep a global bitmap or write a copy outside the vault.
private val portraitDecoder = Mutex()
private const val MAX_PIXELS = 4_000_000

internal suspend fun decodePortrait(context: Context, bytes: ByteArray): Bitmap? = withContext(Dispatchers.Default) {
    if (bytes.size !in 4..2_097_152) return@withContext null
    fun fits(w: Int, h: Int) = w in 1..4096 && h in 1..4096 && w * h <= MAX_PIXELS
    try {
        if (bytes[0] == 0xff.toByte() && bytes[1] == 0xd8.toByte()) {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            if (fits(bounds.outWidth, bounds.outHeight)) BitmapFactory.decodeByteArray(bytes, 0, bytes.size) else null
        } else portraitDecoder.withLock {
            withTimeoutOrNull(15_000) {
                Jp2kDecoder(Config(maxPixels = MAX_PIXELS, logLevel = null)).use { decoder ->
                    decoder.init(context.applicationContext)
                    val size = decoder.getSize(bytes)
                    if (fits(size.width, size.height)) decoder.decodeImage(bytes) else null
                }
            }
        }
    } catch (_: Exception) {
        currentCoroutineContext().ensureActive()
        null
    }
}

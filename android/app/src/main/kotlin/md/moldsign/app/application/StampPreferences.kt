package md.moldsign.app.application

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import androidx.core.content.edit
import md.moldsign.core.PdfSignatureReason
import md.moldsign.core.PdfStampEmblem
import md.moldsign.core.PdfStampPlacement
import java.io.ByteArrayOutputStream
import java.io.File

/** The last choices for the signature's reason and the stamp's look. Preferences, not secrets. */
class StampPreferences(context: Context) {
    private val preferences = context.applicationContext.getSharedPreferences("pdf-stamps", Context.MODE_PRIVATE)

    /** Preserve the original SVG path on upgrade. Only the latest custom picture is kept. */
    private val picture = File(context.applicationContext.filesDir, "stamp/picture.svg")

    private val raster = File(context.applicationContext.filesDir, "stamp/picture.png")

    /** Written into every PDF signature made in the app, with or without a stamp. */
    var reason: PdfSignatureReason
        get() = PdfSignatureReason.fromStored(preferences.getString(REASON, null))
        set(value) = preferences.edit { putString(REASON, value.storedValue) }

    private fun load(file: File): ByteArray? = runCatching {
        file.takeIf { it.isFile && it.length() in 1..StampPicture.MAXIMUM_SIZE }?.readBytes()
    }.getOrNull()

    val pictureFile: ByteArray? get() = load(picture)
    val customPicture: PdfStampEmblem?
        get() = if (raster.exists()) load(raster)?.let(StampRaster::decode)
            else pictureFile?.takeIf(PdfStampEmblem::canUse)?.let { PdfStampEmblem.Svg(it) }

    fun removeCustomPicture(): Boolean {
        if (raster.exists() && !raster.delete() || picture.exists() && !picture.delete()) return false
        if (preferences.getString(EMBLEM, null) in setOf("svg", "raster")) emblem = PdfStampEmblem.CoatOfArms
        return true
    }

    var emblem: PdfStampEmblem
        get() = when (preferences.getString(EMBLEM, null)) {
            "none" -> PdfStampEmblem.None
            "svg", "raster" -> customPicture ?: PdfStampEmblem.CoatOfArms
            else -> PdfStampEmblem.CoatOfArms
        }
        set(value) {
            val kind = when (value) {
                PdfStampEmblem.CoatOfArms -> "coat-of-arms"
                PdfStampEmblem.None -> "none"
                is PdfStampEmblem.Svg -> {
                    val svg = value.bytes
                    if (!PdfStampEmblem.canUse(svg) || !keep(picture, svg)) return
                    raster.delete()
                    "svg"
                }
                is PdfStampEmblem.Raster -> {
                    val normalized = runCatching { StampRaster.encode(value) }.getOrNull() ?: return
                    if (!keep(raster, normalized)) return
                    picture.delete()
                    "raster"
                }
            }
            preferences.edit { putString(EMBLEM, kind) }
        }

    /** The line "Signed with eSemnBun" at the bottom of the stamp. */
    var showsAppName: Boolean
        get() = !preferences.getBoolean(HIDES_APP_LINE, false)
        set(value) = preferences.edit { putBoolean(HIDES_APP_LINE, !value) }

    /** A new stamp starts from the last choices. */
    fun apply(placement: PdfStampPlacement): PdfStampPlacement =
        placement.copy(reason = reason, emblem = emblem, showsAppName = showsAppName)

    /**
     * The stamp a website's request starts with: the picture and the app's line chosen last, and no reason of its
     * own. The reason of such a signature is the standard one unless the person picks another in the editor; the
     * reason kept for the app's own documents, which can be the person's own words, is neither shown for the
     * request nor written into its signature. Starting from an empty stamp instead would put the coat of arms and
     * the app's line back as the last choices on Apply.
     */
    fun requestStamp(): PdfStampPlacement = PdfStampPlacement(reason = null, emblem = emblem, showsAppName = showsAppName)

    /** A stamp without a reason of its own (a website's request) leaves the remembered reason alone. */
    fun remember(placement: PdfStampPlacement) {
        if (placement.isHandwritten) return
        placement.reason?.let { reason = it }
        // A Romanian card's stamp never shows the coat of arms: "no picture" there is not a choice to remember.
        if (!(placement.romanian && placement.emblem == PdfStampEmblem.None)) emblem = placement.emblem
        showsAppName = placement.showsAppName
    }

    private fun keep(file: File, bytes: ByteArray): Boolean = runCatching {
        if (load(file)?.contentEquals(bytes) == true) return true
        file.parentFile?.mkdirs()
        val fresh = File.createTempFile("picture", ".tmp", file.parentFile)
        try {
            fresh.writeBytes(bytes)
            fresh.renameTo(file)
        } finally {
            fresh.delete()
        }
    }.getOrDefault(false)

    private companion object {
        const val REASON = "signatureReason"
        const val EMBLEM = "stampEmblem"
        const val HIDES_APP_LINE = "stampHidesAppLine"
    }
}

/** Bound reads by the actual format. A provider may not supply a size or a correct MIME type. */
object StampPicture {
    const val MAXIMUM_SIZE = 512 * 1024
    val mimeTypes get() = arrayOf("image/svg+xml", "image/png", "image/jpeg")

    fun read(resolver: ContentResolver, uri: Uri): PdfStampEmblem? = try {
        val declared = size(resolver, uri)
        if (declared != null && declared > StampRaster.MAX_INPUT) null
        else resolver.openInputStream(uri)?.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(65536)
            var limit = MAXIMUM_SIZE
            while (true) {
                val count = input.read(buffer, 0, minOf(buffer.size, limit + 1 - output.size()))
                if (count < 0) break
                if (count == 0) return@use null
                output.write(buffer, 0, count)
                if (output.size() >= 8 && output.size() - count < 8 && StampRaster.recognizes(output.toByteArray()))
                    limit = StampRaster.MAX_INPUT
                if (output.size() > limit || declared != null && declared > limit && output.size() >= 8) return@use null
            }
            val bytes = output.toByteArray()
            if (StampRaster.recognizes(bytes)) StampRaster.decode(bytes)
            else if (PdfStampEmblem.canUse(bytes)) PdfStampEmblem.Svg(bytes) else null
        }
    } catch (_: Exception) {
        null
    }

    private fun size(resolver: ContentResolver, uri: Uri): Long? {
        if (uri.scheme == "file") return uri.path?.let { File(it).length() }
        return resolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getLong(0) else null
        }
    }
}

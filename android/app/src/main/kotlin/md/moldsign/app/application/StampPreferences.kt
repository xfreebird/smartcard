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

    /** The SVG file chosen last. App-private storage, not the preferences file: it can be 512 KiB. */
    private val picture = File(context.applicationContext.filesDir, "stamp/picture.svg")

    /** Written into every PDF signature made in the app, with or without a stamp. */
    var reason: PdfSignatureReason
        get() = PdfSignatureReason.fromStored(preferences.getString(REASON, null))
        set(value) = preferences.edit { putString(REASON, value.storedValue) }

    /** The SVG file chosen last, kept so that the choice survives the next stamp. */
    val pictureFile: ByteArray?
        get() = runCatching { picture.takeIf { it.isFile && it.length() in 1..StampPicture.MAXIMUM_SIZE }?.readBytes() }.getOrNull()

    var emblem: PdfStampEmblem
        get() = when (preferences.getString(EMBLEM, null)) {
            "none" -> PdfStampEmblem.None
            "svg" -> pictureFile?.let { PdfStampEmblem.Svg(it) } ?: PdfStampEmblem.CoatOfArms
            else -> PdfStampEmblem.CoatOfArms
        }
        set(value) = when (value) {
            PdfStampEmblem.CoatOfArms -> preferences.edit { putString(EMBLEM, "coat-of-arms") }
            PdfStampEmblem.None -> preferences.edit { putString(EMBLEM, "none") }
            // A file that cannot be kept leaves the earlier choice in place.
            is PdfStampEmblem.Svg -> if (keep(value.bytes)) preferences.edit { putString(EMBLEM, "svg") } else Unit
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
        placement.reason?.let { reason = it }
        emblem = placement.emblem
        showsAppName = placement.showsAppName
    }

    private fun keep(svg: ByteArray): Boolean = runCatching {
        if (pictureFile?.contentEquals(svg) == true) return true
        picture.parentFile?.mkdirs()
        val fresh = File(picture.parentFile, picture.name + ".tmp")
        fresh.writeBytes(svg)
        if (!fresh.renameTo(picture)) {
            picture.delete()
            check(fresh.renameTo(picture))
        }
        true
    }.getOrDefault(false)

    private companion object {
        const val REASON = "signatureReason"
        const val EMBLEM = "stampEmblem"
        const val HIDES_APP_LINE = "stampHidesAppLine"
    }
}

/** An SVG file for the stamp's picture: 512 KiB at most, and only one the signing core can draw. */
object StampPicture {
    const val MAXIMUM_SIZE = 512 * 1024
    const val MIME_TYPE = "image/svg+xml"

    /** The file's bytes, or null when it is too large, unreadable or not a picture the stamp can show. */
    fun read(resolver: ContentResolver, uri: Uri): ByteArray? = try {
        // The size is asked for before the file is read; a provider that does not say is read up to the limit.
        val declared = size(resolver, uri)
        if (declared != null && declared > MAXIMUM_SIZE) null
        else resolver.openInputStream(uri)?.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(65536)
            while (output.size() <= MAXIMUM_SIZE) {
                val count = input.read(buffer)
                if (count < 0) break
                output.write(buffer, 0, count)
            }
            output.toByteArray()
        }?.takeIf { it.size <= MAXIMUM_SIZE && PdfStampEmblem.canUse(it) }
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

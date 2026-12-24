package md.moldsign.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import androidx.core.content.FileProvider
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import md.moldsign.app.ui.screens.scanIdentityPhoto
import md.moldsign.core.TravelDocumentReader.checkDigit
import java.io.File

/** Exercise the bundled OCR engine and the picker-URI path without a camera, personal data or gallery access. */
internal class IdentityScanIntegration(private val context: Context) {
    fun run(): String = runBlocking {
        val number = "A12345678"
        val birth = "951212"
        val expiry = "351217"
        val first = "IDMDA" + number + checkDigit(number) + "1234567891234<<"
        val dates = birth + checkDigit(birth) + "F" + expiry + checkDigit(expiry)
        val second = dates + "MDA" + "<".repeat(11)
        val last = checkDigit(first.drop(5) + dates.removeRange(7, 8) + "<".repeat(11))
        val lines = listOf(first, second + last, "TEST<<SAMPLE".padEnd(30, '<'))
        val image = Bitmap.createBitmap(1280, 384, Bitmap.Config.ARGB_8888)
        val directory = File(context.filesDir, "protected").apply { mkdirs() }
        val photo = File.createTempFile("synthetic-ocr", ".png", directory)
        try {
            val canvas = Canvas(image)
            canvas.drawColor(Color.WHITE)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                typeface = Typeface.MONOSPACE
                textSize = 60f
                color = Color.BLACK
            }
            lines.forEachIndexed { index, line -> canvas.drawText(line, 80f, 116f + 94f * index, paint) }
            photo.outputStream().use { check(image.compress(Bitmap.CompressFormat.PNG, 100, it)) }
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.protected-files", photo)
            val fields = checkNotNull(withTimeout(30_000L) { scanIdentityPhoto(context, uri) }) {
                "Synthetic TD1 image was not recognized"
            }
            check(fields.number == number && fields.birth == "12 12 1995" && fields.expiry == "17 12 2035")
            "PASS: identity-scan. Bundled OCR read the synthetic document and both four-digit dates."
        } finally {
            image.recycle()
            photo.delete()
        }
    }
}

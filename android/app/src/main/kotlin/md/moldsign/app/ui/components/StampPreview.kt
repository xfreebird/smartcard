package md.moldsign.app.ui.components

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.core.graphics.createBitmap
import androidx.core.graphics.withScale
import md.moldsign.core.PdfStampPlacement
import java.io.File

/**
 * The stamp for the editor, drawn by the signing core (`PdfStampPlacement.preview`) and shown with the phone's
 * PDF renderer: the reason, the picture (the coat of arms or the person's own file) and the lines are the ones a
 * signed document gets.
 */
internal object StampPreview {
    /**
     * Transparent around the drawing. Null when the core refuses the stamp (a picture or a name it cannot draw)
     * or the renderer fails: the editor then draws the lines itself. The page exists as a private temporary file
     * only while it is rendered.
     */
    fun render(cacheDir: File, placement: PdfStampPlacement, holder: String, widthPixels: Int = 960): Bitmap? {
        val file = try {
            File.createTempFile("stamp-preview-", ".pdf", cacheDir)
        } catch (_: Exception) {
            return null
        }
        return try {
            file.writeBytes(placement.preview(holder))
            val descriptor = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
            val renderer = try {
                PdfRenderer(descriptor)
            } catch (error: Exception) {
                descriptor.close()
                throw error
            }
            renderer.use {
                it.openPage(0).use { page ->
                    val bitmap = createBitmap(widthPixels, maxOf(1, widthPixels * page.height / page.width))
                    page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    bitmap
                }
            }
        } catch (_: Exception) {
            null
        } finally {
            file.delete()
        }
    }
}

/**
 * The stamp's lines where [StampPreview] has no picture of it, in the box of 240 x 96 units the signing core
 * uses (`StampPdf`): the frame around the fifth line and, with [pictured], an empty frame where the picture
 * goes, which leaves the text less room.
 */
internal fun drawStampLines(canvas: Canvas, width: Float, height: Float, lines: List<String>, pictured: Boolean) {
    val lineRoom = if (pictured) 168f else 228f
    val framedRoom = if (pictured) 158f else 164f
    canvas.withScale(width / 240f, height / 96f) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = android.graphics.Color.rgb(166, 166, 166); style = Paint.Style.STROKE; strokeWidth = .5f
        }
        drawRect(.5f, 65f, .5f + if (pictured) 168f else 174f, 86f, paint)
        if (pictured) {
            paint.pathEffect = DashPathEffect(floatArrayOf(3f, 2f), 0f)
            drawRoundRect(RectF(178f, 6f, 234f, 80f), 4f, 4f, paint)
            paint.pathEffect = null
        }
        paint.color = android.graphics.Color.BLACK
        paint.style = Paint.Style.FILL
        paint.typeface = Typeface.create("serif", Typeface.NORMAL)
        lines.take(BASELINES.size).forEachIndexed { index, line ->
            paint.textSize = if (index == 5) 7f else 13f
            val measured = paint.measureText(line)
            val room = if (index == 4) framedRoom else lineRoom
            if (measured > room) paint.textSize *= room / measured
            drawText(line, if (index == 4) 5f else 0f, BASELINES[index], paint)
        }
    }
}

private val BASELINES = floatArrayOf(14f, 29f, 44f, 59f, 80f, 94f)

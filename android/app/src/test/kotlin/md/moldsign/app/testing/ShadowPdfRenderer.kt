package md.moldsign.app.testing

import android.graphics.Bitmap
import android.graphics.Matrix
import android.graphics.Rect
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.annotation.RealObject
import org.robolectric.util.ReflectionHelpers
import org.robolectric.util.ReflectionHelpers.ClassParameter

/**
 * Robolectric has no native PDF reader. Every file opens as a document of [pages] blank A4 pages, which is what
 * the stamp editor needs to be driven: a page count and pages it can ask to be drawn.
 */
@Implements(PdfRenderer::class)
class ShadowPdfRenderer {
    @RealObject private lateinit var renderer: PdfRenderer
    private var input: ParcelFileDescriptor? = null

    @Implementation
    @Suppress("TestFunctionName", "FunctionName")
    fun __constructor__(input: ParcelFileDescriptor) {
        // Android refuses a password-protected file here.
        if (pages < 0) { input.close(); throw SecurityException("password required or incorrect password") }
        this.input = input
    }

    @Implementation
    fun getPageCount(): Int = pages

    @Implementation
    fun openPage(index: Int): PdfRenderer.Page {
        require(index in 0 until pages) { "Invalid page index" }
        return ReflectionHelpers.callConstructor(PdfRenderer.Page::class.java,
            ClassParameter.from(PdfRenderer::class.java, renderer), ClassParameter.from(Int::class.javaPrimitiveType, index))
    }

    @Implementation
    fun close() {
        input?.close()
        input = null
    }

    @Implements(PdfRenderer.Page::class)
    class ShadowPage {
        private var index = 0

        @Implementation
        @Suppress("TestFunctionName", "FunctionName")
        fun __constructor__(@Suppress("UNUSED_PARAMETER") document: PdfRenderer, index: Int) { this.index = index }

        @Implementation fun getIndex(): Int = index
        @Implementation fun getWidth(): Int = 595
        @Implementation fun getHeight(): Int = 842
        @Implementation fun render(destination: Bitmap, clip: Rect?, transform: Matrix?, mode: Int) { rendered++ }
        @Implementation fun close() {}
    }

    companion object {
        /** The page count of every document opened next; negative: a password-protected file. */
        @JvmStatic var pages = 1
        @JvmStatic var rendered = 0
    }
}

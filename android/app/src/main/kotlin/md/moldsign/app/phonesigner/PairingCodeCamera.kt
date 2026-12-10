package md.moldsign.app.phonesigner

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.RectF
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.util.Size
import android.view.Surface
import android.view.TextureView

/**
 * The camera behind the in-app scanner of a computer's connection code: a preview on [TextureView] and the
 * same frames, brightness only, through [PairingCodeDecoder]. No picture is taken and no frame is stored.
 *
 * @param onText main thread: the text of each QR code seen. It repeats while the code stays in view.
 * @param onFailure main thread: the camera cannot be used (taken by another app, removed, refused).
 */
@SuppressLint("MissingPermission") // The scanner screen opens the camera only after CAMERA was granted.
internal class PairingCodeCamera(
    context: Context,
    private val onText: (String) -> Unit,
    private val onFailure: () -> Unit,
) {
    private val manager = context.applicationContext.getSystemService(CameraManager::class.java)
    private val thread = HandlerThread("pairing-code-camera").apply { start() }
    private val handler = Handler(thread.looper)
    private val main = Handler(Looper.getMainLooper())
    private val decoder = PairingCodeDecoder()
    private var luminance = ByteArray(0)
    private var view: TextureView? = null
    private var size = Size(640, 480)
    private var device: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var frames: ImageReader? = null
    @Volatile private var closed = false

    /** Width : height of the frames as the sensor delivers them (landscape). */
    val aspectRatio: Float get() = size.width.toFloat() / size.height

    fun attach(view: TextureView) {
        this.view = view
        view.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
            override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) = open(texture, width, height)
            override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) = transform(width, height)
            override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean { close(); return true }
            override fun onSurfaceTextureUpdated(texture: SurfaceTexture) = Unit
        }
        view.surfaceTexture?.takeIf { view.isAvailable }?.let { open(it, view.width, view.height) }
    }

    fun close() {
        if (closed) return
        closed = true
        handler.post {
            runCatching { session?.close() }
            runCatching { device?.close() }
            runCatching { frames?.close() }
            thread.quitSafely()
        }
    }

    private fun fail() {
        if (closed) return
        close()
        main.post(onFailure)
    }

    private fun open(texture: SurfaceTexture, width: Int, height: Int) {
        if (closed || manager == null) return fail()
        try {
            val id = manager.cameraIdList.firstOrNull {
                manager.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_BACK
            } ?: manager.cameraIdList.firstOrNull() ?: return fail()
            val streams = manager.getCameraCharacteristics(id).get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP) ?: return fail()
            size = frameSize(streams.getOutputSizes(SurfaceTexture::class.java).orEmpty().toList(),
                streams.getOutputSizes(ImageFormat.YUV_420_888).orEmpty().toList()) ?: return fail()
            texture.setDefaultBufferSize(size.width, size.height)
            transform(width, height)
            val reader = ImageReader.newInstance(size.width, size.height, ImageFormat.YUV_420_888, 2)
            reader.setOnImageAvailableListener(::read, handler)
            frames = reader
            val preview = Surface(texture)
            manager.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    device = camera
                    if (closed) camera.close() else start(camera, preview, reader.surface)
                }
                override fun onDisconnected(camera: CameraDevice) { camera.close(); fail() }
                override fun onError(camera: CameraDevice, error: Int) { camera.close(); fail() }
            }, handler)
        } catch (_: CameraAccessException) {
            fail()
        } catch (_: SecurityException) {
            fail()
        } catch (_: IllegalArgumentException) {
            fail()
        }
    }

    @Suppress("DEPRECATION") // The list form of createCaptureSession is the one API 26 has.
    private fun start(camera: CameraDevice, preview: Surface, analysis: Surface) {
        try {
            camera.createCaptureSession(listOf(preview, analysis), object : CameraCaptureSession.StateCallback() {
                override fun onConfigured(configured: CameraCaptureSession) {
                    if (closed) return configured.close()
                    session = configured
                    try {
                        val request = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                            addTarget(preview)
                            addTarget(analysis)
                            set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                        }
                        configured.setRepeatingRequest(request.build(), null, handler)
                    } catch (_: CameraAccessException) {
                        fail()
                    } catch (_: IllegalStateException) {
                        fail()
                    }
                }
                override fun onConfigureFailed(failed: CameraCaptureSession) = fail()
            }, handler)
        } catch (_: CameraAccessException) {
            fail()
        } catch (_: IllegalStateException) {
            fail()
        }
    }

    /** One frame: its brightness plane is copied out, searched for a code and dropped. */
    private fun read(source: ImageReader) {
        val image = try { source.acquireLatestImage() } catch (_: IllegalStateException) { null } ?: return
        val text = try {
            val plane = image.planes[0]
            val width = image.width
            val height = image.height
            if (luminance.size != width * height) luminance = ByteArray(width * height)
            val buffer = plane.buffer
            val stride = plane.rowStride
            for (row in 0 until height) {
                if (row * stride >= buffer.limit()) break
                buffer.position(row * stride)
                buffer.get(luminance, row * width, minOf(width, buffer.remaining()))
            }
            decoder.decode(luminance, width, height)
        } catch (_: RuntimeException) {
            null
        } finally {
            image.close()
        }
        if (text != null && !closed) main.post { if (!closed) onText(text) }
    }

    /** Keeps the picture upright and undistorted when the screen is rotated (the view does not do it for Camera2). */
    private fun transform(viewWidth: Int, viewHeight: Int) {
        val target = view ?: return
        val rotation = target.display?.rotation ?: Surface.ROTATION_0
        val matrix = Matrix()
        val centerX = viewWidth / 2f
        val centerY = viewHeight / 2f
        if (rotation == Surface.ROTATION_90 || rotation == Surface.ROTATION_270) {
            val viewRect = RectF(0f, 0f, viewWidth.toFloat(), viewHeight.toFloat())
            val bufferRect = RectF(0f, 0f, size.height.toFloat(), size.width.toFloat())
            bufferRect.offset(centerX - bufferRect.centerX(), centerY - bufferRect.centerY())
            matrix.setRectToRect(viewRect, bufferRect, Matrix.ScaleToFit.FILL)
            val scale = maxOf(viewHeight.toFloat() / size.height, viewWidth.toFloat() / size.width)
            matrix.postScale(scale, scale, centerX, centerY)
            matrix.postRotate(90f * (rotation - 2), centerX, centerY)
        } else if (rotation == Surface.ROTATION_180) {
            matrix.postRotate(180f, centerX, centerY)
        }
        target.setTransform(matrix)
    }

    companion object {
        /**
         * The frame size for preview and decoding: 4:3, as large as a QR code on a monitor needs and no larger,
         * so that decoding keeps up with the camera.
         */
        internal fun frameSize(preview: List<Size>, analysis: List<Size>): Size? {
            val common = preview.filter { it in analysis }
            val fourByThree = common.filter { it.width * 3 == it.height * 4 }
            return fourByThree.filter { it.width in 640..1600 }.maxByOrNull { it.width }
                ?: fourByThree.minByOrNull { kotlin.math.abs(it.width - 1280) }
                ?: common.minByOrNull { kotlin.math.abs(it.width - 1280) }
        }
    }
}

package md.moldsign.app.ui.screens

import android.content.Context
import android.graphics.BitmapFactory
import android.media.ExifInterface
import android.net.Uri
import android.util.Size
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.core.CameraSelector
import androidx.camera.core.ExperimentalGetImage
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import md.moldsign.app.R
import java.io.ByteArrayOutputStream
import kotlin.coroutines.resume

private fun Text.identityScan(): IdentityScan? {
    val lines = textBlocks.flatMap { block -> block.lines.map { it.text } }
    return IdentityScan.recognize(lines)
}

/** Process only the item returned by the platform picker. Never grant library-wide access. */
internal suspend fun scanIdentityPhoto(context: Context, uri: Uri): List<String>? =
    withContext(Dispatchers.IO) {
        if (uri.scheme != "content") return@withContext null
        // Inspect and decode exactly the same bytes. A provider can change what it
        // returns between calls, including the encoded dimensions.
        val bytes = context.contentResolver.openInputStream(uri)?.use { stream ->
            val output = ByteArrayOutputStream()
            val block = ByteArray(64 * 1024)
            while (true) {
                val count = stream.read(block)
                if (count <= 0) break
                if (output.size() + count > 20 * 1024 * 1024) return@withContext null
                output.write(block, 0, count)
            }
            output.toByteArray()
        } ?: return@withContext null
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true; inSampleSize = 1 }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        if (options.outWidth !in 1..32768 || options.outHeight !in 1..32768 ||
            options.outWidth.toLong() * options.outHeight > 120_000_000L) return@withContext null
        options.inJustDecodeBounds = false
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > 2400) {
            options.inSampleSize = options.inSampleSize * 2
        }
        val rotation = bytes.inputStream().use {
            ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        }
        val degrees = when (rotation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> 90
            ExifInterface.ORIENTATION_ROTATE_180 -> 180
            ExifInterface.ORIENTATION_ROTATE_270 -> 270
            else -> 0
        }
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
            ?: return@withContext null
        TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS).use { recognizer ->
            suspendCancellableCoroutine { continuation ->
                recognizer.process(InputImage.fromBitmap(bitmap, degrees)).addOnCompleteListener { task ->
                    continuation.resume(if (task.isSuccessful) task.result.textBlocks.flatMap { block -> block.lines.map { it.text } } else null)
                }
            }
        }
    }

/** Only one frame is in flight. Release its proxy after ML Kit has finished using the image. */
@androidx.annotation.OptIn(ExperimentalGetImage::class)
@Composable
internal fun IdentityCamera(onScan: (IdentityScan) -> Unit, onFailure: () -> Unit, onCAN: ((String) -> Unit)? = null) {
    if (onCAN == null) {
        CardCamera(Text::identityScan, R.string.eidui_position, onScan, onFailure)
        return
    }
    val previous = remember { androidx.compose.runtime.mutableStateOf<String?>(null) }
    CardCamera(recognize = { text ->
        val fields = text.identityScan()
        val code = registrationCAN(text.textBlocks.flatMap { block -> block.lines.map { it.text } })
        val confirmed = code?.takeIf { it == previous.value }
        previous.value = code
        if (fields != null || confirmed != null) fields to confirmed else null
    }, hint = R.string.identity_scan_either, onScan = { (fields, number) ->
        if (fields != null) onScan(fields) else if (number != null) onCAN(number)
    }, onFailure = onFailure)
}

@androidx.annotation.OptIn(ExperimentalGetImage::class)
@Composable
internal fun <T : Any> CardCamera(recognize: (Text) -> T?, hint: Int, onScan: (T) -> Unit, onFailure: () -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val scan by rememberUpdatedState(onScan)
    val failure by rememberUpdatedState(onFailure)
    val previewView = remember(context) {
        PreviewView(context).apply { implementationMode = PreviewView.ImplementationMode.COMPATIBLE }
    }
    DisposableEffect(owner, previewView) {
        var active = true
        var provider: ProcessCameraProvider? = null
        val preview = Preview.Builder().build().apply { setSurfaceProvider(previewView.surfaceProvider) }
        // Keep enough horizontal pixels for thirty MRZ characters in portrait.
        val resolution = ResolutionStrategy(Size(1280, 960), ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER)
        val analysis = ImageAnalysis.Builder()
            .setResolutionSelector(ResolutionSelector.Builder().setResolutionStrategy(resolution).build())
            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
        val main = ContextCompat.getMainExecutor(context)
        val recognizer = try {
            TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        } catch (_: Exception) {
            // Initialization can fail before the asynchronous camera listener.
            // Keep manual entry and the photo picker available instead of crashing.
            failure()
            return@DisposableEffect onDispose { }
        }
        val camera = ProcessCameraProvider.getInstance(context)
        camera.addListener({
            if (active) {
                try {
                    val lifecycleCamera = camera.get()
                    provider = lifecycleCamera
                    analysis.setAnalyzer(main) { proxy ->
                        val image = proxy.image
                        if (!active || image == null) {
                            proxy.close()
                        } else {
                            try {
                                val input = InputImage.fromMediaImage(image, proxy.imageInfo.rotationDegrees)
                                recognizer.process(input).addOnCompleteListener { task ->
                                    proxy.close()
                                    if (active) {
                                        if (!task.isSuccessful) {
                                            active = false
                                            failure()
                                        } else recognize(task.result)?.let {
                                            active = false
                                            scan(it)
                                        }
                                    }
                                }
                            } catch (_: Exception) {
                                proxy.close()
                                active = false
                                failure()
                            }
                        }
                    }
                    lifecycleCamera.bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, preview, analysis)
                } catch (_: Exception) {
                    active = false
                    failure()
                }
            }
        }, main)
        onDispose {
            active = false
            analysis.clearAnalyzer()
            provider?.unbind(preview, analysis)
            recognizer.close()
        }
    }
    Box(Modifier.fillMaxWidth().aspectRatio(1.1f).clip(RoundedCornerShape(20.dp)), Alignment.Center) {
        AndroidView(factory = { previewView }, modifier = Modifier.fillMaxSize())
        Box(Modifier.fillMaxWidth(.94f).aspectRatio(4.5f).border(2.dp, Color.Yellow, RoundedCornerShape(10.dp)))
    }
    Text(stringResource(hint), textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium)
}

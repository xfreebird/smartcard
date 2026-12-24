package md.moldsign.app.ui.screens

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.Verified
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import md.moldsign.app.DemoMode
import md.moldsign.app.R
import md.moldsign.app.hostActivity
import md.moldsign.app.infrastructure.demo.DemoFixtures
import md.moldsign.core.CertificateSummary
import md.moldsign.core.IdentityDocument

/** Only the two fictional identities shared by the built-in demo and screenshot wallet.
 * No personal data, encoded card image, or certificate bytes are used to create the sample. */
internal class DemoIdentity private constructor(val certificate: CertificateSummary, private val second: Boolean) {
    val document = IdentityDocument(
        documentNumber = if (second) "EA000002" else "EA000001",
        surname = certificate.nameParts.first, givenNames = certificate.nameParts.second,
        nationality = "MDA", issuingState = "MDA", sex = if (second) "F" else "M",
        birthDate = "900915", expiryDate = "350513",
        portrait = byteArrayOf(), personalNumber = if (second) "TEST-02" else "TEST-01",
        birthPlace = if (second) "Bălți" else "Chișinău",
        address = if (second) "Strada Exemplu 2, Bălți" else "Strada Exemplu 1, Chișinău",
    )
    val portrait by lazy { illustration(second).asImageBitmap() }

    companion object {
        fun sample(card: CertificateSummary?): DemoIdentity? {
            if (card == null || card.der != null) return null
            val index = DemoFixtures.certificates.indexOfFirst { it.nameParts == card.nameParts }
            return if (index < 0) null else DemoIdentity(card, index == 1)
        }
    }
}

/** A flat illustrated avatar, deliberately distinct from an actual chip photograph. */
private fun illustration(second: Boolean): Bitmap {
    val bitmap = Bitmap.createBitmap(180, 240, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    val hair = if (second) 0xff59302c.toInt() else 0xff253049.toInt()
    val skin = if (second) 0xffffccad.toInt() else 0xffe6aa88.toInt()
    val shade = if (second) 0xffdc9576.toInt() else 0xffbe7659.toInt()
    fun shape(color: Int, path: Path.() -> Unit) {
        paint.color = color
        canvas.drawPath(Path().apply(path), paint)
    }
    canvas.drawColor(if (second) 0xffe3f3ed.toInt() else 0xffdbe7fd.toInt())
    paint.color = hair
    canvas.drawRoundRect(32f, 23f, 148f, if (second) 186f else 117f, 56f, 56f, paint)
    paint.color = shade
    canvas.drawRoundRect(69f, 129f, 111f, 204f, 20f, 20f, paint)
    shape(if (second) 0xff197973.toInt() else 0xff344fa7.toInt()) {
        moveTo(6f, 240f)
        quadTo(12f, 181f, 69f, 174f)
        quadTo(90f, 207f, 111f, 174f)
        quadTo(168f, 181f, 174f, 240f)
    }
    paint.color = skin
    for (x in listOf(43f, 137f)) canvas.drawCircle(x, 107f, 11f, paint)
    canvas.drawRoundRect(43f, 47f, 137f, 163f, 47f, 47f, paint)
    shape(hair) {
        moveTo(38f, 99f)
        quadTo(32f, 27f, 90f, 26f)
        quadTo(146f, 32f, 142f, 99f)
        quadTo(125f, 87f, 110f, 57f)
        quadTo(96f, 77f, 51f, 79f)
    }
    for (x in listOf(69f, 111f)) {
        canvas.drawCircle(x, 104f, 4f, paint)
        canvas.drawRoundRect(x - 10, 90f, x + 10, 94f, 2f, 2f, paint)
    }
    paint.color = shade
    canvas.drawRoundRect(85f, 116f, 95f, 121f, 3f, 3f, paint)
    shape(0xff943f48.toInt()) {
        moveTo(75f, 132f)
        quadTo(90f, 139f, 105f, 132f)
        quadTo(90f, 153f, 75f, 132f)
    }
    return bitmap
}

/** No real identity-management, biometric, file, or camera actions are mounted in demo. */
@Composable
internal fun DemoIdentityDialog(sample: DemoIdentity, onDismiss: () -> Unit) {
    var expanded by remember(sample) { mutableStateOf(false) }
    val capture = DemoMode.screenshotCapture(LocalContext.current.hostActivity()?.intent)
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        IdentityDialogBars()
        Surface(Modifier.fillMaxSize().testTag("demo.identity")) {
            Column(Modifier.fillMaxSize().safeDrawingPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
                Row(Modifier.widthIn(max = 608.dp).fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.card_details_title), Modifier.weight(1f),
                        style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                    CardCloseButton(onDismiss, Modifier.testTag("demo.identity.close"))
                }
                Column(Modifier.widthIn(max = 608.dp).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (!capture) {
                        Text(stringResource(R.string.demo_card_source), style = MaterialTheme.typography.labelLarge,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    IdentityPreview(sample.document, saved = false, illustration = sample.portrait)
                    Row(Modifier.fillMaxWidth().clickable { expanded = !expanded }.padding(16.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Outlined.Verified, null)
                        Text(stringResource(R.string.eidui_certificate_heading), Modifier.weight(1f))
                        Icon(if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, null)
                    }
                    if (expanded) CardDetails(sample.certificate, copyable = false)
                    Spacer(Modifier.height(12.dp))
                }
            }
        }
    }
}

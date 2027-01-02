package md.moldsign.app.ui.screens

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import md.moldsign.app.R
import md.moldsign.app.hostActivity
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.ui.components.AccessNumberField
import md.moldsign.core.CertificateSummary
import md.moldsign.core.RomanianCEI
import md.moldsign.core.RomanianCeiError
import md.moldsign.core.RomanianImages

/**
 * The details of a Romanian identity card, in the place where a Moldovan card's details are read: the card's
 * access number (typed, scanned, or the one this device keeps) opens the holder's data, photo and handwritten
 * signature. No PIN is asked for. The card is read in the reader that holds it, or held to the phone. A card
 * that does not give them through the reader says so by refusing: the form then gives way to one sentence about
 * where they are read instead, and the number is not called wrong. [onDone] returns to the card's page; it is
 * called with what was read when the person only looks.
 */
@Composable
internal fun ColumnScope.ReadRomanianCard(vm: MainViewModel, card: CertificateSummary?, onDismiss: () -> Unit, initialCAN: String = "",
                                          computer: String? = null, share: ((ByteArray) -> Unit)? = null, onDone: () -> Unit) {
    val context = LocalContext.current
    val activity = context.hostActivity() as? FragmentActivity
    val status by vm.status.collectAsStateWithLifecycle()
    val working by vm.working.collectAsStateWithLifecycle()
    val shown by vm.ceiImages.collectAsStateWithLifecycle()
    val saved by vm.savedDetailIds.collectAsStateWithLifecycle()
    val savedInk by vm.savedInkIds.collectAsStateWithLifecycle()
    var registered by remember { mutableStateOf<CertificateSummary?>(null) }
    val current = card ?: registered
    val images = shown?.takeIf { share == null && current != null && it.certificate.der.contentEquals(current.der) }
    val method by vm.signingMethod.collectAsStateWithLifecycle()
    var number by remember(card?.sha1Hex) { mutableStateOf(initialCAN) }
    // The number this device keeps for the card, read off the main thread; what the person typed meanwhile stays.
    LaunchedEffect(card?.sha1Hex) {
        val kept = withContext(Dispatchers.IO) { vm.keptAccessNumber(card) }
        if (kept != null && number.isEmpty()) number = kept
    }
    var scanning by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableIntStateOf(0) }
    // This card, in this reader, did not give its photo and signature. Held to the phone it is asked again.
    var readerRefused by remember(card?.sha1Hex, method) { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val idle = !busy && !working && !status.busy && !vm.demoMode
    if (scanning) {
        AccessNumberScanner(onScan = { number = it; scanning = false }, onClose = { scanning = false })
        return
    }

    fun run(failure: Int, operation: suspend () -> Boolean) {
        error = 0
        busy = true
        scope.launch {
            try {
                if (!operation()) error = failure
            } catch (e: CancellationException) {
                throw e
            } catch (_: RomanianCeiError.ContactlessOnly) {
                // Not a failure of the number or of the card: nothing is called wrong and nothing is forgotten.
                readerRefused = true
            } catch (_: Exception) {
                error = failure
            } finally { busy = false }
        }
    }

    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.card_details_title), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.Bold)
        CardCloseButton(onDismiss)
    }
    Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 16.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
        if (computer != null) {
            Text(computer, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
            Text(stringResource(R.string.ro_phone_share), textAlign = TextAlign.Center)
        }
        Text(current?.commonName ?: stringResource(R.string.ro_card_name), style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
        if (images == null && readerRefused) {
            Text(stringResource(R.string.ro_images_nfc_only), style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center,
                modifier = Modifier.testTag("card.romanianNfcOnly"))
            OutlinedButton(onClick = onDone, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                Text(stringResource(R.string.ro_done))
            }
        } else if (images == null) {
            Text(stringResource(R.string.ro_images_hint), style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            AccessNumberField(number, { number = it }, onScan = { scanning = true }, enabled = idle, imeAction = ImeAction.Done)
            if (busy) CircularProgressIndicator()
            if (error != 0) Text(stringResource(error), color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center)
            Button(onClick = { run(R.string.ro_images_failed) {
                vm.readRomanianImages(number, current, registration = current == null, share = share).also { success ->
                    if (success) { registered = vm.ceiImages.value?.certificate; number = "" }
                }
            } },
                enabled = idle && RomanianCEI.accepts(number),
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("card.readRomanian")) {
                Text(stringResource(if (share == null) R.string.ro_read_images else R.string.computer_preview_share))
            }
        } else {
            RomanianImagesPreview(images)
            if (busy) CircularProgressIndicator()
            if (error != 0) Text(stringResource(error), color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center)
            if (images.handwriting != null && images.certificate.sha1Hex !in savedInk) Text(stringResource(R.string.ro_private), style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            val inkSaved = images.certificate.sha1Hex in savedInk
            val photoSaved = images.certificate.sha1Hex in saved
            val savedLabel = when {
                inkSaved && photoSaved -> R.string.ro_both_saved
                inkSaved -> R.string.ro_ink_saved
                photoSaved -> R.string.ro_photo_saved
                else -> null
            }
            savedLabel?.let {
                Text(stringResource(it), color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            }
            if (images.handwriting != null && vm.identityVaultAvailable && !inkSaved) {
                OutlinedButton(onClick = { run(R.string.ro_saved_error) { activity != null && vm.saveInk(activity, images.certificate) } },
                    enabled = idle, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("card.saveInk")) {
                    Text(stringResource(R.string.ro_save_ink))
                }
            }
            if (images.document != null && vm.identityVaultAvailable && !photoSaved) Button(
                onClick = { run(R.string.ro_saved_error) { activity != null && vm.saveCei(activity) } },
                enabled = idle, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("card.saveRomanian")) {
                Text(stringResource(R.string.ro_save_photo))
            }
            OutlinedButton(onClick = onDone, enabled = !busy, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                Text(stringResource(R.string.ro_done))
            }
        }
    }
}

/** The holder's data and photo as for any card, and below them the handwritten signature the card carries. */
@Composable
internal fun RomanianImagesPreview(images: RomanianImages, showDocument: Boolean = true) {
    val context = LocalContext.current
    val document = images.document
    if (showDocument && document != null) IdentityPreview(document, saved = false)
    val handwriting = images.handwriting
    val signature by produceState<android.graphics.Bitmap?>(null, images) {
        value = handwriting?.let { decodePortrait(context, it) }
    }
    if (handwriting != null) {
        Text(stringResource(R.string.ro_handwriting), style = MaterialTheme.typography.titleSmall)
        signature?.let {
            Image(it.asImageBitmap(), stringResource(R.string.ro_handwriting), Modifier.heightIn(max = 100.dp).testTag("card.handwriting"))
        }
    } else if (document != null) {
        Text(stringResource(R.string.ro_no_handwriting), style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

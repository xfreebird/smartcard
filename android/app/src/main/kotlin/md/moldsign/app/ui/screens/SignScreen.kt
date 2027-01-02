package md.moldsign.app.ui.screens

import md.moldsign.app.hostActivity
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.Badge
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.IconButton
import androidx.compose.foundation.clickable
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.rounded.Draw
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.draganddrop.DragAndDropEvent
import androidx.compose.ui.draganddrop.DragAndDropTarget
import androidx.compose.foundation.draganddrop.dragAndDropTarget
import androidx.compose.ui.draganddrop.toAndroidDragEvent
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import md.moldsign.app.presentation.MainViewModel
import md.moldsign.app.R
import md.moldsign.app.presentation.statusLabel
import md.moldsign.app.presentation.stepText
import md.moldsign.app.ui.components.CardWallet
import md.moldsign.app.ui.components.DocumentAddTile
import md.moldsign.app.ui.features.DocumentList
import md.moldsign.app.ui.components.DocumentPickZone
import md.moldsign.app.ui.theme.LocalStatusColors
import md.moldsign.app.ui.theme.Tokens
import md.moldsign.core.SigningStep

/** A document-first journey with one persistent next action and secondary method selection. */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
fun SignScreen(vm: MainViewModel, padding: PaddingValues, onOpenCard: () -> Unit, onOpenDocuments: () -> Unit, expanded: Boolean = false,
               onOpenTokenPins: () -> Unit = {}) {
    val context = LocalContext.current
    val signDropTarget = remember(vm) {
        object : DragAndDropTarget {
            override fun onDrop(event: DragAndDropEvent): Boolean {
                val native = event.toAndroidDragEvent()
                val uris = native.clipData?.let { clip -> (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri } }.orEmpty()
                if (uris.isEmpty()) return false
                val permission = context.hostActivity()?.requestDragAndDropPermissions(native)
                vm.receiveDroppedForSigning(uris) { permission?.release() }
                return true
            }
        }
    }
    val liveStatus by vm.status.collectAsStateWithLifecycle()
    val captureIntent = context.hostActivity()?.intent
    val captureStep = if (md.moldsign.app.DemoMode.screenshotCapture(captureIntent))
        SigningStep.entries.firstOrNull { it.name == captureIntent?.getStringExtra("capture_step") } else null
    val status = if (captureStep != null) liveStatus.copy(light = md.moldsign.core.StatusLight.Busy, busy = true) else liveStatus
    val signedResults by vm.signedResults.collectAsStateWithLifecycle()
    val signedCard by vm.signedCardForDetails.collectAsStateWithLifecycle()
    val pinSave by vm.pendingPinSave.collectAsStateWithLifecycle()
    var addingDetailsFor by remember { mutableStateOf<String?>(null) }
    addingDetailsFor?.let { id ->
        IdentityDetailsSheet(vm, id) { addingDetailsFor = null }
    }
    val items by vm.signItems.collectAsStateWithLifecycle()
    val liveProgress by vm.progress.collectAsStateWithLifecycle()
    val liveWorking by vm.working.collectAsStateWithLifecycle()
    val progress = captureStep ?: liveProgress
    val working = liveWorking || captureStep != null
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { vm.addForSigning(it) }
    val method by vm.signingMethod.collectAsStateWithLifecycle()
    val signCards by vm.signCards.collectAsStateWithLifecycle()
    val canSign = items.isNotEmpty() && signCards.canSign && !status.busy && !working
    val pick = { picker.launch(arrayOf("*/*")) }
    var editingStamp by remember { mutableStateOf<md.moldsign.app.application.SignItem?>(null) }
    var editingBatchStamp by remember { mutableStateOf(false) }
    var previewOpened by remember { mutableStateOf(false) }
    LaunchedEffect(items) {
        if (!previewOpened && md.moldsign.app.DemoMode.stampPreview && items.isNotEmpty()) {
            previewOpened = true
            editingStamp = items.first()
        }
    }
    val holder = signCards.selected.certificate
    // A Romanian identity card carries its holder's handwritten signature: one more picture a stamp can show.
    val romanianCard = holder?.takeIf { it.isRomanianCEI && !vm.demoMode }
    val shownImages by vm.ceiImages.collectAsStateWithLifecycle()
    val savedInk by vm.savedInkIds.collectAsStateWithLifecycle()
    var handwritingFor by remember { mutableStateOf<md.moldsign.app.application.SignItem?>(null) }
    handwritingFor?.let { item ->
        val images = shownImages?.takeIf { romanianCard != null && it.handwriting != null && it.certificate.der.contentEquals(romanianCard.der) }
        if (romanianCard == null) LaunchedEffect(Unit) { handwritingFor = null }
        else if (images != null) LaunchedEffect(images) {
            // Read or unlocked: the signature goes to the editor, where it is placed like any stamp.
            val placement = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
                runCatching { images.handwriting?.let(md.moldsign.app.application.StampRaster::decode)?.let(images::placement) }.getOrNull()
            }
            handwritingFor = null
            if (placement != null) { editingBatchStamp = false; editingStamp = item.copy(stamp = placement) }
        } else if (romanianCard.sha1Hex in savedInk) LaunchedEffect(romanianCard.sha1Hex, item) {
            val activity = context.hostActivity() as? androidx.fragment.app.FragmentActivity
            try {
                if (activity == null || !vm.unlockInk(activity, romanianCard)) handwritingFor = null
            } catch (error: kotlinx.coroutines.CancellationException) { throw error }
            catch (_: Exception) { handwritingFor = null }
        } else IdentityDetailsSheet(vm, romanianCard.sha1Hex) { handwritingFor = null }
    }
    if (editingStamp?.stamp?.isHandwritten == true && vm.handwritingOf(romanianCard) == null) {
        LaunchedEffect(Unit) { editingStamp = null }
    } else editingStamp?.let { item -> PdfStampEditor(item, holder = holder?.commonName.orEmpty(), onDismiss = { editingStamp = null },
        onSave = { stamp -> if (editingBatchStamp) vm.setBatchStamp(item, stamp) else vm.setStamp(item, stamp); editingStamp = null }, requester = if (editingBatchStamp) stringResource(R.string.batch_stamp) else null, onBatch = if (editingBatchStamp) null else { stamp -> vm.setBatchStamp(item, stamp) },
        romanian = holder?.isRomanianCEI == true,
        onHandwriting = if (romanianCard != null && !editingBatchStamp && item.stamp?.isHandwritten != true) ({ editingStamp = null; handwritingFor = item }) else null) }

    val documentContent: @Composable () -> Unit = {
        Column {
            Column(Modifier, verticalArrangement = Arrangement.spacedBy(Tokens.S3)) {
                if (items.isEmpty()) {
                    DocumentPickZone(onPick = pick, compact = LocalConfiguration.current.screenHeightDp < 400)
                } else {
                    DocumentList(items, onFormat = vm::setFormat, onRemove = vm::remove, onRetry = vm::retry, retryEnabled = !working, onStamp = { editingBatchStamp = false; editingStamp = it }, onBatchStamp = { editingBatchStamp = true; editingStamp = it }, onRemoveGroup = vm::removeGroup, certificate = holder,
                        onHandwriting = if (romanianCard != null && !working) ({ handwritingFor = it }) else null)
                    TextButton(onClick = pick, modifier = Modifier.testTag("sign.addFiles")) {
                        Text(stringResource(R.string.guided_add))
                    }
                }
            }
        }
    }

    val resultContent: @Composable () -> Unit = {
        val context = LocalContext.current
        if (signedResults.isNotEmpty()) {
            var inspecting by remember { mutableStateOf<Pair<String, android.net.Uri>?>(null) }
            inspecting?.let { (name, uri) ->
                SavedDocumentDetails(vm, name, uri.toString()) { inspecting = null }
            }
            Column(Modifier.fillMaxWidth()
                .background(MaterialTheme.colorScheme.surfaceContainerLow, RoundedCornerShape(20.dp)).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(Tokens.S3)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.CheckCircle, contentDescription = null, tint = LocalStatusColors.current.success)
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.saved_signed), style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier.weight(1f))
                    IconButton(onClick = vm::clearSignedResults, enabled = !working,
                        modifier = Modifier.testTag("sign.clearResults")) {
                        Icon(Icons.Outlined.Close, contentDescription = stringResource(R.string.results_clear))
                    }
                }
                Column(Modifier.fillMaxWidth()) {
                    signedResults.forEachIndexed { index, (name, uri) ->
                        if (index > 0) HorizontalDivider()
                        Row(Modifier.fillMaxWidth().clickable(onClickLabel = stringResource(R.string.action_open)) {
                            context.openDocument(uri, name)
                        }.heightIn(min = 60.dp), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Outlined.Description, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                            Spacer(Modifier.width(12.dp))
                            Text(name, modifier = Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge,
                                maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.MiddleEllipsis)
                            SignaturesButton { inspecting = name to uri }
                            if (uri.scheme == "content") DocumentShareButton(uri, name)
                        }
                    }
                }
                Text(stringResource(R.string.results_hint), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                OutlinedButton(onClick = onOpenDocuments, modifier = Modifier.fillMaxWidth()) {
                    Icon(Icons.Outlined.FolderOpen, contentDescription = null)
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.results_documents))
                }
                signedCard?.takeIf { !working && !status.busy && pinSave == null }?.let { id ->
                    Text(stringResource(R.string.eidui_signed_card_hint),
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    FilledTonalButton(onClick = { addingDetailsFor = id },
                        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("sign.addCardDetails")) {
                        Icon(Icons.Outlined.Badge, contentDescription = null, modifier = Modifier.size(20.dp))
                        Spacer(Modifier.width(8.dp))
                        Text(stringResource(R.string.eidui_signed_card_add))
                    }
                }
            }
        }
    }

    val heightDp = androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp
    val landscapeHome = items.isEmpty() && expanded && heightDp < 500
    val shortHome = landscapeHome && heightDp < 400
    Column(Modifier.fillMaxSize().padding(padding).semantics { testTagsAsResourceId = true }
        .dragAndDropTarget(shouldStartDragAndDrop = { true }, target = signDropTarget), horizontalAlignment = Alignment.CenterHorizontally) {
        Column(Modifier.weight(1f).widthIn(max = 608.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = if (items.isEmpty() && !expanded) 16.dp else 24.dp, vertical = if (shortHome) 2.dp else if (items.isEmpty() && (!expanded || landscapeHome)) 8.dp else 24.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            if (working) StepCard(progress, modifier = Modifier)
            resultContent()
            if (items.isEmpty()) {
                if (signedResults.isEmpty()) SigningMethodPicker(vm, onOpenCard = onOpenCard, onOpenTokenPins = onOpenTokenPins)
            } else {
                Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(stringResource(R.string.guided_ready), style = MaterialTheme.typography.headlineLarge,
                        fontWeight = androidx.compose.ui.text.font.FontWeight.Bold)
                    Text(stringResource(R.string.guided_ready_body), style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.testTag("sign.nextStep"))
                }
                documentContent()
                SigningMethodPicker(vm, onOpenCard = onOpenCard, compact = true, onOpenTokenPins = onOpenTokenPins)
            }
        }
        androidx.compose.material3.Surface(color = MaterialTheme.colorScheme.surface.copy(alpha = 0.96f)) {
            Column(Modifier.widthIn(max = 608.dp).fillMaxWidth().padding(horizontal = 24.dp, vertical = if (shortHome) 6.dp else 12.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (items.isNotEmpty()) Text(when {
                    signCards.waitingForCard -> stringResource(R.string.home_card_insert)
                    !signCards.canSign -> statusLabel(context, status)
                    method == MainViewModel.SigningMethod.NFC -> stringResource(R.string.guided_next_nfc)
                    else -> stringResource(R.string.guided_next_reader)
                },
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                Button(onClick = { if (items.isEmpty()) pick() else vm.sign() },
                    enabled = if (items.isEmpty()) !working else canSign,
                    shape = RoundedCornerShape(28.dp),
                    modifier = Modifier.fillMaxWidth().heightIn(min = if (shortHome) 48.dp else 56.dp).testTag(if (items.isEmpty()) "sign.pickFiles" else "sign.submit")) {
                    Text(stringResource(if (items.isEmpty()) R.string.guided_choose else R.string.guided_continue), style = MaterialTheme.typography.titleMedium)
                }
            }
        }
    }
}

@Composable
private fun SignBlockedHint(text: String) {
    Row(Modifier.fillMaxWidth().padding(horizontal = Tokens.S1), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.Info, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(Tokens.S2))
        Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** StepProgress collapsed to the active step (docs/10 §3, phones). */
@Composable
private fun StepCard(step: SigningStep, modifier: Modifier = Gutter) {
    val context = LocalContext.current
    val captureIntent = context.hostActivity()?.intent
    val captureProgress = md.moldsign.app.DemoMode.screenshotCapture(captureIntent) && captureIntent?.hasExtra("capture_step") == true
    val capturePosition = remember { BringIntoViewRequester() }
    LaunchedEffect(captureProgress, step) {
        if (captureProgress) {
            androidx.compose.runtime.withFrameNanos { }
            capturePosition.bringIntoView()
            android.util.Log.i("MoldSignDemo", "capture-scroll-ready:sign")
        }
    }
    Card(
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.secondaryContainer),
        shape = RoundedCornerShape(Tokens.RadiusCard),
        modifier = modifier.fillMaxWidth().bringIntoViewRequester(capturePosition),
    ) {
        Row(Modifier.padding(Tokens.S4), verticalAlignment = Alignment.CenterVertically) {
            CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.5.dp)
            Spacer(Modifier.width(Tokens.S3))
            Text(stepText(context, step), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSecondaryContainer)
        }
    }
}

/** Verifică: pick a signed PDF / XAdES and validate (the validator is AND-01). */

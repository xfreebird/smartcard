package md.moldsign.app.ui.screens

import android.graphics.Bitmap
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.VerticalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import md.moldsign.app.R
import md.moldsign.app.application.SignItem
import md.moldsign.app.application.StampPreferences
import md.moldsign.app.presentation.StampEditorState
import md.moldsign.app.ui.features.StampPreview
import md.moldsign.app.ui.features.drawStampLines
import md.moldsign.app.ui.features.SignatureReasonPicker
import md.moldsign.app.ui.features.StampAppLineSwitch
import md.moldsign.app.ui.features.StampPicturePicker
import md.moldsign.core.PdfPageSize
import md.moldsign.core.PdfSignatureReason
import md.moldsign.core.PdfStampEmblem
import md.moldsign.core.PdfStampLanguage
import md.moldsign.core.PdfStampPlacement
import java.io.File
import java.time.ZonedDateTime
import kotlin.math.roundToInt

/**
 * Uses Android's PDF renderer on a private temporary copy. The picked document is never changed. A stamp that
 * is being edited opens as it is; a new one starts from the reason, picture and app line chosen last, and
 * "Apply" remembers them.
 */
@Composable
fun PdfStampEditor(item: SignItem, holder: String, onDismiss: () -> Unit, onSave: (PdfStampPlacement?) -> Unit, requester: String? = null, onBatch: ((PdfStampPlacement?) -> Unit)? = null,
                   /** The card that signs is a Romanian identity card: the same editor, without the Moldovan coat of arms. */
                   romanian: Boolean = false,
                   /** Offered for a Romanian card: its holder's handwritten signature as the picture of the stamp. */
                   onHandwriting: (() -> Unit)? = null) {
    val context = LocalContext.current
    val preferences = remember { StampPreferences(context) }
    val handwritten = item.stamp?.isHandwritten == true
    val stampLanguage = PdfStampLanguage.fromLocale(LocalConfiguration.current.locales[0])
    // The preview shows what the card will sign: a Romanian card's stamp has its own look and no coat of arms.
    // The stamp that is kept is not changed for it: the signing core applies the same rule to the card that signs.
    fun PdfStampPlacement.forCard() = if (isHandwritten) this
        else copy(romanian = romanian, emblem = if (romanian && emblem == PdfStampEmblem.CoatOfArms) PdfStampEmblem.None else emblem)
    var state by remember(item.doc.uri, handwritten) {
        mutableStateOf(StampEditorState.start(item.stamp, stampLanguage) { preferences.apply(PdfStampPlacement()) })
    }
    LaunchedEffect(stampLanguage) { state = state.edit { copy(language = stampLanguage) } }
    var applyToQueue by remember { mutableStateOf(false) }
    var showsLook by remember { mutableStateOf(false) }
    var file by remember { mutableStateOf<File?>(null) }
    val count = state.pageCount
    val pager = rememberPagerState(initialPage = 0, pageCount = { maxOf(count, 1) })
    val scope = rememberCoroutineScope()
    // The pager has one page until the document is read: the stamp's own page is shown once it exists. It is the
    // page the stamp has on this document (`StampEditorState.loaded`), not the one it had on another.
    LaunchedEffect(count) {
        val page = state.placement.page
        if (count > 0 && page in 1 until count) pager.scrollToPage(page)
    }
    LaunchedEffect(pager.currentPage, count) {
        if (count > 0) state = state.viewing(pager.currentPage)
    }
    var error by remember { mutableStateOf<String?>(null) }
    val protectedText = "${stringResource(R.string.error_pdf_encrypted)}. ${stringResource(R.string.error_pdf_encrypted_recovery)}"
    val unavailableText = stringResource(R.string.stamp_unavailable)
    // A password-protected file is refused by the renderer as it is by the signer; say that, not the system's words.
    fun explain(failure: Exception) = if (failure is SecurityException) protectedText else unavailableText
    // The stamp as the signing core draws it; drawn again when its look changes, not when it moves.
    val drawn by produceState<Bitmap?>(null, state.placement.reason, state.placement.emblem, state.placement.showsAppName, state.placement.language, holder, romanian) {
        val placement = state.placement.forCard()
        value = withContext(Dispatchers.IO) { StampPreview.render(context.cacheDir, placement, holder) }
    }
    DisposableEffect(item.doc.uri) { onDispose { file?.delete() } }
    LaunchedEffect(item.doc.uri) {
        var temp: File? = null
        try {
            val loaded = withContext(Dispatchers.IO) {
                val copy = File.createTempFile("pdf-preview-", ".pdf", context.cacheDir)
                temp = copy
                context.contentResolver.openInputStream(item.doc.uri).use { source ->
                    requireNotNull(source); copy.outputStream().use { source.copyTo(it) }
                }
                val pages = PdfRenderer(ParcelFileDescriptor.open(copy, ParcelFileDescriptor.MODE_READ_ONLY)).use { it.pageCount }
                val digest = java.security.MessageDigest.getInstance("SHA-256").digest(copy.readBytes()).joinToString("") { "%02x".format(it) }
                Triple(copy, pages, digest)
            }
            state = state.loaded(loaded.second, loaded.third)
            file = loaded.first
        } catch (e: CancellationException) { temp?.delete(); throw e }
        catch (e: Exception) { temp?.delete(); error = explain(e) }
    }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize()) {
            BoxWithConstraints(Modifier.fillMaxSize().safeDrawingPadding().padding(16.dp)) {
                val landscape = maxWidth > maxHeight && maxHeight < 480.dp
                val preview: @Composable (Modifier) -> Unit = { modifier ->
                    VerticalPager(state = pager, modifier = modifier) { pageIndex ->
                        var bitmap by remember(file, pageIndex) { mutableStateOf<Bitmap?>(null) }
                        LaunchedEffect(file, pageIndex) {
                            val source = file ?: return@LaunchedEffect
                            bitmap = null
                            try {
                                bitmap = withContext(Dispatchers.IO) {
                                    PdfRenderer(ParcelFileDescriptor.open(source, ParcelFileDescriptor.MODE_READ_ONLY)).use { renderer ->
                                        renderer.openPage(pageIndex).use { page ->
                                            val scale = minOf(1200.0 / page.width, 1600.0 / page.height)
                                            val image = Bitmap.createBitmap(maxOf(1, (page.width * scale).toInt()), maxOf(1, (page.height * scale).toInt()), Bitmap.Config.ARGB_8888)
                                            image.eraseColor(android.graphics.Color.WHITE)
                                            page.render(image, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                            image
                                        }
                                    }
                                }
                            } catch (e: CancellationException) { throw e }
                            catch (e: Exception) { error = explain(e) }
                        }
                        BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            bitmap?.let { image ->
                                val displayedSize = PdfPageSize(image.width.toDouble(), image.height.toDouble())
                                val ratio = image.width.toFloat() / image.height
                                val width = minOf(maxWidth, maxHeight * ratio)
                                val height = width / ratio
                                val density = LocalDensity.current
                                val pixelWidth = with(density) { width.toPx() }; val pixelHeight = with(density) { height.toPx() }
                                val placement = state.placement
                                // Where the stamp stands on this page: with places of their own, each page shows its own.
                                val place = state.place(pageIndex, displayedSize)
                                // With a list of pages, a tap on a page outside it adds that page.
                                val move: (Offset) -> Unit = { point ->
                                    if (state.enabled) state = state.editPlace(pageIndex, displayedSize) {
                                        // "this": the page's width and height on screen have the same names here.
                                        moved(point.x / pixelWidth - this.width / 2, point.y / pixelHeight - this.height / 2)
                                    }
                                }
                                Box(Modifier.size(width, height)
                                    .pointerInput(pageIndex, pixelWidth, pixelHeight) { detectTapGestures(onTap = move) }) {
                                    Image(image.asImageBitmap(), stringResource(R.string.stamp_move_hint), Modifier.fillMaxSize())
                                    if (state.shows(pageIndex)) Box(Modifier.offset { IntOffset((pixelWidth * place.x).roundToInt(), (pixelHeight * place.y).roundToInt()) }
                                        .size(width * place.width.toFloat(), height * place.height.toFloat())
                                        .pointerInput(pageIndex, pixelWidth, pixelHeight) {
                                            detectDragGestures { change, drag ->
                                                change.consume()
                                                // From where the stamp stands on this page now.
                                                state = state.editPlace(pageIndex, displayedSize) { moved(this.x + drag.x / pixelWidth, this.y + drag.y / pixelHeight) }
                                            }
                                        }
                                        .border(1.dp, MaterialTheme.colorScheme.primary.copy(alpha = .65f)), contentAlignment = Alignment.Center) {
                                        Canvas(Modifier.fillMaxSize().testTag("stamp.preview")) {
                                            val picture = drawn
                                            if (picture != null) drawContext.canvas.nativeCanvas.drawBitmap(picture, null,
                                                android.graphics.RectF(0f, 0f, size.width, size.height), android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG))
                                            else if (!handwritten) {
                                                // Until the picture is there, or when it cannot be made: the same lines, drawn here.
                                                val reason = (placement.reason ?: PdfSignatureReason.Standard).text(placement.language)
                                                drawStampLines(drawContext.canvas.nativeCanvas, size.width, size.height,
                                                    placement.language.lines(holder, ZonedDateTime.now(), reason, placement.showsAppName, romanian),
                                                    pictured = placement.forCard().emblem != PdfStampEmblem.None)
                                            }
                                        }
                                    }
                                    if (state.shows(pageIndex)) repeat(4) { corner ->
                                        val right = corner % 2 == 1; val bottom = corner >= 2
                                        val targetPixels = with(density) { 48.dp.toPx() }
                                        Box(Modifier.offset { IntOffset(
                                            (pixelWidth * (place.x + if (right) place.width else 0.0) - targetPixels / 2).roundToInt(),
                                            (pixelHeight * (place.y + if (bottom) place.height else 0.0) - targetPixels / 2).roundToInt()) }
                                            .size(48.dp)
                                            .pointerInput(corner, pageIndex, pixelWidth, pixelHeight) {
                                                var start = state.place(pageIndex, displayedSize); var dx = 0.0; var dy = 0.0
                                                detectDragGestures(onDragStart = { start = state.place(pageIndex, displayedSize); dx = 0.0; dy = 0.0 }) { change, drag ->
                                                    change.consume(); dx += drag.x / pixelWidth; dy += drag.y / pixelHeight
                                                    val resized = start.resized(corner, dx, dy)
                                                    state = state.editPlace(pageIndex, displayedSize) { resized }
                                                }
                                            }, contentAlignment = Alignment.Center) {
                                            Box(Modifier.size(10.dp).background(MaterialTheme.colorScheme.primary, CircleShape).border(1.dp, Color.White, CircleShape))
                                        }
                                    }
                                }
                            } ?: if (error == null) CircularProgressIndicator() else Text(error ?: "", color = MaterialTheme.colorScheme.error, modifier = Modifier.testTag("stamp.error"))
                        }
                    }
                }
                val controls: @Composable () -> Unit = {
                    if (landscape) {
                        requester?.let { Text(it, style = MaterialTheme.typography.bodyMedium) }
                        Text(stringResource(if (handwritten) R.string.ro_position_handwriting else R.string.stamp_title), style = MaterialTheme.typography.titleLarge)
                    }
                    Surface(shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.surfaceContainerLow) {
                        Column(Modifier.padding(horizontal = 12.dp, vertical = 4.dp)) {
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                                FilledTonalIconButton(onClick = { scope.launch { pager.animateScrollToPage(pager.currentPage - 1) } }, enabled = pager.currentPage > 0, modifier = Modifier.size(48.dp)) {
                                    Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, stringResource(R.string.stamp_previous_page), Modifier.size(28.dp))
                                }
                                Text("${stringResource(R.string.stamp_page_label)} ${pager.currentPage + 1} / $count", Modifier.padding(horizontal = 20.dp))
                                FilledTonalIconButton(onClick = { scope.launch { pager.animateScrollToPage(pager.currentPage + 1) } }, enabled = pager.currentPage + 1 < count, modifier = Modifier.size(48.dp)) {
                                    Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, stringResource(R.string.stamp_next_page), Modifier.size(28.dp))
                                }
                            }
                            if (handwritten) {
                                Text(stringResource(R.string.ro_move_handwriting), style = MaterialTheme.typography.bodySmall)
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(stringResource(R.string.ro_handwriting), Modifier.weight(1f))
                                    Switch(checked = state.enabled, onCheckedChange = {
                                        state = state.select(if (it) StampEditorState.Mode.OnePage else StampEditorState.Mode.Off)
                                    })
                                }
                            } else SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                                val modes = listOf(StampEditorState.Mode.Off to R.string.stamp_off, StampEditorState.Mode.OnePage to R.string.stamp_single,
                                    StampEditorState.Mode.AllPages to R.string.stamp_every, StampEditorState.Mode.ChosenPages to R.string.stamp_chosen)
                                val chosenPages = stringResource(R.string.stamp_chosen_pages)
                                modes.forEachIndexed { index, (mode, label) ->
                                    SegmentedButton(
                                        selected = state.mode == mode,
                                        onClick = { state = state.select(mode) },
                                        shape = SegmentedButtonDefaults.itemShape(index, modes.size),
                                        // Four choices in one row: the labels need the room the default padding takes.
                                        contentPadding = PaddingValues(horizontal = 4.dp),
                                        icon = {},
                                        // The short label of the last choice is read out in full.
                                        modifier = (if (mode == StampEditorState.Mode.ChosenPages) Modifier.semantics { contentDescription = chosenPages } else Modifier)
                                            .testTag("stamp.mode.${mode.name}"),
                                    ) { Text(stringResource(label), maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.labelMedium) }
                                }
                            }
                            if (state.listsPages) {
                                OutlinedTextField(
                                    value = state.pagesText,
                                    onValueChange = { state = state.copy(pagesText = it) },
                                    label = { Text(stringResource(R.string.stamp_pages_field)) },
                                    isError = state.pagesInvalid,
                                    supportingText = {
                                        if (state.pagesInvalid) Text(stringResource(R.string.stamp_pages_invalid, count), Modifier.testTag("stamp.pages.invalid"))
                                        else Text(stringResource(R.string.stamp_pages_hint))
                                    },
                                    singleLine = true,
                                    // A plain keyboard: a number pad may have no comma for the list.
                                    keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii, imeAction = ImeAction.Done),
                                    modifier = Modifier.fillMaxWidth().padding(top = 4.dp).testTag("stamp.pages"),
                                )
                            }
                            // One place for every page, or a place of its own for each: asked only while there are several.
                            if (state.onSeveralPages) {
                                // The whole row is the switch: read out with its label, and large enough to touch.
                                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                                    .toggleable(value = state.samePlace, role = Role.Switch, onValueChange = { state = state.withSamePlace(it) })
                                    .testTag("stamp.samePlace"), verticalAlignment = Alignment.CenterVertically) {
                                    Text(stringResource(R.string.stamp_same_place), Modifier.weight(1f), style = MaterialTheme.typography.bodySmall)
                                    Switch(checked = state.samePlace, onCheckedChange = null)
                                }
                                if (!state.samePlace) Text(stringResource(R.string.stamp_own_place_hint), style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(bottom = 4.dp).testTag("stamp.ownPlace"))
                            }
                            if (state.enabled && !handwritten) TextButton(onClick = { showsLook = true }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("stamp.look")) {
                                Icon(Icons.Outlined.Tune, null, Modifier.size(18.dp))
                                Spacer(Modifier.width(8.dp))
                                Text(stringResource(R.string.stamp_options))
                            }
                            if (onBatch != null && !handwritten) {
                                HorizontalDivider()
                                Row(Modifier.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Text(stringResource(R.string.stamp_queue), Modifier.weight(1f), style = MaterialTheme.typography.bodySmall)
                                    Switch(checked = applyToQueue, onCheckedChange = { applyToQueue = it })
                                }
                            }
                        }
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                        TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
                        TextButton(onClick = {
                            val value = state.result()
                            // "No picture" is the only look a Romanian card has without a picture of one's own: not a choice to keep.
                            if (!handwritten) value?.let { preferences.remember(if (romanian) it.copy(romanian = true) else it) }
                            onSave(value)
                            if (applyToQueue) onBatch?.invoke(value)
                        }, enabled = !state.enabled || (state.canApply && error == null && (!handwritten || drawn != null)), modifier = Modifier.testTag("stamp.apply")) { Text(stringResource(R.string.stamp_save)) }
                    }
                }
                if (landscape) {
                    Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        preview(Modifier.weight(1f).fillMaxHeight())
                        Column(Modifier.width(320.dp).fillMaxHeight().verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) { controls() }
                    }
                } else {
                    Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        requester?.let { Text(it, style = MaterialTheme.typography.bodyMedium) }
                        Text(stringResource(if (handwritten) R.string.ro_position_handwriting else R.string.stamp_title), style = MaterialTheme.typography.titleLarge)
                        preview(Modifier.fillMaxWidth().weight(1f))
                        controls()
                    }
                }
            }
        }
    }
    // Reason, picture and the app's line: the part of a stamp that is the same on every page.
    if (showsLook) FocusedTaskSheet(stringResource(R.string.stamp_options), onDismiss = { showsLook = false }) {
        SettingsGroup {
            SignatureReasonPicker(state.placement.reason ?: PdfSignatureReason.Standard) { reason -> state = state.edit { copy(reason = reason) } }
        }
        SettingsGroup {
            StampPicturePicker(state.placement.emblem, preferences, arms = !romanian) { emblem -> state = state.edit { copy(emblem = emblem) } }
            if (onHandwriting != null) {
                SettingsDivider()
                // One more picture: the handwritten signature the card carries. It is placed like the stamp.
                TextButton(onClick = { showsLook = false; onHandwriting() },
                    modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("stamp.handwriting")) {
                    Text(stringResource(R.string.ro_handwriting))
                }
            }
            SettingsDivider()
            StampAppLineSwitch(state.placement.showsAppName) { shown -> state = state.edit { copy(showsAppName = shown) } }
        }
    }
}

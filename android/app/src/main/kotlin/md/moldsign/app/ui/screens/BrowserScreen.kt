package md.moldsign.app.ui.screens

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.DragInteraction
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Warning
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.core.net.toUri
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.withResumed
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull
import md.moldsign.app.DemoMode
import md.moldsign.app.R
import md.moldsign.app.application.BookmarkUrl
import md.moldsign.app.application.BrowserBookmark
import md.moldsign.app.bridge.BridgeService
import md.moldsign.app.bridge.RequestNotifications
import md.moldsign.app.hostActivity
import md.moldsign.app.infrastructure.BrowserBookmarksStore
import md.moldsign.app.presentation.MainViewModel

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BrowserScreen(vm: MainViewModel) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val running by vm.bridgeRunning.collectAsStateWithLifecycle()
    val wallet by vm.status.collectAsStateWithLifecycle()
    val saved by vm.knownCards.collectAsStateWithLifecycle()
    val hasHub = !vm.demoMode && (wallet.wallet.cards.any { it.isReady && it.certificate?.isRomanianCEI == true } ||
        (vm.nfcAvailable && saved.any { it.isRomanianCEI }))
    val failed by vm.bridgeStartupFailed.collectAsStateWithLifecycle()
    val defaults = PortalService.all.map {
        BrowserBookmark("builtin:${it.url}", it.name ?: stringResource(it.titleResource!!), it.url, builtinImage = it.imageResource)
    }
    val store = remember(defaults) { BrowserBookmarksStore(context, defaults) }
    var bookmarks by remember(store, vm.demoMode) { mutableStateOf(if (vm.demoMode) defaults else store.load()) }
    val prefs = remember { context.getSharedPreferences("browser-launcher", 0) }
    var external by remember { mutableStateOf(prefs.getBoolean("external", false)) }
    var address by rememberSaveable { mutableStateOf("") }
    var invalid by rememberSaveable { mutableStateOf(false) }
    val intent = context.hostActivity()?.intent
    val capture = DemoMode.screenshotCapture(intent) && intent?.getStringExtra("capture_dialog") == "browser-window"
    var page by rememberSaveable { mutableStateOf(if (capture && !vm.demoMode) defaults.first().url else null) }
    var revision by rememberSaveable { mutableIntStateOf(0) }
    var pending by rememberSaveable { mutableStateOf<String?>(null) }
    var pendingExternal by rememberSaveable { mutableStateOf(false) }
    var confirmStart by rememberSaveable { mutableStateOf(false) }
    var starting by rememberSaveable { mutableStateOf(false) }
    var timeout by rememberSaveable { mutableStateOf(false) }
    var externalError by remember { mutableStateOf(false) }
    val nameBlocked by vm.bridgeNameBlocked.collectAsStateWithLifecycle()
    // The phone's browser finds the bridge by a name some routers hide (AND-17). Asked whenever the screen comes
    // forward, since the network may be another one. Captures show fictional data, never this network's answer.
    val nameFixture = if (DemoMode.screenshotCapture(intent)) intent?.getStringExtra("capture_bridge_name") == "blocked" else null
    LifecycleResumeEffect(external) {
        if (external) vm.checkBridgeName(nameFixture)
        onPauseOrDispose {}
    }

    // The address field's keyboard. Android's Back always closes it; "Go" with nothing typed, a tap beside the
    // controls, a drag of the page and a site being asked for close it too, and the field gives up the cursor.
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    fun dismissKeyboard() {
        focus.clearFocus()
        keyboard?.hide()
    }

    fun open(url: String, inExternal: Boolean) {
        externalError = false
        if (inExternal) {
            try {
                context.startActivity(Intent(Intent.ACTION_VIEW, url.toUri()).addCategory(Intent.CATEGORY_BROWSABLE))
            } catch (_: ActivityNotFoundException) {
                externalError = true
            }
        } else {
            page = url
            revision++
        }
    }
    fun request(url: String, inExternal: Boolean) {
        dismissKeyboard()
        if (vm.demoMode) return
        if (vm.bridgeRunning.value || (!inExternal && hasHub && md.moldsign.core.RomanianHub.offers(url))) open(url, inExternal)
        else {
            pending = url
            pendingExternal = inExternal
            timeout = false
        }
    }
    fun start() {
        timeout = false
        vm.setBridge(true)
        starting = true
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { start() }
    fun askToStart() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            permission.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else start()
    }
    // Only the HTTPS listener's readiness releases a pending navigation. Cancel/failure never opens a site.
    LaunchedEffect(starting) {
        if (starting) {
            val ready = withTimeoutOrNull(20_000) {
                combine(vm.bridgeRunning, vm.bridgeStartupFailed) { active, error -> active to error }
                    .first { (active, error) -> active || error }.first
            }
            if (ready == true) lifecycle.withResumed {
                if (vm.bridgeRunning.value) {
                    val url = pending
                    pending = null
                    if (url != null) open(url, pendingExternal)
                }
            }
            starting = false
            timeout = ready == null
        }
    }
    fun dismissStart() {
        confirmStart = false
        pending = null
    }
    val setService: (Boolean) -> Unit = { enabled ->
        if (enabled) {
            dismissKeyboard()
            confirmStart = true
        } else {
            dismissStart()
            starting = false
            timeout = false
            vm.setBridge(false)
        }
    }
    val destination = pending
    if (!vm.demoMode && (confirmStart || destination != null)) {
        AlertDialog(
            onDismissRequest = ::dismissStart,
            title = { Text(stringResource(R.string.browser_start_service)) },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    destination?.let { Text(Uri.parse(it).host.orEmpty(), style = MaterialTheme.typography.titleMedium) }
                    Text(stringResource(R.string.browser_service_disclosure))
                    if (starting) LinearProgressIndicator(Modifier.fillMaxWidth())
                    else if (failed || timeout) Text(stringResource(R.string.browser_bridge_failed), color = MaterialTheme.colorScheme.error)
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    confirmStart = false
                    if (vm.bridgeRunning.value) {
                        pending = null
                        destination?.let { open(it, pendingExternal) }
                    } else askToStart()
                }, enabled = !starting, modifier = Modifier.testTag(if (destination == null) "browser.start" else "browser.startAndOpen")) {
                    Text(stringResource(if (destination == null) R.string.browser_start else R.string.browser_start_and_open))
                }
            },
            dismissButton = { TextButton(onClick = ::dismissStart) { Text(stringResource(R.string.action_cancel)) } },
        )
    }
    val header: @Composable (String?, String?, (() -> Unit)?) -> Unit = { currentUrl, title, clearData ->
        TopAppBar(
            title = {
                if (page != null) BrowserServiceSwitch(running, !starting && !vm.demoMode, compact = true, onChange = setService)
                else Text(stringResource(R.string.nav_browser), Modifier.testTag("navigation.title"), maxLines = 1, overflow = TextOverflow.Ellipsis)
            },
            actions = {
                BrowserAuthenticationControls(vm)
                if (!vm.demoMode) BrowserBookmarkMenu(bookmarks, store, { bookmarks = store.load() },
                    onVisit = { request(it, page == null && external) }, pageUrl = currentUrl, pageTitle = title,
                    onHome = { page = null }, onClearData = clearData)
            },
        )
    }
    val opened = page
    if (opened != null && !vm.demoMode) {
        InAppBrowser(vm, opened, revision, { page = null }, header)
    } else Column(Modifier.fillMaxSize().pointerInput(focus, keyboard) { detectTapGestures(onTap = { dismissKeyboard() }) }) {
        // A finger that drags the page, not the scrolling that brings the focused field into view.
        val scroll = rememberScrollState()
        LaunchedEffect(scroll, focus, keyboard) {
            scroll.interactionSource.interactions.collect { if (it is DragInteraction.Start) dismissKeyboard() }
        }
        header(null, null, null)
        ScreenColumn(PaddingValues(0.dp), scrollState = scroll) {
            Column(Modifier.fillMaxWidth().then(Gutter), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (vm.demoMode) {
                    Text(stringResource(R.string.demo_browser_title), style = MaterialTheme.typography.titleMedium)
                    Text(stringResource(R.string.demo_browser_description), style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                if (running || vm.demoMode) BrowserServiceSwitch(running, !vm.demoMode, compact = false, onChange = setService)
                else BrowserServiceNotice(starting, failed || timeout) { setService(true) }
                BrowserLaunchInputs(
                    external = external,
                    chooseExternal = { value ->
                        external = value
                        prefs.edit().putBoolean("external", value).apply()
                    },
                    address = address,
                    updateAddress = { address = it; invalid = false },
                    enabled = !vm.demoMode,
                    invalid = invalid,
                    submit = {
                        // "Go" with nothing typed only puts the keyboard away. The message is for an address that
                        // cannot be opened, and that one stays in the field to be corrected.
                        if (address.isBlank()) {
                            address = ""
                            invalid = false
                            dismissKeyboard()
                        } else {
                            val url = BookmarkUrl.normalize(address)
                            invalid = url == null
                            if (url != null) request(url, external)
                        }
                    },
                )
                // The in-app browser asks on this screen. Only another browser needs a notification to reach the person.
                if (external && (running || starting) && !vm.demoMode) RequestNotificationsNotice()
                if (externalError) Text(stringResource(R.string.browser_external_unavailable), color = MaterialTheme.colorScheme.error)
                if (nameBlocked && external && !vm.demoMode) {
                    BridgeNameNotice { vm.checkBridgeName(nameFixture) }
                }
                Text(stringResource(R.string.browser_bookmarks), style = MaterialTheme.typography.titleMedium)
                val hub = md.moldsign.core.RomanianHub.LOGIN
                val tiles = if (hasHub && !external && bookmarks.none { it.url == hub }) bookmarks +
                    md.moldsign.app.application.BrowserBookmark("hub-mai", "HUB MAI", hub, md.moldsign.app.application.BookmarkIcon.Person)
                    else bookmarks
                if (tiles.isEmpty()) Text(stringResource(R.string.browser_bookmark_empty))
                tiles.chunked(2).forEach { pair ->
                    // A name that takes two lines made its tile taller than its neighbour, with its icon lower.
                    // The row's tiles share one height and keep the icon and the name at the top.
                    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        pair.forEach { item ->
                            OutlinedCard(onClick = { request(item.url, external) }, enabled = !vm.demoMode,
                                modifier = Modifier.weight(1f).fillMaxHeight().testTag("browser.tile.${item.id}")) {
                                Row(Modifier.padding(12.dp), verticalAlignment = Alignment.Top,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    // The icon stands in the middle of the name's first line, whatever the text
                                    // size: an empty line of the name's style has that line's height.
                                    Box(contentAlignment = Alignment.Center) {
                                        Text("", Modifier.clearAndSetSemantics {}, maxLines = 1)
                                        BookmarkImage(item, Modifier.size(24.dp).testTag("browser.tile.icon.${item.id}"))
                                    }
                                    Column {
                                        Text(item.title, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                        Text(Uri.parse(item.url).host.orEmpty(), style = MaterialTheme.typography.bodySmall,
                                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                }
                            }
                        }
                        if (pair.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
                md.moldsign.app.ui.features.GovernmentDisclosureLink()
            }
        }
    }
}

/** Without the service a site finds no card and cannot say why: tell the person here, where they open the site. */
@Composable
private fun BrowserServiceNotice(starting: Boolean, failed: Boolean, onStart: () -> Unit) {
    Card(Modifier.fillMaxWidth().testTag("browser.serviceOff"),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.secondaryContainer)) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(R.string.browser_service_off_title), style = MaterialTheme.typography.titleMedium)
            Text(stringResource(R.string.browser_service_off_body), style = MaterialTheme.typography.bodyMedium)
            if (starting) LinearProgressIndicator(Modifier.fillMaxWidth())
            else if (failed) Text(stringResource(R.string.browser_bridge_failed), color = MaterialTheme.colorScheme.error)
            Button(onClick = onStart, enabled = !starting, modifier = Modifier.testTag("browser.serviceOff.start")) {
                Text(stringResource(R.string.browser_start))
            }
        }
    }
}

/** Requests from another browser arrive as notifications: while those are off nobody sees them. Gone once they are on. */
@Composable
private fun RequestNotificationsNotice() {
    val context = LocalContext.current
    var state by remember { mutableStateOf(BridgeService.requestNotifications(context)) }
    LifecycleResumeEffect(Unit) {
        state = BridgeService.requestNotifications(context)
        onPauseOrDispose {}
    }
    fun rationale() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
        context.hostActivity()?.shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS) == true
    fun openSettings() {
        try {
            context.startActivity(BridgeService.notificationSettings(context, state))
        } catch (_: ActivityNotFoundException) {
            context.startActivity(Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", context.packageName, null)))
        }
    }
    var couldExplain by rememberSaveable { mutableStateOf(false) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        state = BridgeService.requestNotifications(context)
        // Android answers "no" without asking after two refusals; a rationale neither before nor after says so.
        if (!granted && !couldExplain && !rationale()) openSettings()
    }
    if (state == RequestNotifications.On) return
    OutlinedCard(Modifier.fillMaxWidth().testTag("browser.notificationsOff")) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Outlined.Warning, null, tint = MaterialTheme.colorScheme.error)
                Text(stringResource(R.string.browser_notifications_off_title), style = MaterialTheme.typography.titleSmall)
            }
            Text(stringResource(R.string.browser_notifications_off_body), style = MaterialTheme.typography.bodyMedium)
            Button(onClick = {
                if (state == RequestNotifications.NotPermitted && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    couldExplain = rationale()
                    permission.launch(Manifest.permission.POST_NOTIFICATIONS)
                } else openSettings()
            }, modifier = Modifier.testTag("browser.notificationsOff.turnOn")) {
                Text(stringResource(R.string.browser_notifications_turn_on))
            }
        }
    }
}

/** This network does not answer the bridge's name: what that means for the phone's browser and what to change (AND-17). */
@Composable
private fun BridgeNameNotice(onCheck: () -> Unit) {
    OutlinedCard(Modifier.fillMaxWidth().testTag("browser.bridgeName")) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Outlined.Warning, null, tint = MaterialTheme.colorScheme.error)
                Text(stringResource(R.string.bridge_name_blocked), style = MaterialTheme.typography.titleSmall)
            }
            Text(stringResource(R.string.bridge_name_explanation), style = MaterialTheme.typography.bodyMedium)
            Text(stringResource(R.string.bridge_name_fix_router), style = MaterialTheme.typography.bodyMedium)
            Text(stringResource(R.string.bridge_name_fix_private_dns), style = MaterialTheme.typography.bodyMedium)
            Text(stringResource(R.string.bridge_name_fix_browser), style = MaterialTheme.typography.bodyMedium)
            TextButton(onClick = onCheck, modifier = Modifier.testTag("browser.bridgeName.check")) {
                Text(stringResource(R.string.bridge_name_check_again))
            }
        }
    }
}

@Composable
private fun BrowserLaunchInputs(
    external: Boolean, chooseExternal: (Boolean) -> Unit, address: String, updateAddress: (String) -> Unit,
    enabled: Boolean, invalid: Boolean, submit: () -> Unit,
) {
    // The row sizes itself to its narrowest wrapping, which broke "External browser" over two lines in a half that
    // then stood taller than the other. Both halves now share the width they are given (the full width on phones,
    // the longer label on one line beside the address) and one height, so very large text wraps evenly. No check
    // mark: the fill shows the choice, as in the app's other switches, and the labels keep the room.
    val destinationPicker: @Composable (Modifier) -> Unit = { modifier ->
        SingleChoiceSegmentedButtonRow(modifier.height(IntrinsicSize.Min)) {
            listOf(R.string.browser_in_app, R.string.browser_external).forEachIndexed { index, label ->
                val choice = index == 1
                SegmentedButton(
                    selected = external == choice,
                    onClick = { chooseExternal(choice) },
                    shape = SegmentedButtonDefaults.itemShape(index, 2),
                    icon = {},
                    modifier = Modifier.fillMaxHeight().testTag(if (choice) "browser.external" else "browser.embedded"),
                ) { Text(stringResource(label), textAlign = TextAlign.Center) }
            }
        }
    }
    val addressField: @Composable (Modifier) -> Unit = { modifier ->
        OutlinedTextField(
            value = address, onValueChange = updateAddress, singleLine = true,
            placeholder = { Text(stringResource(R.string.browser_enter_address)) },
            leadingIcon = { Icon(Icons.Outlined.Language, null) },
            trailingIcon = {
                IconButton(onClick = submit, enabled = enabled && address.isNotBlank()) {
                    Icon(Icons.AutoMirrored.Outlined.ArrowForward, stringResource(R.string.browser_go))
                }
            },
            enabled = enabled, isError = invalid,
            supportingText = if (invalid) ({ Text(stringResource(R.string.browser_invalid_address)) }) else null,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go),
            keyboardActions = KeyboardActions(onGo = { submit() }),
            modifier = modifier.testTag("browser.address"),
        )
    }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        if (maxWidth >= 560.dp) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                addressField(Modifier.weight(1f))
                destinationPicker(Modifier.width(IntrinsicSize.Max))
            }
        } else Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            destinationPicker(Modifier.fillMaxWidth())
            addressField(Modifier.fillMaxWidth())
        }
    }
}

@Composable
private fun BrowserServiceSwitch(running: Boolean, enabled: Boolean, compact: Boolean, onChange: (Boolean) -> Unit) {
    val label = stringResource(R.string.browser_service)
    Row((if (compact) Modifier else Modifier.fillMaxWidth()).toggleable(value = running, enabled = enabled,
        role = Role.Switch, onValueChange = onChange).testTag("browser.service").padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(label, if (compact) Modifier.widthIn(max = 92.dp) else Modifier.weight(1f),
            style = if (compact) MaterialTheme.typography.labelMedium else MaterialTheme.typography.titleMedium,
            maxLines = 2, overflow = TextOverflow.Ellipsis)
        Switch(checked = running, onCheckedChange = null, enabled = enabled)
    }
}

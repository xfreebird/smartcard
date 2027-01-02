package md.moldsign.app.ui.screens

import android.app.DownloadManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.webkit.CookieManager
import android.webkit.ValueCallback
import android.webkit.URLUtil
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.webkit.WebStorage
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import md.moldsign.app.R
import md.moldsign.app.application.BookmarkUrl
import md.moldsign.app.infrastructure.BrowserTokenCapability
import md.moldsign.app.infrastructure.DesktopBrowserMode
import md.moldsign.app.infrastructure.DesktopLoginPolicy
import md.moldsign.app.infrastructure.PortalBrowserProxy
import java.util.Locale

/** Used to explain the ID-login behavior while the authentication service is visible. */
private fun needsDesktopLogin(url: String): Boolean =
    Uri.parse(url).host?.lowercase(Locale.ROOT) in DesktopLoginPolicy.hosts

@Composable
internal fun InAppBrowser(
    vm: md.moldsign.app.presentation.MainViewModel,
    initialUrl: String, navigationRevision: Int,
    onClose: () -> Unit, header: @Composable (String?, String?, (() -> Unit)?) -> Unit,
) {
    val context = LocalContext.current
    val proxyReady by produceState(false, context.applicationContext) {
        PortalBrowserProxy.prepare(context)
        value = true
    }
    if (!proxyReady) {
        BackHandler(onBack = onClose)
        LinearProgressIndicator(Modifier.fillMaxWidth())
        return
    }
    val nfcCard by vm.browserNfc.certificate.collectAsState()
    val nfcEnabled by vm.browserNfc.enabled.collectAsState()
    val status by vm.status.collectAsState()
    val method by vm.signingMethod.collectAsState()
    val nativeTokenAvailable = BrowserTokenCapability.available(status.wallet,
        readerMethod = method == md.moldsign.app.presentation.MainViewModel.SigningMethod.Reader,
        nativeEnabled = vm.nativeTokensEnabled, demo = !vm.identityPreviewAvailable)
    DisposableEffect(vm) {
        onDispose { vm.cancelNfc() }
    }
    val locales = LocalConfiguration.current.locales
    // Match app resource selection, including Romanian as the unqualified fallback.
    val language = (0 until locales.size()).asSequence().mapNotNull { locales[it]?.language }
        .firstOrNull { it in setOf("ro", "en", "ru") } ?: "ro"
    // A web view that already speaks the app's language sends its own header on every request; an extra one on
    // the first request only would make that request differ from the rest.
    val languageHeaders = remember(language) {
        val own = android.os.LocaleList.getDefault().takeIf { !it.isEmpty }?.get(0)?.language
        if (own == language) emptyMap() else mapOf("Accept-Language" to language)
    }
    var hubPage by remember { mutableStateOf<String?>(null) }
    var hubAttempt by remember { mutableStateOf<Any?>(null) }
    var address by rememberSaveable { mutableStateOf(initialUrl) }
    var title by remember { mutableStateOf<String?>(null) }
    var lastNavigation by remember { mutableIntStateOf(navigationRevision) }
    var showingDataReset by remember { mutableStateOf(false) }
    var clearCache by remember { mutableStateOf(true) }
    var clearCookies by remember { mutableStateOf(true) }
    var clearHistory by remember { mutableStateOf(true) }
    var clearingData by remember { mutableStateOf(false) }
    var browserGeneration by remember { mutableIntStateOf(0) }
    var canBack by remember { mutableStateOf(false) }
    var canForward by remember { mutableStateOf(false) }
    var desktopLogin by remember { mutableStateOf(false) }
    var loadFailed by remember { mutableStateOf(false) }
    var fileCallback by remember { mutableStateOf<ValueCallback<Array<Uri>>?>(null) }
    val uploadView = remember { arrayOfNulls<WebView>(1) }
    // Set by the current web view: the person went somewhere themselves, so a desktop page still on its way
    // is given up and the web view is itself again (DesktopLoginPolicy).
    val startOver = remember { arrayOfNulls<() -> Unit>(1) }
    val tokenCompatibility = remember { arrayOfNulls<(Boolean) -> Unit>(1) }
    val pageGeneration = remember { intArrayOf(0) }
    val uploadGeneration = remember { intArrayOf(-1) }
    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val callback = fileCallback
        fileCallback = null
        val files = WebChromeClient.FileChooserParams.parseResult(result.resultCode, result.data)
        // Only document-provider URIs selected by the user are valid: do not let a picker
        // return a file URI or an app-owned provider whose permissions the WebView inherits.
        val accepted = files?.takeIf { selected -> selected.isNotEmpty() && selected.all { uri ->
            val authority = uri.authority
            val provider = authority?.let { context.packageManager.resolveContentProvider(it, 0) }
            uri.scheme == "content" && authority != null &&
                authority != context.packageName && !authority.startsWith(context.packageName + ".") &&
                provider?.packageName != context.packageName &&
                context.checkUriPermission(uri, android.os.Process.myPid(), android.os.Process.myUid(),
                    Intent.FLAG_GRANT_READ_URI_PERMISSION) == android.content.pm.PackageManager.PERMISSION_GRANTED
        } }
        // Chromium may need content access for the returned picker URIs. Enable it only after a
        // valid selection and retain it through a form POST; clear after the subsequent page loads.
        uploadView[0]?.settings?.allowContentAccess = accepted != null
        uploadGeneration[0] = if (accepted != null) pageGeneration[0] else -1
        callback?.onReceiveValue(accepted)
    }
    val webView = remember(browserGeneration, language) {
        val localeScript = BrowserLocaleScript.source(language)
        val supportsDocumentStart = WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)
        val localeReloads = mutableSetOf<String>()

        WebView(context).apply {
            // The web view stays what it is; only MPass's list of sign-in methods is asked for as a desktop page.
            val desktopMode = DesktopBrowserMode(settings)
            val loginPolicy = DesktopLoginPolicy()
            fun follow(view: WebView, step: DesktopLoginPolicy.Step) {
                when (step) {
                    is DesktopLoginPolicy.Step.RequestDesktop -> {
                        desktopMode.enter()
                        // A GET of the same address in place of the page: Back then skips the posted page.
                        // The page names its own address: nothing from the page's address becomes script text.
                        view.evaluateJavascript("location.replace(location.href)", null)
                    }
                    DesktopLoginPolicy.Step.RestoreStock -> desktopMode.leave()
                    DesktopLoginPolicy.Step.None -> {}
                }
            }
            startOver[0] = { follow(this, loginPolicy.userNavigated()) }
            tokenCompatibility[0] = { available ->
                follow(this, loginPolicy.tokenAvailabilityChanged(url.orEmpty(), available))
            }
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            // Cloudflare's human check runs in a frame of its own site and needs its cookies there: without
            // this the check takes the answer and asks again (its guide for Android web views says the same).
            // The phone's own browser allows these cookies too.
            CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
            if (supportsDocumentStart) {
                WebViewCompat.addDocumentStartJavaScript(this, localeScript, setOf("*"))
            }
            settings.useWideViewPort = true
            settings.loadWithOverviewMode = true
            settings.builtInZoomControls = true
            settings.displayZoomControls = false
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            settings.mixedContentMode = android.webkit.WebSettings.MIXED_CONTENT_NEVER_ALLOW
            webChromeClient = object : WebChromeClient() {
                override fun onReceivedTitle(view: WebView, pageTitle: String?) {
                    if (uploadView[0] === view) title = pageTitle
                }
                override fun onShowFileChooser(view: WebView, callback: ValueCallback<Array<Uri>>,
                                               params: FileChooserParams): Boolean {
                    fileCallback?.onReceiveValue(null)
                    fileCallback = callback
                    return try {
                        filePicker.launch(params.createIntent())
                        true
                    } catch (_: Exception) {
                        fileCallback = null
                        callback.onReceiveValue(null)
                        true
                    }
                }
            }
            setDownloadListener { url, userAgent, disposition, mimeType, _ ->
                val uri = Uri.parse(url)
                val hasCookies = !CookieManager.getInstance().getCookie(url).isNullOrBlank()
                val started = !hasCookies && runCatching {
                    require(uri.scheme.equals("https", true) || uri.scheme.equals("http", true))
                    val request = DownloadManager.Request(uri)
                        .setTitle(URLUtil.guessFileName(url, disposition, mimeType))
                        .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
                    if (!userAgent.isNullOrBlank()) request.addRequestHeader("User-Agent", userAgent)
                    request.addRequestHeader("Accept-Language", language)
                    if (!mimeType.isNullOrBlank()) request.setMimeType(mimeType)
                    (context.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager).enqueue(request)
                }.isSuccess
                val message = if (started) R.string.browser_download_started
                    else if (hasCookies) R.string.browser_download_signin else R.string.browser_download_failed
                Toast.makeText(context, message, Toast.LENGTH_LONG).show()
            }
            webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                    if (!request.isForMainFrame) return false
                    val uri = request.url
                    if (uri.scheme.equals("https", true) || uri.scheme.equals("http", true)) {
                        return false
                    }
                    // Only user-initiated standard external links may leave the browser.
                    if (request.hasGesture() && uri.scheme?.lowercase(Locale.ROOT) in setOf("mailto", "tel", "sms")) {
                        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, uri)) }
                    }
                    return true
                }
                override fun onPageStarted(view: WebView, url: String, favicon: android.graphics.Bitmap?) {
                    if (uploadView[0] !== view) return
                    hubAttempt = null
                    hubPage = null
                    loginPolicy.started(url)
                    pageGeneration[0]++
                    desktopLogin = needsDesktopLogin(url)
                    loadFailed = false
                    address = url
                    title = null
                    canBack = view.canGoBack()
                    canForward = view.canGoForward()
                }
                override fun onReceivedError(view: WebView, request: WebResourceRequest, error: android.webkit.WebResourceError) {
                    if (request.isForMainFrame) loadFailed = true
                }
                override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: android.webkit.WebResourceResponse) {
                    if (request.isForMainFrame && response.statusCode >= 400) loadFailed = true
                }
                override fun onReceivedSslError(view: WebView, handler: android.webkit.SslErrorHandler, error: android.net.http.SslError) {
                    loadFailed = true
                    handler.cancel()
                }
                override fun onPageFinished(view: WebView, url: String) {
                    if (uploadView[0] !== view) return
                    hubPage = url.takeIf { !loadFailed && it == view.url && md.moldsign.core.RomanianHub.offers(it) }
                    val step = loginPolicy.finished(url)
                    follow(view, step)
                    // A page that is being asked for again gets its language when the new one has loaded.
                    if (!supportsDocumentStart && step !is DesktopLoginPolicy.Step.RequestDesktop) {
                        // Old WebView providers lack document-start scripts. Seed MSign's
                        // persisted locale, then reload at most once per URL in this session.
                        view.evaluateJavascript(localeScript) { changed ->
                            if (changed == "true" && uploadView[0] === view && view.url == url &&
                                localeReloads.add(url)) view.loadUrl(url, languageHeaders)
                        }
                    }
                    if (uploadGeneration[0] >= 0 && pageGeneration[0] > uploadGeneration[0]) {
                        view.settings.allowContentAccess = false
                        uploadGeneration[0] = -1
                    }
                    address = url
                    title = view.title
                    canBack = view.canGoBack()
                    canForward = view.canGoForward()
                }
            }
            uploadView[0] = this
            if (address.isNotBlank()) loadUrl(address, languageHeaders)
        }
    }
    DisposableEffect(webView) {
        onDispose {
            fileCallback?.onReceiveValue(null)
            fileCallback = null
            webView.stopLoading()
            if (uploadView[0] === webView) {
                uploadView[0] = null; startOver[0] = null; tokenCompatibility[0] = null
            }
            webView.destroy()
        }
    }
    LaunchedEffect(nativeTokenAvailable, webView) { tokenCompatibility[0]?.invoke(nativeTokenAvailable) }
    BackHandler { if (webView.canGoBack()) { startOver[0]?.invoke(); webView.goBack() } else onClose() }
    LaunchedEffect(navigationRevision, webView) {
        if (lastNavigation != navigationRevision) {
            lastNavigation = navigationRevision
            startOver[0]?.invoke()
            webView.loadUrl(initialUrl, languageHeaders)
        }
    }
    fun resetBrowsingData() {
        clearingData = true
        startOver[0]?.invoke()
        webView.stopLoading()
        fileCallback?.onReceiveValue(null)
        fileCallback = null
        webView.settings.allowContentAccess = false
        if (clearCache) webView.clearCache(true)
        if (clearCookies || clearHistory) {
            // A fresh WebView clears its navigation list and removes live page authentication state.
            webView.loadUrl("about:blank")
        }
        fun finishReset() {
            if (clearCookies || clearHistory) {
                address = ""
                canBack = false
                canForward = false
                desktopLogin = false
                title = null
                loadFailed = false
                browserGeneration++
            }
            clearingData = false
            showingDataReset = false
        }
        if (clearCookies) {
            CookieManager.getInstance().removeAllCookies {
                CookieManager.getInstance().flush()
                WebStorage.getInstance().deleteAllData()
                finishReset()
            }
        } else finishReset()
    }
    if (showingDataReset) {
        AlertDialog(
            onDismissRequest = { if (!clearingData) showingDataReset = false },
            title = { Text(stringResource(R.string.browser_clear_data)) },
            text = {
                Column {
                    Text(stringResource(R.string.browser_data_reset_note))
                    Row(Modifier.fillMaxWidth().toggleable(value = clearCache, enabled = !clearingData, role = Role.Checkbox,
                        onValueChange = { clearCache = it }), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                        Checkbox(checked = clearCache, onCheckedChange = null, enabled = !clearingData)
                        Text(stringResource(R.string.browser_cache))
                    }
                    Row(Modifier.fillMaxWidth().toggleable(value = clearCookies, enabled = !clearingData, role = Role.Checkbox,
                        onValueChange = { clearCookies = it }), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                        Checkbox(checked = clearCookies, onCheckedChange = null, enabled = !clearingData)
                        Text(stringResource(R.string.browser_cookies))
                    }
                    Row(Modifier.fillMaxWidth().toggleable(value = clearHistory, enabled = !clearingData, role = Role.Checkbox,
                        onValueChange = { clearHistory = it }), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                        Checkbox(checked = clearHistory, onCheckedChange = null, enabled = !clearingData)
                        Text(stringResource(R.string.browser_history))
                    }
                    if (clearingData) LinearProgressIndicator(Modifier.fillMaxWidth())
                }
            },
            confirmButton = {
                TextButton(onClick = { resetBrowsingData() }, enabled = !clearingData && (clearCache || clearCookies || clearHistory)) {
                    Text(stringResource(R.string.browser_clear_selected))
                }
            },
            dismissButton = {
                TextButton(onClick = { showingDataReset = false }, enabled = !clearingData) { Text(stringResource(R.string.action_cancel)) }
            },
        )
    }
    val authSelection = nfcEnabled to nfcCard?.sha1Hex
    var displayedSelection by remember(webView) { mutableStateOf(authSelection) }
    LaunchedEffect(authSelection, webView) {
        if (displayedSelection != authSelection) {
            displayedSelection = authSelection
            startOver[0]?.invoke()
            webView.url?.takeIf { BookmarkUrl.normalize(it) != null }?.let { webView.loadUrl(it, languageHeaders) }
        }
    }
    Column(Modifier.fillMaxSize()) {
        val pageUrl = BookmarkUrl.normalize(address)
        val host = pageUrl?.let { Uri.parse(it).host }
        header(pageUrl, title?.takeIf { it.isNotBlank() } ?: host) { showingDataReset = true }
        if (host != null) Surface(color = MaterialTheme.colorScheme.surfaceContainerLow, modifier = Modifier.fillMaxWidth()) {
            Text(host, Modifier.padding(horizontal = 16.dp, vertical = 5.dp), style = MaterialTheme.typography.labelLarge,
                maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        }
        val hub = hubPage
        val readers = status.wallet.cards.filter { it.isReady && it.certificate?.isRomanianCEI == true }
        if (hub != null && !loadFailed && (vm.nfcAvailable || readers.isNotEmpty())) {
            Button(onClick = { hubAttempt = Any() }, modifier = Modifier.align(androidx.compose.ui.Alignment.CenterHorizontally)) {
                Text(stringResource(R.string.hub_cei_login))
            }
            val attempt = hubAttempt
            if (attempt != null) key(attempt) {
                HubLoginDialog(vm, onDismiss = { hubAttempt = null }) { destination ->
                    if (hubAttempt === attempt && hubPage == hub && webView.url == hub && uploadView[0] === webView &&
                        md.moldsign.core.RomanianHub.destination(destination)) {
                        hubAttempt = null
                        webView.loadUrl(destination, languageHeaders)
                    }
                }
            }
        }
        if (desktopLogin) Text(stringResource(R.string.browser_login_desktop), style = MaterialTheme.typography.labelSmall)
        if (loadFailed) Text(stringResource(R.string.browser_load_error), color = MaterialTheme.colorScheme.error,
            style = MaterialTheme.typography.bodySmall)
        key(browserGeneration, language) {
            AndroidView(factory = { webView }, modifier = Modifier.fillMaxWidth().weight(1f))
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
            IconButton(onClick = { startOver[0]?.invoke(); webView.goBack() }, enabled = canBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.browser_back)) }
            IconButton(onClick = { startOver[0]?.invoke(); webView.goForward() }, enabled = canForward) { Icon(Icons.AutoMirrored.Outlined.ArrowForward, stringResource(R.string.browser_forward)) }
            IconButton(onClick = { startOver[0]?.invoke(); webView.reload() }) { Icon(Icons.Outlined.Refresh, stringResource(R.string.browser_reload)) }
            Spacer(Modifier.weight(1f))
            TextButton(onClick = onClose) { Text(stringResource(R.string.browser_home)) }
        }
    }
}

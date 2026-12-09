package md.moldsign.app.ui.screens

import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AccountBalance
import androidx.compose.material.icons.outlined.Bookmarks
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.ui.platform.testTag
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.PersonOutline
import androidx.compose.material.icons.outlined.StarBorder
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.unit.dp
import md.moldsign.app.R
import md.moldsign.app.application.BookmarkIcon
import md.moldsign.app.application.BookmarkUrl
import md.moldsign.app.application.BrowserBookmark

@Composable
internal fun BookmarkImage(bookmark: BrowserBookmark, modifier: Modifier = Modifier.size(24.dp)) {
    if (bookmark.builtinImage != null) Image(painterResource(bookmark.builtinImage), contentDescription = null, modifier = modifier)
    else Icon(bookmark.icon.vector(), contentDescription = null, modifier = modifier)
}

private fun BookmarkIcon.vector(): ImageVector = when (this) {
    BookmarkIcon.Globe -> Icons.Outlined.Language
    BookmarkIcon.Bookmark -> Icons.Outlined.BookmarkBorder
    BookmarkIcon.Document -> Icons.Outlined.Description
    BookmarkIcon.Person -> Icons.Outlined.PersonOutline
    BookmarkIcon.Building -> Icons.Outlined.AccountBalance
    BookmarkIcon.Star -> Icons.Outlined.StarBorder
}

@Composable
private fun BookmarkIcon.label(): String = stringResource(when (this) {
    BookmarkIcon.Globe -> R.string.browser_bookmark_icon_globe
    BookmarkIcon.Bookmark -> R.string.browser_bookmark_icon_bookmark
    BookmarkIcon.Document -> R.string.browser_bookmark_icon_document
    BookmarkIcon.Person -> R.string.browser_bookmark_icon_person
    BookmarkIcon.Building -> R.string.browser_bookmark_icon_building
    BookmarkIcon.Star -> R.string.browser_bookmark_icon_star
})

@Composable
internal fun ManageBookmarksDialog(
    bookmarks: List<BrowserBookmark>,
    onDismiss: () -> Unit,
    onEdit: (BrowserBookmark?) -> Unit,
    onRemove: (BrowserBookmark) -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.browser_bookmark_manage)) },
        text = {
            Column(Modifier.fillMaxWidth().heightIn(max = 400.dp).verticalScroll(rememberScrollState())) {
                if (bookmarks.isEmpty()) Text(stringResource(R.string.browser_bookmark_empty))
                bookmarks.forEach { bookmark ->
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Row(Modifier.weight(1f).clickable { onEdit(bookmark) }.padding(vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            BookmarkImage(bookmark)
                            Column(Modifier.weight(1f)) {
                                Text(bookmark.title, style = MaterialTheme.typography.bodyLarge)
                                Text(bookmark.url, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                        IconButton(onClick = { onEdit(bookmark) }) {
                            Icon(Icons.Outlined.Edit, "${stringResource(R.string.browser_bookmark_edit)} ${bookmark.title}")
                        }
                        IconButton(onClick = { onRemove(bookmark) }) {
                            Icon(Icons.Outlined.Delete, contentDescription = "${stringResource(R.string.action_remove)} ${bookmark.title}")
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = { onEdit(null) }) {
            Icon(Icons.Outlined.Add, contentDescription = null)
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.browser_bookmark_add))
        } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.browser_close)) } },
    )
}

@Composable
internal fun EditBookmarkDialog(
    existing: BrowserBookmark?,
    initialUrl: String,
    onDismiss: () -> Unit,
    onSave: (String, String, BookmarkIcon, Boolean) -> Unit,
    initialTitle: String = "",
    onRemove: (() -> Unit)? = null,
    bookmarks: List<BrowserBookmark> = emptyList(),
) {
    var title by remember(existing?.id) { mutableStateOf(existing?.title ?: initialTitle) }
    var url by remember(existing?.id) { mutableStateOf(existing?.url ?: initialUrl) }
    var icon by remember(existing?.id) { mutableStateOf(existing?.icon ?: BookmarkIcon.Globe) }
    var keepWebsiteImage by remember(existing?.id) { mutableStateOf(existing?.builtinImage != null) }
    val duplicate = bookmarks.any { it.id != existing?.id && BookmarkUrl.sameAddress(it.url, url) }
    val valid = title.isNotBlank() && BookmarkUrl.normalize(url) != null && !duplicate
    androidx.compose.ui.window.Dialog(onDismissRequest = onDismiss,
        properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(modifier = Modifier.padding(16.dp).widthIn(max = 480.dp).fillMaxWidth().height(490.dp), shape = MaterialTheme.shapes.extraLarge,
            color = MaterialTheme.colorScheme.surfaceContainerHigh) {
            Column(Modifier.imePadding().padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Text(stringResource(if (existing == null) R.string.browser_bookmark_add else R.string.browser_bookmark_edit),
                    style = MaterialTheme.typography.headlineSmall)
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedTextField(value = title, onValueChange = { title = it }, label = { Text(stringResource(R.string.browser_bookmark_title)) },
                        singleLine = true, modifier = Modifier.fillMaxWidth().testTag("browser.bookmark.title"))
                    OutlinedTextField(value = url, onValueChange = { url = it }, label = { Text(stringResource(R.string.browser_address)) },
                        singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri), modifier = Modifier.fillMaxWidth().testTag("browser.bookmark.url"))
                    Text(stringResource(R.string.browser_bookmark_icon), style = MaterialTheme.typography.titleSmall)
                    if (keepWebsiteImage && existing != null) BookmarkImage(existing, Modifier.size(32.dp))
                    // Two rows stay within narrow phone dialogs and provide accessible native selection controls.
                    BookmarkIcon.entries.chunked(3).forEach { row ->
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            row.forEach { option ->
                                val label = option.label()
                                FilterChip(
                                    selected = !keepWebsiteImage && icon == option,
                                    onClick = { icon = option; keepWebsiteImage = false },
                                    label = { Icon(option.vector(), contentDescription = label, modifier = Modifier.size(24.dp)) },
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                    }
                    if (onRemove != null) TextButton(onClick = onRemove) {
                        Text(stringResource(R.string.action_remove), color = MaterialTheme.colorScheme.error)
                    }
                    if (!valid) Text(stringResource(if (duplicate) R.string.browser_bookmark_duplicate else R.string.browser_bookmark_invalid), color = MaterialTheme.colorScheme.onSurfaceVariant,
                        style = MaterialTheme.typography.bodyMedium)
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    TextButton(onClick = onDismiss) { Text(stringResource(R.string.action_cancel)) }
                    TextButton(onClick = { onSave(title, url, icon, keepWebsiteImage) }, enabled = valid) {
                        Text(stringResource(R.string.browser_bookmark_save))
                    }
                }
            }
        }
    }
}

/** Stays in the page toolbar. Editing from Manage returns to the list; editing from a page returns there. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BrowserBookmarkMenu(
    bookmarks: List<BrowserBookmark>, store: md.moldsign.app.infrastructure.BrowserBookmarksStore,
    onChanged: () -> Unit, onVisit: (String) -> Unit,
    pageUrl: String?, pageTitle: String?, onHome: () -> Unit, onClearData: (() -> Unit)?,
) {
    var menu by remember { mutableStateOf(false) }
    var manager by remember { mutableStateOf(false) }
    var editor by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<BrowserBookmark?>(null) }
    var removing by remember { mutableStateOf<BrowserBookmark?>(null) }
    var initialUrl by remember { mutableStateOf("") }
    var initialTitle by remember { mutableStateOf("") }
    val savedPage = pageUrl?.let { url -> bookmarks.firstOrNull { BookmarkUrl.sameAddress(it.url, url) } }
    fun edit(bookmark: BrowserBookmark?, url: String = "", title: String = "") {
        menu = false
        editing = bookmark
        initialUrl = url
        initialTitle = title
        editor = true
    }
    val actions: @Composable ColumnScope.() -> Unit = {
        DropdownMenuItem(
            text = { Text(stringResource(if (savedPage != null) R.string.browser_edit_current
                else if (pageUrl != null) R.string.browser_save_page else R.string.browser_bookmark_add)) },
            leadingIcon = { Icon(if (savedPage == null) Icons.Outlined.Add else Icons.Outlined.Edit, null) },
            onClick = { edit(savedPage, pageUrl.orEmpty(), pageTitle.orEmpty()) },
        )
        HorizontalDivider()
        bookmarks.forEach { item ->
            DropdownMenuItem(text = { Text(item.title) }, leadingIcon = { BookmarkImage(item) },
                onClick = { menu = false; onVisit(item.url) })
        }
        HorizontalDivider()
        DropdownMenuItem(text = { Text(stringResource(R.string.browser_bookmark_manage)) },
            onClick = { menu = false; manager = true })
        if (onClearData != null) {
            DropdownMenuItem(text = { Text(stringResource(R.string.browser_home)) }, onClick = { menu = false; onHome() })
            DropdownMenuItem(text = { Text(stringResource(R.string.browser_clear_data)) }, onClick = { menu = false; onClearData() })
        }
    }
    Box {
        IconButton(onClick = { menu = true }, modifier = Modifier.testTag("browser.bookmarks")) {
            Icon(Icons.Outlined.Bookmarks, stringResource(R.string.browser_bookmarks))
        }
        if (androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp < 600) {
            if (menu) ModalBottomSheet(onDismissRequest = { menu = false },
                sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
                Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding()) {
                    Text(stringResource(R.string.browser_bookmarks), Modifier.padding(horizontal = 16.dp),
                        style = MaterialTheme.typography.titleLarge)
                    actions()
                }
            }
        } else DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, content = actions)
    }
    if (manager && !editor && removing == null) ManageBookmarksDialog(bookmarks,
        onDismiss = { manager = false }, onEdit = { edit(it) }, onRemove = { removing = it })
    if (editor) EditBookmarkDialog(editing, initialUrl,
        onDismiss = { editor = false }, initialTitle = initialTitle, bookmarks = bookmarks,
        onRemove = editing?.let { { removing = it } },
        onSave = { title, url, icon, keepWebsiteImage ->
            if (store.addOrUpdate(editing, title, url, icon, keepWebsiteImage)) {
                onChanged()
                editor = false
            }
        })
    removing?.let { bookmark ->
        AlertDialog(onDismissRequest = { removing = null },
            title = { Text(stringResource(R.string.browser_remove_bookmark)) }, text = { Text(bookmark.title) },
            confirmButton = { TextButton(onClick = {
                store.remove(bookmark); onChanged(); removing = null; editor = false
            }) { Text(stringResource(R.string.action_remove)) } },
            dismissButton = { TextButton(onClick = { removing = null }) { Text(stringResource(R.string.action_cancel)) } })
    }
}

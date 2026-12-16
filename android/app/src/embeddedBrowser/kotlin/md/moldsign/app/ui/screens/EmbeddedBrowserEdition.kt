package md.moldsign.app.ui.screens

/** The standard edition opens a site in the app or in the phone's browser, as the owner chooses. */
internal val embeddedBrowser: EmbeddedBrowser? = { vm, url, revision, onClose, header ->
    InAppBrowser(vm, url, revision, onClose, header)
}

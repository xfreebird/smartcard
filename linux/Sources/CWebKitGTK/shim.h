#ifndef MOLDSIGN_CWEBKITGTK_SHIM_H
#define MOLDSIGN_CWEBKITGTK_SHIM_H

// WebKitGTK for GTK 4 (API 6.0): the web view of the app's own browser (LNX-17).
// Minimum: 2.44 (Ubuntu 24.04, Fedora 40, GNOME 46 runtime).
#include <webkit/webkit.h>

// g_object_new() is variadic and cannot be called from Swift. The three objects are construct-time
// properties: a view made with webkit_web_view_new() uses the default session and context.
static inline GtkWidget *moldsign_web_view_new(WebKitNetworkSession *session, WebKitWebContext *context,
                                               WebKitSettings *settings) {
    return GTK_WIDGET(g_object_new(WEBKIT_TYPE_WEB_VIEW, "network-session", session, "web-context", context,
                                   "settings", settings, NULL));
}

// The GError code of a failed download, with its domain compared in C (the quark macros do not import).
static inline gboolean moldsign_download_was_cancelled(const GError *error) {
    return error && g_error_matches(error, WEBKIT_DOWNLOAD_ERROR, WEBKIT_DOWNLOAD_ERROR_CANCELLED_BY_USER);
}

#endif

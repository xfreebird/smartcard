#ifndef MOLDSIGN_CADWAITA_SHIM_H
#define MOLDSIGN_CADWAITA_SHIM_H

// GTK 4 + libadwaita (which includes <gtk/gtk.h>, GIO and GLib).
// Minimum: GTK 4.12, libadwaita 1.5 (Ubuntu 24.04, Fedora 40, Debian 13, GNOME 46+ runtime).
#include <adwaita.h>
#include "portrait.h"
#include <dlfcn.h>
#include "identity_scan.h"

// Optional layout preference on newer libadwaita. Noble's 1.5 uses its native default.
static inline void moldsign_alert_prefer_wide(AdwAlertDialog *dialog) {
    typedef void (*Setter)(AdwAlertDialog *, gboolean);
    Setter setter = (Setter)dlsym(RTLD_DEFAULT, "adw_alert_dialog_set_prefer_wide_layout");
    if (setter) setter(dialog, TRUE);
}

// BlueZ over GDBus for the phone signer (spec/phone-signer.md §4, PS-12). g_variant_new() is variadic and
// cannot be called from Swift, and AcquireNotify answers with a file descriptor: both are handled here.
#include <glib-unix.h>

// Declared in <gio/gunixfdlist.h> (gio-unix-2.0); repeated so the build does not depend on that include path.
extern gint g_unix_fd_list_get(GUnixFDList *list, gint index_, GError **error);

// (a{sv}) for Adapter1.SetDiscoveryFilter: low-energy devices that advertise `uuid`.
static inline GVariant *moldsign_bluez_filter(const char *uuid) {
    const char *uuids[] = { uuid, NULL };
    GVariantBuilder filter;
    g_variant_builder_init(&filter, G_VARIANT_TYPE("a{sv}"));
    g_variant_builder_add(&filter, "{sv}", "UUIDs", g_variant_new_strv(uuids, -1));
    g_variant_builder_add(&filter, "{sv}", "Transport", g_variant_new_string("le"));
    return g_variant_new("(a{sv})", &filter);
}

// (aya{sv}) for GattCharacteristic1.WriteValue: one ATT write with response.
static inline GVariant *moldsign_bluez_write(const guint8 *bytes, gsize count) {
    GVariantBuilder options;
    g_variant_builder_init(&options, G_VARIANT_TYPE("a{sv}"));
    g_variant_builder_add(&options, "{sv}", "type", g_variant_new_string("request"));
    return g_variant_new("(@aya{sv})", g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, bytes, count, 1), &options);
}

// (o) for Adapter1.RemoveDevice.
static inline GVariant *moldsign_bluez_object(const char *path) {
    return g_variant_new("(o)", path);
}

// (ss) for org.freedesktop.DBus.Properties.Get.
static inline GVariant *moldsign_bluez_property(const char *interface, const char *name) {
    return g_variant_new("(ss)", interface, name);
}

// GattCharacteristic1.AcquireNotify({}): every notification then arrives as one packet on a socket, in
// order. (The Value property would lose packets: BlueZ merges property changes.)
static inline void moldsign_bluez_acquire_notify(GDBusConnection *bus, const char *path,
                                                 GAsyncReadyCallback callback, gpointer data) {
    g_dbus_connection_call_with_unix_fd_list(bus, "org.bluez", path, "org.bluez.GattCharacteristic1", "AcquireNotify",
                                             g_variant_new("(a{sv})", NULL), G_VARIANT_TYPE("(hq)"),
                                             G_DBUS_CALL_FLAGS_NONE, 10000, NULL, NULL, callback, data);
}

// The socket of AcquireNotify (owned by the caller) or -1; `mtu` is the negotiated ATT packet size.
static inline int moldsign_bluez_acquire_notify_finish(GDBusConnection *bus, GAsyncResult *result, guint16 *mtu,
                                                       GError **error) {
    GUnixFDList *list = NULL;
    GVariant *reply = g_dbus_connection_call_with_unix_fd_list_finish(bus, &list, result, error);
    if (!reply) return -1;
    gint32 index = 0;
    guint16 size = 23;
    g_variant_get(reply, "(hq)", &index, &size);
    g_variant_unref(reply);
    int fd = list ? g_unix_fd_list_get(list, index, error) : -1;
    if (list) g_object_unref(list);
    if (mtu) *mtu = size;
    return fd;
}

#endif

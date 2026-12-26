import CAdwaita
import Foundation

// Thin helpers over the GTK 4 / libadwaita C API. Nothing here hides GTK: call sites still use the
// real C functions, these only fill the gaps Swift's C importer leaves (cast macros, the
// g_signal_connect macro, closures as C callbacks, main-loop hops).

typealias Widget = UnsafeMutablePointer<GtkWidget>

// MARK: - Pointer casts (GTK_WIDGET(), GTK_BOX()... are macros and don't import)

/// Any GObject instance pointer. Derivable GTK types import as `UnsafeMutablePointer<T>`,
/// final (opaque) ones as `OpaquePointer`; both convert to the other through a raw pointer.
protocol GPointer {
    var raw: UnsafeMutableRawPointer { get }
}

extension UnsafeMutablePointer: GPointer {
    var raw: UnsafeMutableRawPointer { UnsafeMutableRawPointer(self) }
}

extension OpaquePointer: GPointer {
    var raw: UnsafeMutableRawPointer { UnsafeMutableRawPointer(self) }
}

extension GPointer {
    /// Unchecked up/down-cast, like the C `GTK_BOX (w)` macros (the type is inferred at the call site).
    func cast<T>(_: T.Type = T.self) -> UnsafeMutablePointer<T> { raw.assumingMemoryBound(to: T.self) }
    var opaque: OpaquePointer { OpaquePointer(raw) }
    var widget: Widget { cast() }
    var object: UnsafeMutablePointer<GObject> { cast() }
}

// MARK: - Closures as C callbacks

/// Heap box that carries a Swift closure through a `gpointer user_data`.
final class Box<T> {
    let value: T
    init(_ value: T) { self.value = value }
}

private func retained<T>(_ value: T) -> gpointer {
    Unmanaged.passRetained(Box(value)).toOpaque()
}

private func unbox<T>(_ data: gpointer?, as _: T.Type = T.self) -> T {
    Unmanaged<Box<T>>.fromOpaque(data!).takeUnretainedValue().value
}

/// GClosureNotify / GDestroyNotify that drops the box when the handler or source goes away.
private let releaseClosure: GClosureNotify = { data, _ in
    if let data { Unmanaged<AnyObject>.fromOpaque(data).release() }
}
private let releaseData: GDestroyNotify = { data in
    if let data { Unmanaged<AnyObject>.fromOpaque(data).release() }
}

private func connectRaw(_ instance: GPointer, _ signal: String, _ thunk: GCallback, _ data: gpointer) -> gulong {
    g_signal_connect_data(instance.raw, signal, thunk, data, releaseClosure, GConnectFlags(rawValue: 0))
}

/// `g_signal_connect` for signals shaped `void (*)(Instance *, gpointer)`: clicked, activate, destroy…
@discardableResult
func onSignal(_ instance: GPointer, _ signal: String, _ handler: @escaping () -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, gpointer?) -> Void = { _, data in
        unbox(data, as: (() -> Void).self)()
    }
    return connectRaw(instance, signal, unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// GtkEventControllerMotion::enter includes pointer coordinates.
@discardableResult
func onMotionEnter(_ controller: GPointer, _ handler: @escaping () -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, Double, Double, gpointer?) -> Void = { _, _, _, data in
        unbox(data, as: (() -> Void).self)()
    }
    return connectRaw(controller, "enter", unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// Signals with one pointer argument: `response` (const char *), `notify::prop` (GParamSpec *),
/// `row-activated` (GtkListBoxRow *)…
@discardableResult
func onSignal(_ instance: GPointer, _ signal: String, _ handler: @escaping (UnsafeMutableRawPointer?) -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, gpointer?, gpointer?) -> Void = { _, arg, data in
        unbox(data, as: ((UnsafeMutableRawPointer?) -> Void).self)(arg)
    }
    return connectRaw(instance, signal, unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// `GNetworkMonitor::network-changed` (`void (*)(GNetworkMonitor *, gboolean, gpointer)`) of the default
/// monitor: another Wi-Fi, a cable, a VPN going up or down. The monitor lives as long as the process.
func onNetworkChanged(_ handler: @escaping () -> Void) {
    guard let monitor = g_network_monitor_get_default() else { return }
    let thunk: @convention(c) (gpointer?, gboolean, gpointer?) -> Void = { _, _, data in
        unbox(data, as: (() -> Void).self)()
    }
    _ = connectRaw(monitor, "network-changed", unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// Puts text on the desktop's clipboard.
func copyToClipboard(_ text: String) {
    guard let display = gdk_display_get_default() else { return }
    gdk_clipboard_set_text(gdk_display_get_clipboard(display), text)
}

/// Signals returning gboolean with no extra arguments, e.g. GtkWindow `close-request`.
@discardableResult
func onSignalBool(_ instance: GPointer, _ signal: String, _ handler: @escaping () -> Bool) -> gulong {
    let thunk: @convention(c) (gpointer?, gpointer?) -> gboolean = { _, data in
        unbox(data, as: (() -> Bool).self)() ? 1 : 0
    }
    return connectRaw(instance, signal, unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// Signals returning gboolean with one pointer argument: WebKitWebView `authenticate`,
/// WebKitDownload `decide-destination` (const char *).
@discardableResult
func onSignalBool(_ instance: GPointer, _ signal: String, _ handler: @escaping (UnsafeMutableRawPointer?) -> Bool) -> gulong {
    let thunk: @convention(c) (gpointer?, gpointer?, gpointer?) -> gboolean = { _, argument, data in
        unbox(data, as: ((UnsafeMutableRawPointer?) -> Bool).self)(argument) ? 1 : 0
    }
    return connectRaw(instance, signal, unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// Signals returning gboolean with a pointer and an enum: WebKitWebView `decide-policy`.
@discardableResult
func onSignalBool(_ instance: GPointer, _ signal: String, _ handler: @escaping (UnsafeMutableRawPointer?, UInt32) -> Bool) -> gulong {
    let thunk: @convention(c) (gpointer?, gpointer?, guint, gpointer?) -> gboolean = { _, argument, value, data in
        unbox(data, as: ((UnsafeMutableRawPointer?, UInt32) -> Bool).self)(argument, value) ? 1 : 0
    }
    return connectRaw(instance, signal, unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// Signals with one enum argument: WebKitWebView `load-changed`, `web-process-terminated`.
@discardableResult
func onSignalEnum(_ instance: GPointer, _ signal: String, _ handler: @escaping (UInt32) -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, guint, gpointer?) -> Void = { _, value, data in
        unbox(data, as: ((UInt32) -> Void).self)(value)
    }
    return connectRaw(instance, signal, unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// `GtkDropTarget::drop` — `gboolean (*)(GtkDropTarget *, const GValue *, double, double, gpointer)`.
@discardableResult
func onDrop(_ target: GPointer, _ handler: @escaping (UnsafePointer<GValue>) -> Bool) -> gulong {
    let thunk: @convention(c) (gpointer?, UnsafePointer<GValue>?, Double, Double, gpointer?) -> gboolean = { _, value, _, _, data in
        guard let value else { return 0 }
        return unbox(data, as: ((UnsafePointer<GValue>) -> Bool).self)(value) ? 1 : 0
    }
    return connectRaw(target, "drop", unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// `GApplication::open` — `void (*)(GApplication *, GFile **, gint, gchar *, gpointer)`.
@discardableResult
func onOpenFiles(_ app: GPointer, _ handler: @escaping ([String]) -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, UnsafeMutablePointer<OpaquePointer?>?, gint, UnsafePointer<gchar>?, gpointer?) -> Void = { _, files, count, _, data in
        var paths: [String] = []
        for i in 0..<Int(count) {
            if let file = files?[i], let path = filePath(file) { paths.append(path) }
        }
        unbox(data, as: (([String]) -> Void).self)(paths)
    }
    return connectRaw(app, "open", unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// GtkGestureClick `pressed` — `void (*)(GtkGestureClick *, gint n_press, gdouble x, gdouble y, gpointer)`.
@discardableResult
func onClickPressed(_ gesture: GPointer, _ handler: @escaping (_ x: Double, _ y: Double) -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, gint, Double, Double, gpointer?) -> Void = { _, _, x, y, data in
        unbox(data, as: ((Double, Double) -> Void).self)(x, y)
    }
    return connectRaw(gesture, "pressed", unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// AdwCarousel reports a settled page for both native swipe and programmatic navigation.
@discardableResult
func onCarouselPageChanged(_ carousel: GPointer, _ handler: @escaping (Int) -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, guint, gpointer?) -> Void = { _, index, data in
        unbox(data, as: ((Int) -> Void).self)(Int(index))
    }
    return connectRaw(carousel, "page-changed", unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// GtkGestureDrag coordinates: absolute start, then offsets from the starting pointer.
@discardableResult
func onDragCoordinates(_ gesture: GPointer, _ signal: String, _ handler: @escaping (Double, Double) -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, Double, Double, gpointer?) -> Void = { _, x, y, data in
        unbox(data, as: ((Double, Double) -> Void).self)(x, y)
    }
    return connectRaw(gesture, signal, unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// GtkGestureLongPress `pressed` — `void (*)(GtkGestureLongPress *, gdouble x, gdouble y, gpointer)`.
@discardableResult
func onLongPressed(_ gesture: GPointer, _ handler: @escaping (_ x: Double, _ y: Double) -> Void) -> gulong {
    let thunk: @convention(c) (gpointer?, Double, Double, gpointer?) -> Void = { _, x, y, data in
        unbox(data, as: ((Double, Double) -> Void).self)(x, y)
    }
    return connectRaw(gesture, "pressed", unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// GtkEventControllerKey `key-pressed` — `gboolean (*)(…, guint keyval, guint keycode, GdkModifierType, gpointer)`.
/// Return true when the key was handled (stops propagation).
@discardableResult
func onKeyPressed(_ controller: GPointer, _ handler: @escaping (_ keyval: UInt32, _ modifiers: UInt32) -> Bool) -> gulong {
    let thunk: @convention(c) (gpointer?, guint, guint, GdkModifierType, gpointer?) -> gboolean = { _, keyval, _, state, data in
        unbox(data, as: ((UInt32, UInt32) -> Bool).self)(keyval, state.rawValue) ? 1 : 0
    }
    return connectRaw(controller, "key-pressed", unsafeBitCast(thunk, to: GCallback.self), retained(handler))
}

/// `gtk_drawing_area_set_draw_func` with a Swift closure `(cairo_t *, width, height)`.
func setDrawFunc(_ area: Widget, _ draw: @escaping (OpaquePointer, Int32, Int32) -> Void) {
    let thunk: GtkDrawingAreaDrawFunc = { _, cr, width, height, data in
        guard let cr else { return }
        unbox(data, as: ((OpaquePointer, Int32, Int32) -> Void).self)(cr, width, height)
    }
    gtk_drawing_area_set_draw_func(area.cast(), thunk, retained(draw), releaseData)
}

/// One-shot `GAsyncReadyCallback` + user_data for the GIO-style async APIs
/// (GtkFileDialog, GtkFileLauncher). The closure gets the `GAsyncResult *`.
func asyncReady(_ body: @escaping (OpaquePointer?) -> Void) -> (GAsyncReadyCallback, gpointer) {
    let thunk: GAsyncReadyCallback = { _, result, data in
        Unmanaged<Box<(OpaquePointer?) -> Void>>.fromOpaque(data!).takeRetainedValue().value(result)
    }
    return (thunk, retained(body))
}

// MARK: - Main loop

/// Runs `block` on the GTK main thread on the next main-loop iteration. GLib owns the main loop,
/// so DispatchQueue.main is never drained on Linux; always come back through here.
func onMain(_ block: @escaping () -> Void) {
    let thunk: GSourceFunc = { data in
        unbox(data, as: (() -> Void).self)()
        return 0 // G_SOURCE_REMOVE
    }
    g_idle_add_full(G_PRIORITY_DEFAULT, thunk, retained(block), releaseData)
}

/// Repeating main-loop timer; return false from `tick` to stop it.
@discardableResult
func every(seconds: UInt32, _ tick: @escaping () -> Bool) -> guint {
    let thunk: GSourceFunc = { data in
        unbox(data, as: (() -> Bool).self)() ? 1 : 0
    }
    return g_timeout_add_seconds_full(G_PRIORITY_DEFAULT, seconds, thunk, retained(tick), releaseData)
}

/// One-shot main-loop timer.
func after(milliseconds: UInt32, _ block: @escaping () -> Void) {
    let thunk: GSourceFunc = { data in
        unbox(data, as: (() -> Void).self)()
        return 0 // G_SOURCE_REMOVE
    }
    g_timeout_add_full(G_PRIORITY_DEFAULT, milliseconds, thunk, retained(block), releaseData)
}

/// Diagnostics on stderr (g_message/g_warning are variadic and don't import). Never log PINs or keys.
func logInfo(_ message: String) {
    FileHandle.standardError.write(Data("esemnbun-gnome: \(message)\n".utf8))
}

// MARK: - GLib values

/// Takes ownership of a newly allocated `gchar *` (g_free'd here).
func takeString(_ p: UnsafeMutablePointer<gchar>?) -> String? {
    guard let p else { return nil }
    defer { g_free(p) }
    return String(cString: p)
}

/// Local path of a `GFile *` (nil for non-native URIs).
func filePath(_ file: OpaquePointer) -> String? {
    takeString(g_file_get_path(file))
}

/// Message of a GError, freeing it.
func takeError(_ error: UnsafeMutablePointer<GError>?) -> String? {
    guard let error else { return nil }
    defer { g_error_free(error) }
    return error.pointee.message.map { String(cString: $0) }
}

/// The user data directory (`$XDG_DATA_HOME`, `~/.local/share`, or the Flatpak sandbox's own).
var userDataDir: String { String(cString: g_get_user_data_dir()) }
var userConfigDir: String { String(cString: g_get_user_config_dir()) }
var userCacheDir: String { String(cString: g_get_user_cache_dir()) }
/// `$XDG_STATE_HOME` (`~/.local/state`): what the app records about its own runs.
var userStateDir: String { String(cString: g_get_user_state_dir()) }

// MARK: - Widget builders

func label(_ text: String, classes: [String] = [], xalign: Float = 0, wrap: Bool = false, selectable: Bool = false) -> Widget {
    let l = gtk_label_new(text)!
    gtk_label_set_xalign(l.opaque, xalign)
    if wrap {
        gtk_label_set_wrap(l.opaque, 1)
        gtk_label_set_wrap_mode(l.opaque, PANGO_WRAP_WORD_CHAR)
    }
    if selectable { gtk_label_set_selectable(l.opaque, 1) }
    addClasses(l, classes)
    return l
}

func setLabel(_ l: Widget, _ text: String) {
    gtk_label_set_text(l.opaque, text)
}

func box(_ orientation: GtkOrientation, spacing: Int32 = 0, classes: [String] = [], _ children: [Widget] = []) -> Widget {
    let b = gtk_box_new(orientation, spacing)!
    addClasses(b, classes)
    for child in children { gtk_box_append(b.cast(), child) }
    return b
}

func vbox(spacing: Int32 = 0, classes: [String] = [], _ children: [Widget] = []) -> Widget {
    box(GTK_ORIENTATION_VERTICAL, spacing: spacing, classes: classes, children)
}

func hbox(spacing: Int32 = 0, classes: [String] = [], _ children: [Widget] = []) -> Widget {
    box(GTK_ORIENTATION_HORIZONTAL, spacing: spacing, classes: classes, children)
}

func append(_ parent: Widget, _ child: Widget) {
    gtk_box_append(parent.cast(), child)
}

/// Removes every child of a GtkBox.
func clearBox(_ b: Widget) {
    while let child = gtk_widget_get_first_child(b) {
        gtk_box_remove(b.cast(), child)
    }
}

/// Removes every row of a GtkListBox.
func clearList(_ list: Widget) {
    gtk_list_box_remove_all(list.opaque)
}

func button(_ text: String, classes: [String] = [], action: @escaping () -> Void) -> Widget {
    let b = gtk_button_new_with_label(text)!
    addClasses(b, classes)
    onSignal(b, "clicked", action)
    return b
}

func iconButton(_ icon: String, tooltip: String, classes: [String] = ["flat"], action: @escaping () -> Void) -> Widget {
    let b = gtk_button_new_from_icon_name(icon)!
    gtk_widget_set_tooltip_text(b, tooltip)
    setAccessibleLabel(b, tooltip)
    addClasses(b, classes)
    onSignal(b, "clicked", action)
    return b
}

func image(_ icon: String, size: Int32 = 16, classes: [String] = []) -> Widget {
    let i = gtk_image_new_from_icon_name(icon)!
    gtk_image_set_pixel_size(i.opaque, size)
    addClasses(i, classes)
    return i
}

/// A `boxed-list` GtkListBox (the libadwaita card-style list) without selection.
func boxedList() -> Widget {
    let list = gtk_list_box_new()!
    gtk_list_box_set_selection_mode(list.opaque, GTK_SELECTION_NONE)
    addClasses(list, ["boxed-list"])
    return list
}

/// AdwActionRow with optional prefix icon and suffix widgets.
func actionRow(title: String, subtitle: String? = nil, icon: String? = nil, iconClasses: [String] = [],
               suffix: [Widget] = [], subtitleSelectable: Bool = false) -> Widget {
    let row = adw_action_row_new()!
    adw_preferences_row_set_title(row.cast(), escapeMarkup(title))
    if let subtitle { adw_action_row_set_subtitle(row.cast(), escapeMarkup(subtitle)) }
    if subtitleSelectable { adw_action_row_set_subtitle_selectable(row.cast(), 1) }
    if let icon { adw_action_row_add_prefix(row.cast(), image(icon, classes: iconClasses)) }
    for s in suffix {
        gtk_widget_set_valign(s, GTK_ALIGN_CENTER)
        adw_action_row_add_suffix(row.cast(), s)
    }
    return row
}

/// AdwComboRow over a fixed list of labels.
func comboRow(title: String, labels: [String], selected: Int = 0) -> Widget {
    let row = adw_combo_row_new()!
    adw_preferences_row_set_title(row.cast(), escapeMarkup(title))
    withCStringArray(labels) { strings in
        let model = gtk_string_list_new(strings)!
        adw_combo_row_set_model(row.cast(), model.opaque)
        g_object_unref(model.raw)
    }
    adw_combo_row_set_selected(row.cast(), UInt32(max(selected, 0)))
    return row
}

/// Native libadwaita disclosure with an action label that follows keyboard and pointer activation.
func technicalDetailsDisclosure() -> Widget {
    let row = adw_expander_row_new()!
    adw_expander_row_add_prefix(row.cast(), image("view-list-symbolic", classes: ["accent"]))
    func updateTitle() {
        let expanded = adw_expander_row_get_expanded(row.cast()) != 0
        adw_preferences_row_set_title(row.cast(), L10n.text(expanded ? .tech_details_hide : .tech_details_show))
    }
    updateTitle()
    onSignal(row, "notify::expanded") { _ in updateTitle() }
    return row
}

func preferencesGroup(title: String?, description: String? = nil) -> Widget {
    let g = adw_preferences_group_new()!
    if let title { adw_preferences_group_set_title(g.cast(), escapeMarkup(title)) }
    if let description { adw_preferences_group_set_description(g.cast(), escapeMarkup(description)) }
    return g
}

func groupAdd(_ group: Widget, _ child: Widget) {
    adw_preferences_group_add(group.cast(), child)
}

/// Row titles/subtitles in libadwaita are Pango markup by default: escape user data
/// (file names like "R&D.pdf" would otherwise render empty).
func escapeMarkup(_ text: String) -> String {
    takeString(g_markup_escape_text(text, -1)) ?? text
}

func addClasses(_ w: Widget, _ classes: [String]) {
    for c in classes { gtk_widget_add_css_class(w, c) }
}

func setClass(_ w: Widget, _ name: String, _ on: Bool) {
    on ? gtk_widget_add_css_class(w, name) : gtk_widget_remove_css_class(w, name)
}

func setVisible(_ w: Widget, _ visible: Bool) {
    gtk_widget_set_visible(w, visible ? 1 : 0)
}

func setSensitive(_ w: Widget, _ sensitive: Bool) {
    gtk_widget_set_sensitive(w, sensitive ? 1 : 0)
}

func margins(_ w: Widget, _ all: Int32) {
    gtk_widget_set_margin_top(w, all)
    gtk_widget_set_margin_bottom(w, all)
    gtk_widget_set_margin_start(w, all)
    gtk_widget_set_margin_end(w, all)
}

/// Scrolled page body: AdwClamp (readable max width) inside a vertical-only GtkScrolledWindow.
/// `top` spans the full width above the clamp (the card wallet: its neighbour cards run to the window edge).
func scrolledPage(_ content: Widget, maxWidth: Int32 = 720, top: Widget? = nil) -> Widget {
    let clamp = adw_clamp_new()!
    adw_clamp_set_maximum_size(clamp.opaque, maxWidth)
    adw_clamp_set_child(clamp.opaque, content)
    let scroll = gtk_scrolled_window_new()!
    gtk_scrolled_window_set_policy(scroll.opaque, GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
    gtk_scrolled_window_set_child(scroll.opaque, top.map { vbox(spacing: 0, [$0, clamp]) } ?? clamp)
    gtk_widget_set_vexpand(scroll, 1)
    return scroll
}

// MARK: - CSS

/// Installs app CSS for the default display (accent colors come from libadwaita's own variables).
func installCSS(_ css: String) {
    let provider = gtk_css_provider_new()
    gtk_css_provider_load_from_string(provider, css)
    gtk_style_context_add_provider_for_display(gdk_display_get_default(), provider.map { OpaquePointer($0) },
                                               UInt32(GTK_STYLE_PROVIDER_PRIORITY_APPLICATION))
}

// MARK: - GObject properties (g_object_set is variadic; set one property through a GValue)

func setProperty(_ object: GPointer, _ name: String, bool value: Bool) {
    var v = GValue()
    g_value_init(&v, g_type_from_name("gboolean"))
    g_value_set_boolean(&v, value ? 1 : 0)
    g_object_set_property(object.object, name, &v)
    g_value_unset(&v)
}

func setProperty(_ object: GPointer, _ name: String, string value: String) {
    var v = GValue()
    g_value_init(&v, g_type_from_name("gchararray"))
    g_value_set_string(&v, value)
    g_object_set_property(object.object, name, &v)
    g_value_unset(&v)
}

/// `const char * const *` (NULL-terminated) for the duration of `body`.
func withCStringArray<R>(_ strings: [String], _ body: (UnsafePointer<UnsafePointer<CChar>?>) -> R) -> R {
    let copies = strings.map { strdup($0) }
    defer { copies.forEach { free($0) } }
    let array: [UnsafePointer<CChar>?] = copies.map { UnsafePointer($0) } + [nil]
    return array.withUnsafeBufferPointer { body($0.baseAddress!) }
}

/// Accessible name for icon-only controls and unlabeled entries (gtk_accessible_update_property is variadic).
func setAccessibleLabel(_ widget: GPointer, _ text: String) {
    var property = GTK_ACCESSIBLE_PROPERTY_LABEL
    var value = GValue()
    g_value_init(&value, g_type_from_name("gchararray"))
    g_value_set_string(&value, text)
    gtk_accessible_update_property_value(widget.opaque, 1, &property, &value)
    g_value_unset(&value)
}

/// Boolean accessible state; optional booleans such as EXPANDED/SELECTED use an integer
/// GValue so GTK can also represent "undefined". Let GTK initialize the required value type.
func setAccessibleState(_ widget: GPointer, _ state: GtkAccessibleState, _ on: Bool) {
    var key = state
    var value = GValue()
    gtk_accessible_state_init_value(state, &value)
    if g_type_check_value_holds(&value, g_type_from_name("gint")) != 0 {
        g_value_set_int(&value, on ? 1 : 0)
    } else {
        g_value_set_boolean(&value, on ? 1 : 0)
    }
    gtk_accessible_update_state_value(widget.opaque, 1, &key, &value)
    g_value_unset(&value)
}

/// Screen-reader announcement (GTK ≥ 4.14), e.g. "the selected card changed".
func announce(_ widget: GPointer, _ text: String) {
    gtk_accessible_announce(widget.opaque, text, GTK_ACCESSIBLE_ANNOUNCEMENT_PRIORITY_MEDIUM)
}

/// AdwStatusPage look (large icon, title-1, wrapped description) for use *inside* scrolled content:
/// AdwStatusPage has its own scrolled window and collapses to a sliver when placed in a box.
struct StatusHeader {
    let root: Widget
    let icon: Widget
    let title: Widget
    let body: Widget

    init(icon name: String, size: Int32 = 96) {
        icon = image(name, size: size, classes: ["dim-label"])
        title = label("", classes: ["title-1"], xalign: 0.5, wrap: true)
        body = label("", classes: ["body"], xalign: 0.5, wrap: true)
        gtk_label_set_justify(body.opaque, GTK_JUSTIFY_CENTER)
        gtk_label_set_justify(title.opaque, GTK_JUSTIFY_CENTER)
        root = vbox(spacing: 12, [icon, title, body])
        gtk_widget_set_margin_top(root, 24)
        gtk_widget_set_margin_bottom(icon, 12)
    }

    func set(icon name: String? = nil, title text: String, body bodyText: String) {
        if let name { gtk_image_set_from_icon_name(icon.opaque, name) }
        setLabel(title, text)
        setLabel(body, bodyText)
        setVisible(body, !bodyText.isEmpty)
    }
}

/// GTK ticks run before layout. The second tick sees the allocation of
/// widgets added this turn. Stop ticking once that layout has been used.
func afterLayout(_ widget: Widget, _ action: @escaping () -> Void) {
    var first = true
    let update = { () -> gboolean in
        if first { first = false; return 1 }
        action()
        return 0
    }
    let thunk: GtkTickCallback = { _, _, data in
        unbox(data, as: (() -> gboolean).self)()
    }
    gtk_widget_add_tick_callback(widget, thunk, retained(update), releaseData)
}


/// Frame callbacks for layout-dependent behavior (e.g. centering a card after allocation).
func onFrame(_ widget: Widget, _ update: @escaping () -> Void) {
    let thunk: GtkTickCallback = { _, _, data in
        unbox(data, as: (() -> Void).self)()
        return 1
    }
    gtk_widget_add_tick_callback(widget, thunk, retained(update), releaseData)
}

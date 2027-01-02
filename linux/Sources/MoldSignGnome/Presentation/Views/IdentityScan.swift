import CAdwaita
import Foundation
import MoldSignKit

var identityCameraAvailable: Bool {
    FileManager.default.isReadableFile(atPath: "/dev/video0") &&
        FileManager.default.isExecutableFile(atPath: "/usr/bin/ffmpeg")
}

private func choosePrintedPhoto(parent: Widget, title: L10n.Key, selected: @escaping (String) -> Void) {
    chooseFiles(parent: parent.cast(), title: L10n.text(title), multiple: false,
                filters: [("JPEG, PNG", ["jpg", "jpeg", "png"])]) { paths in
        if let path = paths.first { selected(path) }
    }
}

func scanAccessNumber(parent: Widget, camera: Bool, completion: @escaping (String) -> Void) {
    func scan(_ path: String?) {
        scanIdentity(parent: parent, source: path, can: true) { number, _, _ in completion(number) }
    }
    if camera { scan(nil) }
    else { choosePrintedPhoto(parent: parent, title: .linux_scan_file) { scan($0) } }
}

/// A user-initiated local scan. No OCR result bypasses the printed-data review.
func chooseIdentityScan(parent: Widget, completion: @escaping (String, String, String) -> Void) {
    let file = {
        choosePrintedPhoto(parent: parent, title: .linux_cards_scan) { path in
            scanIdentity(parent: parent, source: path, can: false, completion: completion)
        }
    }
    guard identityCameraAvailable else { file(); return }
    let dialog = adw_alert_dialog_new(L10n.text(.linux_cards_scan), L10n.text(.linux_cards_hint))!
    adw_alert_dialog_add_response(dialog.cast(), "cancel", L10n.text(.ui_cancel))
    adw_alert_dialog_add_response(dialog.cast(), "file", L10n.text(.linux_scan_file))
    adw_alert_dialog_add_response(dialog.cast(), "camera", L10n.text(.linux_scan_camera))
    adw_alert_dialog_set_response_appearance(dialog.cast(), "camera", ADW_RESPONSE_SUGGESTED)
    onSignal(dialog, "response") { raw in
        switch raw.map({ String(cString: $0.assumingMemoryBound(to: CChar.self)) }) {
        case "file": file()
        case "camera": scanIdentity(parent: parent, source: nil, can: false, completion: completion)
        default: break
        }
    }
    adw_dialog_present(dialog, parent)
}

private enum ScanFailure: Error { case missingEngine, invalidImage }

private func readScanFrame(_ file: String?) throws -> Data {
    let limit = 16 * 1024 * 1024
    if let file {
        guard (try FileManager.default.attributesOfItem(atPath: file)[.type] as? FileAttributeType) == .typeRegular
        else { throw ScanFailure.invalidImage }
        let input = try FileHandle(forReadingFrom: URL(fileURLWithPath: file))
        defer { try? input.close() }
        guard let data = try input.read(upToCount: limit + 1), data.count <= limit else { throw ScanFailure.invalidImage }
        return data
    }
    // A single natural-direction frame. Never put a photo, path or field in a shell command or a temporary file.
    let camera = Process()
    let output = Pipe()
    camera.executableURL = URL(fileURLWithPath: "/usr/bin/ffmpeg")
    camera.arguments = ["-nostdin", "-loglevel", "error", "-f", "video4linux2", "-i", "/dev/video0",
                        "-frames:v", "1", "-f", "image2pipe", "-vcodec", "mjpeg", "pipe:1"]
    camera.standardOutput = output
    camera.standardError = FileHandle.nullDevice
    try camera.run()
    DispatchQueue.global().asyncAfter(deadline: .now() + 6) { if camera.isRunning { camera.terminate() } }
    defer {
        try? output.fileHandleForReading.close()
        if camera.isRunning { camera.terminate() }
    }
    var data = Data()
    while let chunk = try output.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
        guard data.count + chunk.count <= limit else { throw ScanFailure.invalidImage }
        data.append(chunk)
    }
    return data
}

private func scanIdentity(parent: Widget, source: String?, can: Bool, completion: @escaping (String, String, String) -> Void) {
    let dialog = adw_alert_dialog_new(L10n.text(.linux_scan_reading), nil)!
    let picture = source == nil ? gtk_picture_new() : nil
    if let picture {
        gtk_widget_set_size_request(picture, 320, 200)
        adw_alert_dialog_set_extra_child(dialog.cast(), picture)
    }
    adw_alert_dialog_add_response(dialog.cast(), "cancel", L10n.text(.ui_cancel))
    var active = true
    // AdwAlertDialog passes the response ID before the callback's user data.
    onSignal(dialog, "response") { _ in active = false }
    onSignal(dialog, "closed") { active = false }
    adw_dialog_present(dialog, parent)

    func read(_ remaining: Int) {
        guard active else { return }
        // The worker only handles data. All GTK state, including cancellation,
        // is read or changed on the GTK main loop.
        let worker = DispatchWorkItem {
            do {
                let frame = try readScanFrame(source)
                if source == nil {
                    onMain {
                        guard active, let picture else { return }
                        let bytes = frame.withUnsafeBytes { g_bytes_new($0.baseAddress, gsize($0.count)) }!
                        defer { g_bytes_unref(bytes) }
                        if let texture = gdk_texture_new_from_bytes(bytes, nil) {
                            gtk_picture_set_paintable(picture.opaque, texture)
                            g_object_unref(texture.raw)
                        }
                    }
                }
                var available: Int32 = 1
                let recognized = frame.withUnsafeBytes {
                    esb_scan_printed($0.bindMemory(to: UInt8.self).baseAddress, gsize($0.count), &available, can ? 1 : 0)
                }
                guard let recognized else { throw available == 0 ? ScanFailure.missingEngine : ScanFailure.invalidImage }
                defer { g_free(recognized) }
                let rows = String(cString: recognized).split(whereSeparator: { $0.isNewline }).map { [String($0)] }
                let values: (String, String, String)
                if can {
                    guard let number = IdentityDocumentRows.accessNumber(from: rows) else { throw ScanFailure.invalidImage }
                    values = (number, "", "")
                } else {
                    let fields = try IdentityDocumentRows.fields(from: rows, fast: true)
                    values = (fields.documentNumber, fields.birthDate, fields.expiryDate)
                }
                onMain {
                    guard active else { return }
                    active = false
                    adw_dialog_close(dialog)
                    completion(values.0, values.1, values.2)
                }
            } catch {
                let missing = error as? ScanFailure == .missingEngine
                onMain {
                    guard active else { return }
                    if !missing && remaining > 0 { read(remaining - 1); return }
                    adw_alert_dialog_set_heading(dialog.cast(), L10n.text(can ? .ro_can_scan : .linux_cards_scan))
                    adw_alert_dialog_set_body(dialog.cast(), L10n.text(missing ? .linux_scan_missing : can ? .ro_scan_failed : .linux_scan_failed))
                }
            }
        }
        DispatchQueue.global(qos: .userInitiated).async(execute: worker)
    }
    // Let libadwaita finish its opening transition before an immediate result can close the sheet.
    after(milliseconds: 300) { read(source == nil ? 7 : 0) }
}

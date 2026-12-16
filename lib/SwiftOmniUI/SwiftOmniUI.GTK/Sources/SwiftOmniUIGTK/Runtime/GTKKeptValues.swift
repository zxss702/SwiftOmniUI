//
//  GTKKeptValues.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIGTK

/// The application's kept values in a file of the host's own - the desktop keeps no store an application can use
/// without a schema installed: read before the first scene, written whole as each changes.
/// Design: docs/design/platforms/gtk/runtime.md#kept-values
@MainActor
enum GTKKeptValues {
    /// The folder the file stands in; nil for the user's state folder, under the application's ID.
    static var folder: String?

    /// The file the application's values stand in.
    static func file(for applicationID: String) -> String {
        (folder ?? String(cString: g_get_user_state_dir()) + "/" + applicationID) + "/kept values.txt"
    }

    /// Hands the core every kept value there is, before the first render reads one. The
    /// manifest a claimed key is listed under names keys the first pass did not - read after it.
    static func restore(into core: CoreLink, applicationID: String) {
        AppStorageDefaults.restore(into: core, legacy: read(file(for: applicationID)))
    }

    /// Keeps a key's new value, as the act `persistValue` carries it: the whole file written aside, then moved into
    /// place, so a failed write leaves the old.
    static func keep(_ call: HostActCall, core: CoreLink, applicationID: String) {
        if let name = call.arguments.first?.name, HostBoundary.persistentUsesDefaults(name) {
            if !AppStorageDefaults.flush() { GTKRenderer.log.error("the defaults could not be written") }
        } else {
            let file = file(for: applicationID)
            var kept = read(file)
            guard kept.keep(call.arguments, keys: core.persistentKeys) else { return }
            if !write(kept, to: file) { GTKRenderer.log.error("the kept values could not be written") }
        }
    }

    /// Writes `kept` whole to `file`, aside and then in its place; whether it was written.
    static func write(_ kept: KeptValuesText, to file: String) -> Bool {
        if let folder = g_path_get_dirname(file) {
            g_mkdir_with_parents(folder, 0o700)
            g_free(folder)
        }
        return g_file_set_contents(file, kept.text, -1, nil) != 0
    }

    /// What `file` holds; nothing where there is no such file.
    static func read(_ file: String) -> KeptValuesText {
        var contents: UnsafeMutablePointer<gchar>?
        guard g_file_get_contents(file, &contents, nil, nil) != 0, let contents else { return KeptValuesText("") }
        defer { g_free(contents) }
        return KeptValuesText(String(cString: contents))
    }
}

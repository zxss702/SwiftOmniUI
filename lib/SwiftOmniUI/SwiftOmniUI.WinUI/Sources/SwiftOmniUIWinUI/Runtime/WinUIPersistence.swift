//
//  WinUIPersistence.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// The application's kept values and its scenes, in stores of the host's own - Windows keeps none for an application
/// that is no package, and restores no windows: read before the first scene, written whole as each changes, as the
/// host layer's texts (`KeptValuesText`, `KeptScenes`).
/// Design: docs/design/platforms/winui/runtime.md#kept-values
@MainActor
enum WinUIPersistence {
    /// Hands the core every kept value there is, before the first render reads one. The
    /// manifest a claimed key is listed under names keys the first pass did not - read after it.
    static func restore(into core: CoreLink) {
        AppStorageDefaults.restore(into: core, legacy: read())
    }

    /// Keeps a key's new value, as the act `persistValue` carries it.
    static func keep(_ call: HostActCall, core: CoreLink) {
        if let name = call.arguments.first?.name, HostBoundary.persistentUsesDefaults(name) {
            if !AppStorageDefaults.flush() { WinUIRenderer.log.error("the defaults could not be written") }
        } else {
            var kept = read()
            guard kept.keep(call.arguments, keys: core.persistentKeys) else { return }
            write(kept)
        }
    }

    /// The file the kept values stand in, and the one the scenes do.
    static let valuesFile = "kept values.txt"
    // The legacy file kept pre-close snapshots even after every window closed.
    // Their open/closed status cannot be recovered, so do not replay them after
    // upgrading. The new store records only sessions with windows still open.
    static let scenesFile = "open scenes.txt"

    /// What the store holds; nothing where there is none.
    static func read() -> KeptValuesText {
        KeptValuesText(WinUIStrings.read { swiftomniui_winui_stored(valuesFile, $0, $1) })
    }

    /// Writes `kept` whole in place of the store.
    static func write(_ kept: KeptValuesText) {
        if !swiftomniui_winui_store(valuesFile, kept.text) { WinUIRenderer.log.error("the kept values could not be written") }
    }

    /// The scenes kept for this start; none where none were.
    static func readScenes() -> KeptScenes {
        KeptScenes(WinUIStrings.read { swiftomniui_winui_stored(scenesFile, $0, $1) })
    }

    /// Writes the scenes' text whole in place of their store.
    static func writeScenes(_ text: String) {
        if !swiftomniui_winui_store(scenesFile, text) { WinUIRenderer.log.error("the kept scenes could not be written") }
    }
}

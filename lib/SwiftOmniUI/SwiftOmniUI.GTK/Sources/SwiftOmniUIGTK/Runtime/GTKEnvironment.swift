//
//  GTKEnvironment.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIGTK

/// What the device, the application, the desktop's style and the screen are, told to the core as the host starts,
/// and again whenever the desktop says one changed; and what the user asks of animation.
/// Design: docs/design/platforms/gtk/runtime.md#the-environment
@MainActor
enum GTKEnvironment {
    /// Tells `core` what the host stands on: what never changes, then what may.
    static func report(to core: CoreLink, applicationID: String) {
        core.setApplicationInfo(HostApplicationInfo(
            name: g_get_application_name().map { String(cString: $0) } ?? "", packageName: applicationID,
            versionString: "", buildString: ""))
        reportChanging(to: core)
    }

    /// Tells `core` what may change as it stands now: the desktop's style, dark or light, and the locale.
    static func reportChanging(to core: CoreLink) {
        let style = adw_style_manager_get_default()
        core.setColorScheme(adw_style_manager_get_dark(style) != 0 ? .dark : .light)
        core.setLocaleInfo(locale)
    }

    /// Calls `changed` whenever the desktop's style turns dark or light.
    static func watch(_ changed: @escaping @MainActor () -> Void) {
        onChange = changed
        guard !watching else { return }
        watching = true
        let style = adw_style_manager_get_default()!
        connectNotify(UnsafeMutableRawPointer(style), "dark", number: 0) { _, _, _ in
            MainActor.assumeIsolated { GTKEnvironment.onChange?() }
        }
    }

    private static var watching = false
    private static var onChange: (@MainActor () -> Void)?

    /// No-op: display info is no longer reported to Core.
    static func reportDisplay(to core: CoreLink, window: GTKWidget) {}

    /// Whether the user asked for less animation: the desktop's animations turned off.
    /// Design: docs/design/platforms/gtk/animation.md#less-animation
    static var reducesMotion: Bool {
        guard let settings = gtk_settings_get_default() else { return false }

        var value = GValue()
        g_value_init(&value, g_type_from_name("gboolean"))
        defer { g_value_unset(&value) }
        g_object_get_property(UnsafeMutablePointer<GObject>(settings), "gtk-enable-animations", &value)
        return g_value_get_boolean(&value) == 0
    }
}

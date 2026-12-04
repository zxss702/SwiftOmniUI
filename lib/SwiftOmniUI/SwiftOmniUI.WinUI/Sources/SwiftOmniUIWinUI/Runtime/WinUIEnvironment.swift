// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// What the device, the application, the user's locale, the battery, the network, the system's color scheme and the screen
/// are, told to the core as the host starts, and again whenever Windows says one changed.
/// Design: docs/design/platforms/winui/runtime.md#the-environment
@MainActor
enum WinUIEnvironment {
    /// Tells `core` what the host stands on: what never changes, then what may.
    static func report(to core: CoreLink) {
        if let device = HostDeviceInfo(words: facts(SwiftOmniUIFactsDevice), formFactor: .desktop, platform: "Windows") {
            core.setDeviceInfo(device)
        }
        let application = facts(SwiftOmniUIFactsApplication)
        if application.count == 4 {
            core.setApplicationInfo(HostApplicationInfo(
                name: DesktopApplicationInfo.displayName ?? application[0], packageName: application[1], versionString: application[2],
                buildString: application[3]))
        }
        reportChanging(to: core)
    }

    /// Tells `core` the color scheme, the user's locale, the battery and the network, as they stand now.
    static func reportChanging(to core: CoreLink) {
        let colorScheme = facts(SwiftOmniUIFactsTheme)
        core.setColorScheme(colorScheme.first == "1" ? .dark : .light)

        if let locale = HostLocaleInfo(words: facts(SwiftOmniUIFactsLocale)) { core.setLocaleInfo(locale) }

        let battery = facts(SwiftOmniUIFactsBattery)
        if battery.count == 5 {
            let level = Double(battery[1]) ?? 1
            core.setBatteryInfo(HostBatteryInfo(
                present: battery[0] == "1", level: level, charging: battery[2] == "1", onMains: battery[3] == "1",
                full: level >= 1, saving: battery[4] == "1"))
        }

        let network = facts(SwiftOmniUIFactsConnectivity)
        if network.count == 2 {
            core.setConnectivityInfo(HostConnectivityInfo(
                access: Int32(Double(network[0]) ?? 0), connections: Int32(Double(network[1]) ?? 0)))
        }
    }

    /// Tells `core` the screen `window` stands on, as it is turned now.
    static func reportDisplay(to core: CoreLink, window: WinUIWindow) {
        let display = facts(SwiftOmniUIFactsDisplay, window: window.handle)
        guard display.count == 5 else { return }
        if let frequency = Double(display[3]), frequency > 1 {
            WinUIFrameClock.current?.refreshInterval = 1_000 / frequency
        }

        core.setDisplayInfo(HostDisplayInfo(
            width: Double(display[0]) ?? 0, height: Double(display[1]) ?? 0, density: Double(display[2]) ?? 1,
            quarterTurns: Int(Double(display[4]) ?? 0), refreshRate: Double(display[3]) ?? 60))
    }

    /// One group of facts, as the relay reads them.
    private static func facts(_ kind: SwiftOmniUIFacts, window: SwiftOmniUIObjectRef? = nil) -> [String] {
        var text = ""
        withUnsafeMutablePointer(to: &text) { output in
            swiftomniui_winui_facts(kind, window, output) { context, utf8, length in
                context!.assumingMemoryBound(to: String.self).pointee =
                    String(decoding: UnsafeRawBufferPointer(start: utf8, count: length), as: UTF8.self)
            }
        }
        return text.split(separator: "\u{1F}", omittingEmptySubsequences: false).dropLast().map(String.init)
    }
}

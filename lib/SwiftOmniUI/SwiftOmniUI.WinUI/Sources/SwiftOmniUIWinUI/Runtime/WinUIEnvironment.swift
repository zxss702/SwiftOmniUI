//
//  WinUIEnvironment.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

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
        let application = facts(SwiftOmniUIFactsApplication)
        if application.count == 4 {
            core.setApplicationInfo(HostApplicationInfo(
                name: DesktopApplicationInfo.displayName ?? application[0], packageName: application[1], versionString: application[2],
                buildString: application[3]))
        }
        reportChanging(to: core)
    }

    /// Tells `core` the color scheme and the user's locale, as they stand now.
    static func reportChanging(to core: CoreLink) {
        let colorScheme = facts(SwiftOmniUIFactsTheme)
        core.setColorScheme(colorScheme.first == "1" ? .dark : .light)

        if let locale = HostLocaleInfo(words: facts(SwiftOmniUIFactsLocale)) { core.setLocaleInfo(locale) }
    }

    /// Updates the frame clock from the screen `window` stands on.
    static func reportDisplay(to core: CoreLink, window: WinUIWindow) {
        let display = facts(SwiftOmniUIFactsDisplay, window: window.handle)
        guard display.count == 5 else { return }
        if let frequency = Double(display[3]), frequency > 1 {
            WinUIFrameClock.current?.refreshInterval = 1_000 / frequency
        }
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

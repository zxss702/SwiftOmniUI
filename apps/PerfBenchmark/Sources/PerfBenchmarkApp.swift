//
//  PerfBenchmarkApp.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUI

/// The benchmark application.
///
/// It runs one scene whose main window is a tabbed router over the scenarios,
/// and that may open additional identical windows for the multi-window cost. The
/// styles and the default animation law are installed as the app is made, before
/// the first description.
struct PerfBenchmarkApp: App {
    @Environment private var application: ApplicationSession

    init() {
        // One spring so every value an animated page drives carries the same law.
        application.animation = .spring(response: 300)
    }

    var body: some Scene { PerfScene() }
}

/// The scene: the tabbed main window, plus a group the app opens more of.
///
/// `WindowGroup(.child, for: Int.self)` lets `openWindow(.child, value: n)` spawn
/// one window per index, so the "more windows, more lag" path is exercised with
/// independent scenes' worth of mounted trees inside one application.
struct PerfScene: Scene {
    var windows: Windows {
        Windows {
            WindowGroup(.child, for: Int.self) { index in
                Window { ChildPage(number: index.wrappedValue) }
            }
        } main: {
            Window { RootView() }
        }
    }
}

extension WindowType {
    /// An extra benchmark window opened beside the main one.
    static let child = WindowType("com.perfbenchmark.child")
}

/// The line that names this application to the host.
@_cdecl("swiftomniui_app_register")
public func swiftomniui_app_register() {
    stateUIUseApp(PerfBenchmarkApp())
}

//
//  WinUIWindowChrome.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/11/20.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// What a window's chrome shows, composed from the visible arrangement and an authored `TitleBar`: the title, the
/// way back and the sidebar's toggle, the page's actions and those in overflow, three slots, the bar's colours, and
/// the page's menus beneath.
/// Design: docs/design/platforms/winui/pages.md#the-windows-chrome
@MainActor
struct WinUIWindowChrome {
    var title = ""
    /// The system caption can fall back to the app name without adding words
    /// to a titlebar whose page deliberately has no visible heading.
    var windowTitle: String?
    var subtitle = ""
    var showsToolbar = true
    var back: WinUIToolbarAction?
    var sidebarToggle: (() -> Void)?
    var leading: WinUIView?
    var center: WinUIView?
    var trailing: WinUIView?
    var leadingActions: [WinUIToolbarAction] = []
    var actions: [WinUIToolbarAction] = []
    var overflow: [WinUIToolbarAction] = []
    var background: HostValue?
    var backgroundVisibility: SwiftOmniUICore.Visibility = .automatic
    var foreground: HostValue?
    var menuBar = WinUIMenu()

    /// The scene's commands behind the app menu's button at the bar's leading edge - a placement group's entries,
    /// which stand for the platform's own menus on this family.
    var appMenu = WinUIMenu()

    /// While a sheet shows: its way back - its own stack's, else it going - and it going, which Escape asks.
    var sheet: (back: () -> Void, dismiss: () -> Void)?
}

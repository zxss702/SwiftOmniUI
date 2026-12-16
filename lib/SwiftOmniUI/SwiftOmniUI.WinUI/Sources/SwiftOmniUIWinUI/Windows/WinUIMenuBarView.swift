//
//  WinUIMenuBarView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

import CSwiftOmniUIWinUI

/// A window's menu bar: WinUI's `MenuBar` beneath the chrome, the visible page's menus on it, an item the user
/// chooses run by its place.
/// Design: docs/design/platforms/winui/pages.md#menus
@MainActor
final class WinUIMenuBarView: WinUIView {
    /// The menus the bar shows, as they were last written.
    private(set) var shown = WinUIMenu()

    init() {
        super.init { number in swiftomniui_winui_menu_bar_make(number) }
    }

    /// Shows `menu`, the bar written again only where what it draws changed: a menu the user holds open stays.
    func show(_ menu: WinUIMenu) {
        menuActions = menu.actions
        guard !menu.draws(like: shown) else { return }

        shown = menu
        menu.installShortcuts(on: self)
        WinUIStrings.withCStrings(menu.titles) { titles in
            WinUIStrings.withCStrings(menu.identifiers) { identifiers in
                menu.kinds.withUnsafeBufferPointer { kinds in
                    menu.enabled.withUnsafeBufferPointer { enabled in
                        swiftomniui_winui_menu_bar_set(
                            handle, number, kinds.baseAddress, titles, enabled.baseAddress, identifiers,
                            menu.mounts, Int32(kinds.count))
                    }
                }
            }
        }
    }

    override func detach() {
        swiftomniui_winui_menu_set_shortcuts(handle, number, nil, nil, nil, 0)
        super.detach()
        shown = WinUIMenu()
    }
}

//
//  MenuItemTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `MenuItemContract` on a host: an item chosen from a view's menu runs its own handler, one in a submenu too.
@_spi(Host) public enum MenuItemTests: ConformanceFamily {
    public static let name = "MenuItem"

    public static var cases: [ConformanceCase] {
        [
            ConformanceCase("anItemChosenRunsItsOwnHandler", proves: [
                Covered(MenuItemContract.self), Covered(MenuItemElementContract.clicked, on: "MenuItem"),
            ]) { s in
                let heard = Received<String>()
                s.start { MenuPage(heard: heard) }

                try s.perform(.activate, on: s.element("share Mail"))
                s.settle { heard.values == ["share Mail"] }
                try s.perform(.activate, on: s.element("copy"))
                s.settle { heard.values.count == 2 }

                s.expect(heard.values, ["share Mail", "copy"], "each item its own handler, a submenu's too")
            },
        ]
    }
}

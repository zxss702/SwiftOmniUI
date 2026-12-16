//
//  HelloWorldApp.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUI

/// The application: one window, one page.
///
/// An application is its state and the scene built from it - here a window
/// alone, which is a scene of one window. What the window SHOWS - its page and
/// the arrangement inside it - is the window's own declaration below; what it
/// is called and how big it opens are its session's, written from a view in it
/// (`@Environment private var window: WindowSession`).
public struct HelloWorldApp: App {
    public init() {}

    public var body: some Scene {
        Window {
            MainPage()
                .font(.system(size: 15))
                .foregroundStyle(Color(light: .black, dark: .white))
        }
    }
}

// Everything on screen is described in Swift and materialized by the selected
// host as native controls. The page it opens is MainPage.swift beside this
// file - and where an app wants a stack, tabs or a menu, a `NavigationStack`,
// a `TabView` or a `NavigationSplitView` goes in the window's closure instead,
// each over state the app owns. The sample app in the SwiftOmniUI repository is
// written that way throughout.

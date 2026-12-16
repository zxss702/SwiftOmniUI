//
//  OneWindowApplication.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

/// The smallest complete application around one page: one scene, one window.
public struct OneWindowApplication: App {
    /// The page, built again each time the window is.
    public let page: @Sendable @MainActor () -> any Page

    /// An application of one empty window.
    public init() {
        self.page = { EmptyView() }
    }

    /// An application showing `page` in its one window.
    public init(page: @escaping @Sendable @MainActor () -> any Page) {
        self.page = page
    }

    public var body: some Scene { OneWindow(content: page) }
}

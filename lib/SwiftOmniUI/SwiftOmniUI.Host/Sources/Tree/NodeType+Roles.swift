//
//  NodeType+Roles.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

/// What part an element plays in what a host shows, the same on every host.
/// Design: docs/design/host/tree.md#the-native-half
@_spi(Host) extension NodeType {
    /// The arrangements of pages a window shows: a page, a stack of them, tabs, a split view.
    public static let pageTypes: Set<NodeType> = [.page, .navigationStack, .tabView, .navigationSplitView]

    /// The entries that have no view of their own: structure, and the parts of another's view.
    public static let viewlessTypes: Set<NodeType> = [
        .app, .scene, .windowScene, .modalStack, .titleBar, .content, .leadingContent, .trailingContent,
        .titleView, .toolbarItems, .toolbarItem, .menuBar, .contextMenu, .menu, .menuItem, .divider, .spans,
        .span, .popover, .toolbarSpacer,
    ]

    /// A page's children that furnish its chrome rather than stand in its room.
    public static let slotTypes: Set<NodeType> = [.toolbarItems, .titleView, .menuBar, .contextMenu, .popover]
}

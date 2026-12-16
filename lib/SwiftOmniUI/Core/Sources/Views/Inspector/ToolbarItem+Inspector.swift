//
//  ToolbarItem+Inspector.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

extension ToolbarItem {
    /// The button that shows a scene's inspector and hides it again - for a
    /// page's `toolbarItems`. See `Inspector`.
    ///
    ///     @Environment private var scene: SceneSession
    ///     @Environment private var page: PageSession
    ///
    ///     VStack { … }
    ///         .onAppear { page.toolbarItems = [.inspector(scene)] }
    ///
    /// - Parameter scene: the scene whose inspector it shows - the page's own.
    public static func inspector(_ scene: SceneSession) -> ToolbarItem {
        ToolbarItem("ⓘ")
            .id("swiftomniui.inspector")
            .accessibilityIdentifier("swiftomniui.inspector")
            .onClicked { Inspector.toggle(in: scene) }
    }
}

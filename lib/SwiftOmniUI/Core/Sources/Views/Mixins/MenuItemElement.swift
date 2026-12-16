//
//  MenuItemElement.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/7.
//

/// What a toolbar item and a menu entry share: `text`,
/// `icon`, `isDestructive`, `isEnabled` - and `onClicked`, what
/// choosing one does.
///
/// Written on the item, in any order, before or after its own modifiers:
///
///     ToolbarItem("Delete")
///         .icon("trash.png")
///         .isDestructive(true)
///         .onClicked { delete() }
@preconcurrency @MainActor public protocol MenuItemElement: PropertyContainer {}

extension MenuItemElement {
    /// What the item says. Usually given in the initializer instead.
    package func text(_ value: String) -> Modified {
        setValue(MenuItemElementContract.text, value)
    }

    /// The picture on it, resolved from the application's image resources.
    package func icon(_ value: ImageSource) -> Modified {
        setValue(MenuItemElementContract.icon, value)
    }

    /// Whether the platform draws it as a destructive action. The look only: a
    /// confirmation is still the handler's to put up.
    package func isDestructive(_ value: Bool) -> Modified {
        setValue(MenuItemElementContract.isDestructive, value)
    }

    /// Whether it responds to selection. A disabled item stays visible, so the
    /// user still knows the action exists.
    public func disabled(_ value: Bool) -> Modified {
        modified { $0.disable(value) }
    }

}

extension MenuItemElement where Modified == Self {
    /// What it does - run when the item is chosen, clicked or tapped. A second
    /// `.onClicked` runs beside the first, like every typed event modifier.
    package func onClicked(_ handler: @escaping EventHandler) -> Self {
        modified { $0.addHandler(MenuItemElementContract.clicked.token, handler) }
    }
}

//
//  CheckBox.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/16.
//

extension CheckBox {
    /// Whether the box is ticked. Usually given in the initializer.
    package func isOn(_ value: Bool) -> Modified {
        setValue(CheckBoxContract.isOn, value)
    }
}

/// A box that is ticked or not.
///
///     @State private var agreed = false
///     …
///     HStack {
///         CheckBox($agreed).tint(.firebrick)
///         Text("I agree").verticalAlignment(.center)
///     }
///
/// Given a binding it shows what the binding holds and writes every tick back.
/// Given a plain `Bool` it only shows: `.onToggled` is then the one way
/// a tick reaches anywhere.
///
/// No caption of its own - a CheckBox is the box and nothing else. Put a
/// Text beside it, as above.
package struct CheckBox: VisualElement, TintElement{
    /// The node this control describes.
    public var node: Node

    /// An empty one - what a `Style<CheckBox>` is written against.
    package init() {
        node = Node(contract: CheckBoxContract.self)
    }

    /// A box that is ticked or not. One-way: what is ticked goes nowhere
    /// without `.onToggled`.
    package init(_ isOn: Bool) {
        node = Node(contract: CheckBoxContract.self)
        node.write(CheckBoxContract.isOn, isOn)
    }

    /// Two-way: shows what the binding holds, and writes back what is ticked.
    public init(_ isOn: Binding<Bool>) {
        self = CheckBox().isOn(isOn)
    }

    // Design: docs/design/views/bindings.md#two-way-controls
    /// Two-way: shows what the state holds and writes back what is ticked,
    /// with no view rebuilt for it.
    ///
    /// - Parameter value: the state shown, and written back into as the user
    ///   ticks it.
    /// - Returns: the box, wearing and reporting that value.
    package func isOn(_ value: Binding<Bool>) -> Modified {
        described(CheckBoxContract.isOn.token, value, on: CheckBoxContract.toggled.token)
    }

    // MARK: Events

}

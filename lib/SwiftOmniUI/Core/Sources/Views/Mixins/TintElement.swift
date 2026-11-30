// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

/// A control's accent: the colour the platform draws what is chosen, filled
/// or under way in - a switch that is on, the covered part of a slider, a
/// ticked box, the filled part of a bar, a spinner.
///
/// A host with no way to tint a control draws the platform's own accent.
@preconcurrency @MainActor public protocol TintElement: PropertyContainer {}

extension TintElement {
    /// The colour the control is accented in.
    ///
    ///     Switch($isOn).tint(.orange)
    ///     Slider($volume).tint(.orange)
    public func tint(_ value: Color) -> Modified {
        setValue(TintElementContract.tint, value)
    }
}

extension ModifiedContent {
    /// A modifier chain can wrap either a tintable control or a composition.
    /// Keep a control's explicit tint, and otherwise tint its descendants just
    /// as the unmodified composition's `.tint` would.
    public func tint(_ value: Color) -> ModifiedContent {
        modified { node in
            let property = TintElementContract.tint
            if LibraryContracts.wornByType[node.type]?.contains(ObjectIdentifier(TintElementContract.self)) == true {
                node.write(property, value)
            } else {
                node.writeInherited(property, value)
            }
        }
    }
}

extension TintElement where Self: VisualElement {
    /// `tint` from a state, `$x`: the host animates the property to each new
    /// value, and no view is rebuilt for it.
    public func tint(_ state: Binding<Color>) -> Modified {
        journey(TintElementContract.tint, by: state)
    }
}

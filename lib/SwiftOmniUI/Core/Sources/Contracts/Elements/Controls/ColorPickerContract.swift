//
//  ColorPickerContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// A host-native rectangle of colour.
public enum ColorPickerContract: ElementContract {
    /// The node type the contract declares.
    public static let nodeType: NodeType = "ColorPicker"

    /// Every base host presents it with its native control.
    public static let layer: ElementLayer = .native

    /// A box is a view.
    public static let tiers: [any Contract.Type] = [ViewContract.self, ControlSizeElementContract.self]

    /// What the rectangle is filled with.
    public static let color = ElementProperty<Self, Color>("color", layer: .native)

    /// How rounded the corners are: one radius for all four, or one each.
    public static let cornerRadius = ElementProperty<Self, CornerRadius>(
        "cornerRadius", layer: .native, moves: .size)

    /// The element's own members.
    public static let members: [any ContractMember] = [color, cornerRadius]
}

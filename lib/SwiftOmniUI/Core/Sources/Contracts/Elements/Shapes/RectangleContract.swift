//
//  RectangleContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// A rectangle, drawn as a shape - with square corners, or rounded ones.
public enum RectangleContract: ElementContract {
    /// The node type the contract declares.
    public static let nodeType: NodeType = "Rectangle"

    /// SwiftOmniUI composes it from smaller primitives before a host receives the
    /// tree.
    public static let layer: ElementLayer = .stateUI

    /// A rectangle is a shape.
    public static let tiers: [any Contract.Type] = [ShapeContract.self]

    /// How rounded the corners are: one radius for all four, or one each.
    public static let cornerRadius = ElementProperty<Self, CornerRadius>(
        "cornerRadius", layer: .native, moves: .size)

    /// The element's own members.
    public static let members: [any ContractMember] = [cornerRadius]
}

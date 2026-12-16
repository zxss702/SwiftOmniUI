//
//  PathContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// Whatever an outline can be, written in SVG path syntax.
public enum PathContract: ElementContract {
    /// The node type the contract declares.
    public static let nodeType: NodeType = "Path"

    /// SwiftOmniUI composes it from smaller primitives before a host receives the
    /// tree.
    public static let layer: ElementLayer = .stateUI

    /// A path is a shape.
    public static let tiers: [any Contract.Type] = [ShapeContract.self]

    /// The outline, in SVG path syntax.
    public static let data = ElementProperty<Self, String>("data", layer: .stateUI)

    /// Structured geometry; SVG remains supported for authored node data.
    public static let commands = ElementProperty<Self, [Double]>("pathCommands", layer: .stateUI, travels: false)

    /// The element's own members.
    public static let members: [any ContractMember] = [data, commands]
}

//
//  EllipseContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// An oval filling the room it is given - a circle when that room is square.
public enum EllipseContract: ElementContract {
    /// The node type the contract declares.
    public static let nodeType: NodeType = "Ellipse"

    /// SwiftOmniUI composes it from smaller primitives before a host receives the
    /// tree.
    public static let layer: ElementLayer = .stateUI

    /// An ellipse is a shape.
    public static let tiers: [any Contract.Type] = [ShapeContract.self]

    /// The element's own members.
    public static let members: [any ContractMember] = []
}

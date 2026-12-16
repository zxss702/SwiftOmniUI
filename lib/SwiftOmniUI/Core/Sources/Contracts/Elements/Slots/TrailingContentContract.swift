//
//  TrailingContentContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// The slot holding the view a container shows at its far end - a title bar's
/// trailing view.
public enum TrailingContentContract: ElementContract {
    /// The node type the contract declares.
    public static let nodeType: NodeType = "TrailingContent"

    /// It carries structure, not a platform control of its own.
    public static let layer: ElementLayer = .structure

    /// The element's own members.
    public static let members: [any ContractMember] = []
}

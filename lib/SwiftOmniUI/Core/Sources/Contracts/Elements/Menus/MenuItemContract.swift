//
//  MenuItemContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// One entry in a menu.
public enum MenuItemContract: ElementContract {
    /// The node type the contract declares.
    public static let nodeType: NodeType = "MenuItem"

    /// It carries structure, not a platform control of its own.
    public static let layer: ElementLayer = .structure

    /// An entry is an item a user chooses.
    public static let tiers: [any Contract.Type] = [MenuItemElementContract.self]

    /// The element's own members.
    public static let members: [any ContractMember] = []
}

//
//  DividerContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// A line between entries, grouping the ones above it apart from the ones
/// below.
public enum DividerContract: ElementContract {
    /// The node type the contract declares.
    public static let nodeType: NodeType = "Divider"

    /// It carries structure, not a platform control of its own.
    public static let layer: ElementLayer = .structure

    /// The element's own members.
    public static let members: [any ContractMember] = []
}

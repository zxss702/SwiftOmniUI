//
//  HStackContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// Stacks its children left to right, each as wide as it asks to be.
public enum HStackContract: ElementContract {
    /// The node type the contract declares.
    public static let nodeType: NodeType = "HStack"

    /// Every base host presents it with its native control.
    public static let layer: ElementLayer = .native

    /// A row is a stack.
    public static let tiers: [any Contract.Type] = [StackBaseContract.self]

    /// The element's own members.
    public static let members: [any ContractMember] = []
}

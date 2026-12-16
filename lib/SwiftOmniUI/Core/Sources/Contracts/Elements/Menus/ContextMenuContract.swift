//
//  ContextMenuContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// The menu a view offers where the user asks for one - a secondary click, a
/// long press.
public enum ContextMenuContract: ElementContract {
    /// The node type the contract declares.
    public static let nodeType: NodeType = "ContextMenu"

    /// It carries structure, not a platform control of its own.
    public static let layer: ElementLayer = .structure

    /// A native menu is about to expose this level. Internal content construction waits for this request.
    @_spi(Host) public static let contentRequested = ElementEvent<Self, Void>("menuContentRequested", layer: .native)

    /// The element's own members.
    public static let members: [any ContractMember] = [contentRequested]
}

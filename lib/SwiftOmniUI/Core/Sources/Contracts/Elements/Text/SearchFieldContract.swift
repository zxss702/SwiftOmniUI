//
//  SearchFieldContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// A text field for what to search for, shown as the platform's search field.
public enum SearchFieldContract: ElementContract {
    /// The node type the contract declares.
    public static let nodeType: NodeType = "SearchField"

    /// Every base host presents it with its native control.
    public static let layer: ElementLayer = .native

    /// A search field is an input of text in a font, aligned and tinted.
    public static let tiers: [any Contract.Type] = [
        InputViewContract.self, TextElementContract.self, FontElementContract.self,
        TextAlignmentElementContract.self, TintElementContract.self,
        ControlSizeElementContract.self,
    ]

    /// What the keyboard's return key is captioned.
    public static let submitLabel = ElementProperty<Self, ReturnKey>("submitLabel", layer: .adaptive)

    /// The search was submitted.
    public static let submitted = ElementEvent<Self, Void>("submitted", layer: .native)

    /// The element's own members.
    public static let members: [any ContractMember] = [submitLabel, submitted]
}

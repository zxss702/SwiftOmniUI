//
//  SpanContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/10/30.
//

/// One run of text inside a label, with its own colour, size and weight.
public enum SpanContract: ElementContract {
    /// The node type the contract declares.
    public static let nodeType: NodeType = "Span"

    /// It carries structure, not a platform control of its own.
    public static let layer: ElementLayer = .structure

    /// A run is text in a font, spaced and decorated - and no view.
    public static let tiers: [any Contract.Type] = [
        TextElementContract.self, FontElementContract.self, LineHeightElementContract.self,
        DecorableTextElementContract.self,
    ]

    /// What is drawn behind the run - a highlight over part of a line.
    public static let background = ElementProperty<Self, Color>("background", layer: .native)

    /// The picture a run draws in place of words - what `Text(Image)` writes;
    /// its glyph stands at the picture's size.
    public static let image = ElementProperty<Self, ImageSource>("image", layer: .native)

    /// The element's own members.
    public static let members: [any ContractMember] = [background, image]
}

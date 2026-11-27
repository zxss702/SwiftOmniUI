// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

/// A text field of several lines.
public enum TextEditorContract: ElementContract {
    /// The node type the contract declares.
    public static let nodeType: NodeType = "TextEditor"

    /// Every base host presents it with its native control.
    public static let layer: ElementLayer = .native

    /// An editor is an input of text in a font, aligned.
    public static let tiers: [any Contract.Type] = [
        InputViewContract.self, TextElementContract.self, FontElementContract.self,
        TextAlignmentElementContract.self, ScrollContentElementContract.self,
        PaddingElementContract.self, ControlSizeElementContract.self,
    ]

    /// Whether the editor grows as the text does.
    public static let growsWithText = ElementProperty<Self, Bool>("growsWithText", layer: .native)

    /// The name of an optional in-process transform for native text paste.
    public static let pasteTextTransform = ElementProperty<Self, String>("pasteTextTransform", layer: .provider, travels: false)

    /// The element's own members.
    public static let members: [any ContractMember] = [growsWithText, pasteTextTransform]
}
/// Named transforms shared by an app and its in-process text editor host.
@MainActor
public enum TextEditorPasteTransforms {
    private static var transforms: [String: (String) -> String?] = [:]

    /// Register a transform once for the lifetime of the app. Return nil to paste the original text.
    public static func register(_ name: String, transform: @escaping (String) -> String?) -> String {
        transforms[name] = transform
        return name
    }

    @_spi(Host) public static func resolve(_ name: String) -> ((String) -> String?)? {
        transforms[name]
    }
}

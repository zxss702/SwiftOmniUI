//
//  TextEditorContract.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/15.
//  Update by 知阳 on 2026/12/6.
//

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

    /// The name of an optional in-process observer for native caret/selection changes.
    public static let selectionObserver = ElementProperty<Self, String>("selectionObserver", layer: .provider, travels: false)

    /// The element's own members.
    public static let members: [any ContractMember] = [growsWithText, pasteTextTransform, selectionObserver]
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

/// Named selection observers shared by an app and its in-process text editor host.
/// Callbacks receive `(start, length)` in Swift `Character` offsets.
@MainActor
public enum TextEditorSelectionObservers {
    private static var observers: [String: (Int, Int) -> Void] = [:]

    /// Register an observer for native caret/selection changes.
    public static func register(_ name: String, observer: @escaping (Int, Int) -> Void) -> String {
        observers[name] = observer
        return name
    }

    /// Unregister a previously registered observer.
    public static func unregister(_ name: String) {
        observers.removeValue(forKey: name)
    }

    @_spi(Host) public static func resolve(_ name: String) -> ((Int, Int) -> Void)? {
        observers[name]
    }
}

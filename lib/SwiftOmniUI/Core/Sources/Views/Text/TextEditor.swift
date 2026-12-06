// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

/// `TextEditor`'s own properties, shared by the control and its
/// `Style<TextEditor>`.
public protocol TextEditorProperties: PropertyContainer {}

extension TextEditorProperties {
    /// Whether the editor grows as the text does.
    ///
    ///     TextEditor($notes).growsWithText(true)
    ///
    /// Growing, the control takes the height of its text on every edit; not
    /// growing, the default, it keeps the height it was given and scrolls the
    /// text inside it. A growing editor wants a ScrollView above it, having no
    /// height of its own to stop at.
    @_spi(Host) public func growsWithText(_ value: Bool) -> Modified {
        setValue(TextEditorContract.growsWithText, value)
    }
}

/// A text field of several lines.
///
///     @State private var notes = ""
///     …
///     TextEditor($notes)
///         .placeholder("Anything worth remembering")
///         .frame(height: 120)
///
/// A `TextField` with room: the same two-way binding and `onTextChanged`, over
/// a field that wraps and keeps the newlines the user types. A Return is
/// text here, so it has no `onSubmitted`; `isFocused` says when the editing
/// ends.
public struct TextEditor: InputView, TextElement, FontElement, TextAlignmentElement, TextEditorProperties {
    /// The node this control describes.
    public var node: Node

    /// An empty one - what a `Style<TextEditor>` is written against.
    public init() {
        node = Node(contract: TextEditorContract.self)
    }

    /// An editor showing `text`. One-way: what is typed goes nowhere without
    /// `.onTextChanged`, which is what the binding form does for you.
    public init(_ text: String) {
        node = Node(contract: TextEditorContract.self)
        node.write(TextElementContract.text, text)
    }

    /// Two-way: shows what the binding holds, and writes back what is typed.
    /// `init(_:)` under SwiftUI's `text:` label.
    public init(text: Binding<String>) {
        self.init(text)
    }

    /// The same two-way editor, under the bare label - `TextEditor($text)`.
    public init(_ text: Binding<String>) {
        self = TextEditor().text(text)
    }

    /// An editor captioned `title` while it is empty, two-way on `text` - the
    /// SwiftUI spelling of `TextEditor(text).placeholder(title)`.
    ///
    ///     TextEditor("Notes", text: $draft)
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, text: Binding<String>) {
        self = TextEditor(text).placeholder(String(title))
    }

    /// The same, its caption looked up - `TextEditor("Notes", text: $draft)`
    /// looks "Notes" up, as SwiftUI's does.
    public init(_ titleKey: LocalizedStringKey, text: Binding<String>) {
        self = TextEditor(text).placeholder(titleKey)
    }

    /// The same two-way text as `TextEditor($text)`, written as a modifier.
    /// Design: docs/design/views/bindings.md#two-way-controls
    @_spi(Host) public func text(_ value: Binding<String>) -> Modified {
        value.image == nil
            ? described(TextElementContract.text.token, value, on: .textChanged)
            : words(TextElementContract.text.token, by: value, mode: .inOut)
    }

}

extension TextEditor {
    /// Apply a named, in-process transform to text pasted into this editor on supporting hosts.
    public func pasteTextTransform(_ name: String) -> Modified {
        setValue(TextEditorContract.pasteTextTransform, name)
    }

    /// Observe native caret/selection changes via a named in-process observer on supporting hosts.
    public func selectionObserver(_ name: String) -> Modified {
        setValue(TextEditorContract.selectionObserver, name)
    }

    /// Set the editor's caret position and selection length in Swift `Character` offsets.
    public func textSelection(cursorPosition: Int, selectionLength: Int = 0) -> Modified {
        modified {
            $0.props[InputViewContract.cursorPosition.token] = cursorPosition.propValue
            $0.props[InputViewContract.selectionLength.token] = selectionLength.propValue
        }
    }

    /// `growsWithText` from a state, `$x`.
    @_spi(Host) public func growsWithText(_ state: Binding<Bool>) -> Modified {
        plain(.growsWithText, by: state)
    }
}

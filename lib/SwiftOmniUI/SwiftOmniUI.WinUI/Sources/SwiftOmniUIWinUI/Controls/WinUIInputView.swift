//
//  WinUIInputView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/6.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// Words the user types - a WinUI `TextBox` on one line or several, or an `AutoSuggestBox` - whose typing reaches
/// Swift through the relay as it happens.
/// Design: docs/design/platforms/winui/controls.md#a-field-and-its-words
@MainActor
class WinUIInputView: WinUIView {
    override var isPlatformViewOverlay: Bool { true }
    override var takesDirection: Bool { true }

    /// What the view does when the user changes its words, handed all of them.
    var onTextChanged: ((String) -> Void)?

    /// What the view does when the user moves the caret or changes the selection (character start, length).
    var onSelectionChanged: ((Int, Int) -> Void)?

    /// What the view does when the user submits it: Enter in a field, a search box's query.
    var onSubmitted: (() -> Void)?

    /// The most characters the user can type; nil for no bound.
    var maximumLength: Int?

    // Some templates deliver more than one native TextChanged for the same
    // accepted value. Compare the text itself, not the number of callbacks.
    private var knownText = ""

    /// The words the view shows now, read back from WinUI.
    var text: String {
        Self.lines(WinUIView.words(of: handle))
    }

    /// `words` with each line ending as SwiftOmniUI's does: WinUI's text box ends a line with a carriage return.
    /// Design: docs/design/platforms/winui/controls.md#a-field-and-its-words
    private static func lines(_ words: String) -> String {
        words.replacing("\r\n", with: "\n").replacing("\r", with: "\n")
    }

    /// Tracks whether the most recent `setText` call actually rewrote the native control's text.
    private(set) var didRewriteNativeText = false

    /// Writes the words where they differ from the view's, with the caret after them.
    func setText(_ text: String) {
        knownText = Self.lines(text)
        // A multiline binding echoes LF for WinUI's CR without changing the editor's words.
        if self is WinUITextEditorView, knownText == self.text {
            didRewriteNativeText = false
            return
        }
        didRewriteNativeText = true
        swiftomniui_winui_field_set_text(handle, text)
    }

    /// The words shown while there are none.
    func setPlaceholder(_ placeholder: String?) {
        swiftomniui_winui_field_set_placeholder(handle, placeholder ?? "")
    }

    /// How the words are taken: read only, and with `traits` - spell checked, predicted, and the keyboard's scope.
    func setBehaviour(readOnly: Bool, traits: InputTraits) {
        swiftomniui_winui_field_set_behaviour(
            handle, readOnly, traits.checksSpelling, traits.predicts, WinUIInputScope(traits).rawValue)
    }

    /// The case typing takes: WinUI puts each letter typed in it.
    func setCasing(_ textCase: TextCase) {
        swiftomniui_winui_field_set_casing(handle, textCase.rawValue)
    }

    /// The words across the view, and the placeholder's colour; nil for the platform's.
    func setLook(alignment: TextAlignment, placeholderColor: HostValue?) {
        let argb = placeholderColor?.argb
        swiftomniui_winui_field_set_look(handle, alignment.rawValue, argb ?? 0, argb != nil)
    }

    /// Puts the caret `start` characters in and selects `length` from it, in the UTF-16 units WinUI counts
    /// (`InputWords.utf16Selection`).
    func select(start: Int, length: Int) {
        let units = InputWords.utf16Selection(start: start, length: length, in: text)
        swiftomniui_winui_field_select(handle, Int32(clamping: units.start), Int32(clamping: units.length))
    }

    /// The words changed: kept within `maximumLength`, then handed on - a program's own write says nothing.
    func typed(_ text: String) {
        guard !ProgramWrite.isWriting else { return }

        let normalized = Self.lines(text)
        let cut = InputWords.cut(normalized, toBound: maximumLength)
        let kept = cut ?? normalized
        let changed = kept != knownText
        knownText = kept
        if let cut { ProgramWrite.perform { setText(cut) } }
        if changed { onTextChanged?(kept) }
    }

    /// The caret or selection moved from user input - a program's own write says nothing.
    func selectionChanged(utf16Start: Int, utf16Length: Int) {
        guard !ProgramWrite.isWriting, let onSelectionChanged else { return }
        let selection = InputWords.characterSelection(utf16Start: utf16Start, utf16Length: utf16Length, in: text)
        onSelectionChanged(selection.start, selection.length)
    }

    override func detach() {
        super.detach()
        onTextChanged = nil
        onSelectionChanged = nil
        onSubmitted = nil
    }
}

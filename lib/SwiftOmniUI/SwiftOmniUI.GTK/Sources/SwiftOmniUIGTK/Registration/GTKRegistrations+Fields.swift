//
//  GTKRegistrations+Fields.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/6.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension GTKRegistrations {
    /// A TextField, a TextEditor and a SearchField: their words are `TextElementContract.text` and the change they
    /// report is `InputViewContract.textChanged`. Each member reaches the view only where the tree changed it,
    /// which keeps the user's typing and caret their own.
    static func fields(_ registry: Registry<GTKView>) {
        registry.add(TextFieldContract.self, create: { reports in
            let field = GTKTextFieldView()
            hearInput(field, reports)
            field.onSubmitted = { reports.raise(TextFieldContract.submitted) }
            return field
        }, members: { field in
            field.applies(inputMembers) { view, values in applyInput(view, values) }
            field.property(TextFieldContract.isPassword) { view, hidden in view.setPassword(hidden ?? false) }
            field.property(TextFieldContract.textFieldStyle) { view, style in view.setStyle(style) }
            field.raises(InputViewContract.textChanged)
            field.raises(TextFieldContract.submitted)
        })
        registry.add(TextEditorContract.self, create: { reports in
            let editor = GTKTextEditorView()
            hearInput(editor, reports)
            return editor
        }, members: { editor in
            editor.applies(inputMembers) { view, values in applyInput(view, values) }
            editor.property(TextEditorContract.growsWithText) { view, grows in view.setGrowsWithText(grows ?? false) }
            editor.property(TextEditorContract.pasteTextTransform) { view, name in
                view.pasteTextTransform = name.flatMap { TextEditorPasteTransforms.resolve($0) }
            }
            editor.property(TextEditorContract.selectionObserver) { view, name in
                view.onSelectionChanged = name.flatMap { TextEditorSelectionObservers.resolve($0) }
            }
            editor.property(ScrollContentElementContract.scrollContentBackground) { view, visibility in
                view.setContentBackground(visibility)
            }
            editor.raises(InputViewContract.textChanged)
        })
        registry.add(SearchFieldContract.self, create: { reports in
            let search = GTKSearchFieldView()
            hearInput(search, reports)
            search.onSubmitted = { reports.raise(SearchFieldContract.submitted) }
            return search
        }, members: { search in
            search.applies(inputMembers) { view, values in applyInput(view, values) }
            search.raises(InputViewContract.textChanged)
            search.raises(SearchFieldContract.submitted)
        })
    }

    private static func hearInput<Realized: ElementContract>(_ view: any GTKInputView, _ reports: Reports<Realized>) {
        view.onTextChanged = { typed in reports.report(TextElementContract.text, typed, as: InputViewContract.textChanged) }
    }

    /// What every view the user types in takes: its words, their bound and what shows while they are none, whether
    /// and how it takes them, their look and where they stand, and the caret and the selection.
    private static let inputMembers: [any ContractMember] = [
        TextElementContract.text, TextElementContract.textCase, InputViewContract.placeholder,
        InputViewContract.maximumLength,
        VisualElementContract.isEnabled, InputViewContract.isReadOnly, InputViewContract.isSpellCheckEnabled,
        InputViewContract.isTextPredictionEnabled, InputViewContract.textContentType, FontElementContract.fontSize,
        FontElementContract.fontAttributes, FontElementContract.fontFamily, TextStyleElementContract.foregroundStyle,
        InputViewContract.placeholderColor, TextAlignmentElementContract.multilineTextAlignment,
        InputViewContract.cursorPosition, InputViewContract.selectionLength,
    ]

    private static func applyInput<Realized: ElementContract>(_ view: any GTKInputView, _ values: ElementValues<Realized>) {
        if values.changed(InputViewContract.maximumLength) {
            view.setMaximumLength(values[InputViewContract.maximumLength].flatMap { $0 > 0 ? $0 : nil })
        }
        if values.changed(TextElementContract.textCase) { view.setTextCase(values[TextElementContract.textCase]) }
        if values.changed(TextElementContract.text) || values.changed(TextElementContract.textCase) {
            let textCase = values[TextElementContract.textCase] ?? .none
            view.setText(textCase.applied(to: values[TextElementContract.text] ?? ""))
        }
        if values.changed(InputViewContract.placeholder) { view.setPlaceholder(values[InputViewContract.placeholder]) }
        if values.changed(VisualElementContract.isEnabled) {
            view.setEnabled(values[VisualElementContract.isEnabled] ?? true)
        }
        if values.changed(InputViewContract.isReadOnly) || values.changed(InputViewContract.isSpellCheckEnabled)
            || values.changed(InputViewContract.isTextPredictionEnabled) || values.changed(InputViewContract.textContentType) {
            let (hints, purpose) = GTKTextFieldView.input(
                spellChecked: values[InputViewContract.isSpellCheckEnabled] ?? true,
                predicted: values[InputViewContract.isTextPredictionEnabled] ?? true,
                purpose: values[InputViewContract.textContentType])
            view.setBehaviour(readOnly: values[InputViewContract.isReadOnly] ?? false, hints: hints, purpose: purpose)
        }
        if TextMembers.look(values) != nil || values.changed(InputViewContract.placeholderColor) {
            view.setWordsClass(GTKStyleSheet.words(
                TextMembers.look(of: values),
                placeholder: values[InputViewContract.placeholderColor].flatMap { GTKBrush.rgba($0.propValue) }))
        }
        if values.changed(TextAlignmentElementContract.multilineTextAlignment) {
            view.setAlignment(values[TextAlignmentElementContract.multilineTextAlignment] ?? .start)
        }
        let selectionChanged = values.changed(InputViewContract.cursorPosition) || values.changed(InputViewContract.selectionLength)
        let rewroteEditor = (view as? GTKTextEditorView)?.didRewriteNativeText ?? false
        if (selectionChanged || rewroteEditor),
           let caret = values[InputViewContract.cursorPosition], caret >= 0 {
            view.select(start: caret, length: values[InputViewContract.selectionLength] ?? 0)
        }
    }
}

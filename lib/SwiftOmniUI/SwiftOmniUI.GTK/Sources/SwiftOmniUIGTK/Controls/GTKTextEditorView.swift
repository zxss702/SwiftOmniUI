//
//  GTKTextEditorView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/6.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIGTK

/// A TextEditor: a `GtkTextView` of wrapped lines, whose Enter starts a new one, in a `GtkScrolledWindow` -
/// growing with its words, or keeping a line's height and scrolling them.
/// Design: docs/design/platforms/gtk/controls.md#an-editor
@MainActor
final class GTKTextEditorView: GTKView, GTKInputView {
    var onTextChanged: ((String) -> Void)?
    var onSelectionChanged: ((Int, Int) -> Void)?
    var pasteTextTransform: ((String) -> String?)?

    /// Whether the editor takes the height of its words.
    private(set) var growsWithText = false

    private let editor: GTKWidget
    private let placeholder: GTKWidget
    private var maximumLength: Int?
    private var textCase: TextCase?
    private var wordsClass: String?
    private var backgroundClass: String?

    init() {
        editor = gtk_text_view_new()
        placeholder = gtk_label_new(nil)
        super.init { _ in gtk_scrolled_window_new() }
        gtk_scrolled_window_set_child(widget.opaque, editor)
        gtk_scrolled_window_set_policy(widget.opaque, GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
        setContentBackground(nil)
        gtk_text_view_set_wrap_mode(view, GTK_WRAP_WORD_CHAR)
        gtk_text_view_set_left_margin(view, Self.margin.across)
        gtk_text_view_set_right_margin(view, Self.margin.across)
        gtk_text_view_set_top_margin(view, Self.margin.down)
        gtk_text_view_set_bottom_margin(view, Self.margin.down)

        for name in ["dim-label", Self.placeholderClass] { gtk_widget_add_css_class(placeholder, name) }
        gtk_widget_set_can_target(placeholder, 0)
        gtk_widget_set_visible(placeholder, 0)
        gtk_text_view_add_overlay(view, placeholder, Self.margin.across, 0)

        connectSignal(UnsafeMutableRawPointer(buffer), "changed", number: number) { _, data in
            MainActor.assumeIsolated { (GTKView.find(viewNumber(data)) as? GTKTextEditorView)?.changed() }
        }
        connectSignal(UnsafeMutableRawPointer(buffer), "insert-text", number: number) { buffer, place, words, bytes, data in
            MainActor.assumeIsolated {
                (GTKView.find(viewNumber(data)) as? GTKTextEditorView)?.inserting(words, bytes, at: place)
            }
        }
        connectSignal(UnsafeMutableRawPointer(editor), "paste-clipboard", number: number) { _, data in
            MainActor.assumeIsolated { (GTKView.find(viewNumber(data)) as? GTKTextEditorView)?.pasteClipboard() }
        }
        connectSignal(UnsafeMutableRawPointer(buffer), "notify::cursor-position", number: number) { _, _, data in
            MainActor.assumeIsolated { (GTKView.find(viewNumber(data)) as? GTKTextEditorView)?.selectionChanged() }
        }
        connectSignal(UnsafeMutableRawPointer(buffer), "notify::has-selection", number: number) { _, _, data in
            MainActor.assumeIsolated { (GTKView.find(viewNumber(data)) as? GTKTextEditorView)?.selectionChanged() }
        }
    }

    /// The room between the editor's edge and its words: an entry's.
    private static let margin = (across: Int32(9), down: Int32(8))

    /// The class the placeholder wears, which a placeholder colour's rule names.
    static let placeholderClass = "swiftomniui-placeholder"

    private var view: UnsafeMutablePointer<GtkTextView> { editor.of() }
    private var buffer: UnsafeMutablePointer<GtkTextBuffer> { gtk_text_view_get_buffer(view) }

    var text: String {
        var start = GtkTextIter()
        var end = GtkTextIter()
        gtk_text_buffer_get_bounds(buffer, &start, &end)
        guard let words = gtk_text_buffer_get_text(buffer, &start, &end, 0) else { return "" }
        defer { g_free(words) }
        return String(cString: words)
    }

    /// The words stand in the editor's direction, the window that scrolls them in it too.
    override func setDirection(_ direction: GtkTextDirection) {
        super.setDirection(direction)
        gtk_widget_set_direction(editor, direction)
    }

    private(set) var didRewriteNativeText = false

    func setText(_ text: String) {
        guard text != self.text else {
            didRewriteNativeText = false
            return
        }
        didRewriteNativeText = true
        gtk_text_buffer_set_text(buffer, text, -1)
        var end = GtkTextIter()
        gtk_text_buffer_get_end_iter(buffer, &end)
        gtk_text_buffer_place_cursor(buffer, &end)
    }

    func setPlaceholder(_ placeholder: String?) {
        gtk_label_set_text(self.placeholder.opaque, placeholder ?? "")
        showPlaceholder()
    }

    func setMaximumLength(_ length: Int?) {
        maximumLength = length
    }

    /// The case the words stand in. GTK holds none, so the host turns what goes in into it.
    func setTextCase(_ textCase: TextCase?) {
        self.textCase = textCase
    }

    func setBehaviour(readOnly: Bool, hints: GtkInputHints, purpose: GtkInputPurpose) {
        gtk_text_view_set_editable(view, readOnly ? 0 : 1)
        gtk_text_view_set_input_hints(view, hints)
        gtk_text_view_set_input_purpose(view, purpose)
    }

    func setAlignment(_ alignment: TextAlignment) {
        gtk_text_view_set_justification(
            view, alignment == .start ? GTK_JUSTIFY_LEFT : alignment == .center ? GTK_JUSTIFY_CENTER : GTK_JUSTIFY_RIGHT)
    }

    func setWordsClass(_ name: String?) {
        swapClass(&wordsClass, to: name, on: editor)
        invalidateMeasure()
    }

    /// Hides only the editor's canvas, leaving native editing and the words' look intact.
    func setContentBackground(_ visibility: Visibility?) {
        swapClass(&backgroundClass, to: GTKStyleSheet.editor(backgroundHidden: visibility == .hidden))
    }

    func select(start: Int, length: Int) {
        let scalars = InputWords.scalarSelection(start: start, length: length, in: text)
        let targetStart = Int32(clamping: scalars.start)
        let targetEnd = Int32(clamping: scalars.start + scalars.length)
        var currentStart = GtkTextIter()
        var currentEnd = GtkTextIter()
        gtk_text_buffer_get_selection_bounds(buffer, &currentStart, &currentEnd)
        if gtk_text_iter_get_offset(&currentStart) == targetStart && gtk_text_iter_get_offset(&currentEnd) == targetEnd {
            return
        }
        var from = GtkTextIter()
        var to = GtkTextIter()
        gtk_text_buffer_get_iter_at_offset(buffer, &from, targetStart)
        gtk_text_buffer_get_iter_at_offset(buffer, &to, targetEnd)
        gtk_text_buffer_select_range(buffer, &to, &from)
    }

    private func selectionChanged() {
        guard !ProgramWrite.isWriting, let onSelectionChanged else { return }
        var startIter = GtkTextIter()
        var endIter = GtkTextIter()
        gtk_text_buffer_get_selection_bounds(buffer, &startIter, &endIter)
        let startOffset = Int(gtk_text_iter_get_offset(&startIter))
        let endOffset = Int(gtk_text_iter_get_offset(&endIter))
        let selection = InputWords.characterSelection(
            scalarStart: min(startOffset, endOffset),
            scalarLength: abs(endOffset - startOffset),
            in: text
        )
        onSelectionChanged(selection.start, selection.length)
    }

    func setGrowsWithText(_ grows: Bool) {
        guard grows != growsWithText else { return }
        growsWithText = grows
        invalidateMeasure()
    }

    /// As wide as the room offered, its words wrapping in it; growing, as tall as they are, and not, as tall as a
    /// line of them, whatever it holds - the room its layout gives it is the room it scrolls in. Never shorter than
    /// GTK's least for its scrolled window, its scrollbar's length.
    /// Design: docs/design/platforms/gtk/controls.md#an-editor
    override func measure(width: Double?, height: Double?) -> LayoutSize {
        let across = width?.rounded(.down) ?? super.measure(width: nil, height: nil).width
        var least: Int32 = 0
        var words: Int32 = 0
        gtk_widget_measure(editor, GTK_ORIENTATION_VERTICAL, Int32(across), &least, &words, nil, nil)
        let own = growsWithText ? words : lineHeight
        gtk_widget_measure(widget, GTK_ORIENTATION_VERTICAL, Int32(across), &least, &words, nil, nil)
        return LayoutSize(width: across, height: Double(max(own, least)))
    }

    /// One line of words in the editor's font, with the room above and below them.
    private var lineHeight: Int32 {
        let layout = gtk_widget_create_pango_layout(editor, "X")
        defer { g_object_unref(layout.map(UnsafeMutableRawPointer.init)) }
        var height: Int32 = 0
        pango_layout_get_pixel_size(layout, nil, &height)
        return height + 2 * Self.margin.down
    }

    private func pasteClipboard() {
        guard pasteTextTransform != nil, gtk_text_view_get_editable(view) != 0,
              let clipboard = gtk_widget_get_clipboard(editor) else { return }
        g_signal_stop_emission_by_name(UnsafeMutableRawPointer(editor), "paste-clipboard")
        gdk_clipboard_read_text_async(clipboard, nil, { source, result, data in
            guard let source else { return }
            let words = gdk_clipboard_read_text_finish(OpaquePointer(source), result, nil)
            defer { g_free(words) }
            let text = words.map { String(cString: $0) }
            let number = viewNumber(data)
            MainActor.assumeIsolated { (GTKView.find(number) as? GTKTextEditorView)?.finishPaste(text) }
        }, UnsafeMutableRawPointer(bitPattern: Int(number)))
    }

    private func finishPaste(_ text: String?) {
        guard let pasteTextTransform, gtk_text_view_get_editable(view) != 0 else { return }
        guard let text else {
            gtk_text_buffer_paste_clipboard(buffer, gtk_widget_get_clipboard(editor), nil, 1)
            return
        }
        let inserted = pasteTextTransform(text) ?? text
        guard !inserted.isEmpty else { return }
        gtk_text_buffer_begin_user_action(buffer)
        gtk_text_buffer_delete_selection(buffer, 1, 1)
        gtk_text_buffer_insert_interactive_at_cursor(buffer, inserted, -1, 1)
        gtk_text_buffer_end_user_action(buffer)
        gtk_text_view_scroll_mark_onscreen(view, gtk_text_buffer_get_insert(buffer))
    }

    /// The words changed: the placeholder shown only while there are none, and the words handed on.
    private func changed() {
        showPlaceholder()
        onTextChanged?(text)
    }

    /// Words going in at `place`: in the editor's case, and where they would take the editor past its bound only the
    /// first characters that fit (`InputWords.fitting`) - from a key, a paste and a program's write alike.
    private func inserting(_ words: UnsafePointer<CChar>?, _ bytes: Int32, at place: UnsafeMutablePointer<GtkTextIter>?) {
        guard let words, bytes > 0 else { return }
        let inserted = String(decoding: UnsafeRawBufferPointer(start: words, count: Int(bytes)), as: UTF8.self)
        guard let fitting = InputWords.fitting(inserted, beside: text, in: textCase, toBound: maximumLength) else {
            return
        }
        g_signal_stop_emission_by_name(UnsafeMutableRawPointer(buffer), "insert-text")
        guard !fitting.isEmpty else { return }
        gtk_text_buffer_insert(buffer, place, fitting, -1)
    }

    private func showPlaceholder() {
        let label = gtk_label_get_text(placeholder.opaque).map { String(cString: $0) } ?? ""
        gtk_widget_set_visible(placeholder, gtk_text_buffer_get_char_count(buffer) == 0 && !label.isEmpty ? 1 : 0)
    }

    override func detach() {
        super.detach()
        onTextChanged = nil
        onSelectionChanged = nil
        pasteTextTransform = nil
    }
}

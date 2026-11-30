// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

/// The application's composer: comparable, with owned focus and a placeholder that disappears on the first edit.
private struct EquatableInputEditor: View, Equatable {
    @Binding var words: String
    @FocusState private var focused: Bool
    let reportedFocus: Binding<Bool>

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.words == rhs.words }

    var body: some View {
        let report = reportedFocus
        return TextEditor(text: $words)
            .scrollContentBackground(.hidden)
            .background(alignment: .topLeading) {
                if words.isEmpty { Text("Write something") }
            }
            .focused($focused)
            .defaultFocus($focused, true)
            .frame(width: 220, height: words.isEmpty ? 40 : 128)
            .onChange(of: focused) { _, focused in report.wrappedValue = focused }
    }
}

final class WinUITextEditorViewTests: XCTestCase {
    func testNamedPasteProvidersArmAndReleaseNativeListenerOnFocusedEditor() throws {
        try onUIThread {
            let first = TextEditorPasteTransforms.register("winui-test-paste-first") { "first[\($0)]" }
            let second = TextEditorPasteTransforms.register("winui-test-paste-second") {
                $0 == "decline" ? nil : "second[\($0)]"
            }
            let provider = State(wrappedValue: first)
            let shown = State(wrappedValue: true)
            let host = WinUIRenderer.running(reducesMotion: true) {
                VStack {
                    if shown.wrappedValue {
                        TextEditor("native editor retains its words")
                            .pasteTextTransform(provider.wrappedValue)
                            .frame(width: 220, height: 80)
                    } else {
                        Text("Editor removed")
                    }
                }
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            host.settle { editor.isAttached }
            XCTAssertTrue(editor.isAttached)
            XCTAssertTrue(swiftomniui_winui_focus(editor.handle, true))

            // The private token is filled only when the native event
            // subscription succeeds. Real Paste is deliberately not raised:
            // its clipboard belongs to the desktop, not to this test window.
            @MainActor func listener() -> Int64? {
                Mirror(reflecting: editor).descendant("pasteToken") as? Int64
            }
            let original = try XCTUnwrap(listener())
            XCTAssertEqual(editor.pasteTextTransform?("fixture"), "first[fixture]")

            provider.wrappedValue = second
            host.settle { editor.pasteTextTransform?("fixture") == "second[fixture]" }
            XCTAssertEqual(editor.pasteTextTransform?("fixture"), "second[fixture]")
            XCTAssertNil(editor.pasteTextTransform?("decline"))
            XCTAssertEqual(listener(), original, "changing provider must not add another native listener")

            provider.wrappedValue = "winui-test-paste-unregistered"
            host.settle { editor.pasteTextTransform == nil }
            XCTAssertNil(editor.pasteTextTransform)
            XCTAssertNil(listener())

            provider.wrappedValue = first
            host.settle { listener() != nil }
            XCTAssertNotNil(listener(), "restoring a provider rearms native registration")
            XCTAssertEqual(editor.pasteTextTransform?("fixture"), "first[fixture]")
            XCTAssertTrue(host.views(WinUITextEditorView.self).first === editor)
            XCTAssertTrue(swiftomniui_winui_focused(editor.handle))

            shown.wrappedValue = false
            host.settle { host.views(WinUITextEditorView.self).isEmpty && editor.pasteTextTransform == nil }
            XCTAssertTrue(host.views(WinUITextEditorView.self).isEmpty)
            XCTAssertNil(editor.pasteTextTransform)
            XCTAssertNil(listener(), "detaching must release the listener on the retained editor")
        }
    }

    func testEdgeReorderKeepsTheFocusedEditorAttached() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    Text("Old title")
                    Text("Old actions")
                    TextEditor("").frame(width: 220, height: 80)
                }.id("welcome-panel")
            }
            let panel = try XCTUnwrap(host.view(id: .manual("welcome-panel")) as? WinUIStackView)
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            host.settle { editor.isAttached }
            XCTAssertTrue(swiftomniui_winui_focus(editor.handle, true))
            host.step()

            let original = panel.items
            let editorSeat = try XCTUnwrap(original.last)
            let title = WinUILabelView()
            title.setText("New title")
            let transitioning = [WinUILayoutItem(view: title), editorSeat] + Array(original.dropLast())
            var lostFocus = false
            editor.setFocusChanged { if !$0 { lostFocus = true } }
            defer { editor.setFocusChanged(nil) }

            for items in [transitioning, original] {
                panel.setItems(items)
                XCTAssertTrue(swiftomniui_winui_focused(editor.handle))
                host.step()
                host.frame()
                XCTAssertFalse(lostFocus, "reordering siblings must preserve native editor focus")
                XCTAssertTrue(editor.isAttached)
                XCTAssertTrue(swiftomniui_winui_focused(editor.handle))
            }
        }
    }

    /// Every character rebuilds the parent and makes a fresh comparable composer; its owned focus must survive.
    func testTypingIntoAnEquatableComposerKeepsFocusAcrossParentRebuilds() throws {
        try onUIThread {
            let words = State(wrappedValue: "")
            let focused = State(wrappedValue: false)
            let revision = State(wrappedValue: 0)
            let host = WinUIRenderer.running {
                VStack {
                    Text("\(revision.wrappedValue):\(words.wrappedValue.count)").id("composer-render")
                    EquatableInputEditor(words: words.projectedValue, reportedFocus: focused.projectedValue).equatable()
                    Button("Other")
                }
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let render = try XCTUnwrap(host.view(id: .manual("composer-render")) as? WinUILabelView)
            let nativeEditor = editor.handle
            XCTAssertEqual(render.text, "0:0")
            XCTAssertTrue(swiftomniui_winui_focus(editor.handle, true))
            host.settle { focused.wrappedValue }
            XCTAssertTrue(focused.wrappedValue)

            for expected in ["a", "ab", "ab中", "ab中\n", "ab中\nc"] {
                editor.type(expected)
                XCTAssertEqual(editor.text, expected, "the native edit occurs before model delivery")
                // Native TextChanged arrives asynchronously after TextChanging.
                // Observe this edit's actual binding and parent render before
                // supplying another edit that could supersede the notification.
                let generation = "0:\(expected.count)"
                var keptFocus = true
                host.settle {
                    if host.views(WinUITextEditorView.self).first !== editor
                        || !swiftomniui_winui_focused(nativeEditor) || !focused.wrappedValue {
                        keptFocus = false
                    }
                    return words.wrappedValue == expected && render.text == generation
                }
                XCTAssertEqual(words.wrappedValue, expected, "the native edit must reach the binding")
                XCTAssertEqual(render.text, generation, "the binding must rebuild the native parent")
                XCTAssertTrue(keptFocus, "the same editor stays focused while the edit is delivered")
                guard words.wrappedValue == expected && render.text == generation else { return }
                XCTAssertEqual(editor.text, expected)
                XCTAssertTrue(host.views(WinUITextEditorView.self).first === editor)
                XCTAssertEqual(editor.handle, nativeEditor)
                XCTAssertTrue(swiftomniui_winui_focused(editor.handle), "focus survives typing \(expected)")
                XCTAssertTrue(focused.wrappedValue, "the focus binding stays true")
            }

            let other = try XCTUnwrap(host.views(WinUIButtonView.self).first)
            XCTAssertTrue(swiftomniui_winui_focus(other.handle, true))
            host.settle { !focused.wrappedValue }
            revision.wrappedValue += 1
            let generation = "1:\(words.wrappedValue.count)"
            host.settle { render.text == generation }
            XCTAssertEqual(render.text, generation)
            XCTAssertFalse(swiftomniui_winui_focused(editor.handle), "a later rebuild does not steal focus back")
            XCTAssertFalse(focused.wrappedValue)
        }
    }

    func testMultilineBindingEchoPreservesNativeSelectionAndWords() throws {
        try onUIThread {
            let words = State(wrappedValue: "")
            let host = WinUIRenderer.running {
                VStack {
                    TextEditor(text: words.projectedValue.transaction(.init(animation: .snappy)))
                        .frame(width: 220, height: 128)
                    Text("Count: \(words.wrappedValue.count)").id("draft-count")
                }
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let count = try XCTUnwrap(host.view(id: .manual("draft-count")) as? WinUILabelView)
            XCTAssertTrue(swiftomniui_winui_focus(editor.handle, true))

            for native in ["first", "first\r", "first\r\r", "first\r\rsecond"] {
                let expected = native.replacing("\r", with: "\n")
                editor.type(native)
                editor.select(start: 0, length: 1)
                host.settle { words.wrappedValue == expected && count.text == "Count: \(expected.count)" }
                XCTAssertEqual(words.wrappedValue, expected)
                XCTAssertEqual(count.text, "Count: \(expected.count)")
                XCTAssertEqual(editor.text, expected)
                var facts = [Int32](repeating: -1, count: 9)
                swiftomniui_winui_field_facts(editor.handle, &facts)
                XCTAssertEqual(Array(facts[5...6]), [0, 1])
            }

            // Force an equivalent write in the other newline form even if the host already deduplicated its echo.
            let raw = WinUIView.words(of: editor.handle)
            editor.setText(raw.utf8.contains(13) ? "first\n\nsecond" : "first\r\rsecond")
            var facts = [Int32](repeating: -1, count: 9)
            swiftomniui_winui_field_facts(editor.handle, &facts)
            XCTAssertEqual(Array(facts[5...6]), [0, 1])
            XCTAssertEqual(WinUIView.words(of: editor.handle), raw)

            words.wrappedValue = "replacement"
            host.settle { editor.text == "replacement" }
            XCTAssertEqual(editor.text, "replacement")
        }
    }

    /// The focused template has its own border thickness: its rendered edges must still match its plain canvas.
    func testTheDefaultCanvasHasNoFocusDecoration() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    TextEditor("").frame(width: 220, height: 100)
                    Button("Other")
                }
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let other = try XCTUnwrap(host.views(WinUIButtonView.self).first)

            for focused in [false, true] {
                XCTAssertTrue(swiftomniui_winui_focus(focused ? editor.handle : other.handle, true))
                host.settle { swiftomniui_winui_focused(editor.handle) == focused }
                let pixels = editor.canvasPixels
                XCTAssertGreaterThan(pixels[0] >> 24, 0, "the ordinary canvas is filled")
                XCTAssertTrue(pixels.allSatisfy { $0 == pixels[0] }, "no border or focus underline: \(pixels)")
            }
        }
    }

    /// The hidden canvas remains transparent after WinUI enters its focused and disabled template states.
    func testAHiddenCanvasStaysClearInEveryState() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    TextEditor("").frame(width: 220, height: 100)
                    Button("Other")
                }
                .scrollContentBackground(.hidden)
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            let other = try XCTUnwrap(host.views(WinUIButtonView.self).first)

            for focused in [false, true] {
                XCTAssertTrue(swiftomniui_winui_focus(focused ? editor.handle : other.handle, true))
                host.settle { swiftomniui_winui_focused(editor.handle) == focused }
                XCTAssertEqual(editor.canvasPixels, Array(repeating: 0, count: 5))
            }
            XCTAssertTrue(swiftomniui_winui_focused(editor.handle), "the native caret still takes focus")
            editor.setEnabled(false)
            host.settle { !swiftomniui_winui_focused(editor.handle) }
            XCTAssertEqual(editor.canvasPixels, Array(repeating: 0, count: 5))
        }
    }

    /// A loaded, focused editor takes changes to its canvas without losing its words, binding or selection.
    func testChangingTheCanvasPreservesNativeEditing() throws {
        try onUIThread {
            let background = State<Visibility?>(wrappedValue: nil)
            let words = State(wrappedValue: "")
            let host = WinUIRenderer.running {
                let editor = ModifiedContent(node: TextEditor(words.projectedValue)
                    .frame(width: 220, height: 100).id("editor").node)
                let styled = background.wrappedValue.map { editor.scrollContentBackground($0) } ?? editor
                return VStack { styled; Button("Other") }
            }
            let editor = try XCTUnwrap(host.views(WinUITextEditorView.self).first)
            XCTAssertTrue(swiftomniui_winui_focus(editor.handle, true))
            editor.type("中文\nsecond")
            host.settle { words.wrappedValue == "中文\nsecond" }
            host.layOut()
            editor.select(start: 1, length: 2)
            let before = editor.frame
            let visible = editor.canvasPixels

            for visibility: Visibility? in [.hidden, .visible, .hidden, .automatic, .hidden, nil] {
                background.wrappedValue = visibility
                host.step()
                host.settle {
                    let clear = editor.canvasPixels.allSatisfy { $0 == 0 }
                    return clear == (visibility == .hidden)
                }
                XCTAssertTrue(host.views(WinUITextEditorView.self).first === editor)
                XCTAssertEqual(editor.canvasPixels, visibility == .hidden ? Array(repeating: 0, count: 5) : visible)
                XCTAssertEqual(words.wrappedValue, "中文\nsecond")
                XCTAssertEqual(editor.text, words.wrappedValue)
                XCTAssertTrue(swiftomniui_winui_focused(editor.handle))
                XCTAssertEqual(editor.frame.width, before.width)
                XCTAssertEqual(editor.frame.height, before.height)
                var facts = [Int32](repeating: -1, count: 9)
                swiftomniui_winui_field_facts(editor.handle, &facts)
                XCTAssertEqual(Array(facts[5...6]), [1, 2])
                XCTAssertEqual(facts[8], 1, "Return still starts a new line")
            }
        }
    }
}

private extension WinUITextEditorView {
    /// Empty points at the centre and each edge, away from the caret, text and scrollbar.
    var canvasPixels: [UInt32] {
        let size = frame
        return pixels(at: [(size.width / 2, size.height / 2), (0.5, size.height / 2),
                           (size.width - 0.5, size.height / 2), (size.width / 2, 0.5),
                           (size.width / 2, size.height - 0.5)])
    }
}

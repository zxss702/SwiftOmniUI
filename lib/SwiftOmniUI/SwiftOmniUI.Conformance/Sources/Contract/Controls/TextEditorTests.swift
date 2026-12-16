//
//  TextEditorTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `TextEditorContract` on a host: an editor's lines are heard as typed, within their bound.
@_spi(Host) public enum TextEditorTests: ConformanceFamily {
    public static let name = "TextEditor"

    // Ask each editor for its own ideal height at a fixed width, without sharing a finite row budget.
    private struct IntrinsicEditorColumn: Layout {
        typealias Cache = Void
        private var query: ProposedViewSize { ProposedViewSize(width: 200, height: nil) }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> Size {
            subviews.first?.sizeThatFits(query) ?? Size(width: 0, height: 0)
        }

        func placeSubviews(in bounds: Rect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
            guard let editor = subviews.first else { return }
            let ideal = editor.sizeThatFits(query)
            editor.place(at: Point(bounds.x, bounds.y), anchor: .topLeading,
                         proposal: ProposedViewSize(width: 200, height: ideal.height))
        }
    }

    public static var cases: [ConformanceCase] {
        [
            Aspects.standsAlone("TextEditor"),
            ConformanceCase("anEditorsLinesAreHeardWithinTheirBound", proves: [
                Covered(TextElementContract.text, on: TextEditorContract.self),
                Covered(InputViewContract.textChanged, on: TextEditorContract.self),
                Covered(InputViewContract.maximumLength, on: TextEditorContract.self),
            ]) { s in
                let words = State(wrappedValue: "")
                let heard = Received<String>()
                s.start {
                    VStack {
                        TextEditor(words.projectedValue).setValue(InputViewContract.maximumLength, 5).onEvent(InputViewContract.textChanged) { heard.values.append($0) }
                            .id("editor")
                    }
                }
                let editor = try s.element("editor")

                try s.perform(.type("one\ntwo"), on: editor)
                s.settle { !heard.values.isEmpty }
                s.turn()

                s.expect(words.wrappedValue, "one\nt")
                s.expect(try s.held(TextElementContract.text, on: editor), "one\nt")
                s.expect(heard.values, ["one\nt"], "heard once, as the bound left the words")
            },
            ConformanceCase("anEditorGrowsWithItsWordsOnlyWhereItIsToldTo", proves: [
                Covered(TextEditorContract.growsWithText),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let words = State(wrappedValue: "one")
                let more = "one\ntwo\nthree\nfour\nfive"
                s.start {
                    VStack {
                        HStack {
                            IntrinsicEditorColumn {
                                TextEditor(words.projectedValue).setValue(TextEditorContract.growsWithText, true)
                            }
                            IntrinsicEditorColumn {
                                TextEditor(words.projectedValue).setValue(TextEditorContract.growsWithText, false)
                            }
                        }
                        Button("More").onClicked { words.wrappedValue = more }.id("change")
                    }
                    .horizontalAlignment(.start)
                    .verticalAlignment(.start)
                }
                s.frame()
                let editors = s.elements(ofType: TextEditorContract.nodeType)
                guard editors.count == 2 else { return s.fail("expected two independently mounted editors") }
                let growing = editors[0], fixed = editors[1]
                let before = (try s.place(of: growing), try s.place(of: fixed))
                s.expect(before.0.height > 0 && before.1.height > 0, true, "both editors have a first native allocation")
                s.expect(before.0.width, 200, within: 0.5, "growing editor's offered width")
                s.expect(before.1.width, 200, within: 0.5, "fixed editor's offered width")

                try s.perform(.activate, on: s.element("change"))
                try s.settle {
                    try s.held(TextElementContract.text, on: growing) == more &&
                        s.held(TextElementContract.text, on: fixed) == more
                }
                s.expect(try s.held(TextElementContract.text, on: growing), more, "the growing editor received the lines")
                s.expect(try s.held(TextElementContract.text, on: fixed), more, "the fixed editor received the same lines")
                s.frame()
                let mounted = s.elements(ofType: TextEditorContract.nodeType)
                s.expect(mounted.first === growing && mounted.last === fixed, true, "both allocations retain their editors")
                let after = (try s.place(of: growing), try s.place(of: fixed))
                s.expect(after.0.height > before.0.height * 1.5, true,
                         "grown with its words, from \(before.0.height) to \(after.0.height)")
                s.expect(after.1.height, before.1.height, within: 0.5, "a line's height, however many it holds")
            },
            Aspects.holds(TextEditorContract.growsWithText, on: "TextEditor", false, then: true),
        ]
    }
}

// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import XCTest

/// A text field: the words, checking and keyboard it takes.
final class WinUITextFieldViewTests: XCTestCase {
    /// A field takes the traits its purpose gives on every host (`InputTraits`): plain words are neither spell
    /// checked nor predicted, though the tree leaves both on; prose starts its sentences in capitals and a chat
    /// offers emoji, each by its input scope.
    func testAFieldTakesTheTraitsItsPurposeGives() throws {
        try onUIThread {
            let words = State(wrappedValue: "")
            let purpose = State(wrappedValue: InputPurpose.plain)
            let host = WinUIRenderer.running {
                VStack {
                    TextField(words.projectedValue)
                        .textContentType(purpose.wrappedValue)
                        .frame(width: 200)
                }
            }
            host.layOut()
            let field = try XCTUnwrap(host.views(WinUITextFieldView.self).first)
            XCTAssertEqual(Self.checkedAndPredicted(field), [0, 0], "plain words")

            let scopes: [(InputPurpose, WinUIInputScope)] = [
                (.text, .text), (.chat, .chat), (.email, .email), (.numeric, .number), (.default, .default),
            ]
            for (written, scope) in scopes {
                purpose.wrappedValue = written
                host.settle { Self.read(field, "scope") == "\(scope.rawValue)" }
                XCTAssertEqual(Self.read(field, "scope"), "\(scope.rawValue)", "\(written)")
            }
            XCTAssertEqual(Self.checkedAndPredicted(field), [1, 1], "the default's words")
        }
    }

    /// A direct grid/area allocation is the field's own room, unlike an enclosing fixed frame.
    func testCompactDirectTextFieldStillFocusesAndEditsInsideItsSlot() throws {
        try onUIThread {
            let words = State(wrappedValue: "")
            let cellWords = State(wrappedValue: "")
            let naturalWords = State(wrappedValue: "")
            let host = WinUIRenderer.running {
                VStack {
                    Grid {
                        TextField(cellWords.projectedValue).placeholder("Cell").gridColumn(1).gridRow(1)
                    }
                    .columns(.fixed(40), .fixed(60)).rows(.fixed(30), .fixed(50))
                    ZStack {
                        Rectangle().fill(Color("#0000FF"))
                        TextField(words.projectedValue)
                            .placeholder("Go")
                            .accessibilityLabel("Code")
                            .background(Color("#FF0000"))
                            .area(.absolute(10, 0, 30, 40))
                    }
                    .modified {
                        $0.write(VisualElementContract.width, 240)
                        $0.write(VisualElementContract.height, 40)
                    }
                    TextField(naturalWords.projectedValue).placeholder("Natural")
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let fields = host.views(WinUITextFieldView.self)
            let cell = try XCTUnwrap(fields.first { Self.read($0, "placeholder") == "Cell" })
            let area = try XCTUnwrap(fields.first { Self.read($0, "placeholder") == "Go" })
            let natural = try XCTUnwrap(fields.first { Self.read($0, "placeholder") == "Natural" })
            let stack = try XCTUnwrap(host.views(WinUIZStackView.self).first)
            XCTAssertEqual(cell.placedFrame.width, 60, accuracy: 0.01)
            XCTAssertEqual(cell.laidOutFrame.width, 60, accuracy: 0.01)
            XCTAssertEqual(area.placedFrame.width, 30, accuracy: 0.01)
            XCTAssertEqual(area.laidOutFrame.width, 30, accuracy: 0.01)
            XCTAssertTrue(area.reaches(5, 20))
            XCTAssertFalse(area.reaches(35, 20))
            let inside = stride(from: 12.0, to: 39.0, by: 2.0)
                .flatMap { x in stride(from: 4.0, to: 38.0, by: 2.0).map { (x, $0) } }
            let outside = [(42.0, 12.0), (45.0, 26.0), (52.0, 34.0), (65.0, 18.0)]
            let blue: UInt32 = 0xFF00_00FF
            XCTAssertTrue(stack.pixels(at: inside).contains { $0 != blue }, "the field paints in its allocated room")
            XCTAssertEqual(stack.pixels(at: outside), Array(repeating: blue, count: outside.count))
            XCTAssertEqual(area.automationWords.name, "Code")
            XCTAssertGreaterThanOrEqual(natural.measure(width: nil, height: nil).width, 64,
                                        "an unbounded empty input remains a useful size")

            XCTAssertTrue(swiftomniui_winui_focus(area.handle, true))
            XCTAssertTrue(swiftomniui_winui_focused(area.handle))
            area.type("7")
            host.settle { words.wrappedValue == "7" }
            XCTAssertEqual(area.text, "7")
            XCTAssertEqual(words.wrappedValue, "7")
            XCTAssertEqual(Self.read(area, "placeholder"), "Go")
        }
    }

    func testExplicitTextFieldStylesChangeTheLoadedNativeChrome() throws {
        try assertNativeFieldStyles(bound: false)
    }

    func testBoundTextFieldStylesReachTheLoadedNativeChrome() throws {
        try assertNativeFieldStyles(bound: true)
    }

    private func assertNativeFieldStyles(bound: Bool) throws {
        try onUIThread {
            let style = State(wrappedValue: TextFieldStyleKind.plain)
            let words = State(wrappedValue: "Keep")
            let host = WinUIRenderer.running {
                ZStack {
                    Rectangle().fill(Color("#2070A0"))
                    let input = TextField(words.projectedValue)
                        .placeholder("Prompt")
                        .area(.absolute(10, 10, 160, 40))
                    if bound {
                        input.revised { $0.drive(TextFieldContract.textFieldStyle.token, on: style.projectedValue, mode: .out, kind: .property) }
                    } else {
                        input.textFieldStyle(Self.styleValue(style.wrappedValue))
                    }
                }
                .modified {
                    $0.write(VisualElementContract.width, 180)
                    $0.write(VisualElementContract.height, 60)
                }
            }
            let field = try XCTUnwrap(host.views(WinUITextFieldView.self).first)
            let frame = try XCTUnwrap(host.views(WinUIZStackView.self).first)
            XCTAssertEqual(field.laidOutFrame.width, 160, accuracy: 0.01)
            var edge: [(Double, Double)] = []
            for y in 0..<8 {
                let vertical = Double(y) + 10.5
                for x in 0..<12 {
                    let horizontal = Double(x) + 10.5
                    edge.append((horizontal, vertical))
                }
            }
            let plain = frame.pixels(at: edge)
            XCTAssertEqual(Self.read(field, "textFieldStyle"), "\(TextFieldStyleKind.plain.rawValue)")

            style.wrappedValue = .roundedBorder
            host.settle { Self.read(field, "textFieldStyle") == "\(TextFieldStyleKind.roundedBorder.rawValue)" }
            let rounded = frame.pixels(at: edge)
            XCTAssertNotEqual(rounded, plain)
            XCTAssertEqual(Self.read(field, "textFieldStyle"), "\(TextFieldStyleKind.roundedBorder.rawValue)")

            style.wrappedValue = .squareBorder
            host.settle { Self.read(field, "textFieldStyle") == "\(TextFieldStyleKind.squareBorder.rawValue)" }
            XCTAssertNotEqual(frame.pixels(at: edge), rounded)
            XCTAssertEqual(Self.read(field, "textFieldStyle"), "\(TextFieldStyleKind.squareBorder.rawValue)")

            style.wrappedValue = .automatic
            host.settle { Self.read(field, "textFieldStyle") == "\(TextFieldStyleKind.plain.rawValue)" }
            XCTAssertEqual(frame.pixels(at: edge), plain, "WinUI defaults to the undecorated field")
            XCTAssertTrue(host.views(WinUITextFieldView.self).contains { $0 === field })
            XCTAssertEqual(field.text, "Keep")
            XCTAssertEqual(Self.read(field, "placeholder"), "Prompt")
        }
    }

    private static func styleValue(_ kind: TextFieldStyleKind) -> TextFieldStyle {
        switch kind {
        case .automatic: .automatic
        case .plain: .plain
        case .roundedBorder: .roundedBorder
        case .squareBorder: .squareBorder
        }
    }

    /// Whether `field`'s words are spell checked and predicted, 1 or 0 each.
    @MainActor private static func checkedAndPredicted(_ field: WinUIView) -> [Int32] {
        var facts = [Int32](repeating: 0, count: 9)
        swiftomniui_winui_field_facts(field.handle, &facts)
        return Array(facts[1...2])
    }

    @MainActor private static func read(_ view: WinUIView, _ what: String) -> String {
        WinUIStrings.read { swiftomniui_winui_read(view.handle, what, $0, $1) }
    }
}

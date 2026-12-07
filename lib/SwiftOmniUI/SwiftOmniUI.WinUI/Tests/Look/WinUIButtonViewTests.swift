// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import XCTest

final class WinUIButtonViewTests: XCTestCase {
    @MainActor private static func pictureFact(_ button: WinUIButtonView, _ name: String) -> String {
        WinUIStrings.read { swiftomniui_winui_read(button.handle, name, $0, $1) }
    }

    @MainActor private static func pictureFrame(_ button: WinUIButtonView, _ name: String) throws -> Rect {
        let values = pictureFact(button, name).split(separator: ",").compactMap { Double($0) }
        return try XCTUnwrap(values.count == 4 ? Rect(values[0], values[1], values[2], values[3]) : nil,
                             "Missing arranged native button child")
    }

    func testOrdinaryPictureButtonUpdatesNativeSourcePlacementAndCaption() throws {
        try onUIThread {
            let source = State(wrappedValue: Optional(ImageSource("test_dot.png")))
            let position = State(wrappedValue: IconPosition.leading)
            let spacing = State(wrappedValue: 4.0)
            let direction = State(wrappedValue: LayoutDirection.leftToRight)
            let title = State(wrappedValue: "Pictures")
            let host = WinUIRenderer.running(reducesMotion: true) {
                Button().setValue(TextElementContract.text, on: title.projectedValue, mode: .out, kind: .text).modified {
                    if let picture = source.wrappedValue { $0.write(ButtonContract.icon, picture) }
                    $0.write(ButtonContract.iconPosition, position.wrappedValue)
                    $0.write(ButtonContract.iconSpacing, spacing.wrappedValue)
                    $0.write(VisualElementContract.width, 120)
                    $0.write(VisualElementContract.height, 70)
                }.layoutDirection(direction.wrappedValue)
            }
            let button = try XCTUnwrap(host.views(WinUIButtonView.self).first)
            let native = button.handle
            @MainActor func fact(_ name: String) -> String { Self.pictureFact(button, name) }
            @MainActor func frames() throws -> (Rect, Rect) {
                (try Self.pictureFrame(button, "buttonIconFrame"), try Self.pictureFrame(button, "buttonIconCaptionFrame"))
            }
            host.settle { fact("buttonIconImageSize") == "6,4" }
            XCTAssertEqual(fact("buttonIcon"), "test_dot.png")
            XCTAssertEqual(fact("buttonIconImageSize"), "6,4")
            let (dot, initialText) = try frames()
            XCTAssertEqual(initialText.x - (dot.x + dot.width), 4, accuracy: 1)
            XCTAssertEqual(button.text, "Pictures")
            XCTAssertEqual(button.automationWords.name, "Pictures")

            direction.wrappedValue = .rightToLeft
            host.step()
            host.layOut()
            let rightDot = try Self.pictureFrame(button, "buttonIconWindowFrame")
            let rightText = try Self.pictureFrame(button, "buttonIconCaptionWindowFrame")
            XCTAssertEqual(rightDot.x - (rightText.x + rightText.width), 4, accuracy: 1)
            direction.wrappedValue = .leftToRight
            source.wrappedValue = ImageSource("test_wide.png")
            position.wrappedValue = .top
            spacing.wrappedValue = 9
            host.settle { fact("buttonIconImageSize") == "40,20" && fact("buttonIconPosition") == "1" }
            host.layOut()
            XCTAssertEqual(fact("buttonIcon"), "test_wide.svg")
            XCTAssertEqual(fact("buttonIconImageSize"), "40,20")
            let (wide, below) = try frames()
            XCTAssertEqual(wide.width, 40, accuracy: 0.5)
            XCTAssertEqual(wide.height, 20, accuracy: 0.5)
            XCTAssertEqual(below.y - (wide.y + wide.height), 9, accuracy: 1)
            let point = (wide.x + wide.width / 2, wide.y + wide.height / 2)
            host.settle { button.pixels(at: [point]) == [0xFF33_6699] }
            XCTAssertEqual(button.pixels(at: [point]), [0xFF33_6699])

            source.wrappedValue = ImageSource.symbol("\u{E8A5}")
            title.wrappedValue = "Symbols"
            host.settle {
                let glyphBox = fact("buttonIconFrame").split(separator: ",").compactMap { Double($0) }
                return glyphBox.count == 4 && glyphBox[2] >= 15
                    && fact("buttonIconGlyph") == "\u{E8A5}" && button.text == "Symbols"
            }
            XCTAssertEqual(fact("buttonIconGlyph"), "\u{E8A5}")
            XCTAssertEqual(button.automationWords.name, "Symbols")
            XCTAssertGreaterThan(try Self.pictureFrame(button, "buttonIconFrame").width, 0)

            source.wrappedValue = nil
            host.settle { fact("buttonIconGlyph").isEmpty && button.text == "Symbols" }
            XCTAssertTrue(fact("buttonIconGlyph").isEmpty)
            XCTAssertTrue(fact("buttonIconFrame").isEmpty)
            XCTAssertEqual(button.text, "Symbols")
            XCTAssertEqual(button.automationWords.name, "Symbols")
            XCTAssertTrue(host.views(WinUIButtonView.self).first === button)
            XCTAssertEqual(button.handle, native)
        }
    }

    func testOrdinaryIconOnlyButtonKeepsFiniteNativeImageRoomWithoutCaptionGap() throws {
        try onUIThread {
            let spacing = State(wrappedValue: 4.0)
            let host = WinUIRenderer.running(reducesMotion: true) {
                Button(icon: ImageSource("test_wide.png"))
                    .revised { $0.drive(ButtonContract.iconSpacing.token, on: spacing.projectedValue, mode: .out, kind: .property) }
                    .accessibilityLabel("Wide")
            }
            let button = try XCTUnwrap(host.views(WinUIButtonView.self).first)
            host.settle { Self.pictureFact(button, "buttonIconImageSize") == "40,20" }
            let room = button.laidOutFrame
            let image = try Self.pictureFrame(button, "buttonIconFrame")
            XCTAssertEqual(image.width, 40, accuracy: 0.5)
            XCTAssertEqual(image.height, 20, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(room.width, 40)
            XCTAssertGreaterThanOrEqual(room.height, 20)
            XCTAssertEqual(button.automationWords.name, "Wide")
            spacing.wrappedValue = 40
            host.step()
            host.layOut()
            XCTAssertEqual(button.laidOutFrame, room)
            XCTAssertEqual(try Self.pictureFrame(button, "buttonIconFrame"), image)
            XCTAssertTrue(Self.pictureFact(button, "buttonIconCaptionFrame").isEmpty)
        }
    }

    func testStayingPressedButtonUsesNativeCheckForUIAAndBinding() throws {
        try onUIThread {
            let on = State(wrappedValue: false)
            let host = WinUIRenderer.running {
                Toggle(isOn: on.projectedValue) { Text("Pin") }.toggleStyle(.button)
            }
            let button = try XCTUnwrap(host.views(WinUIButtonView.self).first)
            let handle = button.handle
            @MainActor func nativeCheck() -> String {
                var bytes = [CChar](repeating: 0, count: 4)
                let count = swiftomniui_winui_read(handle, "buttonCheck", &bytes, Int32(bytes.count))
                guard count > 0 else { return "" }
                return String(decoding: bytes.prefix(Int(count)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
            XCTAssertEqual(nativeCheck(), "0")
            for written in [true, false] {
                button.invoke()
                host.settle { on.wrappedValue == written }
                XCTAssertEqual(on.wrappedValue, written)
                XCTAssertEqual(nativeCheck(), written ? "1" : "0")
            }
            for written in [true, false] {
                on.wrappedValue = written
                host.settle { nativeCheck() == (written ? "1" : "0") }
                XCTAssertEqual(nativeCheck(), written ? "1" : "0")
                let same = try XCTUnwrap(host.views(WinUIButtonView.self).first)
                XCTAssertTrue(same === button)
                XCTAssertEqual(same.handle, handle)
            }
        }
    }
    func testButtonShortcutChangesAndClearsTheSameNativeRoute() throws {
        try onUIThread {
            let phase = State(wrappedValue: 0)
            let host = WinUIRenderer.running {
                Button("Shortcut").modified {
                    switch phase.wrappedValue {
                    case 0: $0.write(ButtonContract.shortcut, KeyboardShortcut("f8"))
                    case 1: $0.write(ButtonContract.shortcut, KeyboardShortcut("f9", modifiers: [.option, .shift]))
                    default: break
                    }
                }
            }
            let button = try XCTUnwrap(host.views(WinUIButtonView.self).first)
            let handle = button.handle
            @MainActor func route() -> String {
                WinUIStrings.read { swiftomniui_winui_read(handle, "buttonShortcut", $0, $1) }
            }
            XCTAssertEqual(route(), "119,1")
            for (step, expected) in [(1, "120,6"), (2, ""), (0, "119,1")] {
                phase.wrappedValue = step
                host.settle { route() == expected }
                XCTAssertEqual(route(), expected)
                let retained = try XCTUnwrap(host.views(WinUIButtonView.self).first)
                XCTAssertTrue(retained === button)
                XCTAssertEqual(retained.handle, handle)
            }
        }
    }

    func testBoundButtonStyleChangesTheSameNativeButtonFrame() throws {
        try onUIThread {
            let style = State(wrappedValue: ButtonStyleKind.plain)
            let host = WinUIRenderer.running {
                Button("Bound")
                    .revised { $0.drive(ButtonContract.buttonStyle.token, on: style.projectedValue, mode: .out, kind: .property) }
                    .modified {
                        $0.write(VisualElementContract.width, 120)
                        $0.write(VisualElementContract.height, 40)
                    }
                    .id("bound-button")
            }
            let button = try XCTUnwrap(host.view(id: .manual("bound-button")) as? WinUIButtonView)
            let properties = ["background", "borderThickness", "padding"]
            let plain = ["#00000000", "0,0,0,0", "0,0,0,0"]
            @MainActor func actual() -> [String] {
                properties.map { name in WinUIStrings.read { swiftomniui_winui_read(button.handle, name, $0, $1) } }
            }
            XCTAssertEqual(actual(), plain, "initial bound plain is native")
            @MainActor func waitForPaint(_ paints: Bool) {
                for _ in 0..<12 {
                    if (button.pixels(at: [(60, 3)]) != [0]) == paints { return }
                    host.step()
                }
            }
            waitForPaint(false)
            XCTAssertEqual(button.pixels(at: [(60, 3)]), [0], "plain leaves this part of the button unpainted")
            style.wrappedValue = .bordered
            host.settle { actual()[1] != "0,0,0,0" }
            XCTAssertNotEqual(actual()[0], "#00000000", "the automatic background brush is restored")
            XCTAssertNotEqual(actual()[1], "0,0,0,0")
            XCTAssertNotEqual(actual()[2], "0,0,0,0")
            XCTAssertEqual(button.laidOutFrame.width, 120, accuracy: 0.01)
            XCTAssertEqual(button.laidOutFrame.height, 40, accuracy: 0.01)
            waitForPaint(true)
            XCTAssertNotEqual(button.pixels(at: [(60, 3)]), [0], "platform frame paints after the change")
            style.wrappedValue = .plain
            host.settle { actual() == plain }
            XCTAssertEqual(actual(), plain)
            waitForPaint(false)
            XCTAssertEqual(button.pixels(at: [(60, 3)]), [0])
            XCTAssertTrue(host.view(id: .manual("bound-button")) === button)
            XCTAssertEqual(button.automationWords.name, "Bound")
        }
    }

    func testRestoredAutomaticButtonFollowsTheNativeThemeAndKeepsFocus() throws {
        try onUIThread {
            let style = State(wrappedValue: ButtonStyleKind.plain)
            let host = WinUIRenderer.running {
                VStack {
                    Button("Bound").revised { $0.drive(ButtonContract.buttonStyle.token, on: style.projectedValue, mode: .out, kind: .property) }.id("restored")
                    Button("Reference").id("platform-reference")
                }
            }
            let root = try XCTUnwrap(host.window?.content)
            let button = try XCTUnwrap(host.view(id: .manual("restored")) as? WinUIButtonView)
            let reference = try XCTUnwrap(host.view(id: .manual("platform-reference")) as? WinUIButtonView)
            XCTAssertTrue(swiftomniui_winui_focus(button.handle, true))
            style.wrappedValue = .automatic
            @MainActor func color(_ view: WinUIView) -> String {
                WinUIStrings.read { swiftomniui_winui_read(view.handle, "background", $0, $1) }
            }
            var ordinary: [String] = []
            for theme: Int32 in [1, 2] {
                // An owned control tree, not the OS/application preference.
                swiftomniui_winui_set_theme_for_testing(root.handle, theme)
                host.settle { color(button) != "#00000000" && color(button) == color(reference) }
                let expected = color(reference)
                XCTAssertNotEqual(expected, "#00000000")
                XCTAssertEqual(color(button), expected)
                XCTAssertTrue(swiftomniui_winui_focused(button.handle))
                ordinary.append(expected)
            }
            XCTAssertNotEqual(ordinary[0], ordinary[1], "restored brush still resolves light and dark natively")
            XCTAssertTrue(host.view(id: .manual("restored")) === button)
        }
    }

    func testChangingButtonStyleKeepsExplicitPaintOnTheSameControl() throws {
        try onUIThread {
            let style = State(wrappedValue: ButtonStyleKind.automatic)
            let host = WinUIRenderer.running {
                Button("Custom")
                    .revised { $0.drive(ButtonContract.buttonStyle.token, on: style.projectedValue, mode: .out, kind: .property) }
                    .background(Color("#512BD4"))
                    .modified {
                        $0.write(VisualElementContract.width, 120)
                        $0.write(VisualElementContract.height, 40)
                    }
                    .id("custom-bound-style")
            }
            let button = try XCTUnwrap(host.view(id: .manual("custom-bound-style")) as? WinUIButtonView)
            for value in [ButtonStyleKind.automatic, .plain, .automatic] {
                style.wrappedValue = value
                host.step()
                let expected: [UInt32] = [0xFF51_2BD4]
                for _ in 0..<12 {
                    if button.pixels(at: [(60, 3)]) == expected { break }
                    host.step()
                }
                XCTAssertEqual(button.pixels(at: [(60, 3)]), expected, "explicit fill under style \(value)")
                XCTAssertTrue(host.view(id: .manual("custom-bound-style")) === button)
            }
        }
    }

    /// A button styled by the application wears its fill, its words' colour and its rounded corners; the corner
    /// outside the rounding shows nothing of it.
    func testAButtonWearsItsFillWordsAndCorners() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    Button("Go")
                        .background(Color("#512BD4"))
                        .foregroundStyle(Color("#FFFFFF"))
                        .shape(.roundedRectangle(10))
                        .contentPadding(16, 11)
                        .modified {
                            $0.write(VisualElementContract.width, 120)
                            $0.write(VisualElementContract.height, 40)
                        }
                        .horizontalAlignment(.start)
                }
            }
            let button = try XCTUnwrap(host.views(WinUIButtonView.self).first)

            // Sampling x=60 requires this to be the native button's own room,
            // not the size of an invisible frame around its caption.
            XCTAssertEqual(button.laidOutFrame.width, 120, accuracy: 0.01)
            XCTAssertEqual(button.laidOutFrame.height, 40, accuracy: 0.01)
            XCTAssertTrue(button.reaches(60, 20))

            XCTAssertEqual(button.automationWords.name, "Go")
            XCTAssertEqual(button.pixels(at: [(60, 3), (0.5, 0.5)]), [0xFF51_2BD4, 0], "the fill, a corner cut")
        }
    }

    /// A press on a button that keeps nothing takes its check back whole: the fill the look set is still drawn,
    /// however often it is pressed - a button's third, indeterminate look holds none of it.
    func testAPressOnAButtonThatKeepsNothingLeavesItsFill() throws {
        try onUIThread {
            let presses = State(wrappedValue: 0)
            let host = WinUIRenderer.running {
                VStack {
                    Button("Go", action: { presses.wrappedValue += 1 })
                        .background(Color("#512BD4"))
                        .modified {
                            $0.write(VisualElementContract.width, 120)
                            $0.write(VisualElementContract.height, 40)
                        }
                        .horizontalAlignment(.start)
                }
            }
            let button = try XCTUnwrap(host.views(WinUIButtonView.self).first)

            // Sampling x=60 requires this to be the native button's own room,
            // not the size of an invisible frame around its caption.
            XCTAssertEqual(button.laidOutFrame.width, 120, accuracy: 0.01)
            XCTAssertEqual(button.laidOutFrame.height, 40, accuracy: 0.01)
            XCTAssertTrue(button.reaches(60, 20))

            button.invoke()
            host.settle { presses.wrappedValue == 1 }
            XCTAssertEqual(presses.wrappedValue, 1)
            XCTAssertEqual(button.pixels(at: [(60, 20)]), [0xFF51_2BD4], "pressed once, the fill keeps")
            button.invoke()
            host.settle { presses.wrappedValue == 2 }
            XCTAssertEqual(presses.wrappedValue, 2)
            XCTAssertEqual(button.pixels(at: [(60, 20)]), [0xFF51_2BD4], "pressed twice, the fill keeps")
        }
    }

    /// A button nothing styles is WinUI's own: the platform's fill, not the application's.
    func testAButtonNothingStylesIsWinUIsOwn() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    Button("Plain")
                        .modified {
                            $0.write(VisualElementContract.width, 120)
                            $0.write(VisualElementContract.height, 40)
                        }
                        .horizontalAlignment(.start)
                }
            }
            let button = try XCTUnwrap(host.views(WinUIButtonView.self).first)

            // Sampling x=60 requires this to be the native button's own room,
            // not the size of an invisible frame around its caption.
            XCTAssertEqual(button.laidOutFrame.width, 120, accuracy: 0.01)
            XCTAssertEqual(button.laidOutFrame.height, 40, accuracy: 0.01)
            XCTAssertTrue(button.reaches(60, 20))

            XCTAssertNotEqual(button.pixels(at: [(60, 3)]), [0xFF51_2BD4])
            XCTAssertNotEqual(button.pixels(at: [(60, 3)]), [0], "WinUI fills its own button")
        }
    }
}

//
//  ButtonTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `ButtonContract` on a host: each click heard once, a press heard as it goes down and as it is let go, and the
/// button's icon, where it stands, how far from the words, and how the words break.
@_spi(Host) public enum ButtonTests: ConformanceFamily {
    public static let name = "Button"

    public static var cases: [ConformanceCase] {
        [
            Aspects.standsAlone("Button"),
            ConformanceCase("Button.buttonStyle.holdsWhatTheTreeGivesAndChanges", proves: [
                Covered(ButtonContract.buttonStyle),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let style = State(wrappedValue: ButtonStyleKind.bordered)
                s.start {
                    Specimens.page("Button", [Write(ButtonContract.buttonStyle, style.wrappedValue)], beside: [
                        Button("Change").onClicked {
                            style.wrappedValue = style.wrappedValue == .bordered ? .plain : .bordered
                        }.id("change"),
                    ])
                }
                let button = try s.specimen("Button")
                let observesChrome = try s.buttonChrome(of: button) != nil
                @MainActor func shows(_ wanted: ButtonStyleKind) throws -> Bool {
                    if observesChrome {
                        guard let chrome = try s.buttonChrome(of: button) else { return false }
                        return wanted == .plain ? !chrome.fill && !chrome.outline : chrome.fill && chrome.outline
                    }
                    return try s.held(ButtonContract.buttonStyle, on: button) == wanted
                }
                s.expect(try shows(.bordered), true, "the bordered button shows its platform chrome")
                for wanted in [ButtonStyleKind.plain, .bordered] {
                    try s.perform(.activate, on: s.element("change"))
                    try s.settle { try shows(wanted) }
                    s.expect(try shows(wanted), true, "the same button shows \(wanted)")
                    s.expect(try s.specimen("Button") === button, true)
                }
            },
            Aspects.holds(ButtonContract.role, on: "Button", .normal, then: .destructive),
            ConformanceCase("Button.shortcut.holdsWhatTheTreeGivesAndChanges", proves: [
                Covered(ButtonContract.shortcut),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let first = KeyboardShortcut("a"), second = KeyboardShortcut("b")
                let shortcut = State(wrappedValue: first)
                s.start {
                    Specimens.page("Button", [Write(ButtonContract.shortcut, shortcut.wrappedValue)], beside: [
                        Button("Change").onClicked { shortcut.wrappedValue = second }.id("change"),
                    ])
                }
                let button = try s.specimen("Button")
                @MainActor func holds(_ wanted: KeyboardShortcut) throws -> Bool {
                    if let matches = try s.buttonShortcutMatches(wanted, on: button) { return matches }
                    return try s.held(ButtonContract.shortcut, on: button) == wanted
                }
                s.expect(try holds(first), true, "the first shortcut is installed")
                s.expect(try holds(second), false, "the new shortcut is not installed yet")
                try s.perform(.activate, on: s.element("change"))
                try s.settle { try holds(second) }
                s.expect(try holds(second), true, "the updated shortcut is installed")
                s.expect(try holds(first), false, "the old shortcut is removed")
                s.expect(try s.specimen("Button") === button, true)
            },
            ConformanceCase("eachClickIsHeardOnceAndRendersWhatItsHandlerChanged", proves: [
                Covered(ButtonContract.clicked),
                Covered(TextElementContract.text, on: TextContract.self),
            ]) { s in
                let count = State(wrappedValue: 0)
                let heard = Received<Int>()
                s.start {
                    VStack {
                        Text("count \(count.wrappedValue)").id("label")
                        Button("Add").onClicked {
                            count.wrappedValue += 1
                            heard.values.append(count.wrappedValue)
                        }.id("button")
                    }
                }
                let button = try s.element("button")

                try s.perform(.activate, on: button)
                try s.settle { try s.held(TextElementContract.text, on: s.element("label")) == "count 1" }
                try s.perform(.activate, on: button)
                try s.settle { try s.held(TextElementContract.text, on: s.element("label")) == "count 2" }

                s.expect(heard.values, [1, 2], "each click heard once")
                s.expect(try s.held(TextElementContract.text, on: s.element("label")), "count 2")
            },
            ConformanceCase("aPressIsHeardAsItGoesDownAndAsItIsLetGo", proves: [
                Covered(ButtonContract.pressed), Covered(ButtonContract.released),
            ]) { s in
                let heard = Received<String>()
                // WinUI dispatches its held callback on the concrete button; its fixed frame is a separate panel.
                let needsButtonTarget = s.driver.host == "WinUI 3"
                s.start {
                    VStack {
                        let button = Button("Hold")
                            .onEvent(ButtonContract.pressed) { heard.values.append("pressed") }
                            .onEvent(ButtonContract.released) { heard.values.append("released") }
                        if needsButtonTarget {
                            button.modified {
                                $0.write(VisualElementContract.width, 120)
                                $0.write(VisualElementContract.height, 40)
                            }
                        } else {
                            button.frame(width: 120).frame(height: 40).id("button")
                        }
                    }
                    .horizontalAlignment(.start)
                }
                let button = try needsButtonTarget ? s.element(ofType: .button) : s.element("button")
                let center = Point(60, 20)
                if needsButtonTarget {
                    let bounds = try s.place(of: button)
                    s.expect(bounds.width, 120, "the native button owns the full width")
                    s.expect(bounds.height, 40, "the native button owns the full height")
                    s.expect(try s.reaches(button, at: center), true, "the native button reaches the press point")
                }

                try s.perform(.pressDown(at: center), on: button)
                s.settle { heard.values == ["pressed"] }
                s.expect(heard.values, ["pressed"], "heard as it goes down, before it is let go")

                try s.perform(.lift(at: center), on: button)
                s.settle { heard.values.count == 2 }
                s.expect(heard.values, ["pressed", "released"])
                if needsButtonTarget {
                    s.expect(try s.element(ofType: .button) === button, true, "the pair belongs to one mounted button")
                }
            },
            ConformanceCase("aStayingPressedButtonKeepsItsCheckAndReportsEachTurn", proves: [
                Covered(ButtonContract.isOn), Covered(ButtonContract.toggled),
            ]) { s in
                let on = State(wrappedValue: false)
                s.start {
                    VStack {
                        Toggle(isOn: on.projectedValue) { Text("Pin") }
                            .toggleStyle(.button)
                    }
                }
                let pin = try s.element(ofType: .button)

                s.expect(try s.held(ButtonContract.isOn, on: pin), false)

                try s.perform(.activate, on: pin)
                s.settle { on.wrappedValue }
                s.expect(on.wrappedValue, true, "the turn the user made reached the state")
                s.expect(try s.held(ButtonContract.isOn, on: pin), true, "and the check it made kept")

                try s.perform(.activate, on: pin)
                s.settle { !on.wrappedValue }
                s.expect(on.wrappedValue, false, "the turn back reaches it too")
                s.expect(try s.held(ButtonContract.isOn, on: pin), false, "the native check also turns off")
                s.expect(try s.element(ofType: .button) === pin, true, "both turns keep the same mounted button")
            },
            ConformanceCase("Button.icon.holdsWhatTheTreeGivesAndChanges", proves: [
                Covered(ButtonContract.icon),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let icon = State(wrappedValue: ImageSource("test_dot.png"))
                let wide = ImageSource("test_wide.png")
                let decodedWide = s.driver.host == "WinUI 3" ? ImageSource("test_wide.svg") : wide
                s.start {
                    Specimens.page("Button", [Write(TextElementContract.text, "Go"), Write(ButtonContract.icon, icon.wrappedValue)], beside: [
                        Button("Change").onClicked { icon.wrappedValue = wide }.id("change"),
                    ])
                }
                let button = try s.specimen("Button")
                try s.settle { try s.held(ButtonContract.icon, on: button) == ImageSource("test_dot.png") }
                s.expect(try s.held(ButtonContract.icon, on: button), ImageSource("test_dot.png"))
                try s.perform(.activate, on: s.element("change"))
                try s.settle { try s.held(ButtonContract.icon, on: button) == decodedWide }
                s.expect(try s.held(ButtonContract.icon, on: button), decodedWide)
                s.expect(try s.specimen("Button") === button, true)
            },
            Aspects.holds(ButtonContract.iconPosition, on: "Button", .leading, then: .top, with: [
                Write(TextElementContract.text, "Go"), Write(ButtonContract.icon, "test_dot.png"),
            ]),
            Aspects.holds(ButtonContract.iconSpacing, on: "Button", 4, then: 12, with: [
                Write(TextElementContract.text, "Go"), Write(ButtonContract.icon, "test_dot.png"),
            ]),
            Aspects.holds(ButtonContract.lineBreak, on: "Button", .wordWrap, then: .tailTruncation,
                          with: [Write(TextElementContract.text, "Words enough to break across more than one line")]),
        ]
    }
}

//
//  TimePickerTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `TimePickerContract` on a host: the user's time heard once and landing on the state, the program's shown and
/// heard by nobody; the clock the user opens and closes heard, the one the program opens not; the way the time is
/// written.
@_spi(Host) public enum TimePickerTests: ConformanceFamily {
    public static let name = "TimePicker"

    public static var cases: [ConformanceCase] {
        [
            Aspects.standsAlone("TimePicker"),
            ConformanceCase("theUsersTimeIsHeardAndTheProgramsIsNot", proves: [
                Covered(TimePickerContract.time), Covered(TimePickerContract.timeChanged),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let alarm = State(wrappedValue: ClockTime(hour: 7, minute: 30))
                let heard = Received<ClockTime>()
                s.start {
                    VStack {
                        TimePicker(alarm.projectedValue).onEvent(TimePickerContract.timeChanged) { heard.values.append($0) }.id("picker")
                        Button("Midnight").onClicked { alarm.wrappedValue = ClockTime(hour: 0, minute: 0) }.id("change")
                    }
                }
                let picker = try s.element("picker")
                s.expect(try s.held(TimePickerContract.time, on: picker), ClockTime(hour: 7, minute: 30))

                try s.perform(.pickTime(ClockTime(hour: 8, minute: 15)), on: picker)
                s.settle { !heard.values.isEmpty }
                s.expect(heard.values, [ClockTime(hour: 8, minute: 15)], "heard once")
                s.expect(alarm.wrappedValue, ClockTime(hour: 8, minute: 15), "and on the state")

                try s.perform(.activate, on: s.element("change"))
                try s.settle { try s.held(TimePickerContract.time, on: picker) == ClockTime(hour: 0, minute: 0) }
                s.expect(try s.held(TimePickerContract.time, on: picker), ClockTime(hour: 0, minute: 0))
                s.expect(heard.values.count, 1, "the program's time heard by nobody")
            },
            ConformanceCase("theClockTheUserOpensAndClosesIsHeard", proves: [
                Covered(TimePickerContract.isOpen), Covered(TimePickerContract.opened), Covered(TimePickerContract.closed),
            ]) { s in
                let heard = Received<String>()
                s.start {
                    VStack {
                        TimePicker(ClockTime(hour: 7, minute: 30))
                            .onEvent(TimePickerContract.opened) { heard.values.append("opened") }
                            .onEvent(TimePickerContract.closed) { heard.values.append("closed") }
                            .id("picker")
                    }
                }
                let picker = try s.element("picker")

                try s.perform(.open, on: picker)
                s.settle { heard.values == ["opened"] }
                s.expect(try s.held(TimePickerContract.isOpen, on: picker), true)
                try s.perform(.close, on: picker)
                s.settle { heard.values.count == 2 }

                s.expect(heard.values, ["opened", "closed"])
                s.expect(try s.held(TimePickerContract.isOpen, on: picker), false)
            },
            ConformanceCase("theClockTheProgramOpensIsHeardOnlyAsTheUserClosesIt", proves: [
                Covered(TimePickerContract.isOpen), Covered(TimePickerContract.closed),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let showing = State(wrappedValue: false)
                let heard = Received<String>()
                s.start {
                    VStack {
                        TimePicker(ClockTime(hour: 7, minute: 30))
                            .isOpen(showing.wrappedValue)
                            .onEvent(TimePickerContract.opened) { heard.values.append("opened") }
                            .onEvent(TimePickerContract.closed) {
                                heard.values.append("closed")
                                showing.wrappedValue = false
                            }
                            .id("picker")
                        Button("Open").onClicked { showing.wrappedValue = true }.id("open")
                    }
                }
                let picker = try s.element("picker")

                try s.perform(.activate, on: s.element("open"))
                try s.settle { try s.held(TimePickerContract.isOpen, on: picker) == true }
                s.expect(heard.values, [], "the program's opening heard by nobody")

                try s.perform(.close, on: picker)
                s.settle { heard.values == ["closed"] }
                s.expect(heard.values, ["closed"], "the user closing what the program opened")
            },
            Aspects.holds(TimePickerContract.format, on: "TimePicker", "HH:mm", then: "h:mm tt",
                          with: [Write(TimePickerContract.time, ClockTime(hour: 7, minute: 30))]),
        ]
    }
}

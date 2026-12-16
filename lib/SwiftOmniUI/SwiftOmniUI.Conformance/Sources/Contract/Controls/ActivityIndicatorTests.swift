//
//  ActivityIndicatorTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `ActivityIndicatorContract` on a host: a spinner turns while its work runs, and stops when the tree says so.
@_spi(Host) public enum ActivityIndicatorTests: ConformanceFamily {
    public static let name = "ActivityIndicator"

    public static var cases: [ConformanceCase] {
        [
            Aspects.standsAlone("ActivityIndicator"),
            Aspects.holds(ActivityIndicatorContract.progressStyle, on: "ActivityIndicator", "spinner", then: "bar"),
            ConformanceCase("aSpinnerTurnsWhileItsWorkRuns", proves: [
                Covered(ActivityIndicatorContract.isRunning),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let running = State(wrappedValue: true)
                s.start {
                    VStack {
                        ActivityIndicator(running.wrappedValue).id("spinner")
                        Button("Stop").onClicked { running.wrappedValue = false }.id("stop")
                    }
                }
                let spinner = try s.element("spinner")
                s.expect(try s.held(ActivityIndicatorContract.isRunning, on: spinner), true)

                try s.perform(.activate, on: s.element("stop"))
                try s.settle { try s.held(ActivityIndicatorContract.isRunning, on: spinner) == false }

                s.expect(try s.held(ActivityIndicatorContract.isRunning, on: spinner), false)
            },
            Aspects.holds(ActivityIndicatorContract.isRunning, on: "ActivityIndicator", false, then: true),
        ]
    }
}

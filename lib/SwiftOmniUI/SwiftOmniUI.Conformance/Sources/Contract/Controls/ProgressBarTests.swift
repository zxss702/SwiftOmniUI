//
//  ProgressBarTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `ProgressBarContract` on a host: a bar stands at its share of the work, within its ends.
@_spi(Host) public enum ProgressBarTests: ConformanceFamily {
    public static let name = "ProgressBar"

    public static var cases: [ConformanceCase] {
        [
            Aspects.standsAlone("ProgressBar"),
            Aspects.holds(ProgressBarContract.progressStyle, on: "ProgressBar", "bar", then: "ring"),
            ConformanceCase("aBarStandsAtItsShareOfTheWorkWithinItsEnds", proves: [
                Covered(ProgressBarContract.progress),
            ]) { s in
                s.start {
                    VStack {
                        ProgressBar(0.5).id("half")
                        ProgressBar(1.5).id("over")
                        ProgressBar(-1).id("under")
                    }
                }

                s.expect(try s.held(ProgressBarContract.progress, on: s.element("half")), 0.5, within: 1e-9)
                s.expect(try s.held(ProgressBarContract.progress, on: s.element("over")), 1, within: 1e-9)
                s.expect(try s.held(ProgressBarContract.progress, on: s.element("under")), 0, within: 1e-9)
            },
            Aspects.holds(ProgressBarContract.progress, on: "ProgressBar", 0.25, then: 0.75),
        ]
    }
}

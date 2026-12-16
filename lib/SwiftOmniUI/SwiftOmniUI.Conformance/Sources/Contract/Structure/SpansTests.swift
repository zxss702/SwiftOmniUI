//
//  SpansTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `SpansContract` on a host: a label given spans shows their words in place of its own, and its own again once the
/// tree takes them away.
@_spi(Host) public enum SpansTests: ConformanceFamily {
    public static let name = "Spans"

    public static var cases: [ConformanceCase] {
        [
            ConformanceCase("aLabelsSpansStandInPlaceOfItsOwnWords", proves: [
                Covered(SpansContract.self),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let spanned = State(wrappedValue: true)
                s.start {
                    VStack {
                        if spanned.wrappedValue {
                            Text("own").spans { TextSpan("runs") }.id("words")
                        } else {
                            Text("own").id("words")
                        }
                        Button("Plain").onClicked { spanned.wrappedValue = false }.id("change")
                    }
                }
                s.expect(try s.held(TextElementContract.text, on: s.element("words")), "runs")

                try s.perform(.activate, on: s.element("change"))
                try s.settle { try s.held(TextElementContract.text, on: s.element("words")) == "own" }
                s.expect(try s.held(TextElementContract.text, on: s.element("words")), "own", "its own words again")
            },
        ]
    }
}

//
//  TabViewTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `TabViewContract` on a host: the tab the binding names shows; the user's choice lands on the binding, the
/// program's is shown.
@_spi(Host) public enum TabViewTests: ConformanceFamily {
    public static let name = "TabView"

    public static var cases: [ConformanceCase] {
        [
            ConformanceCase("standsAloneShowingItsFirstTab", proves: [
                Covered(TabViewContract.self), Covered(ViewContract.frameChanged, on: "Text"),
            ]) { s in
                let frames = Received<[Double]>()
                s.start {
                    TabView([0, 1]) { tab in
                        tab == 0 ? Text("Tab 0").onEvent(ViewContract.frameChanged) { frames.values.append($0) } : Text("Tab 1")
                    }
                }
                s.settle { Aspects.laidOut(frames) }
                s.expect(Aspects.laidOut(frames), true, "its first tab's page laid out in the window")
            },
            ConformanceCase("theTabTheBindingNamesShows", proves: [
                Covered(TabViewContract.currentPage),
            ]) { s in
                s.start {
                    TabView([0, 1]) { tab in Text("Tab \(tab)").id("tab\(tab)") }
                        .selection(State(wrappedValue: 1).projectedValue)
                }
                let tabs = try s.element(ofType: TabViewContract.nodeType)

                try s.settle { try s.held(TabViewContract.currentPage, on: tabs) == 1 }
                s.expect(try s.held(TabViewContract.currentPage, on: tabs), 1)
                s.expect(try s.held(VisualElementContract.isVisible, on: s.element("tab1")), true, "its page shown")
            },
            ConformanceCase("theUsersChoiceLandsOnTheBinding", proves: [
                Covered(TabViewContract.currentPage), Covered(TabViewContract.currentPageChanged),
            ]) { s in
                let tab = State(wrappedValue: 0)
                s.start { TabView([0, 1]) { tab in Text("Tab \(tab)") }.selection(tab.projectedValue) }
                let tabs = try s.element(ofType: TabViewContract.nodeType)

                try s.perform(.choose(1), on: tabs)
                s.settle { tab.wrappedValue == 1 }
                s.expect(tab.wrappedValue, 1)
                s.expect(try s.held(TabViewContract.currentPage, on: tabs), 1)
            },
            ConformanceCase("theProgramsChoiceIsShown", proves: [
                Covered(TabViewContract.currentPage),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let tab = State(wrappedValue: 0)
                s.start {
                    TabView([0, 1]) { number in
                        VStack { Button("Next").onClicked { tab.wrappedValue = 1 }.id("next\(number)") }
                    }
                    .selection(tab.projectedValue)
                }
                let tabs = try s.element(ofType: TabViewContract.nodeType)

                try s.perform(.activate, on: s.element("next0"))
                try s.settle { try s.held(TabViewContract.currentPage, on: tabs) == 1 }
                s.expect(try s.held(TabViewContract.currentPage, on: tabs), 1)
            },
        ]
    }
}

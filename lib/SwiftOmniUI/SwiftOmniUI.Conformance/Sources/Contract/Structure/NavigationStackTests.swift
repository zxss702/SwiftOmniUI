//
//  NavigationStackTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `NavigationStackContract` on a host: the top page of the path shows, named on the window; the user's way back
/// takes it off the path, which is heard; the bar's words stand in the colour the tree gives them.
@_spi(Host) public enum NavigationStackTests: ConformanceFamily {
    public static let name = "NavigationStack"

    public static var cases: [ConformanceCase] {
        [
            ConformanceCase("standsAloneShowingItsRoot", proves: [
                Covered(NavigationStackContract.self), Covered(ViewContract.frameChanged, on: "Text"),
            ]) { s in
                let frames = Received<[Double]>()
                s.start {
                    NavigationStack(State(wrappedValue: [Int]()).projectedValue) {
                        Text("Root").onEvent(ViewContract.frameChanged) { frames.values.append($0) }
                    } destination: { _ in Text("Pushed") }
                }
                s.settle { Aspects.laidOut(frames) }
                s.expect(Aspects.laidOut(frames), true, "its root laid out in the window")
            },
            ConformanceCase("theTopPageOfThePathShows", proves: [
                Covered(PageElementContract.title, on: "Page"),
            ]) { s in
                let path = State(wrappedValue: [Int]())
                s.start {
                    NavigationStack(path.projectedValue) {
                        PhasePage(title: "Root", log: Received())
                    } destination: { number in PhasePage(title: "Detail \(number)", log: Received()) }
                }
                let window = try s.element(ofType: WindowSceneContract.nodeType)
                try s.settle { try s.held(WindowSceneContract.title, on: window) == "Root" }
                s.expect(try s.held(WindowSceneContract.title, on: window), "Root", "the root names the window")

                path.wrappedValue = [7]
                try s.settle { try s.held(WindowSceneContract.title, on: window) == "Detail 7" }
                s.expect(try s.held(WindowSceneContract.title, on: window), "Detail 7", "the pushed page names it")
            },
            ConformanceCase("theUsersWayBackIsHeardAndShortensThePath", proves: [
                Covered(NavigationStackContract.popped),
            ]) { s in
                let path = State(wrappedValue: [1, 2])
                s.start {
                    NavigationStack(path.projectedValue) {
                        Text("Root")
                    } destination: { number in Text("Page \(number)") }
                }
                let stack = try s.element(ofType: NavigationStackContract.nodeType)

                try s.perform(.goBack, on: stack)
                s.settle { path.wrappedValue == [1] }
                s.expect(path.wrappedValue, [1], "one page back")
                try s.perform(.goBack, on: stack)
                s.settle { path.wrappedValue.isEmpty }
                s.expect(path.wrappedValue, [], "and back to the root")
            },
            Aspects.holds(NavigationStackContract.barForegroundColor, on: "NavigationStack", .white, then: .black),
        ]
    }
}

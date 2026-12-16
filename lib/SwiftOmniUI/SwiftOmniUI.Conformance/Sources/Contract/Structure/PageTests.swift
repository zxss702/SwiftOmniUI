//
//  PageTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/11/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `PageContract` on a host: a page shows its content, hears each phase of its life in order as pages are pushed
/// and popped over it, and stands with the bar, the way back, the background and the padding its session asks for.
@_spi(Host) public enum PageTests: ConformanceFamily {
    public static let name = "Page"

    public static var cases: [ConformanceCase] {
        [
            ConformanceCase("aWindowsPageShowsItsContent", proves: [Covered(PageContract.self)]) { s in
                s.start { VStack { Text("On the page").id("label") } }

                _ = try s.element(ofType: PageContract.nodeType)
                s.expect(try s.held(VisualElementContract.isVisible, on: s.element("label")), true)
            },
            ConformanceCase("theRootAppearsAndIsNavigatedTo", proves: [
                Covered(PageContract.appearing), Covered(PageContract.navigatedTo),
            ]) { s in
                let log = Received<String>()
                s.start {
                    NavigationStack(State(wrappedValue: [Int]()).projectedValue) {
                        PhasePage(title: "Root", log: log)
                    } destination: { _ in PhasePage(title: "Pushed", log: log) }
                }

                s.settle { log.values == ["Root appearing", "Root navigatedTo"] }
                s.expect(log.values, ["Root appearing", "Root navigatedTo"])
            },
            ConformanceCase("aPushIsHeardByThePagesInOrder", proves: [
                Covered(PageContract.appearing), Covered(PageContract.disappearing), Covered(PageContract.navigatedTo),
                Covered(PageContract.navigatingFrom), Covered(PageContract.navigatedFrom),
            ]) { s in
                let path = State(wrappedValue: [Int]())
                let log = Received<String>()
                s.start {
                    NavigationStack(path.projectedValue) {
                        PhasePage(title: "Root", log: log)
                    } destination: { _ in PhasePage(title: "Pushed", log: log) }
                }
                s.settle { log.values.count == 2 }

                log.values = []
                path.wrappedValue = [1]
                s.settle { log.values.count == 5 }
                s.expect(log.values, [
                    "Root navigatingFrom", "Root disappearing", "Root navigatedFrom",
                    "Pushed appearing", "Pushed navigatedTo",
                ], "the root leaves before the pushed page comes")
            },
            ConformanceCase("aPopBringsThePageBeneathBack", proves: [
                Covered(PageContract.appearing), Covered(PageContract.navigatedTo),
            ]) { s in
                let path = State(wrappedValue: [1])
                let log = Received<String>()
                s.start {
                    NavigationStack(path.projectedValue) {
                        PhasePage(title: "Root", log: log)
                    } destination: { _ in PhasePage(title: "Pushed", log: log) }
                }
                s.settle { log.values.contains("Pushed navigatedTo") }

                log.values = []
                path.wrappedValue = []
                s.settle { log.values.suffix(2) == ["Root appearing", "Root navigatedTo"] }
                s.expect(Array(log.values.suffix(2)), ["Root appearing", "Root navigatedTo"], "the page beneath comes back")
            },
            pushedHolds(PageContract.hasBackButton, false, then: true) { $0.hasBackButton = $1 },
            pushedHolds(PageContract.backButtonTitle, "Notes", then: "All notes") { $0.backButtonTitle = $1 },
            pushedHolds(PageContract.hasNavigationBar, false, then: true) { $0.hasNavigationBar = $1 },
            pushedHolds(PageContract.background, .red, then: .blue) { $0.background = $1 },
            ConformanceCase("aPagesPaddingKeepsItsContentIn", proves: [
                Covered(PageContract.contentPadding),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let wide = State(wrappedValue: false)
                let frames = Received<[Double]>()
                s.start {
                    SessionPage(beside: [
                        ColorPicker(.red).frame(width: 20).frame(height: 20).horizontalAlignment(.start)
                            .id("page-padding-child")
                            .onEvent(ViewContract.frameChanged) { frames.values.append($0) },
                        Button("Wider").onClicked { wide.wrappedValue = true }.id("change"),
                    ], key: "\(wide.wrappedValue)") { page, _ in
                        page.contentPadding = wide.wrappedValue ? EdgeInsets(30) : EdgeInsets(10)
                    }
                    .horizontalAlignment(.start)
                    .verticalAlignment(.start)
                }
                let page = try s.element(ofType: PageContract.nodeType)
                let child = try s.element("page-padding-child")
                guard let window = page.enclosing(type: .windowScene) else { return s.fail("the Page has no window") }

                @MainActor func check(_ padding: Double) throws {
                    // The child has already consumed the Page's safe-area
                    // inset. Measure both mounted boxes in window coordinates.
                    try s.settle {
                        let outer = try s.place(of: page)
                        let inner = try s.place(of: child)
                        return (inner.x - outer.x).rounded() == padding
                    }
                    let outer = try s.place(of: page)
                    let inner = try s.place(of: child)
                    s.expect((inner.x - outer.x).rounded(), padding, "in from the mounted Page's edge")
                    s.expect([inner.width.rounded(), inner.height.rounded()], [20, 20])
                    s.expect(frames.values.last.map(FrameReport.inWindow)?.first, inner.x.rounded(),
                             "the frame event agrees with the native child")
                    s.expect(try s.element(ofType: PageContract.nodeType) === page &&
                             page.enclosing(type: .windowScene) === window, true)
                    s.expect(try s.element("page-padding-child") === child && child.enclosing(type: .page) === page, true)
                }

                try check(10)
                try s.perform(.activate, on: s.element("change"))
                try check(30)
            },
        ]
    }

    /// `member` of a page pushed over the root holds what its session writes, and what the tree changes it to.
    static func pushedHolds<Value: HostRepresentable & Sendable & Equatable>(
        _ member: ElementProperty<PageContract, Value>, _ first: Value, then second: Value,
        _ write: @escaping @Sendable (PageSession, Value) -> Void
    ) -> ConformanceCase {
        ConformanceCase("Page.\(member.name).holdsWhatItsSessionWritesAndChanges", proves: [
            Covered(member),
        ], needs: [Covered(ButtonContract.clicked)]) { s in
            let value = State(wrappedValue: first)
            s.start {
                NavigationStack(State(wrappedValue: [1]).projectedValue) {
                    Text("Root")
                } destination: { _ in
                    SessionPage(beside: [Button("Change").onClicked { value.wrappedValue = second }.id("change")],
                                key: "\(value.wrappedValue)") { page, _ in write(page, value.wrappedValue) }
                }
            }
            let pushed = try pushedPage(s)
            let firstShown = Value(propValue: first.propValue.resolvingColorScheme()) ?? first
            try s.settle { try s.held(member, on: pushedPage(s)) == firstShown }
            s.expect(try s.held(member, on: pushed), firstShown, "what its session wrote")

            try s.perform(.activate, on: s.element("change"))
            let secondShown = Value(propValue: second.propValue.resolvingColorScheme()) ?? second
            try s.settle { try s.held(member, on: pushedPage(s)) == secondShown }
            s.expect(try s.held(member, on: pushedPage(s)), secondShown, "what the tree changed it to")
        }
    }

    /// The page pushed over the root: the last page the tree holds.
    @MainActor static func pushedPage(_ s: Session) throws -> MountedElement {
        guard let page = s.elements(ofType: PageContract.nodeType).last else {
            throw DriverCannot("find a pushed page")
        }
        return page
    }
}

/// A page saying each phase of its life, as its title and the phase.
struct PhasePage: View {
    let title: String
    let log: Received<String>

    @Environment private var page: PageSession

    var body: some View {
        let (title, log, page) = (self.title, self.log, self.page)
        return Text(title)
            .onAppear { page.title = title }
            .onChange(of: page.phase) { log.values.append("\(title) \(page.phase)") }
    }
}

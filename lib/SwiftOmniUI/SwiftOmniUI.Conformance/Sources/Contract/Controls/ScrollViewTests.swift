//
//  ScrollViewTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `ScrollViewContract` on a host: its content takes its width down and its own width across; an offset the tree
/// writes moves it within reach, heard by nobody; the user's scroll lands on the state on the display's frame, heard
/// each way it goes, and rests once; its bars show as the tree says.
@_spi(Host) public enum ScrollViewTests: ConformanceFamily {
    public static let name = "ScrollView"

    public static var cases: [ConformanceCase] {
        [
            Aspects.standsAlone("ScrollView"),
            ConformanceCase("ScrollView.defaultScrollAnchor.holdsWhatTheTreeGivesAndChanges", proves: [
                Covered(ScrollViewContract.defaultScrollAnchor),
            ]) { s in
                // This is an initial position, not a property reflected by the
                // native scroller or an imperative move of an open view.
                var previous: MountedElement?
                for (anchor, expected) in [(UnitPoint.top, 0.0), (.bottom, 500.0)] {
                    let viewport = Received<[Double]>()
                    let first = Received<[Double]>()
                    let last = Received<[Double]>()
                    s.start(reducesMotion: true) {
                        VStack {
                            ScrollView {
                                VStack(spacing: 0) {
                                    ColorPicker(.red).frame(height: 400)
                                        .onEvent(ViewContract.frameChanged) { first.values.append($0) }
                                    ColorPicker(.green).frame(height: 400)
                                        .onEvent(ViewContract.frameChanged) { last.values.append($0) }
                                }
                            }
                            .onEvent(ViewContract.frameChanged) { viewport.values.append($0) }
                            .setValue(ScrollViewContract.defaultScrollAnchor, anchor)
                            .frame(width: 200).frame(height: 300)
                        }
                        .horizontalAlignment(.start)
                        .verticalAlignment(.start)
                    }
                    let scroller = try s.element(ofType: NodeType("ScrollView"))
                    if let previous {
                        s.expect(previous !== scroller, true, "the next initial anchor applies on a fresh mount")
                    }
                    previous = scroller
                    try s.settle {
                        guard try s.held(ScrollViewContract.scrollOffset, on: scroller) == Point(0, expected),
                              let frame = viewport.values.last, let y = FrameReport.inWindow(frame).last else { return false }
                        if anchor == .top { return first.values.last.map(FrameReport.inWindow)?.last == y }
                        guard let row = last.values.last, let bottomY = FrameReport.inWindow(row).last,
                              let rowHeight = FrameReport.size(row).last, let height = FrameReport.size(frame).last else {
                            return false
                        }
                        return bottomY + rowHeight == y + height
                    }
                    s.expect(try s.held(ScrollViewContract.scrollOffset, on: scroller), Point(0, expected))
                    let viewportY = viewport.values.last.map(FrameReport.inWindow)?.last
                    let height = viewport.values.last.map(FrameReport.size)?.last ?? 0
                    s.expect(height, 300, "the laid-out viewport")
                    if anchor == .top {
                        s.expect(first.values.last.map(FrameReport.inWindow)?.last, viewportY,
                                 "the first row starts at the viewport's top")
                    } else {
                        let lastY = last.values.last.map(FrameReport.inWindow)?.last
                        let lastHeight = last.values.last.map(FrameReport.size)?.last ?? 0
                        s.expect(lastY.map { $0 + lastHeight }, viewportY.map { $0 + height },
                                 "the last row ends at the viewport's bottom")
                    }
                }
            },
            Aspects.holds(ScrollViewContract.isScrollDisabled, on: "ScrollView", false, then: true),
            Aspects.holds(ScrollViewContract.scrollBounceAxes, on: "ScrollView", [.vertical], then: [.horizontal]),
            Aspects.holds(ScrollViewContract.scrollBounceBehavior, on: "ScrollView", .automatic, then: .always),
            Aspects.holds(
                ScrollViewContract.scrollTargetBehavior, on: "ScrollView", .viewAligned(), then: .paging),
            ConformanceCase("scrollingDownItsContentTakesItsWidth", proves: [
                Covered(ScrollViewContract.orientation),
            ]) { s in
                let frames = Received<[Double]>()
                s.start {
                    VStack {
                        ScrollView {
                            ColorPicker(.red).frame(height: 2000).onEvent(ViewContract.frameChanged) { frames.values.append($0) }
                        }
                        .orientation(.vertical)
                        .frame(width: 200).frame(height: 100)
                    }
                    .horizontalAlignment(.start)
                    .verticalAlignment(.start)
                }

                s.settle { frames.values.last.map(FrameReport.size) == [200, 2000] }
                s.expect(frames.values.last.map(FrameReport.size), [200, 2000], "the scroller's width, its own height")
            },
            ConformanceCase("scrollingAcrossItsContentKeepsItsOwnWidth", proves: [
                Covered(ScrollViewContract.orientation),
            ]) { s in
                let frames = Received<[Double]>()
                s.start {
                    VStack {
                        ScrollView {
                            ColorPicker(.red).frame(width: 3000).frame(height: 40)
                                .onEvent(ViewContract.frameChanged) { frames.values.append($0) }
                        }
                        .orientation(.horizontal)
                        .frame(width: 200).frame(height: 100)
                    }
                    .horizontalAlignment(.start)
                    .verticalAlignment(.start)
                }

                s.settle { frames.values.last.map(FrameReport.size)?.first == 3000 }
                s.expect(frames.values.last.map(FrameReport.size)?.first, 3000, "its own width across")
            },
            ConformanceCase("anOffsetTheTreeWritesMovesItWithinReachUnheard", proves: [
                Covered(ScrollViewContract.scrollOffset), Covered(ScrollViewContract.scrollYChanged),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let offset = State(wrappedValue: Point(0, 0))
                let heard = Received<Double>()
                s.start(reducesMotion: true) {
                    VStack {
                        Button("Down").onClicked { offset.wrappedValue = Point(0, 300) }.id("down")
                        Button("Past").onClicked { offset.wrappedValue = Point(0, 5000) }.id("past")
                        ScrollView { ColorPicker(.red).frame(height: 2000) }
                            .scrollOffset(offset.projectedValue)
                            .onEvent(ScrollViewContract.scrollYChanged) { heard.values.append($0) }
                            .frame(width: 200).frame(height: 500)
                    }
                    .horizontalAlignment(.start)
                    .verticalAlignment(.start)
                }
                // A manual id marks a container around this view. The action belongs to
                // the sole mounted ScrollView in the fixture, not to that container.
                let scroller = try s.element(ofType: NodeType("ScrollView"))

                try s.perform(.activate, on: s.element("down"))
                try s.settle { try s.held(ScrollViewContract.scrollOffset, on: scroller) == Point(0, 300) }
                s.expect(try s.held(ScrollViewContract.scrollOffset, on: scroller), Point(0, 300))

                try s.perform(.activate, on: s.element("past"))
                try s.settle { try s.held(ScrollViewContract.scrollOffset, on: scroller) == Point(0, 1500) }
                s.expect(try s.held(ScrollViewContract.scrollOffset, on: scroller), Point(0, 1500), "no further than its end")
                s.expect(heard.values, [], "the program's move heard by nobody")
            },
            ConformanceCase("theUsersScrollLandsOnTheFrameAndRestsOnce", proves: [
                Covered(ScrollViewContract.scrollOffset), Covered(ScrollViewContract.scrollYChanged),
                Covered(ScrollViewContract.scrollStopped),
            ]) { s in
                let clock = TestClock()
                let offset = State(wrappedValue: Point(0, 0))
                let heard = Received<Double>()
                let rests = Received<Int>()
                s.start(clock: clock) {
                    VStack {
                        ScrollView { ColorPicker(.red).frame(height: 2000) }
                            .scrollOffset(offset.projectedValue)
                            .onEvent(ScrollViewContract.scrollYChanged) { heard.values.append($0) }
                            .onEvent(ScrollViewContract.scrollStopped) { rests.values.append(1) }
                            .frame(width: 200).frame(height: 500)
                    }
                    .horizontalAlignment(.start)
                    .verticalAlignment(.start)
                }
                // A manual id marks a container around this view. The action belongs to
                // the sole mounted ScrollView in the fixture, not to that container.
                let scroller = try s.element(ofType: NodeType("ScrollView"))

                try s.perform(.scroll(to: Point(0, 200)), on: scroller)
                s.turn()
                // A native scroll can be accepted asynchronously while the test clock is stopped.
                try s.settle { try s.held(ScrollViewContract.scrollOffset, on: scroller) == Point(0, 200) }
                for time in stride(from: 16.0, through: 400, by: 16) {
                    clock.now = time
                    s.frame()
                }

                s.expect(heard.values, [200], "heard once, where it went")
                s.expect(offset.wrappedValue, Point(0, 200), "and on the state")
                s.expect(try s.held(ScrollViewContract.scrollOffset, on: scroller), Point(0, 200), "native viewport")
                s.expect(rests.values, [1], "at rest once")
            },
            ConformanceCase("anAimScrollsUntilTheNamedChildStandsInView", proves: [
                Covered(ScrollViewContract.scrollToDescendant),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let (frames, viewport) = (Received<[Double]>(), Received<[Double]>())
                s.start {
                    ScrollViewReader { proxy in
                        VStack {
                            ScrollView {
                                VStack {
                                    ColorPicker(.red).frame(height: 400)
                                    ColorPicker(.green).frame(height: 400)
                                        .id("far")
                                        .onEvent(ViewContract.frameChanged) { frames.values.append($0) }
                                }
                            }
                            .onEvent(ViewContract.frameChanged) { viewport.values.append($0) }
                            .frame(width: 200).frame(height: 300)
                            Button("Go").onClicked { proxy.scrollTo("far") }.id("go")
                        }
                    }
                    .horizontalAlignment(.start)
                    .verticalAlignment(.start)
                }

                let scroller = try s.element(ofType: NodeType("ScrollView"))
                let far = try s.element("far")
                s.settle { frames.values.last.map(FrameReport.inWindow)?.count == 2
                    && viewport.values.last.map(FrameReport.inWindow)?.count == 2 }
                let start = frames.values.last
                let viewportFrame = viewport.values.last
                let startY = start.map(FrameReport.inWindow)?.last ?? .infinity
                let viewportY = viewportFrame.map(FrameReport.inWindow)?.last ?? -.infinity
                let viewportHeight = viewportFrame.map(FrameReport.size)?.last ?? 0
                s.expect(viewportHeight, 300, "native viewport height")
                s.expect(startY >= viewportY + viewportHeight, true, "the target starts outside the viewport")
                s.expect(try s.held(ScrollViewContract.scrollOffset, on: scroller), Point(0, 0))

                try s.perform(.activate, on: s.element("go"))
                s.settle { frames.values.last.map(FrameReport.inWindow)?.last ?? .infinity < startY }
                let end = frames.values.last
                let endY = end.map(FrameReport.inWindow)?.last ?? .infinity
                let targetHeight = end.map(FrameReport.size)?.last ?? 0
                s.expect(endY < viewportY + viewportHeight && endY + targetHeight > viewportY, true,
                         "the same oversized target now intersects the viewport")
                s.expect(end.map(FrameReport.place), start.map(FrameReport.place),
                         "scrolling does not move the target in the document layout")
                let offset = try s.held(ScrollViewContract.scrollOffset, on: scroller)
                s.expect(offset?.y.rounded(), startY - endY, "the native offset accounts for the window-space movement")
                s.expect(try s.element("far") === far, true, "the same target remains mounted")
            },
            ConformanceCase("theUsersScrollAcrossIsHeard", proves: [
                Covered(ScrollViewContract.scrollXChanged), Covered(ScrollViewContract.orientation),
            ]) { s in
                let clock = TestClock()
                let heard = Received<Double>()
                s.start(clock: clock) {
                    VStack {
                        ScrollView { ColorPicker(.red).frame(width: 3000).frame(height: 40) }
                            .orientation(.horizontal)
                            .onEvent(ScrollViewContract.scrollXChanged) { heard.values.append($0) }
                            .frame(width: 200).frame(height: 100)
                    }
                    .horizontalAlignment(.start)
                    .verticalAlignment(.start)
                }
                // A manual id marks a container around this view. The action belongs to
                // the sole mounted ScrollView in the fixture, not to that container.
                let scroller = try s.element(ofType: NodeType("ScrollView"))

                try s.perform(.scroll(to: Point(300, 0)), on: scroller)
                s.turn()
                // A native scroll can be accepted asynchronously while the test clock is stopped.
                try s.settle { try s.held(ScrollViewContract.scrollOffset, on: scroller) == Point(300, 0) }
                for time in stride(from: 16.0, through: 400, by: 16) {
                    clock.now = time
                    s.frame()
                }

                s.expect(heard.values, [300])
                s.expect(try s.held(ScrollViewContract.scrollOffset, on: scroller), Point(300, 0), "native viewport")
            },
            Aspects.holds(ScrollViewContract.verticalScrollIndicators, on: "ScrollView", .visible, then: .hidden),
            Aspects.holds(ScrollViewContract.horizontalScrollIndicators, on: "ScrollView", .visible, then: .hidden,
                          with: [Write(ScrollViewContract.orientation, Axis.horizontal)]),
        ]
    }
}

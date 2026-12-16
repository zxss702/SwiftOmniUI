//
//  ViewTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/11/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `ViewContract` on a host: where a view stands in its parent - its margin, its alignment, its area in a layered
/// stack, its cell in a grid - as the frame it reports says, SwiftOmniUI's arithmetic alike on every host; and what it
/// hears of the user's hand - taps counted, a pan carrying its states and ending as a swipe, a pinch, the pointer
/// coming, moving, pressing and going, a drag and a drop; each case made for every element wearing the tier.
@_spi(Host) public enum ViewTests: ConformanceFamily {
    public static let name = "View"

    public static var cases: [ConformanceCase] {
        Specimens.wearing(ViewContract.self).flatMap { element in
            [
                margined(element), aligned(element), inArea(element), inCell(element), acrossCells(element),
                tapped(element), panned(element), pannedDown(element), swiped(element), pinched(element), pointed(element),
                dragged(element), droppedOn(element), filesDroppedOn(element), named(element),
                Aspects.holds(ViewContract.pointerStyle, on: element, .text, then: .default),
                Aspects.holds(ViewContract.horizontalContentAlignment, on: element, .start, then: .end),
                Aspects.holds(ViewContract.verticalContentAlignment, on: element, .start, then: .end),
                Aspects.holds(ViewContract.coordinateSpaceName, on: element, "space.a", then: "space.b"),
                Aspects.holds(ViewContract.flex, on: element, 0, then: 1),
                guideMoves(element, horizontal: true),
                guideMoves(element, horizontal: false),
                priorityMoves(element),
                Aspects.holds(ViewContract.tag, on: element, .name("one"), then: .name("two")),
            ]
        } + [scrolledInAList]
    }

    /// A guide is the point aligned by the parent, so its native witness is the specimen's placement
    /// relative to a sibling, not the host's stored slot/offset.
    static func guideMoves(_ element: String, horizontal: Bool) -> ConformanceCase {
        let guide = horizontal ? ViewContract.horizontalGuide : ViewContract.verticalGuide
        let parent = horizontal ? Covered(VStackContract.self) : Covered(HStackContract.self)
        return ConformanceCase("\(element).\(guide.name).holdsWhatTheTreeGivesAndChanges", proves: [
            Covered(guide, on: element),
        ], needs: [Covered(ButtonContract.clicked), Covered(RectangleContract.self), parent]) { s in
            let index = State(wrappedValue: 0)
            let center = Double(AxisAlignment.center.rawValue)
            let start = Double(AxisAlignment.start.rawValue)
            let stages = [[center, 30.0], [center, 22.0], [center, 38.0], [start, 22.0]]
            s.start {
                VStack {
                    let cross = horizontal ? ViewContract.horizontalAlignment : ViewContract.verticalAlignment
                    let specimen = Specimens.view(element, [
                        Write(VisualElementContract.width, horizontal ? 60 : 160),
                        Write(VisualElementContract.height, 60),
                        Write(cross, AxisAlignment.center),
                        Write(guide, stages[index.wrappedValue]),
                    ])
                    let reference = Rectangle()
                        .modified {
                            $0.write(VisualElementContract.width, horizontal ? 60 : 160)
                            $0.write(VisualElementContract.height, 60)
                            $0.write(cross, AxisAlignment.center)
                        }
                        .id("guide-reference")
                    if horizontal {
                        VStack(alignment: .center, spacing: 0) {
                            specimen
                            reference
                        }.modified { $0.write(VisualElementContract.width, 180) }
                    } else {
                        HStack(alignment: .center, spacing: 0) {
                            specimen
                            reference
                        }.modified { $0.write(VisualElementContract.height, 120) }
                    }
                    Button("Change").onClicked {
                        index.wrappedValue = min(index.wrappedValue + 1, stages.count - 1)
                    }.id("change")
                }
            }

            let specimen = try s.specimen(element)
            let reference = try s.element("guide-reference")
            @MainActor func difference() throws -> Double {
                let a = try s.place(of: specimen), b = try s.place(of: reference)
                return horizontal ? a.x - b.x : a.y - b.y
            }
            @MainActor func crossSize(_ mounted: MountedElement) throws -> Double {
                let frame = try s.place(of: mounted)
                return horizontal ? frame.width : frame.height
            }
            // A native control can have a fixed visual inset inside its layout slot.
            // Measure the change from the neutral guide rather than assuming that inset is zero.
            let neutral = try difference()
            let referencePlace = try s.place(of: reference)
            let referenceOrigin = horizontal ? referencePlace.x : referencePlace.y
            let button = try s.element("change")
            for (stage, expected) in [8.0, -8.0, 0.0].enumerated() {
                try s.perform(.activate, on: button)
                try s.settle { abs((try difference()) - neutral - expected) < 0.5 }
                s.expect(try difference() - neutral, expected, within: 0.5,
                         "stage \(stage + 1): the active guide moves relative to an untreated sibling")
                let currentReference = try s.place(of: reference)
                s.expect(horizontal ? currentReference.x : currentReference.y, referenceOrigin, within: 0.5,
                         "the untreated sibling keeps its cross-axis origin")
                s.expect(try crossSize(specimen), 60, within: 0.5, "guide changes placement, not size")
                s.expect(try crossSize(reference), 60, within: 0.5, "the reference keeps its size")
                s.expect(try s.specimen(element) === specimen, true, "the original specimen is retained")
            }
        }
    }

    static func priorityMoves(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).layoutPriority.holdsWhatTheTreeGivesAndChanges", proves: [
            Covered(ViewContract.layoutPriority, on: element),
        ], needs: [Covered(ButtonContract.clicked), Covered(CustomLayoutContract.self)]) { s in
            let value = State(wrappedValue: 0.0)
            s.start {
                VStack {
                    PriorityObservationLayout {
                        Specimens.view(element, [Write(ViewContract.layoutPriority, value.wrappedValue)])
                    }.id("priority-layout")
                    Button("Change").onClicked { value.wrappedValue = 1 }.id("change")
                }
            }
            let specimen = try s.specimen(element)
            let layout = try s.element("priority-layout")
            @MainActor func nativeX() throws -> Double {
                try s.place(of: specimen).x - s.place(of: layout).x
            }
            let initial = try nativeX()
            s.expect(initial, 0, within: 0.5, "priority zero places the control at the layout origin")
            try s.perform(.activate, on: s.element("change"))
            try s.settle { abs((try nativeX()) - initial - 40) < 0.5 }
            s.expect(try nativeX() - initial, 40, within: 0.5, "priority changes the real allocation")
            s.expect(try s.specimen(element) === specimen, true, "the original specimen is retained")
        }
    }

    /// A list's scroll moves where an item's view stands in its window, the item's place in its cell kept.
    static var scrolledInAList: ConformanceCase {
        ConformanceCase("aScrollMovesWhereAnItemStandsInItsWindow", proves: [
            Covered(ViewContract.frameChanged, on: "Rectangle"),
        ], needs: [Covered(ListContract.self)]) { s in
            let clock = TestClock()
            let frames = Received<[Double]>()
            s.start(clock: clock) {
                VStack {
                    List(0..<100) { item in
                        Rectangle().fill(item == 2 ? .red : .blue).frame(width: 120).frame(height: 60)
                            .onEvent(ViewContract.frameChanged) { if item == 2 { frames.values.append($0) } }
                    }
                    .frame(width: 200).frame(height: 300).id("list")
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            s.settle { !frames.values.isEmpty }
            for time in stride(from: 16.0, through: 400, by: 16) {
                clock.now = time
                s.frame()
            }
            let before = frames.values.last ?? []

            try s.perform(.scroll(to: Point(0, 100)), on: s.element("list"))
            s.turn()
            for time in stride(from: 416.0, through: 800, by: 16) {
                clock.now = time
                s.frame()
            }
            let corner = FrameReport.inWindow(before)
            let moved = corner.count == 2 ? [corner[0], corner[1] - 100] : []
            s.settle { frames.values.last.map(FrameReport.inWindow) == moved }

            s.expect(frames.values.last.map(FrameReport.inWindow), moved, "100 higher in its window")
            s.expect(frames.values.last.map(FrameReport.place), FrameReport.place(before), "where it was in its cell")
        }
    }

    /// A view stands its margin in from its parent's corner.
    static func margined(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).standsInsideItsMargin", proves: [
            Covered(ViewContract.padding, on: element), Covered(ViewContract.frameChanged, on: element),
        ]) { s in
            let frames = Received<[Double]>()
            s.start {
                VStack {
                    reporting(element, frames, [
                        Write(VisualElementContract.width, 120), Write(VisualElementContract.height, 40),
                        Write(ViewContract.padding, EdgeInsets(10, 6, 0, 0)),
                    ])
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }

            s.settle { frames.values.last.map(FrameReport.place) == [10, 6, 120, 40] }
            s.expect(frames.values.last.map(FrameReport.place), [10, 6, 120, 40], "x, y, width, height in its parent")
        }
    }

    /// A view stands where its alignment puts it in the room its parent gives it.
    static func aligned(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).standsWhereItsAlignmentPutsIt", proves: [
            Covered(ViewContract.horizontalAlignment, on: element), Covered(ViewContract.verticalAlignment, on: element),
            Covered(ViewContract.frameChanged, on: element),
        ]) { s in
            let (acrossStart, acrossEnd) = (Received<[Double]>(), Received<[Double]>())
            let (downStart, downEnd) = (Received<[Double]>(), Received<[Double]>())
            let (acrossRoom, downRoom) = (Received<[Double]>(), Received<[Double]>())
            s.start {
                VStack {
                    // Give the stack itself the cross-axis extent. An outer
                    // frame would not make its intrinsic child wider.
                    VStack(spacing: 0) {
                        reporting(element, acrossStart, [
                            Write(VisualElementContract.width, 100), Write(VisualElementContract.height, 20),
                            Write(ViewContract.horizontalAlignment, AxisAlignment.start),
                        ], id: "across-start")
                        reporting(element, acrossEnd, [
                            Write(VisualElementContract.width, 100), Write(VisualElementContract.height, 20),
                            Write(ViewContract.horizontalAlignment, AxisAlignment.end),
                        ], id: "across-end")
                    }
                    .modified { $0.write(VisualElementContract.width, 300) }
                    .onEvent(ViewContract.frameChanged) { acrossRoom.values.append($0) }
                    HStack(spacing: 0) {
                        reporting(element, downStart, [
                            Write(VisualElementContract.width, 20), Write(VisualElementContract.height, 40),
                            Write(ViewContract.verticalAlignment, AxisAlignment.start),
                        ], id: "down-start")
                        reporting(element, downEnd, [
                            Write(VisualElementContract.width, 20), Write(VisualElementContract.height, 40),
                            Write(ViewContract.verticalAlignment, AxisAlignment.end),
                        ], id: "down-end")
                    }
                    .modified { $0.write(VisualElementContract.height, 100) }
                    .onEvent(ViewContract.frameChanged) { downRoom.values.append($0) }
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }

            s.settle {
                acrossRoom.values.last.map(FrameReport.size)?[0] == 300
                    && downRoom.values.last.map(FrameReport.size)?[1] == 100
                    && acrossStart.values.last.map(FrameReport.place)?[0] == 0
                    && acrossEnd.values.last.map(FrameReport.place)?[0] == 200
                    && downStart.values.last.map(FrameReport.place)?[1] == 0
                    && downEnd.values.last.map(FrameReport.place)?[1] == 60
            }
            s.expect(acrossRoom.values.last.map(FrameReport.size)?[0], 300, "the horizontal parent owns this room")
            s.expect(downRoom.values.last.map(FrameReport.size)?[1], 100, "the vertical parent owns this room")
            s.expect(acrossStart.values.last.map(FrameReport.place)?[0], 0, "at the start of a room 300 wide")
            s.expect(acrossEnd.values.last.map(FrameReport.place)?[0], 200, "at the end of a room 300 wide")
            s.expect(downStart.values.last.map(FrameReport.place)?[1], 0, "at the start of a room 100 high")
            s.expect(downEnd.values.last.map(FrameReport.place)?[1], 60, "at the end of a room 100 high")
        }
    }

    /// A view in a layered stack stands in its area: in points, then in shares of the room as the tree changes it.
    static func inArea(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).standsInItsArea", proves: [
            Covered(ViewContract.area, on: element), Covered(ViewContract.frameChanged, on: element),
        ], needs: [Covered(ButtonContract.clicked)]) { s in
            let shared = State(wrappedValue: false)
            let (frames, rooms) = (Received<[Double]>(), Received<[Double]>())
            s.start {
                VStack {
                    ZStack {
                        reporting(element, frames, [
                            Write(ViewContract.area, shared.wrappedValue
                                  ? Area.proportional(0.5, 0.5, 0.5, 0.5) : Area.absolute(10, 20, 30, 40)),
                        ])
                    }
                    // Fractions use the actual ZStack room, not the size
                    // of a separate frame wrapping its intrinsically sized content.
                    .modified {
                        $0.write(VisualElementContract.width, 200)
                        $0.write(VisualElementContract.height, 200)
                    }
                    .onEvent(ViewContract.frameChanged) { rooms.values.append($0) }
                    Button("Share").onClicked { shared.wrappedValue = true }.id("change")
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }

            s.settle {
                rooms.values.last.map(FrameReport.size) == [200, 200]
                    && frames.values.last.map(FrameReport.place) == [10, 20, 30, 40]
            }
            s.expect(rooms.values.last.map(FrameReport.size), [200, 200], "the ZStack owns the reference room")
            s.expect(frames.values.last.map(FrameReport.place), [10, 20, 30, 40], "in points")
            try s.perform(.activate, on: s.element("change"))
            s.settle {
                rooms.values.last.map(FrameReport.size) == [200, 200]
                    && frames.values.last.map(FrameReport.place) == [100, 100, 100, 100]
            }
            s.expect(rooms.values.last.map(FrameReport.size), [200, 200], "changing the area does not resize the room")
            s.expect(frames.values.last.map(FrameReport.place), [100, 100, 100, 100], "its room's lower right quarter")
        }
    }

    /// A view in a grid stands in the cell its column and row name.
    static func inCell(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).standsInItsCell", proves: [
            Covered(ViewContract.gridColumn, on: element), Covered(ViewContract.gridRow, on: element),
            Covered(ViewContract.frameChanged, on: element),
        ]) { s in
            let frames = Received<[Double]>()
            s.start {
                VStack {
                    Grid {
                        reporting(element, frames, [Write(ViewContract.gridColumn, 1), Write(ViewContract.gridRow, 1)])
                    }
                    .columns(.fixed(40), .fixed(60))
                    .rows(.fixed(30), .fixed(50))
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }

            s.settle { frames.values.last.map(FrameReport.place) == [40, 30, 60, 50] }
            s.expect(frames.values.last.map(FrameReport.place), [40, 30, 60, 50])
        }
    }

    /// A view in a grid spanning columns and rows stands across them.
    static func acrossCells(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).standsAcrossTheCellsItSpans", proves: [
            Covered(ViewContract.gridColumnSpan, on: element), Covered(ViewContract.gridRowSpan, on: element),
            Covered(ViewContract.frameChanged, on: element),
        ]) { s in
            let frames = Received<[Double]>()
            s.start {
                VStack {
                    Grid {
                        reporting(element, frames, [Write(ViewContract.gridColumnSpan, 2), Write(ViewContract.gridRowSpan, 2)])
                    }
                    .columns(.fixed(40), .fixed(60))
                    .rows(.fixed(30), .fixed(50))
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }

            s.settle { frames.values.last.map(FrameReport.place) == [0, 0, 100, 80] }
            s.expect(frames.values.last.map(FrameReport.place), [0, 0, 100, 80])
        }
    }

    /// A quick run of taps is heard once it reaches the count the view asks for, and not before.
    static func tapped(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).aRunOfTapsIsHeardAtItsCount", proves: [
            Covered(ViewContract.tapGesture, on: element), Covered(ViewContract.tapCount, on: element),
        ]) { s in
            let heard = Received<String>()
            s.start {
                VStack {
                    Specimens.view(element, [
                        Write(VisualElementContract.width, 80), Write(VisualElementContract.height, 40),
                        Write(ViewContract.tapCount, 2), HearDone(ViewContract.tapGesture) { heard.values.append("tapped") },
                    ])
                }
                .horizontalAlignment(.start)
            }
            let view = try s.element("specimen")

            try s.perform(.tap(count: 1), on: view)
            s.turn()
            s.expect(heard.values, [], "one tap is not the two it asks for")
            try s.perform(.tap(count: 2), on: view)
            s.settle { heard.values == ["tapped"] }
            s.expect(heard.values, ["tapped"], "two are")
        }
    }

    /// A press dragged across a view is heard as it starts, runs and ends, carrying the state its pan across moves.
    static func panned(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).aPanIsHeardAndCarriesItsStateAcross", proves: [
            Covered(ViewContract.panUpdated, on: element), Covered(ViewContract.panTouchCount, on: element),
            Covered(ViewContract.panXChannel, on: element),
        ]) { s in
            let x = State(wrappedValue: 10.0)
            let heard = Received<String>()
            s.start {
                VStack {
                    Opened.pannedAcross(Specimens.view(element, [
                        Write(VisualElementContract.width, 100), Write(VisualElementContract.height, 100),
                        Write(ViewContract.panTouchCount, 1),
                        HearFive(ViewContract.panUpdated) { phase, totalX, totalY, start, location in
                            heard.values.append(
                                "\(phase) \(Int(totalX)) \(Int(totalY))"
                                    + (location.map { " at \(Int($0.x)),\(Int($0.y))" } ?? "")
                                    + (start.map { " from \(Int($0.x)),\(Int($0.y))" } ?? ""))
                        },
                    ]), carrying: x.projectedValue)
                }
                .horizontalAlignment(.start)
            }

            try s.perform(.pan(by: Point(-60, 20)), on: s.element("specimen"))
            s.settle { heard.values.last?.hasPrefix("completed") == true }
            s.expect(heard.values.first?.hasPrefix("started"), true, "heard as it starts")
            s.expect(
                heard.values.contains(where: { $0.hasPrefix("running -60 20") }),
                true, "running, with how far it went")
            s.expect(heard.values.last?.hasPrefix("completed"), true, "and as it ends")
            s.expect(x.wrappedValue, -50, "the state carried as far as the hand went across")
        }
    }

    /// A press dragged down a view carries the state its pan down moves.
    static func pannedDown(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).aPanCarriesItsStateDown", proves: [Covered(ViewContract.panYChannel, on: element)]) { s in
            let y = State(wrappedValue: 5.0)
            s.start {
                VStack {
                    Opened.pannedDown(Specimens.view(element, [
                        Write(VisualElementContract.width, 100), Write(VisualElementContract.height, 100),
                    ]), carrying: y.projectedValue)
                }
                .horizontalAlignment(.start)
            }

            try s.perform(.pan(by: Point(0, 20)), on: s.element("specimen"))
            s.settle { y.wrappedValue == 25 }
            s.expect(y.wrappedValue, 25, "the state carried as far as the hand went down")
        }
    }

    /// A pan far enough a way the view listens for ends as a swipe that way; a short one, or one another way, is none.
    static func swiped(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).aPanFarEnoughItsWayIsASwipe", proves: [
            Covered(ViewContract.swiped, on: element), Covered(ViewContract.swipeDirection, on: element),
            Covered(ViewContract.swipeThreshold, on: element),
        ]) { s in
            let heard = Received<SwipeDirection>()
            s.start {
                VStack {
                    Specimens.view(element, [
                        Write(VisualElementContract.width, 100), Write(VisualElementContract.height, 100),
                        Write(ViewContract.swipeDirection, [.left, .right]), Write(ViewContract.swipeThreshold, 50),
                        Hear(ViewContract.swiped) { heard.values.append($0) },
                    ])
                }
                .horizontalAlignment(.start)
            }
            let view = try s.element("specimen")

            try s.perform(.pan(by: Point(20, 0)), on: view)
            try s.perform(.pan(by: Point(0, -80)), on: view)
            s.turn()
            s.expect(heard.values, [], "short of the threshold, or a way it does not listen for")
            try s.perform(.pan(by: Point(-80, 0)), on: view)
            s.settle { !heard.values.isEmpty }
            s.expect(heard.values, [.left])
        }
    }

    /// Two fingers over a view are heard with their scale and where they are.
    static func pinched(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).aPinchIsHeardWithItsScaleAndPlace", proves: [
            Covered(ViewContract.pinchUpdated, on: element),
        ]) { s in
            let heard = Received<String>()
            s.start {
                VStack {
                    Specimens.view(element, [
                        Write(VisualElementContract.width, 100), Write(VisualElementContract.height, 100),
                        HearThree(ViewContract.pinchUpdated) { _, scale, origin in
                            heard.values.append("\(scale) at \(origin.x),\(origin.y)")
                        },
                    ])
                }
                .horizontalAlignment(.start)
            }

            try s.perform(.pinch(scale: 1.5, at: Point(0.25, 0.75)), on: s.element("specimen"))
            s.settle { heard.values.contains("1.5 at 0.25,0.75") }
            s.expect(heard.values.contains("1.5 at 0.25,0.75"), true, "its scale and its place, \(heard.values)")
        }
    }

    /// The pointer coming over a view, moving, pressing, letting go and leaving is heard, where it is.
    static func pointed(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).thePointerIsHeardComingMovingPressingAndGoing", proves: [
            Covered(ViewContract.pointerEntered, on: element), Covered(ViewContract.pointerMoved, on: element),
            Covered(ViewContract.pointerPressed, on: element), Covered(ViewContract.pointerReleased, on: element),
            Covered(ViewContract.pointerExited, on: element),
        ]) { s in
            let heard = Received<String>()
            s.start {
                VStack {
                    Specimens.view(element, [
                        Write(VisualElementContract.width, 100), Write(VisualElementContract.height, 100),
                        HearDone(ViewContract.pointerEntered) { heard.values.append("entered") },
                        Hear(ViewContract.pointerMoved) { heard.values.append("moved \(Self.at($0))") },
                        Hear(ViewContract.pointerPressed) { heard.values.append("pressed \(Self.at($0))") },
                        Hear(ViewContract.pointerReleased) { heard.values.append("released \(Self.at($0))") },
                        HearDone(ViewContract.pointerExited) { heard.values.append("exited") },
                    ])
                }
                .horizontalAlignment(.start)
            }
            let view = try s.element("specimen")

            try s.perform(.hover(at: Point(10, 12)), on: view)
            try s.perform(.pressDown(at: Point(10, 12)), on: view)
            try s.perform(.lift(at: Point(10, 12)), on: view)
            try s.perform(.leave, on: view)
            s.settle { heard.values.last == "exited" }
            s.expect(heard.values, ["entered", "moved 10,12", "pressed 10,12", "released 10,12", "exited"])
        }
    }

    /// A view that can be dragged, dragged across one that takes drops and onto another, carries its words there:
    /// its drag heard starting and ending, the one it crossed hearing it come and go, the one it landed on the words.
    static func dragged(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).aDragFromItCarriesItsWords", proves: [
            Covered(ViewContract.canDrag, on: element), Covered(ViewContract.dragText, on: element),
            Covered(ViewContract.dragStarting, on: element), Covered(ViewContract.dropCompleted, on: element),
        ]) { s in
            let heard = Received<String>()
            s.start {
                VStack {
                    Specimens.view(element, [
                        Write(VisualElementContract.width, 80), Write(VisualElementContract.height, 40),
                        Write(ViewContract.canDrag, true), Write(ViewContract.dragText, "words"),
                        HearDone(ViewContract.dragStarting) { heard.values.append("starting") },
                        HearDone(ViewContract.dropCompleted) { heard.values.append("completed") },
                    ])
                    ColorPicker(.red).frame(width: 80).frame(height: 40).setValue(ViewContract.allowDrop, true)
                        .onEvent(ViewContract.drop) { heard.values.append("drop \($0)") }.id("target")
                }
                .horizontalAlignment(.start)
            }

            try s.perform(.dragAndDrop(onto: "target"), on: s.element("specimen"))
            s.settle { heard.values.last == "completed" }
            s.expect(heard.values, ["starting", "drop words", "completed"])
        }
    }

    /// A view that takes drops hears a drag come over it and go, and the words of one dropped on it.
    static func droppedOn(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).aDropOnItIsHeardWithItsWords", proves: [
            Covered(ViewContract.allowDrop, on: element), Covered(ViewContract.drop, on: element),
            Covered(ViewContract.dragOver, on: element), Covered(ViewContract.dragLeave, on: element),
        ]) { s in
            let heard = Received<String>()
            s.start {
                VStack {
                    ColorPicker(.red).frame(width: 80).frame(height: 40).setValue(ViewContract.canDrag, true)
                        .setValue(ViewContract.dragText, "words").id("source")
                    Specimens.view(element, [
                        Write(VisualElementContract.width, 80), Write(VisualElementContract.height, 40),
                        Write(ViewContract.allowDrop, true),
                        HearDone(ViewContract.dragOver) { heard.values.append("over") },
                        HearDone(ViewContract.dragLeave) { heard.values.append("left") },
                        Hear(ViewContract.drop) { heard.values.append("drop \($0)") },
                    ], id: "crossed")
                    Specimens.view(element, [
                        Write(VisualElementContract.width, 80), Write(VisualElementContract.height, 40),
                        Write(ViewContract.allowDrop, true), Hear(ViewContract.drop) { heard.values.append("drop \($0)") },
                    ], id: "target")
                }
                .horizontalAlignment(.start)
            }

            try s.perform(.dragAndDrop(onto: "target", across: "crossed"), on: s.element("source"))
            s.settle { heard.values.contains { $0.hasPrefix("drop") } }
            s.expect(heard.values, ["over", "left", "drop words"], "the one crossed heard it come and go")
        }
    }

    /// A view taking drops hears the system's files let go on it, with where they landed.
    static func filesDroppedOn(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).aFileDropOnItIsHeardWithItsPaths", proves: [
            Covered(ViewContract.allowDrop, on: element), Covered(ViewContract.dropPaths, on: element),
        ]) { s in
            let heard = Received<String>()
            s.start {
                VStack {
                    Specimens.view(element, [
                        Write(VisualElementContract.width, 80), Write(VisualElementContract.height, 40),
                        Write(ViewContract.allowDrop, true),
                        HearTwo(ViewContract.dropPaths) { paths, point in
                            heard.values.append("drop \(paths.joined(separator: " ")) at \(Int(point.x)),\(Int(point.y))")
                        },
                    ], id: "target")
                }
                .horizontalAlignment(.start)
            }

            try s.perform(.dropFiles(["a.txt", "b.txt"]), on: s.element("target"))
            s.settle { heard.values.count == 1 }
            s.expect(heard.values, ["drop a.txt b.txt at 40,20"], "the paths and where they landed")
        }
    }

    /// A view standing in its own named space hears the spaces' frames reported.
    static func named(_ element: String) -> ConformanceCase {
        ConformanceCase("\(element).reportsItsNamedSpaces", proves: [
            Covered(ViewContract.coordinateSpaceName, on: element),
            Covered(ViewContract.namedFramesChanged, on: element),
        ]) { s in
            let heard = Received<[NamedSpaceFrame]>()
            s.start {
                Specimens.page(element, [
                    Write(ViewContract.coordinateSpaceName, "space"),
                    Hear(ViewContract.namedFramesChanged) { heard.values.append($0) },
                ])
            }
            try s.settle { !heard.values.isEmpty }
            s.expect(heard.values.isEmpty, false, "its named spaces reported")
        }
    }

    /// Where a pointer is, as a case says it: whole points, or nowhere.
    nonisolated static func at(_ point: Point?) -> String {
        point.map { "\(Int($0.x)),\(Int($0.y))" } ?? "nowhere"
    }

    /// `element`'s specimen wearing `worn`, its frames heard by `frames`.
    static func reporting(
        _ element: String, _ frames: Received<[Double]>, _ worn: [any Worn], id: String = "specimen"
    ) -> any View {
        Specimens.view(element, worn + [Hear(ViewContract.frameChanged) { numbers in frames.values.append(numbers) }], id: id)
    }
}

private struct PriorityObservationLayout: Layout {
    typealias Cache = Void

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> Size {
        Size(width: 320, height: 180)
    }

    func placeSubviews(in bounds: Rect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        for child in subviews {
            child.place(at: Point(bounds.x + 40 * child.priority, bounds.y),
                        proposal: ProposedViewSize(width: 240, height: 160))
        }
    }
}

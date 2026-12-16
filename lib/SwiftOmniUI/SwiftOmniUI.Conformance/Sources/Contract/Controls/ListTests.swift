//
//  ListTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/27.
//  Update by 知阳 on 2026/12/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `ListContract` on a host: only the items in view are built; a list lays them down, a row across and a grid in
/// the columns its width holds; the user's choice - one or many - lands on the state, the program's is shown and heard
/// by nobody; an item opened is heard; the end is heard once as the user nears it; and the list scrolls to an item.
@_spi(Host) public enum ListTests: ConformanceFamily {
    public static let name = "List"

    public static var cases: [ConformanceCase] {
        [
            Aspects.standsAlone("List"),
            ConformanceCase("List.listStyle.holdsWhatTheTreeGivesAndChanges", proves: [
                Covered(ListContract.listStyle),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let style = State(wrappedValue: ListStyleKind.automatic)
                s.start {
                    Specimens.page("List", [Write(ListContract.listStyle, style.wrappedValue)], beside: [
                        Button("Change").onClicked { style.wrappedValue = .sidebar }.id("change"),
                    ])
                }
                let list = try s.element(ofType: .list)
                s.expect(try s.held(ListContract.listStyle, on: list), .automatic, "the ordinary native List")
                try s.perform(.activate, on: s.element("change"))
                try s.settle { try s.held(ListContract.listStyle, on: list) == .sidebar }
                s.expect(try s.element(ofType: .list) === list, true, "the same mounted List updates")
                s.expect(try s.held(ListContract.listStyle, on: list), .sidebar, "the native List wears its sidebar style")
            },
            ConformanceCase("onlyTheItemsInViewAreBuilt", proves: [
                Covered(ListContract.items), Covered(ListContract.realizedChanged),
            ]) { s in
                s.start { VStack { numbers().frame(width: 300).frame(height: 400) } }

                s.settle { (try? s.item("0", of: s.element(ofType: .list))) != nil }
                s.expect(try s.held(TextElementContract.text, on: s.item("0", of: s.element(ofType: .list))), "Item 0")
                s.expect((try? s.item("999", of: s.element(ofType: .list))) == nil, true, "an item far out of view is not built")
            },
            ConformanceCase("aListLaysItsItemsDown", proves: [Covered(ListContract.itemsLayout)]) { s in
                s.start { VStack { numbers().revised { $0.write(ListContract.itemsLayout, .list(spacing: 6)) }.frame(width: 300).frame(height: 400) } }
                s.settle { (try? s.item("1", of: s.element(ofType: .list))) != nil }
                let (first, second) = (try s.place(of: s.item("0", of: s.element(ofType: .list))), try s.place(of: s.item("1", of: s.element(ofType: .list))))

                s.expect(second.x, first.x, within: 0.5, "one under another")
                s.expect(second.y, first.y + first.height + 6, within: 0.5, "six apart")
                if let room = try s.listRoom(of: s.element(ofType: .list)) {
                    s.expect(room.viewport.width, 300, within: 0.5, "the native viewport stays as wide as the List")
                    for item in [first, second] {
                        s.expect(item.x, room.content.x, within: 0.5, "aligned to the native content room")
                        s.expect(item.width, room.content.width, within: 0.5, "each as wide as the content room")
                        s.expect(item.x >= room.viewport.x - 0.5 &&
                                 item.x + item.width <= room.viewport.x + room.viewport.width + 0.5,
                                 true, "the item stays within the cross-axis viewport")
                    }
                } else {
                    s.expect(first.width, 300, within: 0.5, "each as wide as the list")
                }
            },
            ConformanceCase("aRowLaysItsItemsAcross", proves: [Covered(ListContract.itemsLayout)]) { s in
                s.start { VStack { numbers().revised { $0.write(ListContract.itemsLayout, .row(spacing: 8)) }.frame(width: 300).frame(height: 60) } }
                s.settle { (try? s.item("1", of: s.element(ofType: .list))) != nil }
                let (first, second) = (try s.place(of: s.item("0", of: s.element(ofType: .list))), try s.place(of: s.item("1", of: s.element(ofType: .list))))

                s.expect(second.y, first.y, within: 0.5, "one beside another")
                s.expect(second.x, first.x + first.width + 8, within: 0.5, "eight apart")
                if let room = try s.listRoom(of: s.element(ofType: .list)) {
                    s.expect(room.viewport.height, 60, within: 0.5, "the native viewport stays as tall as the List")
                    for item in [first, second] {
                        s.expect(item.y, room.content.y, within: 0.5, "aligned to the native content room")
                        s.expect(item.height, room.content.height, within: 0.5, "each as tall as the content room")
                        s.expect(item.y >= room.viewport.y - 0.5 &&
                                 item.y + item.height <= room.viewport.y + room.viewport.height + 0.5,
                                 true, "the item stays within the cross-axis viewport")
                    }
                } else {
                    s.expect(first.height, 60, within: 0.5, "each as tall as the row")
                }
            },
            ConformanceCase("aGridLaysItsItemsInTheColumnsItsWidthHolds", proves: [
                Covered(ListContract.itemsLayout),
            ]) { s in
                let extent = State(wrappedValue: 300.0)
                s.start {
                    VStack {
                        numbers().revised { $0.write(ListContract.itemsLayout, .grid(minimumItemWidth: 90, spacing: 10)) }.frame(width: extent.wrappedValue).frame(height: 400)
                    }
                }
                s.settle { (try? s.item("3", of: s.element(ofType: .list))) != nil }
                let list = try s.element(ofType: .list)
                if try s.listRoom(of: list) != nil {
                    // Use integral lane spans on both sides of the threshold;
                    // this tests column layout rather than toolkit rounding of fractional lanes.
                    for (viewport, expectedLanes) in [(300.0, 2), (321.0, 3)] {
                        extent.wrappedValue = viewport
                        try s.settle {
                            guard let room = try s.listRoom(of: list) else { return false }
                            // Wait for the resized viewport and for the last lane to be arranged on the first row.
                            guard abs(room.viewport.width - viewport) < 0.5,
                                  let first = try? s.place(of: s.item("0", of: list)),
                                  let last = try? s.place(of: s.item("\(expectedLanes - 1)", of: list))
                            else { return false }
                            return abs(last.y - first.y) < 0.5
                        }
                        let room = try s.listRoom(of: list)
                        guard let room else { throw DriverCannot("read the same mounted List's content room") }
                        s.expect(try s.element(ofType: .list) === list, true, "the same native List resizes")
                        s.expect(room.viewport.width, viewport, within: 0.5)
                        let lanes = Int((room.content.width + 10) / 100)
                        s.expect(lanes, expectedLanes, "the actual content width crosses the minimum-column threshold")
                        let cellWidth = (room.content.width - Double(expectedLanes - 1) * 10) / Double(expectedLanes)
                        let places = try (0...expectedLanes).map { try s.place(of: s.item("\($0)", of: list)) }
                        for lane in 0..<expectedLanes {
                            s.expect(places[lane].y, places[0].y, within: 0.5)
                            s.expect(places[lane].x, room.content.x + Double(lane) * (cellWidth + 10), within: 0.5)
                            s.expect(places[lane].width, cellWidth, within: 0.5)
                        }
                        s.expect(places[expectedLanes].x, room.content.x, within: 0.5)
                        s.expect(places[expectedLanes].y, places[0].y + places[0].height + 10, within: 0.5,
                                 "the next item starts the next row")
                    }
                    return
                }
                let places = try (0...3).map { try s.place(of: s.item("\($0)", of: s.element(ofType: .list))) }
                let width = (300.0 - 2 * 10) / 3

                s.expect(places[1].y, places[0].y, within: 0.5, "three columns")
                s.expect(places[2].y, places[0].y, within: 0.5, "three columns")
                s.expect(places[1].x, places[0].x + width + 10, within: 0.5, "sharing the width, ten apart")
                s.expect(places[3].x, places[0].x, within: 0.5, "the fourth under the first")
                s.expect(places[0].width, width, within: 0.5)
            },
            ConformanceCase("aChoiceTheUserMakesLandsOnTheState", proves: [
                Covered(ListContract.selectionMode), Covered(ListContract.selectedItems),
                Covered(ListContract.selectionChanged),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let chosen = State<Int?>(wrappedValue: nil)
                let heard = Received<[String]>()
                s.start(reducesMotion: true) {
                    VStack {
                        Button("Five").onClicked { chosen.wrappedValue = 5 }.id("five")
                        numbers().selection(chosen.projectedValue)
                            .onEvent(ListContract.selectionChanged) { heard.values.append($0) }
                            .frame(width: 300).frame(height: 400)
                    }
                }
                let list = try s.element(ofType: .list)
                s.settle { (try? s.item("3", of: s.element(ofType: .list))) != nil }
                s.expect(try s.held(ListContract.selectionMode, on: list), .single)

                try s.perform(.choose(3), on: list)
                s.settle { chosen.wrappedValue == 3 }
                s.expect(chosen.wrappedValue, 3, "the user's choice")
                s.expect(try s.held(ListContract.selectedItems, on: list), ["3"])

                try s.perform(.activate, on: s.element("five"))
                try s.settle { try s.held(ListContract.selectedItems, on: list) == ["5"] }
                s.expect(try s.held(ListContract.selectedItems, on: list), ["5"], "the program's choice shown")
                s.expect(heard.values, [["3"]], "and heard by nobody")
            },
            ConformanceCase("manyChoicesLandOnTheState", proves: [
                Covered(ListContract.selectionMode), Covered(ListContract.selectedItems),
                Covered(ListContract.selectionChanged),
            ]) { s in
                let chosen = State<Set<Int>>(wrappedValue: [])
                s.start { VStack { numbers().selection(chosen.projectedValue).frame(width: 300).frame(height: 400) } }
                let list = try s.element(ofType: .list)
                s.settle { (try? s.item("3", of: s.element(ofType: .list))) != nil }
                s.expect(try s.held(ListContract.selectionMode, on: list), .multiple)

                try s.perform(.choose(1), on: list)
                s.settle { chosen.wrappedValue == [1] }
                try s.perform(.choose(3), on: list)
                s.settle { chosen.wrappedValue == [1, 3] }
                s.expect(chosen.wrappedValue, [1, 3])
                s.expect(try s.held(ListContract.selectedItems, on: list), ["1", "3"], "in the order they show")
            },
            ConformanceCase("anItemOpenedIsHeard", proves: [Covered(ListContract.itemActivated)]) { s in
                let opened = Received<Int>()
                s.start {
                    VStack {
                        numbers().hearing(ListContract.itemActivated) { if let id = Int($0) { opened.values.append(id) } }.frame(width: 300).frame(height: 400)
                    }
                }
                s.settle { (try? s.item("2", of: s.element(ofType: .list))) != nil }

                try s.perform(.activate, on: s.item("2", of: s.element(ofType: .list)))
                s.settle { !opened.values.isEmpty }
                s.expect(opened.values, [2])
            },
            ConformanceCase("theEndIsHeardOnceAsTheUserNearsIt", proves: [
                Covered(ListContract.endReached), Covered(ListContract.endReachedWithin),
            ]) { s in
                let count = State(wrappedValue: 30)
                s.start {
                    VStack {
                        List(0..<count.wrappedValue) { Text("Item \($0)").contentPadding(12) }
                            .revised { $0.write(ListContract.endReachedWithin, 5) }.hearing(ListContract.endReached) { count.wrappedValue += 30 }
                            .frame(width: 300).frame(height: 300)
                    }
                }
                let list = try s.element(ofType: .list)
                s.settle { (try? s.item("0", of: s.element(ofType: .list))) != nil }
                s.expect(count.wrappedValue, 30, "nothing asked for at the start")

                try s.perform(.scroll(to: Point(0, 100_000)), on: list)
                s.settle { count.wrappedValue == 60 }
                s.turn()
                s.expect(count.wrappedValue, 60, "thirty more, asked for once")
            },
            ConformanceCase("theEndIsHeardAgainWhenTheListLosesItemsWithItsEndInView", proves: [
                Covered(ListContract.endReached),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let count = State(wrappedValue: 30)
                let heard = Received<Int>()
                s.start {
                    VStack {
                        Button("Start over").onClicked { count.wrappedValue = 30 }.id("again")
                        List(0..<count.wrappedValue) { Text("Item \($0)").contentPadding(12) }
                            .revised { $0.write(ListContract.endReachedWithin, 5) }.hearing(ListContract.endReached) {
                                heard.values.append(count.wrappedValue)
                                count.wrappedValue += 30
                            }
                            .frame(width: 300).frame(height: 300)
                    }
                }
                s.settle { (try? s.item("0", of: s.element(ofType: .list))) != nil }
                for more in [60, 90, 120, 150] {
                    try s.perform(.scroll(to: Point(0, 100_000)), on: try s.element(ofType: .list))
                    s.settle { count.wrappedValue == more }
                }

                // Thirty again, the view far past their end brought back to it; what the thirty more bring into view
                // is the toolkit's, which may keep the view where it stood.
                try s.perform(.activate, on: s.element("again"))
                s.settle { heard.values.count >= 5 }
                s.expect(Array(heard.values.prefix(5)), [30, 60, 90, 120, 30], "the end in view once more, heard once more")
            },
            ConformanceCase("theListScrollsToAnItem", proves: [
                Covered(ListContract.scrollTo),
            ], needs: [Covered(ButtonContract.clicked)]) { s in
                let aim = Aim(ListContract.self)
                s.start(reducesMotion: true) {
                    VStack {
                        Button("To 80").onClicked { try await aim.scrollTo(80, anchor: .start) }.id("go")
                        numbers().aim(aim).frame(width: 300).frame(height: 300)
                    }
                }
                s.settle { (try? s.item("0", of: s.element(ofType: .list))) != nil }

                let list = try s.place(of: s.element(ofType: .list))
                try s.perform(.activate, on: s.element("go"))
                // A toolkit may build the item a moment before it has brought it there.
                s.settle { (try? s.place(of: s.item("80", of: s.element(ofType: .list)))).map { abs($0.y - list.y) < 1 } ?? false }
                let item = try s.place(of: s.item("80", of: s.element(ofType: .list)))
                s.expect(item.y, list.y, within: 1, "at the list's start")
            },
        ]
    }

    /// A thousand numbered items, each words with room around them.
    static func numbers() -> List<Range<Int>, Int> {
        List(0..<1_000) { Text("Item \($0)").contentPadding(12) }
    }
}

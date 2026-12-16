//
//  WinUIGridViewTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/1.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

final class WinUIGridViewTests: XCTestCase {
    func testGridRowPaddingKeepsBothNativeCellsAndTheFollowingRow() throws {
        try onUIThread {
            let amount = State(wrappedValue: 6.0)
            let host = WinUIRenderer.running {
                Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        ColorPicker(.red).frame(width: 20, height: 10)
                        ColorPicker(.green).frame(width: 20, height: 10)
                    }.padding(amount.wrappedValue)
                    GridRow {
                        ColorPicker(.blue).frame(width: 20, height: 10)
                        ColorPicker(.white).frame(width: 20, height: 10)
                    }
                }
            }
            host.layOut()
            let boxes = host.views(WinUIColorBoxView.self)
            XCTAssertEqual(boxes.count, 4)
            let grid = try XCTUnwrap(host.views(WinUIGridView.self).first)
            @MainActor func rooms() -> [Rect] {
                boxes.map { box in
                    Rect(box.origin.x - grid.origin.x, box.origin.y - grid.origin.y,
                         box.laidOutFrame.width, box.laidOutFrame.height)
                }
            }
            for (padding, expected) in [
                (6.0, [Rect(6, 6, 20, 10), Rect(38, 6, 20, 10), Rect(0, 22, 20, 10), Rect(32, 22, 20, 10)]),
                (10.0, [Rect(10, 10, 20, 10), Rect(50, 10, 20, 10), Rect(0, 30, 20, 10), Rect(40, 30, 20, 10)]),
                (0.0, [Rect(0, 0, 20, 10), Rect(20, 0, 20, 10), Rect(0, 10, 20, 10), Rect(20, 10, 20, 10)]),
            ] {
                amount.wrappedValue = padding
                host.settle { rooms() == expected }
                XCTAssertEqual(rooms(), expected, "padding: \(padding)")
                let after = host.views(WinUIColorBoxView.self)
                XCTAssertEqual(after.count, 4)
                XCTAssertTrue(zip(after, boxes).allSatisfy { $0.0 === $0.1 })
                XCTAssertTrue(host.views(WinUIGridView.self).first === grid)
            }
        }
    }
    func testEqualColumnsAlignButtonRowsWithWeekdayHeaders() throws {
        try onUIThread {
            let dayColumns = [[6], Array(0..<7), [0]]
            let host = WinUIRenderer.running {
                VStack(alignment: .leading, spacing: 2) {
                    Grid {
                        ForEach(0..<7) { column in
                            Text("W\(column)").frame(maxWidth: .infinity).gridColumn(column)
                        }
                    }
                    .columns(.fill, .fill, .fill, .fill, .fill, .fill, .fill)
                    ForEach(dayColumns.indices, id: \.self) { row in
                        Grid {
                            ForEach(0..<7) { column in
                                Group {
                                    if dayColumns[row].contains(column) {
                                        Button {} label: { Text("\(column)").frame(width: 21, height: 21) }
                                    } else {
                                        Color.clear.frame(height: 21).frame(maxWidth: .infinity)
                                    }
                                }
                                .frame(height: 21)
                                .gridColumn(column)
                            }
                        }
                        .columns(.fill, .fill, .fill, .fill, .fill, .fill, .fill)
                    }
                }
                .buttonStyle(.plain)
                .frame(width: 210)
            }
            host.layOut()
            let labels = host.views(WinUILabelView.self)
            XCTAssertEqual(labels.count, 16)
            guard labels.count == 16 else { return }
            let centers = labels.map { $0.origin.x + $0.laidOutFrame.width / 2 }
            for column in 0..<7 {
                XCTAssertEqual(centers[column] - centers[0], Double(column) * 30, accuracy: 1)
            }
            for (day, column) in dayColumns.flatMap({ $0 }).enumerated() {
                XCTAssertEqual(centers[day + 7], centers[column], accuracy: 1)
            }
        }
    }

    func testFillingButtonRowsKeepEveryNativeLabelWhenTheSidebarMonthChanges() throws {
        try onUIThread {
            // November and December 2026, with Monday as the first column.
            let november: [[Int?]] = [
                [nil, nil, nil, nil, nil, nil, 1],
                [2, 3, 4, 5, 6, 7, 8],
                [9, 10, 11, 12, 13, 14, 15],
                [16, 17, 18, 19, 20, 21, 22],
                [23, 24, 25, 26, 27, 28, 29],
                [30, nil, nil, nil, nil, nil, nil],
            ]
            let december: [[Int?]] = [
                [nil, 1, 2, 3, 4, 5, 6],
                [7, 8, 9, 10, 11, 12, 13],
                [14, 15, 16, 17, 18, 19, 20],
                [21, 22, 23, 24, 25, 26, 27],
                [28, 29, 30, 31, nil, nil, nil],
                [nil, nil, nil, nil, nil, nil, nil],
            ]
            let month = State(wrappedValue: november)
            let host = WinUIRenderer.running(reducesMotion: true) { () -> any Page in
                let rows = month.wrappedValue
                return VStack(alignment: .leading, spacing: 2) {
                    ForEach(rows.indices, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { column in
                                if let day = rows[row][column] {
                                    Button {} label: {
                                        Text(String(day))
                                            .font(.caption)
                                            .frame(width: 21, height: 21)
                                            .background(Color.clear, in: Circle())
                                            .opacity(column >= 5 ? 0.7 : 1)
                                            .frame(maxWidth: .infinity)
                                    }
                                } else {
                                    Color.clear.frame(height: 21).frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
                .frame(width: 210)
            }
            var novemberLabels: [WinUILabelView] = []
            for (pass, rows) in [november, december, november].enumerated() {
                month.wrappedValue = rows
                let slots = rows.flatMap { row in
                    row.enumerated().compactMap { column, day -> (column: Int, text: String)? in
                        day.map { (column, String($0)) }
                    }
                }
                let expected = slots.map(\.text)
                host.settle {
                    host.layOut()
                    let labels = host.views(WinUILabelView.self)
                    return labels.map { WinUIView.words(of: $0.handle) } == expected && labels.allSatisfy {
                        let frame = $0.laidOutFrame
                        return $0.isAttached && frame.width > 0 && frame.height > 0
                    }
                }
                let labels = host.views(WinUILabelView.self)
                let faces = host.views(WinUIZStackView.self).filter { $0.nativeContentOwner is WinUIButtonView }
                XCTAssertEqual(labels.map { WinUIView.words(of: $0.handle) }, expected)
                XCTAssertEqual(faces.count, expected.count)
                guard labels.count == expected.count, faces.count == expected.count else { return }
                let monday = try XCTUnwrap(slots.firstIndex(where: { $0.column == 0 }))
                let firstCenter = labels[monday].origin.x + labels[monday].laidOutFrame.width / 2
                for ((label, face), slot) in zip(zip(labels, faces), slots) {
                    let frame = label.laidOutFrame
                    XCTAssertTrue(label.isAttached && frame.width > 0 && frame.height > 0, slot.text)
                    XCTAssertNotNil(label.layoutOffset(relativeTo: face), slot.text)
                    XCTAssertEqual(label.origin.x + frame.width / 2,
                                   firstCenter + Double(slot.column) * 30, accuracy: 1, slot.text)
                    XCTAssertEqual(face.drawnOpacity, slot.column >= 5 ? 0.7 : 1, accuracy: 0.01, slot.text)
                }
                if pass == 0 {
                    novemberLabels = labels
                } else if pass == 1 {
                    for (oldDay, newDay) in [(1, 6), (7, 12), (8, 13)] {
                        XCTAssertTrue(novemberLabels[oldDay - 1] === labels[newDay - 1], "\(oldDay) → \(newDay)")
                    }
                    // December 5 replaces a placeholder, not any of November's retained days (1...26).
                    XCTAssertFalse(novemberLabels.prefix(26).contains { $0 === labels[4] })
                }
            }
        }
    }

    @MainActor private static func checkDenseRowFramePlacement() {
        // Placement plans omit hidden children but retain source order. Check
        // lookup-free arrangement across holes and reordered retained views.
        for layout in [WinUIStackView(axis: .vertical), WinUIStackView(axis: .horizontal), WinUIGridView()] as [WinUILayoutView] {
            let rows = (0..<5).map { _ in WinUIPathView() }
            for order in [[0, 1, 2, 3, 4], [4, 2, 0, 3, 1], [1, 3, 4, 0, 2]] {
                let items = order.map { index -> WinUILayoutItem in
                    var item = WinUILayoutItem(view: rows[index], isShown: index % 2 == 0)
                    item.values.width = Double(20 + index)
                    item.values.height = Double(12 + index)
                    item.values.margin = EdgeInsets(Double(index))
                    return item
                }
                layout.setItems(items)
                layout.prepareMeasure(width: 320, height: 160)
                let expected = WinUILayoutView.querySize {
                    layout.nativeProposals(width: 320, size: LayoutSize(width: 320, height: 160))
                }
                layout.arrange(width: 320, height: 160)
                XCTAssertEqual(expected.count, 3)
                for proposal in expected {
                    XCTAssertEqual(proposal.view?.placedFrame, proposal.place,
                                   "visible items after hidden/reordered children must keep their own slot")
                }
            }
        }
        // Exercise both rolling edges and the general reorder path. Incoming
        // children already owned by another native panel must move, while the
        // overlapping window stays attached and outgoing children leave.
        for next in [[0, 1, 2, 3], [1, 2, 3], [3, 0, 1], [0, 3, 2], [2, 0, 1], [], [3, 4]] {
            let destination = WinUIGridView(), donor = WinUIGridView()
            let root = WinUIGridView()
            let rows = (0..<5).map { _ in WinUILabelView() }
            destination.setChildren(Array(rows[0..<3]))
            donor.setChildren(Array(rows[3..<5]))
            root.setItems([WinUILayoutItem(view: destination), WinUILayoutItem(view: donor)])
            WinUITestHost.window.show(root)
            WinUITestHost.pump(0.02)
            XCTAssertNotNil(rows[0].layoutOffset(relativeTo: destination))
            XCTAssertNotNil(rows[3].layoutOffset(relativeTo: donor))
            destination.setChildren(next.map { rows[$0] })
            destination.setChildren(next.map { rows[$0] })
            WinUITestHost.pump(0.02)
            for index in rows.indices {
                XCTAssertEqual(rows[index].layoutOffset(relativeTo: destination) != nil,
                               next.contains(index), "native ownership after \(next)")
                XCTAssertEqual(rows[index].layoutOffset(relativeTo: donor) != nil,
                               index >= 3 && !next.contains(index), "foreign ownership after \(next)")
            }
            destination.setChildren([])
            donor.setChildren([])
            WinUITestHost.window.show(nil)
        }
        let grid = WinUIGridView()
        // Native attachment, including the single-child frame fast path,
        // invalidates only children whose actual parent has changed.
        let first = WinUILabelView(), second = WinUILabelView()
        let firstRevision = first.hierarchyRevision
        let secondRevision = second.hierarchyRevision
        grid.setChildren([first])
        grid.setChildren([first])
        XCTAssertEqual(first.hierarchyRevision, firstRevision + 1)
        grid.setChildren([second])
        XCTAssertEqual(first.hierarchyRevision, firstRevision + 2)
        XCTAssertEqual(second.hierarchyRevision, secondRevision + 1)
        grid.setChildren([])
        XCTAssertEqual(second.hierarchyRevision, secondRevision + 2)
        grid.setChildren([first, second])
        grid.setChildren([second, first])
        XCTAssertEqual(first.hierarchyRevision, firstRevision + 3)
        XCTAssertEqual(second.hierarchyRevision, secondRevision + 3)
        grid.setChildren([])
        let text = WinUILabelView()
        text.setText("文件夹内的多行文件名 A filename that wraps at the offered width.swift")
        text.setTextFont(size: 12, attributes: nil, family: nil)
        grid.padding = EdgeInsets(3)
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            grid.direction = direction
            for scenario in 0..<8 {
                var values = LayoutValues()
                values.isFrameContent = true
                values.margin = EdgeInsets(2)
                values.horizontal = Int32(scenario % 4)
                values.vertical = Int32((scenario + 1) % 4)
                if scenario == 1 { values.width = 180; values.height = 100 }
                if scenario == 2 { values.minimumWidth = 90; values.maximumHeight = 20 }
                if scenario == 3 { values.maximumWidth = 40; values.minimumHeight = 36 }
                if scenario == 4 { values.flex = 0 }
                if scenario == 5 { values.expandingAxes = .horizontal }
                if scenario == 6 { values.expandingAxes = .vertical }
                let item = WinUILayoutItem(view: text, values: values, isShown: scenario != 7)
                grid.setItems([item])
                for size in [LayoutSize(width: 80, height: 48), LayoutSize(width: 123.5, height: 76.25)] {
                    let bounds = Rect(0, 0, size.width, size.height)
                    let expected = WinUILayoutView.querySize {
                        GridArithmetic.places(of: [item], rows: [], columns: [], rowSpacing: 0,
                                              columnSpacing: 0, padding: grid.padding, in: bounds, direction: direction)
                    }.compactMap { $0 }
                    let actual = WinUILayoutView.querySize {
                        grid.nativeProposals(width: size.width, size: size).map(\.place)
                    }
                    XCTAssertEqual(actual, expected, "dense frame placement scenario \(scenario), \(direction)")
                }
            }
        }
    }

    /// Words with a margin in a cell are measured at the cell's width less the margin, once: on one line, as tall
    /// as without it, and the pass settles.
    func testWordsWithAMarginStandOnOneLineInTheirCell() {
        onUIThread {
            Self.checkDenseRowFramePlacement()
            let host = WinUIRenderer.running {
                VStack {
                    Grid { Text("Waiting for the first render of this scene") }
                    Grid { Text("Waiting for the first render of this scene").padding(8, 4) }
                }
                .horizontalAlignment(.start)
            }
            let labels = host.views(WinUILabelView.self)
            XCTAssertEqual(labels.count, 2)
            XCTAssertEqual(labels[1].frame.height, labels[0].frame.height, "on one line")
            XCTAssertEqual(labels[1].frame.y, 4)
        }
    }
}

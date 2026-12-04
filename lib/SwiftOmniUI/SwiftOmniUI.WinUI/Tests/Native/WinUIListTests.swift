// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

/// WinUI's own List under the host: a list measured in the room it stands in.
final class WinUIListTests: XCTestCase {
    /// A list whose window is widened and narrowed stands at each new width: a layout WinUI cannot settle ends the
    /// process. Every width fits a screen of 1024 x 768, where a larger window is cut to the screen.
    func testAListWhoseWindowChangesItsWidthSettles() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                Grid {
                    List(0..<1_000) { number in
                        HStack {
                            Text("\(number)").frame(width: 90)
                            Text("\(number * number)")
                        }
                        .contentPadding(14, 10)
                    }
                    .header(Text("N and N²").contentPadding(14, 8))
                    .gridRow(0)

                    Text("Tap a row.").gridRow(1)
                }
                .rows(.fill, .auto)
            }
            let list = try XCTUnwrap(host.views(WinUIItemsView.self).first)
            let window = try XCTUnwrap(host.window)

            for (width, height) in [(750.0, 600.0), (1000.0, 700.0), (650.0, 500.0), (900.0, 650.0)] {
                window.request(WindowFrame(width: width, height: height))
                host.settle(until: { abs(list.laidOutFrame.width - width) < 0.5 })
                XCTAssertEqual(list.laidOutFrame.width, width, accuracy: 0.5, "the list stands as wide as its window")
            }
        }
    }

    /// Narrator reads a row by its container's name alone: each row is named by what its item says, and named again
    /// as that changes.
    func testARowIsNamedByWhatItsItemSays() throws {
        try onUIThread {
            let doubled = State(wrappedValue: false)
            let host = WinUIRenderer.running {
                List(0..<50) { number in
                    HStack {
                        Text("\(number)")
                        Text("\(doubled.wrappedValue ? number * 2 : number * number)")
                    }
                }
                .frame(height: 300)
            }
            let list = try XCTUnwrap(host.views(WinUIItemsView.self).first)
            host.settle { Self.rowName(list, 3) == "3, 9" }
            XCTAssertEqual(Self.rowName(list, 3), "3, 9")

            doubled.wrappedValue = true
            host.settle { Self.rowName(list, 3) == "3, 6" }
            XCTAssertEqual(Self.rowName(list, 3), "3, 6", "named again")
        }
    }

    /// Scrolling a dynamically populated List wrapped in layout/safe-area modifiers must realize newly visible items
    /// instead of stalling on the initial viewport's cells.
    func testScrollingDynamicallyPopulatedListRealizesNewRows() throws {
        try onUIThread {
            let items = State(wrappedValue: [Int]())
            let host = WinUIRenderer.running {
                VStack {
                    List(items.wrappedValue, id: \.self) { fileIndex in
                        Section {
                            ForEach(0..<4, id: \.self) { matchIndex in
                                Text("file-\(fileIndex)-match-\(matchIndex)")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.leading, 16)
                        } header: {
                            Text("File \(fileIndex)")
                                .bold()
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .safeAreaPadding(.bottom, 24)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        HStack { Text("Search") }.frame(height: 36).padding(.horizontal, 16)
                    }
                }
                .frame(width: 280, height: 400)
            }
            let list = try XCTUnwrap(host.views(WinUIItemsView.self).first)
            host.settle { list.laidOutFrame.height > 0 }

            items.wrappedValue = Array(0..<60)
            host.settle { list.cells.holding(of: "0")?.shown != nil }
            XCTAssertNotNil(list.cells.holding(of: "0")?.shown, "initial first section should be realized")

            list.scrollForTesting(to: Point(x: 0, y: 2400))
            host.settle {
                let held = (0..<60).filter { list.cells.holding(of: "\($0)")?.shown != nil }
                return list.standingForTesting.offset.y > 1000 && held.contains(where: { $0 >= 15 })
            }

            let offset = list.standingForTesting.offset.y
            let heldCells = (0..<60).compactMap { idx -> (Int, WinUIItemCell)? in
                guard let cell = list.cells.holding(of: "\(idx)") as? WinUIItemCell else { return nil }
                return (idx, cell)
            }
            XCTAssertGreaterThan(offset, 1000, "list should have scrolled down")
            XCTAssertTrue(heldCells.contains(where: { $0.0 >= 15 }),
                          "scrolled list must realize later sections, got: \(heldCells.map(\.0))")
            for (idx, cell) in heldCells {
                XCTAssertNotNil(cell.shown, "held cell \(idx) should have a realized subtree")
                XCTAssertFalse(cell.items.isEmpty, "held cell \(idx) should have layout items")
            }
        }
    }

    /// A List inside a VStack with explicit frame modifiers must propagate ItemsRepeater measure invalidations on scroll.
    func testWrappedListRealizesNewRowsWhenScrolled() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    List(0..<30) { Text("Item \($0)").contentPadding(12) }
                        .frame(width: 300).frame(height: 300)
                }
            }
            let list = try XCTUnwrap(host.views(WinUIItemsView.self).first)
            host.settle { list.cells.holding(of: "0")?.shown != nil }

            list.scrollForTesting(to: Point(x: 0, y: 1200))
            host.settle {
                let held = (0..<30).filter { list.cells.holding(of: "\($0)")?.shown != nil }
                return held.contains(where: { $0 >= 20 })
            }
            let held = (0..<30).filter { list.cells.holding(of: "\($0)")?.shown != nil }
            XCTAssertTrue(held.contains(where: { $0 >= 20 }), "scrolled list should realize bottom items, got \(held)")
        }
    }

    /// What Narrator calls the row holding the item of `identity`; nil where no cell holds it.
    @MainActor
    private static func rowName(_ list: WinUIItemsView, _ identity: Int) -> String? {
        guard let cell = list.cells.holding(of: "\(identity)") as? WinUIItemCell else { return nil }
        var bytes = [CChar](repeating: 0, count: 256)
        let length = swiftomniui_winui_items_row_name(list.list.handle, cell.number, &bytes, Int32(bytes.count))
        return String(decoding: bytes.prefix(Int(max(length, 0))).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

//
//  WinUILazyInvalidationTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import XCTest

@MainActor private final class LazyRowPreparationProbe: WinUISingleChildView {
    var nativeProposals: [ProposedViewSize] = []

    override func prepareMeasure(width: Double, height: Double? = nil) {
        nativeProposals.append(ProposedViewSize(width: width, height: height))
        super.prepareMeasure(width: width, height: height)
    }
}

@MainActor private final class RowBuilds {
    var calls: [Int: Int] = [:]
}

private struct HoverWorkRow: View {
    let index: Int
    let builds: RowBuilds
    @State private var hovered = false

    var body: some View {
        builds.calls[index, default: 0] += 1
        return HStack(spacing: 0) {
            ForEach(0..<8) { part in
                VStack(spacing: 0) {
                    Text("\(index):\(part)")
                    Text("detail")
                }
            }
        }
        .frame(height: 32)
        .background(hovered ? Color.black : Color.clear)
        .onHover { hovered = $0 }
        .id("hover-\(index)")
    }
}

final class WinUILazyInvalidationTests: XCTestCase {
    func testNewWrappedRowPreparesOnlyItsFinalNativeAllocation() throws {
        try onUIThread {
            for grid in [false, true] {
                let host = WinUIRenderer.running(reducesMotion: true) {
                    ScrollView {
                        if grid {
                            LazyVGrid(columns: [GridItem(.fixed(120))], spacing: 0) { Text("row") }
                        } else { LazyVStack(spacing: 0) { Text("row") } }
                    }.frame(width: 120, height: 240)
                }
                for _ in 0..<16 { host.step() }
                let original = try XCTUnwrap(host.views(WinUILazyView.self).first)
                let identity = try XCTUnwrap(original.mounted.keys.first)
                let element = try XCTUnwrap(original.sourceElement)
                let cells = LazyCells(element, in: host.runtime)
                cells.takeItems()
                let lazy: WinUILazyView
                if grid {
                    let layout = WinUILazyGridView(axis: .vertical, cells: cells)
                    layout.tracks = [GridItem(.fixed(120))]
                    lazy = layout
                } else { lazy = WinUILazyStackView(axis: .vertical, cells: cells) }
                let words = WinUILabelView()
                words.setText("A file name with enough words to wrap across several lines")
                words.setLines(breaking: .wordWrap, maximum: nil)
                let row = LazyRowPreparationProbe()
                row.setItems([WinUILayoutItem(view: words)])
                lazy.setItems([(identity, WinUILayoutItem(view: row))])

                // This is the native Measure path used by a newly mounted
                // window, before its final row heights have been selected.
                lazy.prepareLayoutContent(in: Rect(0, 0, 120, 240), measuringNative: true)
                XCTAssertTrue(row.nativeProposals.isEmpty,
                              "learning row height must not prepare a provisional native subtree")
                lazy.prepareMeasure(width: 120, height: 240)
                lazy.arrange(width: 120, height: 240)
                XCTAssertFalse(row.nativeProposals.isEmpty)
                XCTAssertTrue(row.nativeProposals.allSatisfy { $0.height != nil && $0.height!.isFinite })
                XCTAssertGreaterThan(words.desiredSize.height, 20)
                XCTAssertEqual(row.laidOutFrame.height, lazy.measured[identity]?.size.height ?? 0, accuracy: 1)
                XCTAssertGreaterThan(words.laidOutFrame.height, 20)
                _ = lazy.measure(width: 120, height: 240)
                let revision = lazy.measurements.revision
                let measurements = cells.measurements
                _ = lazy.measure(width: 120, height: 240)
                XCTAssertEqual(lazy.measurements.revision, revision,
                               "an unchanged native callback must retain the lazy window's arithmetic")
                XCTAssertEqual(cells.measurements, measurements)
            }
        }
    }

    func testArrangeMeasuresRowsBeforeConsumingPendingAnimation() throws {
        try onUIThread {
            for grid in [false, true] {
                let host = WinUIRenderer.running(clock: TestClock()) {
                    ScrollView {
                        let rows = ForEach(0..<4) { index in
                            Text("Row \(index)").frame(height: 32)
                        }
                        if grid {
                            LazyVGrid(columns: [GridItem(.fixed(120))], spacing: 0) { rows }
                        } else {
                            LazyVStack(spacing: 0) { rows }
                        }
                    }.frame(width: 240, height: 200)
                }
                for _ in 0..<16 { host.step(); host.frame() }
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                let identity = try XCTUnwrap(lazy.mounted.keys.first)
                let invalidatedRow = try XCTUnwrap(lazy.mounted[identity]?.view)
                invalidatedRow.invalidateMeasure()
                XCTAssertTrue(lazy.needsRowMeasurements,
                              "a row revision must schedule measurement without polling mounted rows")
                lazy.cells.animatesChanges = true
                lazy.cells.inserting.insert(identity)
                lazy.places.patchArrived()

                lazy.arrange(width: 240, height: 200)
                let row = try XCTUnwrap(lazy.mounted[identity]?.view)
                let measured = try XCTUnwrap(lazy.measured[identity])
                XCTAssertEqual(lazy.measuredRevisions[identity], row.measurementRevision)
                XCTAssertEqual(measured.size.height, 32, accuracy: 1)
                XCTAssertGreaterThan(row.laidOutFrame.width, 0)
                XCTAssertEqual(row.laidOutFrame.height, 32, accuracy: 1)
                XCTAssertFalse(lazy.cells.animatesChanges)
                XCTAssertFalse(lazy.cells.inserting.contains(identity))
            }
        }
    }

    func testHoverDoesNotResolveUnchangedLayoutSubtreesAsSourceGrows() throws {
        try onUIThread {
            let count = State(wrappedValue: 100)
            let builds = RowBuilds()
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<count.wrappedValue) { HoverWorkRow(index: $0, builds: builds) }
                    }
                }.frame(width: 480, height: 240)
            }
            for expandedCount in [100, 10_000, 100] {
                count.wrappedValue = expandedCount
                for _ in 0..<20 { host.step(); host.frame() }
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                XCTAssertLessThan(lazy.mounted.count, 80)
                XCTAssertLessThan(builds.calls.count, 80, "offscreen bodies stay unevaluated")
                let row = try XCTUnwrap(lazy.mounted[lazy.cells.orderedIdentities[0]]?.view)
                let rowLayout = try XCTUnwrap(row as? WinUILayoutView)
                XCTAssertNil(rowLayout.boxView, "transparent hover backgrounds need no decoration")
                let elements = host.views(WinUIView.self).compactMap { $0.sourceElement?.winUI }
                // Resolve once before measuring reuse, including window-owned ancestors.
                for element in elements { _ = element.resolvedLayoutValues }
                let inputs = elements.map(\.layoutInputResolutions)
                let collections = elements.map(\.layoutItemCollections)
                let otherBodies = builds.calls.filter { $0.key != 0 }
                let measurements = lazy.cells.measurements
                let lazyRevision = lazy.measurementRevision

                row.heard(.pointer(.pointerEntered, .zero))
                for _ in 0..<4 { host.step(); host.frame() }

                XCTAssertEqual(row.sourceElement?.value(.background), Color.black.propValue)
                XCTAssertTrue(rowLayout.boxView != nil || rowLayout.boxHasInk)
                XCTAssertTrue(lazy.mounted[lazy.cells.orderedIdentities[0]]?.view === row)
                XCTAssertEqual(elements.map(\.layoutInputResolutions), inputs)
                for (element, before) in zip(elements, collections)
                    where element.view is WinUIStackView || element.view is WinUILazyView {
                    XCTAssertEqual(element.layoutItemCollections, before)
                }
                XCTAssertEqual(builds.calls.filter { $0.key != 0 }, otherBodies)
                XCTAssertEqual(lazy.cells.measurements, measurements)
                XCTAssertEqual(lazy.measurementRevision, lazyRevision,
                               "a drawing-only row patch must not schedule a native Lazy measure")
                XCTAssertFalse(host.runtime.animator.isMoving)
                row.heard(.pointer(.pointerExited, .zero))
                for _ in 0..<4 { host.step(); host.frame() }
                XCTAssertEqual(row.sourceElement?.value(.background), Color.clear.propValue)
                XCTAssertNil(rowLayout.boxView)
            }
        }
    }

    func testFiniteVerticalWidthDoesNotRecomputeHistoricalNaturalWidth() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<100) { index in
                            Text("Row \(index)").frame(height: 32)
                        }
                    }
                }.frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            lazy.standsAt = 320
            lazy.prepareLayoutContent(in: Rect(0, 0, 320, lazy.laidOutFrame.height), measuringNative: true)
            let offscreen = lazy.cells.orderedIdentities[50]
            XCTAssertNil(lazy.mounted[offscreen])
            lazy.acrossWidest[offscreen] = 900
            lazy.naturalAcross = 44
            lazy.invalidateMeasure()

            let fixed = lazy.contentSize(width: 320)
            XCTAssertEqual(fixed.width, 320)
            XCTAssertEqual(lazy.naturalAcross, 44,
                           "fixed-width vertical layout does not scan historical row widths")

            lazy.invalidateMeasure()
            lazy.prepareLayoutContent(in: Rect(0, 0, 320, lazy.laidOutFrame.height), measuringNative: true)
            let intrinsic = lazy.contentSize(width: nil)
            XCTAssertGreaterThanOrEqual(intrinsic.width, 900,
                                        "intrinsic layout still includes the widest offscreen row")
        }
    }

    func testHorizontalLazyKeepsTheHistoricalNaturalHeight() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(0..<100) { index in
                            Text("Row \(index)").frame(width: 48, height: 32)
                        }
                    }
                }.frame(width: 240, height: 120)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            lazy.prepareLayoutContent(in: lazy.laidOutFrame, measuringNative: true)
            let offscreen = lazy.cells.orderedIdentities[50]
            XCTAssertNil(lazy.mounted[offscreen])
            lazy.acrossWidest[offscreen] = 160
            lazy.invalidateMeasure()
            lazy.prepareLayoutContent(in: lazy.laidOutFrame, measuringNative: true)

            let size = lazy.contentSize(width: nil)
            XCTAssertGreaterThanOrEqual(size.height, 160,
                                        "horizontal intrinsic size retains previously measured rows")
        }
    }

    func testFiniteRowPreparationRefreshesCachedIntrinsicWidthWithUnchangedExtent() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true) {
                ScrollView {
                    LazyVStack(spacing: 0) { Text("i").frame(height: 32).id("row") }
                }.frame(width: 320, height: 120)
            }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let row = try XCTUnwrap(host.view(id: .manual("row")) as? WinUILayoutView)
            let label = try XCTUnwrap(host.views(WinUITextView.self).first)
            let total = lazy.cells.total
            label.setText("A substantially wider row")
            row.invalidateMeasurements()
            let before = lazy.naturalSize(width: nil)

            lazy.prepareMeasure(width: 320, height: lazy.laidOutFrame.height)

            XCTAssertEqual(lazy.cells.total, total)
            XCTAssertGreaterThan(lazy.naturalSize(width: nil).width, before.width,
                                 "a fixed-width pass also refreshes its cached intrinsic answer")
        }
    }

    func testDerivedExpansionInputsInvalidateThroughNestedLayouts() throws {
        try onUIThread {
            let expands = State(wrappedValue: false)
            let host = WinUIRenderer.running(reducesMotion: true) {
                VStack {
                    HStack {
                        Text("row").frame(maxWidth: expands.wrappedValue ? .infinity : 80)
                    }.id("inner")
                }.id("outer")
            }
            let outer = try XCTUnwrap(host.runtime.tree.root?.first(id: .manual("outer"))?.winUI)
            let inner = try XCTUnwrap(host.runtime.tree.root?.first(id: .manual("inner"))?.winUI)
            _ = outer.resolvedLayoutValues
            let before = outer.layoutInputResolutions
            expands.wrappedValue = true
            host.runtime.pump.turn()
            XCTAssertEqual(inner.resolvedLayoutValues.expandingAxes, .horizontal)
            XCTAssertEqual(outer.resolvedLayoutValues.expandingAxes, .horizontal)
            XCTAssertGreaterThan(outer.layoutInputResolutions, before)
            expands.wrappedValue = false
            host.runtime.pump.turn()
            XCTAssertEqual(outer.resolvedLayoutValues.expandingAxes, .neither)
        }
    }

    func testExistingLazyRowSizeChangesAnimateWithoutChangingIdentities() throws {
        try onUIThread {
            for gated in [false, true] {
                let height = State(wrappedValue: 28.0)
                let clock = TestClock()
                let law = Animation.eased(200, .linear)
                let host = WinUIRenderer.running(clock: clock) {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(0..<100) { index in
                                Text("row \(index)")
                                    .frame(height: index == 0 ? height.wrappedValue : 28)
                                    .id("size-\(index)")
                            }
                        }.animation(gated ? law : .inherited, value: height.wrappedValue)
                    }.frame(width: 320, height: 240)
                }
                for _ in 0..<12 { host.step(); host.frame() }
                XCTAssertFalse(host.runtime.animator.isMoving, "the first window arrives without an entrance animation")
                let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
                let source = lazy.cells.element?.lazyRows
                let row = try XCTUnwrap(host.view(id: .manual("size-1")))
                let before = row.placedFrame.y
                if gated { height.wrappedValue = 56 }
                else { withAnimation(law) { height.wrappedValue = 56 } }
                for _ in 0..<12 { host.step(); host.frame() }
                XCTAssertTrue(lazy.cells.element?.lazyRows === source)
                XCTAssertTrue(host.view(id: .manual("size-1")) === row)
                clock.now = 100
                for _ in 0..<4 { host.frame(); host.step() }
                XCTAssertEqual(row.placedFrame.y, before + 14, accuracy: 1)
                clock.now = 200
                for _ in 0..<4 { host.frame(); host.step() }
                XCTAssertEqual(row.placedFrame.y, before + 28, accuracy: 1)
            }
        }
    }

    func testInsertedMessageAndTimestampTravelFromTheirDeclaredOffset() throws {
        try onUIThread {
            let rows = State(wrappedValue: [0])
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock, room: LayoutSize(width: 320, height: 300)) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(rows.wrappedValue, id: \.self) { index in
                            Text("Message \(index)").frame(maxWidth: .infinity, alignment: .trailing)
                                .transition(.blur.combined(with: .offset(x: 48, y: 80)))
                            Text("Time \(index)").frame(maxWidth: .infinity, alignment: .trailing)
                                .transition(.blur.combined(with: .offset(x: 48, y: 80)))
                        }
                        Color.clear.frame(height: 128)
                    }
                }
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            withAnimation(.eased(200, .linear)) { rows.wrappedValue.append(1) }
            for _ in 0..<12 { host.step(); host.frame() }
            let row = try XCTUnwrap(lazy.mounted[lazy.cells.orderedIdentities[1]]?.view)
            clock.now = 100
            for _ in 0..<4 { host.frame(); host.step() }
            XCTAssertEqual(row.drawing.translationX, 24, accuracy: 1)
            XCTAssertEqual(row.drawing.translationY, 40, accuracy: 1)
            clock.now = 200
            for _ in 0..<8 { host.frame(); host.step() }
            XCTAssertEqual(row.drawing.translationX, 0, accuracy: 0.5)
            XCTAssertEqual(row.drawing.translationY, 0, accuracy: 0.5)
        }
    }

    func testPaddedLazyBatchSharesOneTransitionAndCommitsVariableRowOffsets() throws {
        try onUIThread {
            let rows = State(wrappedValue: [0, 9])
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock, room: LayoutSize(width: 320, height: 300)) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.wrappedValue, id: \.self) { index in
                            Text("File \(index)").frame(height: index.isMultiple(of: 2) ? 20 : 28)
                        }
                        .transition(.blur.combined(with: .offset(y: -48)))
                    }
                    .padding(.all, 8)
                }
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            let tail = try XCTUnwrap(lazy.mounted[lazy.cells.orderedIdentities[1]]?.view)
            withAnimation(.eased(200, .linear)) { rows.wrappedValue = Array(0...9) }
            for _ in 0..<12 { host.step(); host.frame() }
            clock.now = 100
            for _ in 0..<4 { host.frame(); host.step() }
            for index in 1...8 {
                let row = try XCTUnwrap(lazy.mounted[lazy.cells.orderedIdentities[index]]?.view)
                XCTAssertEqual(row.drawing.translationY, -24, accuracy: 2, "row \(index)")
            }
            XCTAssertEqual(tail.placedFrame.y, 116, accuracy: 1)
            clock.now = 200
            for _ in 0..<8 { host.frame(); host.step() }
            var y = 0.0
            for index in 0...9 {
                let row = try XCTUnwrap(lazy.mounted[lazy.cells.orderedIdentities[index]]?.view)
                XCTAssertEqual(row.placedFrame.y, y, accuracy: 0.5)
                XCTAssertEqual(row.drawing.translationY, 0, accuracy: 0.5)
                y += index.isMultiple(of: 2) ? 20 : 28
            }
            withAnimation(.eased(200, .linear)) { rows.wrappedValue = [0, 9] }
            for _ in 0..<12 { host.step(); host.frame() }
            clock.now = 300
            for _ in 0..<4 { host.frame(); host.step() }
            XCTAssertEqual(tail.placedFrame.y, 116, accuracy: 1)
            clock.now = 400
            for _ in 0..<8 { host.frame(); host.step() }
            XCTAssertEqual(tail.placedFrame.y, 20, accuracy: 0.5)
        }
    }

    func testInsertedLazyRowsMoveSurvivingFollowersThroughIntermediatePositions() throws {
        try onUIThread {
            let rows = State(wrappedValue: Array(0..<40))
            let clock = TestClock()
            let law = Animation.eased(200, .linear)
            let host = WinUIRenderer.running(clock: clock) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.wrappedValue) { index in
                            Text("row \(index)").frame(height: 28).id("entry-\(index)")
                        }
                    }
                }.frame(width: 320, height: 240)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let follower = try XCTUnwrap(host.view(id: .manual("entry-1")))
            let before = follower.placedFrame.y
            withAnimation(law) { rows.wrappedValue.insert(contentsOf: [-3, -2, -1], at: 1) }
            for _ in 0..<12 { host.step(); host.frame() }
            XCTAssertTrue(host.view(id: .manual("entry-1")) === follower)
            clock.now = 100
            for _ in 0..<4 { host.frame(); host.step() }
            XCTAssertEqual(follower.placedFrame.y, before + 42, accuracy: 1)
            clock.now = 200
            for _ in 0..<4 { host.frame(); host.step() }
            XCTAssertEqual(follower.placedFrame.y, before + 84, accuracy: 1)
            withAnimation(law) { rows.wrappedValue.removeSubrange(1..<4) }
            for _ in 0..<12 { host.step(); host.frame() }
            clock.now = 300
            for _ in 0..<4 { host.frame(); host.step() }
            XCTAssertEqual(follower.placedFrame.y, before + 42, accuracy: 1)
            clock.now = 400
            for _ in 0..<4 { host.frame(); host.step() }
            XCTAssertEqual(follower.placedFrame.y, before, accuracy: 1)
        }
    }

    func testScrollingRichMarkdownWithInlineImagesDividersAndTablesDoesNotCycle() throws {
        try onUIThread {
            let inlineBitmap = Image(systemName: "\u{E8A5}")
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 900, height: 650)) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(0..<80, id: \.self) { index in
                            if index % 10 == 0 {
                                Divider().padding(.horizontal, 8)
                            } else if index % 7 == 0 {
                                ScrollView(.horizontal) {
                                    Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                                        GridRow {
                                            Text("维度").bold().padding(8).frame(maxHeight: .infinity)
                                            Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 0.5)
                                            Text("编排型MAS").bold().padding(8).frame(maxHeight: .infinity)
                                            Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 0.5)
                                            Text("单体ACI").bold().padding(8).frame(maxHeight: .infinity)
                                            Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 0.5)
                                            Text("TP-MAS").bold().padding(8).frame(maxHeight: .infinity)
                                        }
                                        Divider()
                                        ForEach(0..<5, id: \.self) { row in
                                            GridRow {
                                                Text("列\(row)").padding(8).frame(maxHeight: .infinity)
                                                Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 0.5)
                                                Text("中心调度或流水线，随编排轮次持续重写").padding(8).frame(maxHeight: .infinity)
                                                Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 0.5)
                                                Text("单节点，仅追加").padding(8).frame(maxHeight: .infinity)
                                                Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 0.5)
                                                (Text("复杂度 ") + Text(inlineBitmap).baselineOffset(-3)).padding(8).frame(maxHeight: .infinity)
                                            }
                                            if row < 4 { Divider() }
                                        }
                                    }
                                }
                                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                            } else if index % 3 == 0 {
                                (Text("**分量\(index)**: ").bold()
                                    + Text("将终端任务建模为六元组 ")
                                    + Text(inlineBitmap).baselineOffset(-3)
                                    + Text(" 其中状态空间与观测空间即标准输出、标准错误与退出码，若某机制在前缀位置 ")
                                    + Text(inlineBitmap).baselineOffset(-2)
                                    + Text(" 重写可变区域，则其后全部 token 的缓存将失效并重算。"))
                                .lineSpacing(6)
                                .backgroundPreferenceValue(Text.LayoutKey.self) { _ in Color.clear }
                            } else {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("段落 \(index)：终端任务的求解本质上是高熵状态空间中的长程试错搜索。单次推理无法预知全部状态依赖，智能体须依靠高频反馈循环逐步逼近正确解。")
                                        .lineSpacing(4)
                                        .backgroundPreferenceValue(Text.LayoutKey.self) { _ in Color.clear }
                                }
                                .padding(10)
                                .background(Color("#FAFAFA"))
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                    .padding(16)
                }
            }
            host.settle { host.views(WinUILabelView.self).count >= 8 }
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            for offset in stride(from: 200.0, through: 5000.0, by: 250.0) {
                scroll.scroller.move(to: Point(0, offset))
                host.step()
                host.frame()
            }
            for offset in stride(from: 4800.0, through: 0.0, by: -300.0) {
                scroll.scroller.move(to: Point(0, offset))
                host.step()
                host.frame()
            }
            XCTAssertGreaterThan(host.views(WinUILabelView.self).count, 0)
        }
    }

    func testRapidScrollThenClearNavigationPathKeepsSidebarAndNextPagesRendered() throws {
        try onUIThread {
            enum Route: Hashable {
                case chat(Int)
                case markdown
            }
            @MainActor final class NavModel {
                var setPath: (([Route]) -> Void)?
                var toggleSidebarRows: (() -> Void)?
            }
            struct Harness: View {
                let model: NavModel
                @State private var sidebarVisible = true
                @State private var path: [Route] = [.chat(1)]
                @State private var sidebarOffset = 0

                var body: some View {
                    let _ = {
                        model.setPath = { path = $0 }
                        model.toggleSidebarRows = { sidebarOffset += 1 }
                    }()
                    NavigationSplitView($sidebarVisible) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(0..<40, id: \.self) { index in
                                    HStack(spacing: 6) {
                                        Image(systemName: "\u{E8B7}")
                                        Text("Folder-\(sidebarOffset)-\(index)")
                                            .lineLimit(1)
                                    }
                                    .frame(height: 28)
                                }
                            }
                            .padding(8)
                        }
                        .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 320)
                    } detail: {
                        NavigationStack(path: $path) {
                            Text("Root")
                        }
                        .navigationDestination(for: Route.self) { route in
                            Group {
                                switch route {
                                case .chat(let session):
                                    Group {
                                        ScrollView {
                                            LazyVStack(alignment: .leading, spacing: 12) {
                                                ForEach(0..<150, id: \.self) { index in
                                                    HStack(spacing: 6) {
                                                        Image(systemName: "\u{E8A5}")
                                                        Text("Session \(session) message \(index) with enough text to wrap across lines in the conversation history")
                                                            .lineSpacing(6)
                                                    }
                                                }
                                                Color.clear.frame(height: 128)
                                            }
                                            .padding(16)
                                        }
                                    }
                                    .defaultScrollAnchor(.bottom)
                                case .markdown:
                                    ScrollView {
                                        LazyVStack(alignment: .leading, spacing: 10) {
                                            ForEach(0..<80, id: \.self) { index in
                                                Text("Markdown paragraph \(index): 终端任务的求解本质上是高熵状态空间中的长程试错搜索。")
                                                    .lineSpacing(4)
                                            }
                                        }
                                        .padding(16)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            let model = NavModel()
            let host = WinUIRenderer.running(reducesMotion: false, room: LayoutSize(width: 960, height: 640)) {
                Harness(model: model)
            }
            host.settle { host.views(WinUILabelView.self).count >= 15 }

            // Rapidly scroll the detail chat ScrollView and leave it actively held (mid-scroll)
            let scrolls = host.views(WinUIScrollView.self)
            XCTAssertGreaterThanOrEqual(scrolls.count, 2)
            let detailScroll = try XCTUnwrap(scrolls.max(by: { $0.scroller.standing.reach.y < $1.scroller.standing.reach.y }))
            let reach = detailScroll.scroller.standing.reach.y
            XCTAssertGreaterThan(reach, 500)

            detailScroll.scroller.onHeld?(true)
            for step in 0..<8 {
                let y = max(0, reach - Double(step) * 350.0)
                detailScroll.scroller.move(to: Point(0, y))
                host.step()
                host.frame()
            }

            // BEFORE scroll stops (still held!), click "New Conversation" -> replace path!
            model.setPath?([.chat(2)])
            host.step()
            host.frame()
            // Wait for navigation and layout to settle
            for _ in 0..<24 { host.step(); host.frame() }

            // Now navigate to Markdown preview (like clicking 初稿.md)
            model.setPath?([.markdown])
            for _ in 0..<24 { host.step(); host.frame() }

            let mdLabels = host.views(WinUILabelView.self).filter { $0.text.hasPrefix("Markdown paragraph") }
            XCTAssertGreaterThan(mdLabels.count, 3, "Markdown page must realize visible paragraphs")
            for label in mdLabels {
                XCTAssertTrue(label.isAttached, "Markdown label must be attached: \(label.text)")
                XCTAssertGreaterThan(label.laidOutFrame.width, 10, "Markdown label width > 0: \(label.text)")
                XCTAssertGreaterThan(label.laidOutFrame.height, 10, "Markdown label height > 0: \(label.text)")
                XCTAssertGreaterThan(label.opacity, 0.9, "Markdown label opacity == 1: \(label.text)")
            }

            // Now update sidebar rows (triggering dequeues from recycle pool) and switch back to chat
            model.toggleSidebarRows?()
            model.setPath?([.chat(3)])
            for _ in 0..<24 { host.step(); host.frame() }

            let sidebarLabels = host.views(WinUILabelView.self).filter { $0.text.hasPrefix("Folder-1-") }
            XCTAssertGreaterThan(sidebarLabels.count, 5, "Sidebar must realize visible folder labels")
            for label in sidebarLabels {
                XCTAssertTrue(label.isAttached, "Sidebar label must be attached: \(label.text)")
                XCTAssertGreaterThan(label.laidOutFrame.width, 10, "Sidebar label width > 0: \(label.text)")
                XCTAssertGreaterThan(label.laidOutFrame.height, 10, "Sidebar label height > 0: \(label.text)")
                if label.hasNativeHandle {
                    let nativeText = WinUIView.words(of: label.handle)
                    XCTAssertEqual(nativeText, label.text, "Native TextBlock text must match Swift text")
                }
            }
        }
    }
}

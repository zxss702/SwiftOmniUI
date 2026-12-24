//
//  WinUIAgentDialogueCommandTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/3.
//

//
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) @testable import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import CSwiftOmniUIWinUI
import Foundation
import JsonData
import SwiftOmniUIJsonData
import XCTest

private enum OverlayCommandKind: String, Codable {
    case user
    case agent
}

@Model
private final class OverlayCommand {
    var name: String
    var kind: OverlayCommandKind
    init(name: String, kind: OverlayCommandKind) {
        self.name = name
        self.kind = kind
    }
}

private struct QueryOverlay: View {
    @Query private var commands: [OverlayCommand]

    init() {
        let user = OverlayCommandKind.user
        _commands = Query(filter: #Predicate<OverlayCommand> { $0.kind == user }, animation: .snappy)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    Text("Commands \(commands.count)")
                    ForEach(commands) { _ in
                        Circle().frame(width: 7, height: 7).foregroundStyle(Color.black.opacity(0.11))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
                .padding(.horizontal, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DialogueRows: View {
    var commands: [OverlayCommand]

    var body: some View {
        ForEach(commands, id: \.persistentModelID) { command in
            switch command.kind {
            case .user:
                Text(command.name).frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.blur.combined(with: .offset(x: 48, y: 80)))
                Text("Time").frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.blur.combined(with: .offset(x: 48, y: 80)))
            case .agent:
                Text(command.name)
            }
        }
    }
}

private struct DialogueQuery: View {
    @Query(sort: [SortDescriptor<OverlayCommand>(\.name)], animation: .snappy) var commands: [OverlayCommand]
    @State var position = ScrollPosition(edge: .bottom)

    var body: some View {
        GeometryReader { _ in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    DialogueRows(commands: commands)
                    Color.clear.frame(height: 128)
                }
                .onLazyVisibleItemsChange { _ in }
                .padding([.vertical, .trailing], 16)
            }
            .scrollPosition($position)
        }
    }
}

final class WinUIAgentDialogueCommandTests: XCTestCase {
    func testDialogueQueryInsertionTravelsFromDeclaredOffset() throws {
        try onUIThread {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SOUI-dialogue-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let container = try ModelContainer(
                for: Schema([OverlayCommand.self]),
                configurations: [ModelConfiguration(url: directory.appendingPathComponent("commands.sqlite"))])
            let context = container.mainContext
            for index in 0..<20 { context.insert(OverlayCommand(name: "A\(index)", kind: .agent)) }
            try context.save()
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock, room: LayoutSize(width: 320, height: 300)) {
                DialogueQuery().modelContainer(container)
            }
            for _ in 0..<16 { host.step(); host.frame() }
            let lazy = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            XCTAssertEqual(lazy.cells.orderedIdentities.count, 21)
            context.insert(OverlayCommand(name: "B", kind: .user))
            try context.save()
            for _ in 0..<100 where lazy.cells.orderedIdentities.count != 22 {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
                host.step(); host.frame()
            }
            for _ in 0..<8 { host.step(); host.frame() }
            XCTAssertEqual(lazy.cells.orderedIdentities.count, 22)
            let row = try XCTUnwrap(lazy.mounted[lazy.cells.orderedIdentities[20]]?.view)
            clock.now = 50
            for _ in 0..<4 { host.frame(); host.step() }
            XCTAssertGreaterThan(row.drawing.translationX, 1)
            XCTAssertEqual(row.drawing.translationY, row.drawing.translationX * 80 / 48, accuracy: 1)
            clock.now = 1000
            for _ in 0..<8 { host.frame(); host.step() }
            XCTAssertEqual(row.drawing.translationX, 0, accuracy: 0.5)
            XCTAssertEqual(row.drawing.translationY, 0, accuracy: 0.5)
        }
    }

    func testQueryContentPaintsInsideAScrollOverlay() throws {
        try onUIThread {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SOUI-command-query-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let container = try ModelContainer(
                for: Schema([OverlayCommand.self]),
                configurations: [ModelConfiguration(url: directory.appendingPathComponent("commands.sqlite"))])
            container.mainContext.insert(OverlayCommand(name: "one", kind: .user))
            container.mainContext.insert(OverlayCommand(name: "two", kind: .user))
            container.mainContext.insert(OverlayCommand(name: "hidden", kind: .agent))
            try container.mainContext.save()

            let host = WinUIRenderer.running(room: LayoutSize(width: 720, height: 480)) {
                ScrollView {
                    Color("#0000FF").frame(height: 900)
                }
                .overlay { QueryOverlay() }
                .modelContainer(container)
            }
            host.settle { host.views(WinUILabelView.self).contains { $0.text == "Commands 2" } }
            let labels = host.views(WinUILabelView.self).map(\.text)
            XCTAssertTrue(
                labels.contains("Commands 2"),
                "the enum-filtered @Query must return both matching rows inside a scroll overlay: \(labels)")
        }
    }

    func testGeometryReaderScrollOverlayPaintsCollapsedAndExpandedContent() throws {
        try onUIThread {
            let hovered = State(wrappedValue: false)
            let commands = State(wrappedValue: [Int]())
            let scrollPosition = State(wrappedValue: ScrollPosition(edge: .bottom))
            let clock = TestClock()
            let host = WinUIRenderer.running(clock: clock, room: LayoutSize(width: 720, height: 480)) {
                ScrollView {
                    LazyVStack {
                        ForEach(0..<12) { row in
                            Text("Message \(row)").frame(height: 40)
                        }
                    }
                }
                .scrollPosition(scrollPosition.projectedValue)
                .background(Color("#0000FF"))
                .overlay {
                    GeometryReader { geometry in
                        if hovered.wrappedValue {
                            AnyView(ScrollView {
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    ForEach(commands.wrappedValue, id: \.self) { row in
                                        VStack(alignment: .leading) {
                                            Text("Command \(row)")
                                                .lineLimit(4)
                                                .bold()
                                                .multilineTextAlignment(.leading)
                                            Text("2026-12-02 18:00")
                                                .foregroundStyle(.secondary)
                                                .font(.footnote)
                                        }
                                        .transition(.blur)
                                        .padding(.all, 8)
                                        .frame(width: 256, alignment: .leading)
                                        .background(Color.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 16))
                                        .compositingGroup()
                                        .shadow(color: Color.black.opacity(0.22), radius: 0.5)
                                        .padding(.trailing, 16)
                                        .padding(.leading, 16)
                                        .padding(.vertical, 6)
                                        .scaleEffect(x: 1, y: 1, anchor: .leading)
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
                            })
                            .scrollIndicators(.hidden)
                            .defaultScrollAnchor(.bottom)
                            .transition(.move(edge: .leading).combined(with: .blur))
                        } else {
                            AnyView(ScrollView {
                                LazyVStack(alignment: .leading, spacing: 8) {
                                    ForEach(commands.wrappedValue, id: \.self) { _ in
                                        Circle()
                                            .frame(width: 7, height: 7)
                                            .foregroundStyle(Color.black.opacity(0.11))
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
                                .padding(.all, 4)
                            })
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .scrollIndicators(.hidden)
                            .defaultScrollAnchor(.bottom)
                            .transition(.move(edge: .leading).combined(with: .blur))
                        }
                    }
                    .frame(width: hovered.wrappedValue ? 304 : 24)
                    .onHover { value in
                        withAnimation(.snappy.speed(2)) { hovered.wrappedValue = value }
                    }
                    .id("commandHover")
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            commands.wrappedValue = [0, 1, 2]
            host.settle { host.views(WinUIPathView.self).filter(\.drawsInk).count >= 3 }
            host.frame()
            let dots = host.views(WinUIPathView.self).filter(\.drawsInk)
            XCTAssertGreaterThanOrEqual(dots.count, 3, "collapsed command dots must paint inside the overlay")
            XCTAssertTrue(dots.contains { $0.laidOutFrame.width >= 6 && $0.laidOutFrame.height >= 6 })

            let hoverSurface = try XCTUnwrap(host.views(WinUIView.self).first {
                $0.sourceElement?.events[.pointerEntered] != nil
            })
            let overlays = host.views(WinUIZStackView.self)
            let overlay = try XCTUnwrap(overlays.max { lhs, rhs in
                lhs.laidOutFrame.width * lhs.laidOutFrame.height < rhs.laidOutFrame.width * rhs.laidOutFrame.height
            }, "ZStacks: \(overlays.map { $0.laidOutFrame })")
            let dot = try XCTUnwrap(dots.first { $0.laidOutFrame.width >= 6 && $0.laidOutFrame.height >= 6 })
            let dotCenter = (dot.origin.x - overlay.origin.x + dot.laidOutFrame.width / 2, dot.origin.y - overlay.origin.y + dot.laidOutFrame.height / 2)
            let window = try XCTUnwrap(hoverSurface.sourceElement?.winUI.owningWindow)
            // The lazy display layer is a Composition visual, not part of the XAML bitmap.
            let points = [dotCenter, (dotCenter.0 + 24, dotCenter.1)]
            host.settle {
                let colors = overlay.presentedPixels(at: points, in: window)
                return colors.count == 2 && (colors[0] & 255) < (colors[1] & 255)
            }
            let colors = overlay.presentedPixels(at: points, in: window)
            let ink = try XCTUnwrap(colors.first)
            let background = try XCTUnwrap(colors.last)
            XCTAssertGreaterThan(ink & 255, 0)
            XCTAssertLessThan(ink & 255, background & 255,
                           "the translucent command dot must paint above the opaque scroll view")

            hoverSurface.heard(.pointer(.pointerEntered, .zero))
            XCTAssertTrue(hovered.wrappedValue, "pointer entry must reach the onHover handler")
            host.frame()
            host.step()
            host.layOut()
            clock.now = 32
            host.frame()
            host.step()
            host.layOut()
            let geoReader = try XCTUnwrap(host.views(WinUIGridView.self).first {
                $0.sourceElement?.isGeometryReader == true
            })
            XCTAssertEqual(
                geoReader.laidOutFrame.width, 304, accuracy: 2,
                "expanding GeometryReader hosting a transitioning child must arrive at destination width immediately to avoid clipping and per-frame rebuilds")
            let incomingScroll = try XCTUnwrap(host.views(WinUIScrollView.self).first {
                $0.sourceElement?.isDeparting == false && $0.sourceElement?.transition != nil
            })
            XCTAssertEqual(
                incomingScroll.laidOutFrame.width, 304, accuracy: 2,
                "transitioning ScrollView inside GeometryReader must lay out at destination width immediately while sliding in")
            var midTransform = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
            swiftomniui_winui_transform(incomingScroll.presentationHandle, &midTransform)
            XCTAssertLessThan(
                midTransform[0], -100,
                "incoming ScrollView must still be mid-slide at 32ms")
            XCTAssertGreaterThan(
                midTransform[0] + incomingScroll.laidOutFrame.width, 20,
                "leading edge of the 304px ScrollView must already be sliding onto screen at 32ms")
            host.settle { host.views(WinUILabelView.self).contains { $0.text == "Command 0" } }
            clock.now = 1_000
            host.frame()
            host.step()
            host.frame()
            let command = try XCTUnwrap(host.views(WinUILabelView.self).first { $0.text == "Command 0" })
            XCTAssertGreaterThan(command.laidOutFrame.width, 20)
            XCTAssertGreaterThan(command.laidOutFrame.height, 10)
            let geoH = overlay.laidOutFrame.height
            let cmdCenterY = command.origin.y + command.laidOutFrame.height / 2
            XCTAssertGreaterThan(
                cmdCenterY, geoH * 0.2,
                "3 short cards inside .frame(minHeight: geometry.size.height, alignment: .center) must be vertically centered (cmdY=\(command.origin.y), geoH=\(geoH))")

            // The estimated column overflows, but all 23 measured dots fit centered.
            commands.wrappedValue = Array(0..<23)
            host.frame()
            host.step()
            host.layOut()
            withAnimation(.snappy.speed(2)) { hovered.wrappedValue = false }
            host.frame()
            host.step()
            host.layOut()
            var firstY: Double?
            for time in [1016, 1032, 1064, 1500] {
                clock.now = Double(time)
                host.frame()
                host.step()
                host.layOut()
                let returning = host.views(WinUIPathView.self).filter(\.drawsInk)
                XCTAssertEqual(returning.count, 23)
                let y = try XCTUnwrap(returning.map { $0.origin.y }.min())
                if firstY == nil { firstY = y }
                XCTAssertEqual(y, try XCTUnwrap(firstY), accuracy: 0.5,
                               "leading movement must not animate the correction from estimated to measured row heights")
            }
        }
    }

    func testCommandHoverEndsAcrossColumnsWithoutNativeExit() throws {
        try onUIThread {
            let expanded = State(wrappedValue: false)
            var edges: [Bool] = []
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 720, height: 480)) {
                HStack {
                    if expanded.wrappedValue {
                        ScrollView { Text("Command") }.frame(width: 304)
                    } else {
                        ScrollView { Circle().frame(width: 7, height: 7) }.frame(width: 24)
                    }
                }
                .contentShape(Rectangle())
                .onHover { inside in
                    edges.append(inside)
                    expanded.wrappedValue = inside
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            host.settle { !host.views(WinUILayoutView.self).isEmpty }
            let shell = try XCTUnwrap(host.views(WinUILayoutView.self).first {
                $0.sourceElement?.events[.pointerEntered] != nil
            })
            let window = try XCTUnwrap(shell.sourceElement?.winUI.owningWindow?.number)
            shell.heard(.pointer(.pointerEntered, Point(12, 20)))
            host.settle { shell.laidOutFrame.width == 304 }
            XCTAssertEqual(shell.laidOutFrame.width, 304)
            let origin = shell.origin
            WinUIHover.update(at: Point(origin.x + 150, origin.y + 20), inWindow: window)
            XCTAssertEqual(edges, [true])
            WinUIHover.update(at: Point(origin.x - 40, origin.y + 20), inWindow: window)
            XCTAssertFalse(expanded.wrappedValue)
            shell.heard(.pointer(.pointerExited, .zero))
            XCTAssertEqual(edges, [true, false])
            host.settle { shell.laidOutFrame.width == 24 }
            XCTAssertEqual(shell.laidOutFrame.width, 24)
            shell.heard(.pointer(.pointerEntered, Point(12, 20)))
            WinUIHover.update(at: nil, inWindow: window)
            XCTAssertEqual(edges, [true, false, true, false])
        }
    }

    func testMaskedCommandWheelTarget() throws {
        try onUIThread {
            let expanded = State(wrappedValue: false)
            let position = State(wrappedValue: ScrollPosition(edge: .bottom))
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 720, height: 480)) {
                ScrollView {
                    LazyVStack {
                        ForEach(0..<60, id: \.self) { row in Text("Dialogue \(row)").frame(height: 44) }
                    }
                }
                .scrollPosition(position.projectedValue)
                .overlay(alignment: .leading) {
                    HStack {
                        if expanded.wrappedValue {
                            GeometryReader { geometry in
                                ScrollView {
                                    LazyVStack(alignment: .leading, spacing: 12) {
                                        ForEach(0..<30, id: \.self) { row in
                                            Text("Command \(row)").frame(width: 256, height: 50)
                                                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16))
                                                .contentShape(Rectangle()).onTapGesture {}
                                        }
                                    }
                                    .padding(16)
                                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                                }
                            }
                            .frame(width: 304)
                            .scrollIndicators(.hidden)
                            .defaultScrollAnchor(.bottom)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        } else {
                            ScrollView { Circle().frame(width: 7, height: 7) }.frame(width: 32)
                        }
                    }
                    .mask {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 24)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
                        }
                    }
                    .onHover { _ in }
                }
                .safeAreaInset(edge: .bottom) { Text("Input").frame(height: 50) }
                .hiddenSafeBarBackground(true)
                .navigationTitle("Dialogue")
            }
            host.frame()
            host.step()
            withAnimation(.snappy.speed(2)) { expanded.wrappedValue = true }
            host.settle {
                host.views(WinUIScrollView.self).contains {
                    $0.laidOutFrame.width == 304 && $0.scroller.standing.reach.y > 0
                }
            }
            host.frame()
            host.step()
            let scrolls = host.views(WinUIScrollView.self)
            let base = try XCTUnwrap(scrolls.first { $0.laidOutFrame.width > 500 })
            let rail = try XCTUnwrap(scrolls.first { $0.laidOutFrame.width == 304 })
            host.step()
            XCTAssertTrue(swiftomniui_winui_reaches(rail.scroller.handle, 120, 180))
            XCTAssertFalse(swiftomniui_winui_reaches(base.scroller.handle, 120, 180))
            XCTAssertTrue(swiftomniui_winui_reaches(base.scroller.handle, 520, 180))
            XCTAssertGreaterThan(rail.scroller.standing.reach.y, 0)
            @MainActor func usesMaskInput(_ scroll: WinUIScrollView) -> String {
                WinUIStrings.read { swiftomniui_winui_read(scroll.scroller.handle, "scrollMaskInput", $0, $1) }
            }
            host.step()
            XCTAssertEqual(usesMaskInput(rail), "1")
            XCTAssertEqual(usesMaskInput(base), "0")
            expanded.wrappedValue = false
            host.settle { host.views(WinUIScrollView.self).contains { $0.laidOutFrame.width == 32 } }
            host.frame()
            host.step()
            let dots = try XCTUnwrap(host.views(WinUIScrollView.self).first { $0.laidOutFrame.width == 32 })
            host.step()
            XCTAssertEqual(usesMaskInput(dots), "1")
            XCTAssertTrue(swiftomniui_winui_reaches(base.scroller.handle, 120, 180))
        }
    }

    func testFullWidthPassiveOnHoverOverlayDoesNotBlockUnderlyingScrollView() throws {
        try onUIThread {
            let hovered = State(wrappedValue: false)
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 720, height: 480)) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(0..<20, id: \.self) { row in
                            Text("Dialogue \(row)").frame(height: 44)
                        }
                    }
                }
                .overlay {
                    GeometryReader { geometry in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 8) {
                                ForEach(0..<3, id: \.self) { _ in
                                    Circle().frame(width: 7, height: 7).foregroundStyle(Color.black.opacity(0.2))
                                }
                            }
                            .onHover { isHover in
                                if isHover { hovered.wrappedValue = true }
                            }
                            .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
                        }
                    }
                    .frame(width: hovered.wrappedValue ? 304 : 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onHover { isHover in
                        if !isHover { hovered.wrappedValue = false }
                    }
                    .clipped()
                }
            }
            host.settle {
                host.views(WinUILabelView.self).count >= 5
                    && host.views(WinUIPathView.self).filter(\.drawsInk).count >= 3
            }
            host.frame()
            host.step()

            let fullWidthHoverPanels = host.views(WinUILayoutView.self).filter { layout in
                !layout.isLayoutOnly
                    && layout.effectiveNativeHearing == .pointer
                    && layout.laidOutFrame.width > 500
            }
            XCTAssertFalse(fullWidthHoverPanels.isEmpty, "expected a full-width overlay panel listening to onHover")
            for panel in fullWidthHoverPanels {
                XCTAssertTrue(
                    panel.isPassivePointerHost,
                    "a full-width transparent .onHover overlay without contentShape/background must remain hit-test-transparent so underlying ScrollView clicks and wheel scrolling pass through")
            }

            let innerDotStack = try XCTUnwrap(host.views(WinUILazyStackView.self).first {
                $0.laidOutFrame.width <= 32 && $0.effectiveNativeHearing == .pointer
            })
            XCTAssertFalse(
                innerDotStack.isPassivePointerHost,
                "a LazyVStack painting zero-COM GPU circles into its DisplayLayer must keep hit area for onHover")

            // Passive hover must track the full-width overlay by bounds (matching macOS NSTrackingArea):
            // moving inside the overlay (including over transparent regions) must never fire spurious
            // exits, while moving outside or leaving the window delivers exit cleanly.
            let overlayPanel = try XCTUnwrap(fullWidthHoverPanels.first)
            let windowNumber = try XCTUnwrap(overlayPanel.sourceElement?.winUI.owningWindow?.number)
            let origin = overlayPanel.origin
            let frame = overlayPanel.laidOutFrame

            // Enter inside overlay and expand via inner dot stack hover.
            WinUIHover.update(at: Point(x: origin.x + 12, y: origin.y + frame.height / 2), inWindow: windowNumber)
            innerDotStack.heard(.pointer(.pointerEntered, .zero))
            XCTAssertTrue(hovered.wrappedValue)
            host.frame()
            host.step()

            // Move across the expanded column and into the transparent right half of the overlay:
            // hovered must stay true without oscillating.
            WinUIHover.update(at: Point(x: origin.x + 150, y: origin.y + frame.height / 2), inWindow: windowNumber)
            XCTAssertTrue(hovered.wrappedValue, "moving inside expanded command column must not drop passive hover")
            WinUIHover.update(at: Point(x: origin.x + frame.width - 20, y: origin.y + frame.height / 2), inWindow: windowNumber)
            XCTAssertTrue(hovered.wrappedValue, "moving across transparent area inside passive overlay bounds must not drop passive hover")

            // Leaving the overlay bounds or the window must deliver pointerExited cleanly.
            WinUIHover.update(at: Point(x: origin.x + frame.width + 20, y: origin.y + frame.height / 2), inWindow: windowNumber)
            XCTAssertFalse(hovered.wrappedValue, "moving outside passive overlay bounds must end hover")

            // Re-enter and verify window exit also ends passive hover.
            WinUIHover.update(at: Point(x: origin.x + 12, y: origin.y + frame.height / 2), inWindow: windowNumber)
            hovered.wrappedValue = true
            WinUIHover.update(at: nil, inWindow: windowNumber)
            XCTAssertFalse(hovered.wrappedValue, "pointer leaving window must end passive hover")
        }
    }
}

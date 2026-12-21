//
//  WinUIMotionTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

import CSwiftOmniUIWinUI
@_spi(Host) @testable import SwiftOmniUICore
@_spi(Host) @testable import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import WinSDK
import XCTest

final class WinUIMotionTests: XCTestCase {
    func testBothConversationPanesPaintTextAfterADelayedTransitionFrame() throws {
        try onUIThread {
            let clock = TestClock()
            let record = State(wrappedValue: 0)
            let messages = State(wrappedValue: false)
            let host = WinUIRenderer.running(clock: clock, room: WinUITestHost.wideRoom) {
                NavigationSplitView(Binding(get: { true }, set: { _ in })) {
                    Text("Workspace.swift").id("workspace")
                } detail: {
                    HStack(spacing: 0) {
                        Self.conversationPane("center", record: record.wrappedValue, loaded: messages.wrappedValue)
                        Self.conversationPane("group", record: record.wrappedValue, loaded: messages.wrappedValue)
                            .frame(width: 260)
                            .safeAreaInset(edge: .top, spacing: 0) {
                                Text("Group chat").frame(height: 36)
                            }
                    }
                }
            }
            let window = try XCTUnwrap(host.window)
            let title = "SOUI conversation paint regression"
            window.setTitle(title)
            let nativeTitle = Array(title.utf16) + [0]
            let hwnd = try XCTUnwrap(nativeTitle.withUnsafeBufferPointer { FindWindowW(nil, $0.baseAddress) })
            let positionFlags = UINT(SWP_NOACTIVATE | SWP_NOSIZE)
            XCTAssertTrue(SetWindowPos(hwnd, HWND(bitPattern: -1), 32, 32, 0, 0, positionFlags))
            defer { _ = SetWindowPos(hwnd, HWND(bitPattern: -2), 32, 32, 0, 0, positionFlags) }
            var presentedLabels = 0
            for selection in 1...4 {
                withAnimation(.snappy) {
                    record.wrappedValue = selection
                    messages.wrappedValue = false
                }
                host.step()
                host.frame()
                clock.now += 32
                withAnimation(.snappy) { messages.wrappedValue = true }
                host.settle {
                    ["center", "group"].allSatisfy {
                        host.view(id: .manual("\($0)-\(selection)-bubble")) != nil
                    }
                }
                host.frame()
                for pane in ["center", "group"] {
                    let bubble = try XCTUnwrap(host.view(id: .manual("\(pane)-\(selection)-bubble")))
                    XCTAssertGreaterThan(bubble.blur, 0, "\(pane) starts with a live blur transition")
                }

                // Resume the display clock after a gap long enough to finish both transitions.
                clock.now += 1_200
                host.frame()
                for _ in 0..<5 { host.step() }

                for pane in ["center", "group"] {
                    let bubble = try XCTUnwrap(host.view(id: .manual("\(pane)-\(selection)-bubble")))
                    let label = try XCTUnwrap(
                        bubble.sourceElement?.first(type: .text)?.winUI.view as? WinUILabelView,
                        "\(pane) conversation \(selection) must mount its message"
                    )
                    XCTAssertEqual(bubble.blur, 0, accuracy: 0.01)
                    XCTAssertEqual(bubble.drawnOpacity, 1, accuracy: 0.01)
                    XCTAssertTrue(WinUIView.words(of: label.handle).contains("Imported conversation \(selection)"))
                    let points = stride(from: 2.5, to: min(34, label.frame.height), by: 4).flatMap { y in
                        stride(from: 2.5, to: min(148, label.frame.width), by: 4).map { x in (x, y) }
                    }
                    let presented = label.presentedPixels(at: points, in: window)
                    if !presented.isEmpty {
                        XCTAssertTrue(presented.contains(where: Self.isDarkInk), "\(pane) presented text")
                        presentedLabels += 1
                    }
                    XCTAssertTrue(label.pixels(at: points).contains(where: Self.isDarkInk), "\(pane) XAML text")
                }
            }
            print("Conversation text sampled on the desktop for \(presentedLabels) of 8 labels")
        }
    }

    private static func isDarkInk(_ pixel: UInt32) -> Bool {
        pixel >> 24 > 127 && (pixel & 0xff) < 100 && ((pixel >> 8) & 0xff) < 100
            && ((pixel >> 16) & 0xff) < 100
    }

    @MainActor private static func conversationPane(_ name: String, record: Int, loaded: Bool) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading) {
                if loaded {
                    VStack(alignment: .leading) {
                        (Text("Imported conversation \(record)").bold()
                         + Text("\nSeveral lines of selectable message text.\nAdditional content for native layout."))
                            .foregroundStyle(.black)
                            .backgroundPreferenceValue(Text.LayoutKey.self) { _ in Color.clear }
                    }
                    .padding(16)
                    .background { RoundedRectangle(cornerRadius: 12).fill(Color("#E1EEF8")) }
                    .id("\(name)-\(record)-bubble")
                    .transition(.blur.combined(with: .offset(x: 48, y: 80)))
                }
                Color.clear.frame(height: 520)
            }
            .padding(16)
        }
        .id("\(name)-\(record)")
        .transition(.blur.combined(with: .scale(y: 1.02, anchor: .top)))
    }

    func testTextEditorBackgroundKeepsTheEditorsAnimatedFrame() throws {
        try onUIThread {
            let clock = TestClock()
            let expanded = State(wrappedValue: false)
            let host = WinUIRenderer.running(clock: clock) {
                VStack {
                    TextEditor()
                        .frame(width: 320, height: expanded.wrappedValue ? 128 : 44)
                        .background(Color.black, in: RoundedRectangle(cornerRadius: 12))
                        .animation(.eased(200, .linear), value: expanded.wrappedValue)
                        .id("editor")
                }
            }
            let editor = try XCTUnwrap(host.view(id: .manual("editor")))
            let background = try XCTUnwrap(host.views(WinUIPathView.self).first)
            XCTAssertEqual(editor.placedFrame.height, 44, accuracy: 0.5)
            XCTAssertEqual(background.placedFrame.height, 44, accuracy: 0.5)

            expanded.wrappedValue = true
            host.runtime.pump.turn()
            host.frame()
            clock.now = 100
            host.frame()

            XCTAssertEqual(editor.placedFrame.height, 86, accuracy: 1)
            XCTAssertEqual(background.placedFrame.height, editor.placedFrame.height, accuracy: 1)
            XCTAssertTrue(host.view(id: .manual("editor")) === editor)
        }
    }

    func testScaledTranslatedBlurredTabCaptionsDoNotAlternateEllipsis() throws {
        try onUIThread {
            let clock = TestClock()
            let selection = State(wrappedValue: 0)
            let captions = ["负责人", "工程师"]
            let host = WinUIRenderer.running(clock: clock) {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(0..<2) { index in
                            let selected = selection.wrappedValue == index
                            Button {
                                withAnimation(.snappy) { selection.wrappedValue = index }
                            } label: {
                                HStack(spacing: 0) {
                                    Color.blue
                                        .frame(width: selected ? 24 : 32, height: selected ? 24 : 32)
                                        .frame(width: 32, height: 32)
                                        .padding(.leading, selected ? 4 : 0)
                                    if selected {
                                        Text(captions[index])
                                            .font(.system(size: 14.1))
                                            .tracking(0.13)
                                            .lineLimit(1)
                                            .padding(.trailing, 12)
                                            .transition(.blur.combined(with: .scale(anchor: .leading))
                                                .combined(with: .offset(x: -32)))
                                    }
                                }.frame(height: 32)
                            }.id("caption-tab-\(index)")
                        }
                    }.padding(8).buttonStyle(.plain)
                }.frame(width: 320, height: 64)
            }

            for index in [1, 0, 1] {
                let start = clock.now
                let buttonView = try XCTUnwrap(host.view(id: .manual("caption-tab-\(index)")))
                if let nativeButton = buttonView as? WinUIButtonView {
                    nativeButton.invoke()
                } else if let plainButton = buttonView as? WinUIPlainButtonView {
                    plainButton.invoke()
                } else {
                    XCTFail("Expected WinUIButtonView or WinUIPlainButtonView, got \(type(of: buttonView))")
                }
                host.step()
                let label = try XCTUnwrap(host.views(WinUILabelView.self).first { $0.text == captions[index] })
                let identity = label.handle
                // Include the first presentation and spring overshoot; an
                // assertion at rest alone misses the reported full/ellipsis flicker.
                for elapsed in [0.0, 16, 48, 96, 160, 240, 400, 700, 1200] {
                    clock.now = start + elapsed
                    host.frame()
                    let current = try XCTUnwrap(host.views(WinUILabelView.self).first {
                        $0.text == captions[index] && $0.isAttached
                    })
                    XCTAssertEqual(current.handle, identity, "drawing must preserve the native paragraph")
                    var result = [CChar](repeating: 0, count: 8)
                    let count = swiftomniui_winui_read(current.handle, "isTextTrimmed", &result, Int32(result.count))
                    XCTAssertEqual(count, 1)
                    XCTAssertEqual(result[0], 48,
                                   "caption \(captions[index]) must fit during transition at \(elapsed)ms")
                }
            }
        }
    }

    func testOrdinaryHoverUpdatesTheBackgroundWithoutWaitingForAnimationTime() throws {
        try onUIThread {
            let hovered = State(wrappedValue: false)
            let host = WinUIRenderer.running(clock: TestClock()) {
                ZStack { Text("Row") }
                    .frame(width: 200, height: 40)
                    .background(hovered.wrappedValue ? Color.black : Color.clear)
                    .onHover { hovered.wrappedValue = $0 }
                    .id("hover-row")
            }
            let element = try XCTUnwrap(host.runtime.tree.root?.first(id: .manual("hover-row")))
            let row = try XCTUnwrap(host.view(id: element.id) as? WinUILayoutView)
            let revision = row.measurementRevision
            XCTAssertNil(row.boxView, "a clear background needs no native shape")
            row.heard(.pointer(.pointerEntered, .zero))
            XCTAssertEqual(element.value(.background), Color.black.propValue)
            XCTAssertFalse(host.runtime.animator.isMoving)
            XCTAssertEqual(row.measurementRevision, revision)
            if let box = row.boxView {
                row.heard(.pointer(.pointerEntered, .zero))
                XCTAssertTrue(row.boxView === box, "an unchanged brush preserves its native shape")
            } else {
                // Non-root boxes paint directly on the panel's GPU DisplayLayer without a WinUIShapeView COM control.
                row.heard(.pointer(.pointerEntered, .zero))
                XCTAssertNil(row.boxView)
                XCTAssertEqual(row.measurementRevision, revision)
            }
            row.heard(.pointer(.pointerExited, .zero))
            XCTAssertEqual(element.value(.background), Color.clear.propValue)
            XCTAssertFalse(host.runtime.animator.isMoving)
        }
    }

    /// A colour box whose colour and width change under a animation stands halfway at half its time, and lands - the
    /// Gallery's Animation sample: what travels is the host layer's list.
    func testAColourAndAWidthTravelHalfwayAndLand() throws {
        try onUIThread {
            let clock = TestClock()
            let wide = State(wrappedValue: false)
            let host = WinUIRenderer.running(clock: clock) {
                VStack {
                    Color.clear
                        .frame(width: wide.wrappedValue ? 300 : 100, height: 60)
                        .background(wide.wrappedValue ? Color("#FF0000") : Color("#0000FF"))
                        .horizontalAlignment(.start)
                        .animation(.eased(1000, .linear))
                        .id("box")
                }
            }
            let box = try XCTUnwrap(host.view(id: .manual("box")))
            XCTAssertEqual(box.laidOutFrame.width, 100, accuracy: 0.5)

            wide.wrappedValue = true
            host.runtime.pump.turn()
            clock.now = 500
            host.frame()
            XCTAssertEqual(box.placedFrame.width, 200, accuracy: 1, "halfway across")
            let halfway = box.pixels(at: [(20, 30)])[0]
            XCTAssertEqual(Double((halfway >> 16) & 0xFF), 127.5, accuracy: 8, "halfway to red")
            XCTAssertEqual(Double(halfway & 0xFF), 127.5, accuracy: 8, "halfway from blue")

            clock.now = 1000
            host.frame()
            XCTAssertEqual(box.laidOutFrame.width, 300, accuracy: 0.5, "landed")
            XCTAssertEqual((box.pixels(at: [(20, 30)])[0] >> 16) & 0xFF, 255)
        }
    }

    func testAPropertyTransitionBeginsWhereItStandsAndLandsExactly() throws {
        try onUIThread {
            let clock = TestClock()
            let host = WinUIRenderer.bare(clock: clock)
            var initial = HostPatch(id: .manual("label"), type: .text)
            initial.properties[.opacity] = .number(0.25)
            host.apply(initial)

            var changed = HostPatch(id: .manual("label"), type: .text)
            changed.properties[.opacity] = .number(0.75)
            changed.transitions[.opacity] = HostTransition(animation: .eased(200, .linear))
            host.apply(changed)

            let label = try XCTUnwrap(host.view(id: .manual("label")))
            XCTAssertEqual(label.drawnOpacity, 0.25, accuracy: 1e-6)

            clock.now = 100
            host.frame()
            XCTAssertEqual(label.drawnOpacity, 0.5, accuracy: 1e-6)

            clock.now = 200
            host.frame()
            XCTAssertEqual(label.drawnOpacity, 0.75, accuracy: 1e-6)
            XCTAssertFalse(host.runtime.describedMotion.isActive)
        }
    }

    func testLessMotionPutsThePropertyAtItsValueAtOnce() throws {
        try onUIThread {
            let host = WinUIRenderer.bare(clock: TestClock(), reducesMotion: true)
            var initial = HostPatch(id: .manual("label"), type: .text)
            initial.properties[.opacity] = .number(0.25)
            host.apply(initial)

            var changed = HostPatch(id: .manual("label"), type: .text)
            changed.properties[.opacity] = .number(0.75)
            changed.transitions[.opacity] = HostTransition(animation: .eased(200, .linear))
            host.apply(changed)

            XCTAssertEqual(try XCTUnwrap(host.view(id: .manual("label"))).drawnOpacity, 0.75, accuracy: 1e-6)
            XCTAssertFalse(host.runtime.animator.isMoving)
        }
    }

    /// The transform stands on the element where its layout put it, turning and scaling about its pivot.
    func testTheViewIsMovedTurnedAndScaledWhereItsLayoutPutIt() throws {
        try onUIThread {
            let host = WinUIRenderer.running {
                VStack {
                    Text("turned")
                        .frame(width: 100)
                        .frame(height: 40)
                        .offset(x: 10)
                        .rotationEffect(30)
                        .scaleEffect(2)
                        .scaleEffect(x: 1.5)
                        .revised { $0.write(VisualElementContract.pivotX, 0) }
                        .id("transformed-frame")
                }
            }
            let surface = try XCTUnwrap(host.view(id: .manual("transformed-frame")))
            let drawn = surface.drawnTransform

            XCTAssertEqual(drawn.translationX, 10)
            XCTAssertEqual(drawn.rotation, 30)
            XCTAssertEqual(drawn.scaleX, 3)
            XCTAssertEqual(drawn.scaleY, 2)
            XCTAssertEqual(drawn.centerX, 0, "the pivot's left edge")
            XCTAssertEqual(drawn.centerY, 20, "halfway down the 40 DIPs it was placed at")
            XCTAssertEqual(drawn.translationY, 0, "rotation and scale do not add a vertical offset")
        }
    }

    /// A layout cut to its outline is still moved, turned and scaled: the cut takes the element's own visual, and
    /// what moves it must be what WinUI still lets move it.
    func testALayoutCutToItsOutlineIsStillMoved() throws {
        try onUIThread {
            let moved = State(wrappedValue: false)
            let host = WinUIRenderer.running {
                VStack {
                    VStack { Text("cut") }
                        .frame(width: 40, height: 40)
                        .background(Color("#FF0000"))
                        .clipped()
                        .horizontalAlignment(.start)
                        .offset(x: moved.wrappedValue ? 50 : 0)
                    Button("Move") { moved.wrappedValue = true }
                }
                .frame(width: 100, alignment: .leading)
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
                .id("cut-page")
            }
            let page = try XCTUnwrap(host.view(id: .manual("cut-page")))
            host.settle { page.pixels(at: [(20, 20)]) == [0xFFFF_0000] }

            try XCTUnwrap(host.views(WinUIButtonView.self).first).invoke()
            host.settle { page.pixels(at: [(70, 35)]) == [0xFFFF_0000] }
            XCTAssertEqual(page.pixels(at: [(20, 35), (70, 35)]), [0, 0xFFFF_0000])
        }
    }

    func testBottomSafeAreaInsetTransitionRemovesCleanly() throws {
        try onUIThread {
            struct ActionBar: View {
                let active: Bool
                let tick: Int
                var body: some View {
                    if active {
                        HStack {
                            HStack(spacing: 6) {
                                ForEach(0..<3, id: \.self) { index in
                                    Circle()
                                        .fill(Color.black)
                                        .opacity(index == tick % 3 ? 1.0 : 0.3)
                                        .frame(width: 7, height: 7)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 32)
                        .padding(.horizontal, 16)
                        .geometryGroup()
                        .transition(.blur.combined(with: .offset(y: 200)).animation(.snappy))
                    }
                }
            }

            let active = State(wrappedValue: false)
            let tick = State(wrappedValue: 0)
            let host = WinUIRenderer.running {
                HStack {
                    Color.white
                }
                .frame(width: 400, height: 300)
                .safeAreaInset(edge: VerticalEdge.bottom) {
                    ActionBar(active: active.wrappedValue, tick: tick.wrappedValue)
                }
                .safeAreaInset(edge: VerticalEdge.bottom, spacing: 0) {
                    Color.gray.frame(height: 56)
                }
                .hiddenSafeBarBackground(true)
                .id("inset-root")
            }
            host.settle { true }
            active.wrappedValue = true
            host.settle {
                host.views(WinUIStackView.self).contains { $0.laidOutFrame.width > 10 && $0.laidOutFrame.width < 100 && $0.laidOutFrame.height < 20 }
            }
            let dotsBefore = try XCTUnwrap(host.views(WinUIStackView.self).first { $0.laidOutFrame.width > 10 && $0.laidOutFrame.width < 100 && $0.laidOutFrame.height < 20 })
            XCTAssertLessThan(dotsBefore.origin.x, 40, "dotsBefore should be leading-aligned, got \(dotsBefore.origin) frame=\(dotsBefore.laidOutFrame)")
            for t in 1...4 {
                tick.wrappedValue = t
                host.settle { true }
            }
            active.wrappedValue = false
            host.settle {
                !host.views(WinUIStackView.self).contains { $0.laidOutFrame.width > 10 && $0.laidOutFrame.width < 100 && $0.laidOutFrame.height < 20 }
            }
            let remaining = host.views(WinUIStackView.self).filter { $0.laidOutFrame.width > 10 && $0.laidOutFrame.width < 100 && $0.laidOutFrame.height < 20 }
            let diag = remaining.map { v -> String in
                var chain: [String] = []
                var el = v.sourceElement
                while let e = el {
                    chain.append("\(e.type)(dep=\(e.isDeparting),slot=\(e.slot),op=\(e.winUI.view?.opacity ?? -1),blur=\(e.winUI.view?.blur ?? -1),ty=\(e.winUI.view?.drawnTransform.translationY ?? -1),tr=\(e.transition != nil),f=\(e.winUI.view?.laidOutFrame ?? Rect(0,0,0,0)))")
                    el = e.parent
                }
                return "[\(v.origin) held=\(host.frameClock.held) descActive=\(host.runtime.tree.describedMotion.isActive) animMoving=\(host.runtime.animator.isMoving) chain=\(chain.joined(separator: " -> "))]"
            }
            XCTAssertTrue(remaining.isEmpty, "typing indicator should be removed after transition lands, got \(diag)")
        }
    }

    func testDialogueCommandDotsHoverDoesNotHang() throws {
        try onUIThread {
            struct DotsOverlay: View {
                let events: [Int]
                @State var onHover = false
                var body: some View {
                    GeometryReader { geometry in
                        if onHover {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 12) {
                                    ForEach(events, id: \.self) { i in
                                        VStack(alignment: .leading) {
                                            Text("Event message \(i)")
                                                .lineLimit(4)
                                                .bold()
                                            Text("2026-12-18 10:00")
                                                .font(.footnote)
                                        }
                                        .padding(.all, 8)
                                        .frame(width: 256, alignment: .leading)
                                        .background {
                                            RoundedRectangle(cornerRadius: 16)
                                                .stroke(lineWidth: 0.5)
                                                .foregroundStyle(Color.gray)
                                        }
                                        .background {
                                            RoundedRectangle(cornerRadius: 16)
                                                .foregroundStyle(Color.white)
                                        }
                                        .onHover { _ in }
                                    }
                                }
                                .padding(.horizontal, 16)
                                .onHover { bool in
                                    if !bool {
                                        withAnimation(.snappy.speed(2)) {
                                            onHover = false
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
                            }
                            .scrollIndicators(.hidden)
                            .defaultScrollAnchor(.bottom)
                            .transition(.move(edge: .leading).combined(with: .blur))
                        } else {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 8) {
                                    ForEach(events, id: \.self) { _ in
                                        Circle()
                                            .frame(width: 7, height: 7)
                                            .foregroundStyle(Color.black.opacity(0.4))
                                    }
                                }
                                .onHover { bool in
                                    if bool {
                                        withAnimation(.snappy.speed(2)) {
                                            onHover = true
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
                                .padding(.horizontal, 4)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .scrollIndicators(.hidden)
                            .defaultScrollAnchor(.bottom)
                            .transition(.move(edge: .leading).combined(with: .blur))
                        }
                    }
                    .frame(width: onHover ? 304 : 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onHover { bool in
                        if !bool {
                            withAnimation(.snappy.speed(2)) {
                                onHover = false
                            }
                        }
                    }
                }
            }

            let host = WinUIRenderer.running {
                Color.white
                    .frame(width: 600, height: 400)
                    .overlay {
                        DotsOverlay(events: Array(0..<8))
                            .clipped()
                    }
            }
            host.settle { !host.views(WinUILazyStackView.self).isEmpty }
            let dotsStack = try XCTUnwrap(host.views(WinUILazyStackView.self).first)
            // Trigger hover enter on dots
            dotsStack.heard(.pointer(.pointerEntered, Point(x: 4, y: 10)))
            let winNum = try XCTUnwrap(dotsStack.sourceElement?.winUI.owningWindow?.number)
            for i in 0..<10 {
                WinUIPassiveHover.pointerMoved(to: Point(x: 10 + Double(i % 2), y: 200), inWindow: winNum)
                host.step()
            }
            host.settle { host.views(WinUILabelView.self).contains { $0.text.hasPrefix("Event message") } }
            XCTAssertTrue(host.views(WinUILabelView.self).contains { $0.text.hasPrefix("Event message") },
                          "expanded dialogue command cards should appear on hover without hanging")
            // Now move pointer outside to (400, 200) -> should collapse back cleanly
            WinUIPassiveHover.pointerMoved(to: Point(x: 400, y: 200), inWindow: winNum)
            host.settle { !host.views(WinUILabelView.self).contains { $0.text.hasPrefix("Event message") } }
            XCTAssertFalse(host.views(WinUILabelView.self).contains { $0.text.hasPrefix("Event message") },
                           "expanded dialogue command cards should collapse when pointer exits")
            XCTAssertFalse(host.views(WinUILazyStackView.self).isEmpty)
        }
    }

    func testLiveDiagonalOffsetMovesOnBothAxesTogether() throws {
        try onUIThread {
            let rows = State(wrappedValue: ["Anchor row"])
            let host = WinUIRenderer.running(room: LayoutSize(width: 480, height: 360)) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(rows.wrappedValue, id: \.self) { row in
                            Text(row)
                                .id(row)
                                .transition(.blur.combined(with: .offset(x: -48, y: 80)))
                        }
                    }
                    .padding(16)
                    .animation(.snappy, value: rows.wrappedValue)
                }
            }
            let window = try XCTUnwrap(host.window)
            let restore = try WinUITestHost.raiseForPresentedPixels(window)
            defer { restore() }
            for _ in 0..<10 { host.step(); host.frame() }

            withAnimation(.snappy) { rows.wrappedValue.append("Incoming diagonal") }
            host.runtime.pump.turn()
            var samples: [(x: Double, y: Double, blur: Double, layoutOnly: Bool)] = []
            for _ in 0..<20 {
                host.step()
                host.frame()
                guard let incoming = host.view(id: .manual("Incoming diagonal")) else { continue }
                samples.append((incoming.drawing.translationX, incoming.drawing.translationY,
                                incoming.blur, incoming.isLayoutOnly))
            }
            let xs = samples.map(\.x)
            let ys = samples.map(\.y)
            XCTAssertGreaterThan(samples.count, 4, "the inserted lazy row must mount during its transition")
            XCTAssertTrue(xs.contains { abs($0) > 8 },
                          "lazy offset insertion must start translated on X: \(samples)")
            XCTAssertTrue(ys.contains { abs($0) > 8 },
                          "lazy offset insertion must start translated on Y: \(samples)")
            XCTAssertTrue(zip(xs, ys).contains { abs($0.0) > 4 && abs($0.1) > 4 },
                          "lazy offset insertion must travel on both axes together: \(samples)")
        }
    }

    func testLiveNativeDiagonalOffsetKeepsCompositorAxesTogether() throws {
        try onUIThread {
            try XCTSkipUnless(swiftomniui_winui_animations_enabled())
            let shown = State(wrappedValue: false)
            let host = WinUIRenderer.running(room: LayoutSize(width: 420, height: 280)) {
                VStack {
                    if shown.wrappedValue {
                        Text("Native diagonal")
                            .padding(12)
                            .background(Color.white)
                            .id("native-diagonal")
                            .transition(.blur.combined(with: .offset(x: -48, y: 80)))
                    }
                }
                .animation(.snappy, value: shown.wrappedValue)
            }
            for _ in 0..<8 { host.step(); host.frame() }
            shown.wrappedValue = true
            host.runtime.pump.turn()
            var samples: [(drawX: Double, drawY: Double, compX: Double, compY: Double, compositor: Bool)] = []
            for _ in 0..<16 {
                host.step()
                host.frame()
                guard let incoming = host.view(id: .manual("native-diagonal")) else { continue }
                let compositor = incoming.compositorTranslation
                let active = (incoming.sourceElement?.native as? WinUIElement)?.hasActiveCompositorAnimation ?? false
                samples.append((incoming.drawing.translationX, incoming.drawing.translationY,
                                compositor.x, compositor.y, active))
            }
            XCTAssertTrue(samples.contains { abs($0.drawX) > 8 && abs($0.drawY) > 8 }
                          || samples.contains { abs($0.compX) > 8 && abs($0.compY) > 8 },
                          "native offset insertion must travel on both axes: \(samples)")
        }
    }

    func testBottomPinnedLazyInsertKeepsExistingRowsAndTravelsTheNewOffset() throws {
        try onUIThread {
            let rows = State(wrappedValue: (0..<16).map { "Row \($0)" })
            let position = State(wrappedValue: ScrollPosition(edge: .bottom))
            let host = WinUIRenderer.running(room: LayoutSize(width: 420, height: 320)) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(rows.wrappedValue, id: \.self) { row in
                            Text(row)
                                .id(row)
                                .transition(.blur.combined(with: .offset(x: -48, y: 80)))
                        }
                    }
                    .padding(16)
                    .animation(.snappy, value: rows.wrappedValue)
                }
                .scrollPosition(position.projectedValue)
            }
            for _ in 0..<12 { host.step(); host.frame() }
            let anchor = try XCTUnwrap(host.view(id: .manual("Row 15")))
            let idleY = anchor.origin.y
            withAnimation(.snappy) { rows.wrappedValue.append("Incoming diagonal") }
            host.runtime.pump.turn()
            var incomingSamples: [(x: Double, y: Double)] = []
            var anchorYs: [Double] = []
            for _ in 0..<16 {
                host.step()
                host.frame()
                if let incoming = host.view(id: .manual("Incoming diagonal")) {
                    incomingSamples.append((incoming.drawing.translationX, incoming.drawing.translationY))
                }
                if let current = host.view(id: .manual("Row 15")) {
                    anchorYs.append(current.origin.y)
                }
            }
            XCTAssertTrue(incomingSamples.contains { abs($0.x) > 8 && abs($0.y) > 8 },
                          "bottom-pinned lazy insertion must travel on both axes: \(incomingSamples)")
            XCTAssertTrue(anchorYs.contains { $0 < idleY - 4 },
                          "the previous last row must travel up as the new row arrives: idle \(idleY) → \(anchorYs)")
        }
    }
}

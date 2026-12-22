//
//  WinUIGitHoverAndDialogueTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/6.
//

import CSwiftOmniUIWinUI
import Observation
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import XCTest

private extension WinUIView {
    func readNative(_ what: String) -> String? {
        var buffer = [UInt8](repeating: 0, count: 256)
        let n = buffer.withUnsafeMutableBytes { raw in
            swiftomniui_winui_read(handle, what, raw.bindMemory(to: CChar.self).baseAddress, Int32(raw.count))
        }
        guard n >= 0 else { return nil }
        let len = buffer.firstIndex(of: 0) ?? Int(n)
        return String(decoding: buffer[..<len], as: UTF8.self)
    }
}

@Observable
private final class LineSpacingClipBox: @unchecked Sendable {
    var step = 0
}

final class WinUIGitHoverAndDialogueTests: XCTestCase {
    func testGitRowHoverCapsuleClearsOnExitAndPreservesHitArea() throws {
        try onUIThread {
            let hovered = State(wrappedValue: false)
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        Button {} label: {
                            HStack(spacing: 6) {
                                Text("Sources")
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if hovered.wrappedValue {
                                    Button("+") {}
                                        .buttonStyle(.plain)
                                    Menu {
                                        Button("Confirm") {}
                                    } label: {
                                        Text("↩")
                                    }
                                    .menuIndicator(.hidden)
                                    .buttonStyle(.plain)
                                }
                            }
                            .frame(height: 28)
                            .padding(.horizontal, 8)
                            .background {
                                Capsule(style: .continuous)
                                    .foregroundStyle(hovered.wrappedValue ? Color.gray.opacity(0.1) : Color.clear)
                            }
                            .contentShape(Rectangle())
                        }
                        .onHover { _ in }
                    }
                    .padding(.all, 8)
                }
                .buttonStyle(.plain)
            }
            for _ in 0..<10 { host.step() }

            let capsule = try XCTUnwrap(host.views(WinUIPathView.self).first)
            let button = try XCTUnwrap(host.views(WinUIPlainButtonView.self).first)
            let zstack = try XCTUnwrap(capsule.placingLayout as? WinUIZStackView)

            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            hovered.wrappedValue = true
            host.runtime.pump.turn()
            for _ in 0..<10 { host.step() }
            XCTAssertTrue(capsule.drawsInk)
            XCTAssertTrue(zstack.isLayoutOnly && !zstack.hasNativeHandle,
                          "Hovered Capsule container should stay Zero-COM inside LazyVStack even with inner Menu")
            XCTAssertTrue(button.isLayoutOnly && !button.hasNativeHandle,
                          "Outer plain button must stay Zero-COM on hover")
            XCTAssertEqual(lazy.readNative("panelHasBackground"), "1",
                           "Host panel must hold a hit-test background for flattened interactive rows")

            hovered.wrappedValue = false
            host.runtime.pump.turn()
            for _ in 0..<10 { host.step() }
            XCTAssertFalse(capsule.drawsInk)
            XCTAssertTrue(lazy.flattenedHitTargets.contains { $0.view === button },
                          "Flattened unhovered button must remain hit-testable via its host panel")
            XCTAssertEqual(lazy.readNative("panelHasBackground"), "1",
                           "Host panel must hold a hit-test background for flattened interactive rows")
        }
    }

    func testFlattenedHoverTracksHostsIndependentlyAcrossScroll() throws {
        try onUIThread {
            let entered = State(wrappedValue: 0)
            let exited = State(wrappedValue: 0)
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                HStack {
                    ForEach(0..<2) { index in
                        ScrollView {
                            LazyVStack {
                                Button {} label: {
                                    Text("Command \(index)").frame(width: 120, height: 40)
                                }
                                .buttonStyle(.plain)
                                .onHover { inside in
                                    if inside { entered.wrappedValue += 1 }
                                    else { exited.wrappedValue += 1 }
                                }
                            }
                        }
                    }
                }
            }
            for _ in 0..<10 { host.step() }
            let panels = host.views(WinUILazyView.self)
            XCTAssertEqual(panels.count, 2)
            for panel in panels {
                let hit = try XCTUnwrap(panel.flattenedHitTargets.first { $0.hearing.contains(.pointer) })
                let point = Point(hit.rect.x + hit.rect.width / 2, hit.rect.y + hit.rect.height / 2)
                panel.heard(.pointer(.pointerMoved, point))
            }
            XCTAssertEqual(entered.wrappedValue, 2)
            XCTAssertEqual(exited.wrappedValue, 0, "Routing the same move to another host must not evict the first")
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            WinUILayoutView.scrollFlattenedHover(in: scroll.document, by: Point(0, 1))
            XCTAssertEqual(exited.wrappedValue, 0)
            XCTAssertEqual(entered.wrappedValue, 2)
            WinUILayoutView.scrollFlattenedHover(in: scroll.document, by: Point(0, 80))
            XCTAssertEqual(exited.wrappedValue, 1, "Only the document that moved past the pointer loses hover")
            for panel in panels { panel.heard(.pointer(.pointerExited, .zero)) }
            XCTAssertEqual(exited.wrappedValue, 2)
        }
    }

    func testDialogueBottomAnchoredLazyOpenBuildsBoundedBottomWindow() throws {
        try onUIThread {
            let path = State(wrappedValue: [Int]())
            let position = State(wrappedValue: ScrollPosition(edge: .bottom))
            let rows = (0..<150).map { idx in
                "Message #\(idx): " + String(repeating: "SwiftOmniUI DirectWrite layout and rendering test paragraph. ", count: (idx % 5) + 1)
            }
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                NavigationStack(path: path.projectedValue) {
                    Text("Welcome")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .navigationDestination(for: Int.self) { _ in
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 12) {
                                    ForEach(rows.indices, id: \.self) { idx in
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(rows[idx])
                                                .lineLimit(nil)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .backgroundPreferenceValue(Text.LayoutKey.self) { _ in
                                                    Color.clear
                                                }
                                            HStack {
                                                Text("12:00")
                                                    .font(.footnote)
                                                Button("Copy") {}
                                                    .buttonStyle(.plain)
                                            }
                                        }
                                        .padding(.all, 12)
                                        .background(Color.gray.opacity(0.08))
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .transition(.blur.combined(with: .offset(x: -48, y: 80)))
                                    }
                                    Color.clear.frame(height: 128)
                                }
                                .padding(.all, 16)
                                .overlay { Color.clear }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .scrollPosition(position.projectedValue)
                            .overlay {
                                GeometryReader { geometry in
                                    ScrollView {
                                        LazyVStack(alignment: .leading, spacing: 8) {
                                            ForEach(0..<40, id: \.self) { _ in
                                                Circle().frame(width: 7, height: 7)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
                                    }
                                }
                                .frame(width: 24)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            for _ in 0..<10 { host.step() }

            var windowRequests = 0
            WinUIElement.workObserver = { kind, _, _ in
                if kind == "window-request" { windowRequests += 1 }
            }
            defer { WinUIElement.workObserver = nil }

            path.wrappedValue = [1]
            host.runtime.pump.turn()
            for _ in 0..<5 { host.step() }

            let mainLazy = try XCTUnwrap(host.views(WinUILazyView.self).first { $0.cells.orderedIdentities.count == 151 })
            XCTAssertEqual(mainLazy.cells.built.upperBound, 151, "Bottom-anchored LazyVStack must reach the tail row")
            XCTAssertLessThanOrEqual(mainLazy.mounted.count, 15,
                                     "Wrapped bottom-anchored LazyVStack must build only the visible bottom window, not scan backward")
            XCTAssertLessThanOrEqual(windowRequests, 12,
                                     "Bottom-anchored LazyVStack must batch expansion instead of requesting one row at a time")
        }
    }

    private struct DiffAnchorKey: PreferenceKey {
        static var defaultValue: [Anchor<Rect>] { [] }
        static func reduce(value: inout [Anchor<Rect>], nextValue: () -> [Anchor<Rect>]) {
            value.append(contentsOf: nextValue())
        }
    }

    func testDiffRowSelectableFlattensZeroComIntoLazyDisplayList() throws {
        try onUIThread {
            var reportedTextLayouts = 0
            var reportedAnchors = 0
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<120, id: \.self) { index in
                            HStack(spacing: 8) {
                                Group {
                                    Text("\(index + 1)")
                                        .foregroundStyle(.tertiary)
                                        .frame(width: 40, alignment: .trailing)
                                    Text("\(index + 10)")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 40, alignment: .trailing)
                                }
                                .font(.system(size: 11, weight: .light, design: .monospaced))

                                Group {
                                    Text("let row_\(index) = ").foregroundColor(.purple) + Text("navigationObserver.coreService.rootURL")
                                }
                                .font(.system(size: 14, weight: .regular, design: .monospaced))
                                .lineSpacing(6.5)
                                .padding(.leading, 8)
                                .padding(.vertical, 3.25)
                                .backgroundPreferenceValue(Text.LayoutKey.self) { layouts in
                                    let _ = { if !layouts.isEmpty { reportedTextLayouts += 1 } }()
                                    Color.clear.anchorPreference(key: DiffAnchorKey.self, value: .bounds) { [$0] }
                                }
                            }
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: 19.5)
                            .background(index % 5 == 0 ? Color.green.opacity(0.1) : Color.clear)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .backgroundPreferenceValue(DiffAnchorKey.self) { anchors in
                        let _ = { reportedAnchors = anchors.count }()
                        Color.clear
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            for _ in 0..<15 { host.step() }

            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            XCTAssertGreaterThan(lazy.mounted.count, 5, "LazyVStack should mount visible Diff rows")
            var nativeChildren: [String] = []
            @MainActor func walk(_ view: WinUIView, depth: Int) {
                if !view.isLayoutOnly || view.hasNativeHandle {
                    nativeChildren.append("\(String(repeating: "  ", count: depth))\(type(of: view)) isLayoutOnly=\(view.isLayoutOnly) hasNative=\(view.hasNativeHandle) type=\(String(describing: view.sourceElement?.type)) readsFrame=\(view.sourceElement?.readsOwnFrame ?? false)")
                }
                if let layout = view as? WinUILayoutView {
                    for item in layout.items { walk(item.view, depth: depth + 1) }
                }
            }
            for item in lazy.mounted.values {
                walk(item.view, depth: 0)
            }
            XCTAssertTrue(nativeChildren.isEmpty, "Diff rows should create zero COM views:\n" + nativeChildren.joined(separator: "\n"))
            XCTAssertGreaterThan(reportedTextLayouts, 0, "Zero-COM selectable Text must still report Text.LayoutKey via DirectWrite")
            XCTAssertGreaterThan(reportedAnchors, 0, "Zero-COM Color.clear anchorPreference must still report bounds anchors")
        }
    }

    func testClosedPopoverOnFlattenedLazyRowCreatesZeroComAndOpensAtAnchor() throws {
        try onUIThread {
            let open = State(wrappedValue: false)
            let closed = State(wrappedValue: false)
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(0..<40, id: \.self) { index in
                            HStack(spacing: 8) {
                                Text("Row \(index)")
                                    .popover(isPresented: index == 0 ? open.projectedValue : closed.projectedValue) {
                                        Text("Popover Content")
                                            .padding(.all, 8)
                                    }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            for _ in 0..<10 { host.step() }

            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            var nativeChildren: [String] = []
            @MainActor func walk(_ view: WinUIView) {
                if !view.isLayoutOnly || view.hasNativeHandle {
                    nativeChildren.append("\(type(of: view)) isLayoutOnly=\(view.isLayoutOnly) hasNative=\(view.hasNativeHandle)")
                }
                if let layout = view as? WinUILayoutView {
                    for item in layout.items { walk(item.view) }
                }
            }
            for item in lazy.mounted.values { walk(item.view) }
            XCTAssertTrue(nativeChildren.isEmpty, "Closed popovers must not force COM views on lazy rows:\n" + nativeChildren.joined(separator: "\n"))
            for popover in host.views(WinUIPopoverView.self) {
                XCTAssertFalse(popover.hasNativeHandle, "Closed WinUIPopoverView must not allocate a COM panel")
            }

            open.wrappedValue = true
            host.runtime.pump.turn()
            host.settle { host.views(WinUIPopoverView.self).contains { $0.showsCard } }
            XCTAssertTrue(host.views(WinUIPopoverView.self).contains { $0.showsCard },
                          "Opening a popover on a flattened zero-COM anchor must show its Flyout")
        }
    }

    func testAgentDialogueRowsFlattenToZeroComWithWorkingButtonsHoverAndPopover() throws {
        try onUIThread {
            var copyClicks = 0
            var hoverHistory: [Bool] = []
            let popoverOpen = State(wrappedValue: false)
            let closed = State(wrappedValue: false)
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(0..<40, id: \.self) { index in
                            if index % 2 == 0 {
                                // User bubble with GeometryReader background + selectable rich text + plain copy button
                                VStack(alignment: .trailing, spacing: 4) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        (Text("User ").bold() + Text("message #\(index)"))
                                            .backgroundPreferenceValue(Text.LayoutKey.self) { _ in
                                                Color.clear.anchorPreference(key: DiffAnchorKey.self, value: .bounds) { [$0] }
                                            }
                                    }
                                    .padding(.all, 12)
                                    .background {
                                        GeometryReader { geo in
                                            RoundedRectangle(cornerRadius: 12)
                                                .fill(Color.blue.opacity(0.1))
                                                .frame(width: geo.size.width, height: geo.size.height)
                                        }
                                    }
                                    HStack(spacing: 6) {
                                        Button {
                                            copyClicks += 1
                                        } label: {
                                            Text("Copy")
                                        }
                                        .buttonStyle(.plain)
                                        .onHover { isHover in
                                            if index == 0 { hoverHistory.append(isHover) }
                                        }
                                        Text("12:00")
                                            .font(.footnote)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            } else {
                                // Assistant message with selectable rich text + plain button + closed popover
                                VStack(alignment: .leading, spacing: 4) {
                                    (Text("Assistant ").foregroundColor(.purple) + Text("reply #\(index)"))
                                        .backgroundPreferenceValue(Text.LayoutKey.self) { _ in
                                            Color.clear.anchorPreference(key: DiffAnchorKey.self, value: .bounds) { [$0] }
                                        }
                                    HStack(spacing: 6) {
                                        Text("12:01")
                                            .font(.footnote)
                                        Button {
                                            if index == 1 { popoverOpen.wrappedValue = true }
                                        } label: {
                                            Text("Usage")
                                        }
                                        .buttonStyle(.plain)
                                        .popover(isPresented: index == 1 ? popoverOpen.projectedValue : closed.projectedValue) {
                                            Text("Token usage")
                                                .padding(.all, 8)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            for _ in 0..<12 { host.step() }

            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            XCTAssertGreaterThan(lazy.mounted.count, 5)
            var unexpectedComViews: [String] = []
            @MainActor func walk(_ view: WinUIView) {
                if !view.isLayoutOnly || view.hasNativeHandle {
                    unexpectedComViews.append("\(type(of: view)) isLayoutOnly=\(view.isLayoutOnly) hasNative=\(view.hasNativeHandle) type=\(String(describing: view.sourceElement?.type))")
                }
                if let layout = view as? WinUILayoutView {
                    for item in layout.items { walk(item.view) }
                }
            }
            for item in lazy.mounted.values { walk(item.view) }
            XCTAssertTrue(unexpectedComViews.isEmpty, "ALL AgentDialogueView views (including plain Buttons, Text, Path, GeometryReader, bubbles, closed popovers) must be 100% ZERO COM:\n" + unexpectedComViews.joined(separator: "\n"))
            XCTAssertGreaterThanOrEqual(lazy.flattenedHitTargets.count, 5, "Host LazyVStack must register flattened hit targets for Zero-COM plain buttons")

            // Verify host-routed Zero-COM plain buttons click, hover, and open popovers reliably
            let buttons = host.views(WinUIPlainButtonView.self).sorted { $0.flattenedOriginInHost.y < $1.flattenedOriginInHost.y }
            let copyButton = try XCTUnwrap(buttons.first)
            let copyCenter = Point(
                copyButton.flattenedOriginInHost.x + copyButton.laidOutFrame.width * 0.5,
                copyButton.flattenedOriginInHost.y + copyButton.laidOutFrame.height * 0.5)
            lazy.heard(.pointer(.pointerEntered, copyCenter))
            lazy.heard(.pointer(.pointerPressed, copyCenter))
            lazy.heard(.pointer(.pointerReleased, copyCenter))
            lazy.heardTap(run: 1, at: copyCenter)
            lazy.heard(.pointer(.pointerExited, Point(-10, -10)))
            host.runtime.pump.turn()
            XCTAssertEqual(copyClicks, 1, "Zero-COM Plain Button must fire action via host hit dispatch")
            XCTAssertEqual(hoverHistory, [true, false], "Zero-COM Plain Button onHover must deliver enter and exit via host hit dispatch")

            let usageButton = try XCTUnwrap(buttons.dropFirst().first)
            let usageCenter = Point(
                usageButton.flattenedOriginInHost.x + usageButton.laidOutFrame.width * 0.5,
                usageButton.flattenedOriginInHost.y + usageButton.laidOutFrame.height * 0.5)
            lazy.heard(.pointer(.pointerPressed, usageCenter))
            lazy.heard(.pointer(.pointerReleased, usageCenter))
            lazy.heardTap(run: 1, at: usageCenter)
            host.runtime.pump.turn()
            host.settle { host.views(WinUIPopoverView.self).contains { $0.showsCard } }
            XCTAssertTrue(host.views(WinUIPopoverView.self).contains { $0.showsCard },
                          "Clicking Zero-COM Usage Button with .popover must open its Flyout")
        }
    }

    private struct FlattenedToolPopoverRow: View {
        let index: Int
        let onToggle: (Int, Bool) -> Void
        @State private var isExpanded = false

        var body: some View {
            Button {
                isExpanded.toggle()
                onToggle(index, isExpanded)
            } label: {
                HStack(spacing: 6) {
                    Text("Tool row \(index)")
                }
                .padding(.vertical, 4)
                .popover(isPresented: $isExpanded) {
                    ScrollView {
                        LazyVStack(alignment: .leading) {
                            Text("Popover body \(index)")
                        }
                        .padding(.all, 12)
                    }
                    .frame(width: 240, height: 120)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
    }

    func testMultipleFlattenedPopoverButtonsInLazyVStackRemainClickableAfterOpening() throws {
        try onUIThread {
            var toggled: [(Int, Bool)] = []
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(0..<10, id: \.self) { index in
                            FlattenedToolPopoverRow(index: index) { row, open in
                                toggled.append((row, open))
                            }
                        }
                    }
                    .padding(.all, 12)
                    .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            for _ in 0..<10 { host.step() }

            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let buttons = host.views(WinUIPlainButtonView.self).sorted { $0.flattenedOriginInHost.y < $1.flattenedOriginInHost.y }
            XCTAssertGreaterThanOrEqual(buttons.count, 3)
            for button in buttons {
                XCTAssertTrue(button.isLayoutOnly && !button.hasNativeHandle, "Plain tool popover buttons in LazyVStack must stay Zero-COM")
            }

            buttons[0].setIgnoresInput(true)
            host.step()
            XCTAssertFalse(lazy.flattenedHitTargets.contains { $0.view === buttons[0] })
            buttons[0].setIgnoresInput(false)
            host.step()
            XCTAssertTrue(lazy.flattenedHitTargets.contains { $0.view === buttons[0] })

            for i in [0, 0, 1, 2, 0] {
                let center = Point(
                    buttons[i].flattenedOriginInHost.x + buttons[i].laidOutFrame.width * 0.5,
                    buttons[i].flattenedOriginInHost.y + buttons[i].laidOutFrame.height * 0.5)
                lazy.heard(.pointer(.pointerPressed, center))
                lazy.heard(.pointer(.pointerReleased, center))
                lazy.heardTap(run: 1, at: center)
                host.runtime.pump.turn()
                host.settle { host.views(WinUIPopoverView.self).contains { $0.showsCard } }
                XCTAssertEqual(toggled.last?.0, i, "Row \(i) button must fire toggle")
                XCTAssertEqual(toggled.last?.1, true, "Row \(i) button must set isExpanded = true")
                let openPopover = try XCTUnwrap(host.views(WinUIPopoverView.self).first { $0.showsCard })
                // ShowAt and Loaded can both precede Opened. Dismiss the visible card.
                host.settle { WinUIHoverHold.isStanding && swiftomniui_winui_is_attached(openPopover.presentationHandle) }
                XCTAssertTrue(WinUIHoverHold.isStanding)
                XCTAssertTrue(swiftomniui_winui_is_attached(openPopover.presentationHandle))
                openPopover.dismissAsUser()
                if swiftomniui_winui_animations_enabled() {
                    XCTAssertTrue(openPopover.showsCard, "Keep the presenter visible for its exit animation")
                }
                host.runtime.pump.turn()
                host.settle { !openPopover.showsCard }
                XCTAssertFalse(openPopover.showsCard)
                XCTAssertFalse(openPopover.isOpen, "A hidden flyout must accept the next tap as an open")
            }
        }
    }

    private struct ConditionalHoverFolderRow: View {
        @State private var isHovered = false
        var body: some View {
            Button(action: {}) {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("SwiftOmniUI")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("/C:/Users/zxs20/SwiftOmniUI/")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 38)
                .padding(.horizontal, 8)
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: 16)
                            .foregroundStyle(.black.opacity(0.1))
                    }
                }
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
                .onHover { hovering in
                    isHovered = hovering
                }
            }
            .contextMenu {
                Button("Remove", role: .destructive) {}
            }
        }
    }

    func testRecentFolderHoverConditionalBackgroundKeepsTextHostStable() throws {
        try onUIThread {
            let host = WinUIRenderer.running(room: WinUITestHost.wideRoom) {
                ScrollView {
                    LazyVStack {
                        ConditionalHoverFolderRow()
                    }
                    .padding(.all, 8)
                }
                .buttonStyle(.plain)
            }
            for _ in 0..<10 { host.step() }

            let labels = host.views(WinUILabelView.self)
            XCTAssertEqual(labels.count, 2)
            let beforeHosts = labels.map { $0.nearestNativeHost.map(ObjectIdentifier.init) }
            let beforeLayoutOnly = labels.map(\.isLayoutOnly)
            let hoverView = try XCTUnwrap(host.views(WinUILayoutView.self).first { $0.sourceElement?.events[.pointerEntered] != nil })
            let textHost = try XCTUnwrap(labels[0].nearestNativeHost)

            hoverView.heard(.pointer(.pointerEntered, .zero))
            host.runtime.pump.turn()
            let midHosts = labels.map { $0.nearestNativeHost.map(ObjectIdentifier.init) }
            let midLayoutOnly = labels.map(\.isLayoutOnly)
            let paths = host.views(WinUIPathView.self)
            for _ in 0..<5 { host.step() }
            let afterHosts = labels.map { $0.nearestNativeHost.map(ObjectIdentifier.init) }

            XCTAssertEqual(beforeHosts, midHosts, "Hovering a row with conditional .background must not reparent text labels to a different native DisplayLayer host")
            XCTAssertEqual(beforeHosts, afterHosts, "Hovering must keep text labels on the same native DisplayLayer host after layout")
            XCTAssertEqual(beforeLayoutOnly, midLayoutOnly, "Text labels must not flip isLayoutOnly on hover")
            XCTAssertTrue(textHost is WinUILazyView, "RecentFolder row with .contextMenu inside LazyVStack should flatten directly onto WinUILazyView")
            XCTAssertTrue(hoverView.isLayoutOnly && !hoverView.hasNativeHandle, "RecentFolder row with .contextMenu inside LazyVStack must stay Zero-COM")
            XCTAssertEqual(paths.count, 1)
            for path in paths {
                XCTAssertTrue(path.isLayoutOnly, "Hover background RoundedRectangle should stay GPU-flattened")
                XCTAssertFalse(path.hasNativeHandle, "Hover background RoundedRectangle must not allocate a native COM handle via setZIndex")
            }

            // Exit hover and verify the text host remains stable with zero reparenting.
            hoverView.heard(.pointer(.pointerExited, .zero))
            host.runtime.pump.turn()
            let exitHosts = labels.map { $0.nearestNativeHost.map(ObjectIdentifier.init) }
            for _ in 0..<5 { host.step() }
            let afterExitHosts = labels.map { $0.nearestNativeHost.map(ObjectIdentifier.init) }
            XCTAssertEqual(beforeHosts, exitHosts)
            XCTAssertEqual(beforeHosts, afterExitHosts)
            XCTAssertTrue(hoverView.isLayoutOnly && !hoverView.hasNativeHandle, "RecentFolder row must remain Zero-COM after hover exit")
        }
    }

    func testAgentDialogueInlineImageBaselineAndOversizedTiledDisplayLayerRenderZeroCom() throws {
        try onUIThread {
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 960, height: 800)) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(0..<160, id: \.self) { idx in
                            (Text("段落 \(idx)：").bold()
                             + Text("内联图标与基线偏移应完全通过 DirectWrite GPU 绘制，不回退 RichTextBlock ")
                             + Text(Image(systemName: "\u{E943}")).baselineOffset(-2)
                             + Text(" WinSpeechRecognizer.cpp").foregroundStyle(Color("#2563EB")))
                                .padding(.vertical, 4)
                        }
                    }
                    .padding(16)
                }
            }
            for _ in 0..<15 { host.step() }

            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let labels = host.views(WinUILabelView.self)
            XCTAssertGreaterThan(labels.count, 10)
            for label in labels {
                XCTAssertTrue(label.isLayoutOnly, "Inline-image + baselineOffset Text must remain isLayoutOnly")
                XCTAssertFalse(label.hasNativeHandle, "Inline-image + baselineOffset Text must not allocate a native RichTextBlock COM handle")
            }

            // Scroll well past 2048 DIP (> 4096 physical pixels at 200% DPI) and verify
            // the fixed-coordinate 512 DIP tiled DisplayLayer paints real ink on the visible row
            // AND survives a full XAML UpdateLayout() pass inside tileContainer (Canvas).
            scroll.scroller.move(to: Point(0, 2600))
            for _ in 0..<12 { host.step() }
            swiftomniui_winui_update_layout(scroll.handle)
            let visibleOffset = scroll.scroller.standing.offset.y
            XCTAssertGreaterThan(visibleOffset, 2400)
            let targetLabel = try XCTUnwrap(host.views(WinUILabelView.self).first { label in
                guard let offset = label.layoutOffset(relativeTo: lazy) else { return false }
                return offset.y >= visibleOffset + 40 && offset.y <= visibleOffset + 400
            })
            let frame = targetLabel.laidOutFrame
            XCTAssertGreaterThan(frame.width, 40)
            XCTAssertGreaterThan(frame.height, 12)
            let samplePoints = stride(from: 2.0, to: min(frame.height - 1, 22), by: 2).flatMap { y in
                stride(from: 2.0, to: min(frame.width - 1, 120), by: 4).map { x in (x, y) }
            }
            XCTAssertTrue(targetLabel.pixels(at: samplePoints).contains { ($0 >> 24) != 0 },
                          "Tiled GPU DisplayLayer must paint non-blank text/glyph ink past 2400 DIP (>4096px at 200% DPI)")
            // Also sample through the outer ScrollView (rendering tileContainer Canvas -> TileSlot Borders)
            // after UpdateLayout(), ensuring Canvas::ArrangeOverride never collapses TileSlot borders to 0x0.
            let scrollSamples = stride(from: 40.0, to: 360.0, by: 6).flatMap { y in
                stride(from: 24.0, to: 220.0, by: 6).map { x in (x, y) }
            }
            XCTAssertTrue(scroll.pixels(at: scrollSamples).contains { ($0 >> 24) != 0 },
                          "Outer ScrollView must composite non-blank tiled DisplayLayer pixels after UpdateLayout()")
        }
    }

    func testContextMenuInsideLazyVStackStaysZeroComAndDispatchesOnRightClick() throws {
        try onUIThread {
            var clickedRows: [Int] = []
            var stagedRows: [Int] = []
            let host = WinUIRenderer.running(reducesMotion: true, room: WinUITestHost.wideRoom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(0..<6, id: \.self) { index in
                            Button {
                                clickedRows.append(index)
                            } label: {
                                HStack {
                                    Text("ChangedFile_\(index).swift")
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Stage \(index)") {
                                    stagedRows.append(index)
                                }
                            }
                        }
                    }
                    .padding(.all, 8)
                }
            }
            for _ in 0..<10 { host.step() }

            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let buttons = host.views(WinUIPlainButtonView.self)
            XCTAssertEqual(buttons.count, 6)
            for button in buttons {
                XCTAssertTrue(button.isLayoutOnly, "LazyVStack Button with .contextMenu must stay Zero-COM")
                XCTAssertFalse(button.hasNativeHandle, "LazyVStack Button with .contextMenu must not allocate a native COM handle")
                XCTAssertTrue(button.hasFlattenedContextMenu, "Zero-COM row with .contextMenu must record flattenedContextMenu")
            }
            XCTAssertTrue(lazy.effectiveNativeContextMenuHearing, "WinUILazyView host must listen for ContextRequested when flattened rows have .contextMenu")

            // Left-click row 2 via flattened tap routing
            let targetButton = buttons[2]
            let targetOffset = try XCTUnwrap(targetButton.layoutOffset(relativeTo: lazy))
            let tapPoint = Point(x: targetOffset.x + 20, y: targetOffset.y + 10)
            lazy.heardTap(run: 1, at: tapPoint)
            host.step()
            XCTAssertEqual(clickedRows, [2], "Left-clicking a Zero-COM row with .contextMenu must still trigger its Button action")

            // Right-click row 2 via flattened ContextRequested routing and invoke menu item 0
            lazy.heardContextRequested(at: tapPoint)
            host.step()
            XCTAssertTrue(targetButton.isLayoutOnly, "Opening flattened .contextMenu must keep the row Zero-COM")
            XCTAssertFalse(targetButton.hasNativeHandle, "Opening flattened .contextMenu must not materialize a native COM handle on the row")
            targetButton.menuChosen(0)
            host.step()
            XCTAssertEqual(stagedRows, [2], "Choosing an item from a Zero-COM .contextMenu must dispatch to the target row's action")
        }
    }

    private struct GitChangeHoverBackground: ViewModifier {
        let onChanged: (Bool) -> Void
        @State private var isHovered = false

        func body(content: Content) -> some View {
            content
                .background {
                    Capsule()
                        .foregroundStyle(Color("#FF0000"))
                        .opacity(isHovered ? 0.05 : 0.000001)
                }
                .onHover { hover in
                    isHovered = hover
                    onChanged(hover)
                }
        }
    }

    private struct GitChangeHoverMenuRow: View {
        let title: String
        let onOpen: () -> Void
        let onStage: () -> Void
        let onDiscard: () -> Void
        let onIgnore: () -> Void
        var onToolsHover: (Bool) -> Void = { _ in }
        var onBackgroundHover: (Bool) -> Void = { _ in }
        @State private var isHovered = false

        var body: some View {
            Button {
                onOpen()
            } label: {
                HStack {
                    Text(title)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if isHovered {
                        Button {
                            onStage()
                        } label: {
                            Text("+")
                        }
                        .buttonStyle(.plain)

                        Menu {
                            Button("确认撤销", role: .destructive) {
                                onDiscard()
                            }
                        } label: {
                            Text("↩")
                        }
                        .menuIndicator(.hidden)
                        .buttonStyle(.plain)
                    } else {
                        Text("M")
                    }
                }
                .frame(height: 28)
                .padding(.horizontal, 8)
                .modifier(GitChangeHoverBackground(onChanged: onBackgroundHover))
                .contentShape(Rectangle())
            }
            .contextMenu {
                Button("添加到 .gitignore") {
                    onIgnore()
                }
            }
            .onHover { hover in
                isHovered = hover
                onToolsHover(hover)
            }
        }
    }

    func testGitChangeRowHoveringWithInnerMenuStaysZeroComAndClickable() throws {
        try onUIThread {
            var openedCount = 0
            var stagedCount = 0
            var ignoredCount = 0
            let host = WinUIRenderer.running(reducesMotion: true, room: WinUITestHost.wideRoom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        GitChangeHoverMenuRow(
                            title: "GitCoreService.swift",
                            onOpen: { openedCount += 1 },
                            onStage: { stagedCount += 1 },
                            onDiscard: {},
                            onIgnore: { ignoredCount += 1 }
                        )
                    }
                    .padding(.all, 8)
                }
                .buttonStyle(.plain)
            }
            for _ in 0..<10 { host.step() }

            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let rowButton = try XCTUnwrap(host.views(WinUIPlainButtonView.self).first)
            XCTAssertTrue(rowButton.isLayoutOnly && !rowButton.hasNativeHandle, "GitChangeRowView must start Zero-COM")

            // Hover the row (mounts inner '+' Button and '↩' Menu)
            let rowOffset = try XCTUnwrap(rowButton.layoutOffset(relativeTo: lazy))
            let rowClickPoint = Point(x: rowOffset.x + 40, y: rowOffset.y + 14)
            lazy.heard(.pointer(.pointerMoved, rowClickPoint))
            for _ in 0..<6 { host.step() }

            XCTAssertEqual(host.views(WinUIMenuButtonView.self).count, 1, "Hovering GitChangeRowView must mount the discard Menu")
            XCTAssertTrue(rowButton.isLayoutOnly && !rowButton.hasNativeHandle, "Mounting inner Menu on hover must NOT flip GitChangeRowView out of Zero-COM")

            // Move 2px inside the row and press/tap: must stay hovered and open comparison
            lazy.heard(.pointer(.pointerMoved, Point(x: rowClickPoint.x + 2, y: rowClickPoint.y)))
            host.step()
            XCTAssertEqual(host.views(WinUIMenuButtonView.self).count, 1, "Moving inside hovered row must not emit a bogus pointerExited")
            lazy.heard(.pointer(.pointerPressed, rowClickPoint))
            lazy.heard(.pointer(.pointerReleased, rowClickPoint))
            lazy.heardTap(run: 1, at: rowClickPoint)
            host.step()
            XCTAssertEqual(openedCount, 1, "Clicking hovered GitChangeRowView must trigger row openComparison")
            XCTAssertEqual(stagedCount, 0)

            // Click the inner '+' button: must trigger stage and NOT bubble to row openComparison
            let stageButton = try XCTUnwrap(host.views(WinUIPlainButtonView.self).first { $0 !== rowButton })
            let stageOffset = try XCTUnwrap(stageButton.layoutOffset(relativeTo: lazy))
            let stagePoint = Point(x: stageOffset.x + 4, y: stageOffset.y + 6)
            lazy.heardTap(run: 1, at: stagePoint)
            host.step()
            XCTAssertEqual(stagedCount, 1, "Clicking inner '+' button must trigger stage")
            XCTAssertEqual(openedCount, 1, "Clicking inner '+' button must not also trigger row click")

            // Right-click the hovered row: must still dispatch flattened .contextMenu
            lazy.heardContextRequested(at: rowClickPoint)
            host.step()
            rowButton.menuChosen(0)
            host.step()
            XCTAssertEqual(ignoredCount, 1)
            XCTAssertTrue(rowButton.isLayoutOnly && !rowButton.hasNativeHandle)
        }
    }

    func testGitChangeRowsMoveHoverToolsAndBackgroundTogetherBeforeAndAfterScrolling() throws {
        try onUIThread {
            var tools: [Int: [Bool]] = [:]
            var backgrounds: [Int: [Bool]] = [:]
            let host = WinUIRenderer.running() {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(0..<80, id: \.self) { row in
                            GitChangeHoverMenuRow(
                                title: "Row \(row)", onOpen: {}, onStage: {}, onDiscard: {}, onIgnore: {},
                                onToolsHover: { tools[row, default: []].append($0) },
                                onBackgroundHover: { backgrounds[row, default: []].append($0) }
                            )
                        }
                        .transition(.blur.combined(with: .offset(y: -48)))
                    }
                    .padding(.all, 8)
                }
                .buttonStyle(.plain)
            }
            for _ in 0..<10 { host.step() }
            let lazy = try XCTUnwrap(host.views(WinUILazyView.self).first)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            let window = try XCTUnwrap(host.window)
            let restore = try WinUITestHost.raiseForPresentedPixels(window)
            defer { restore() }
            var visited: Set<Int> = []
            for target in [0.0, 360.0] {
                scroll.scroller.move(to: Point(0, target))
                for _ in 0..<10 { host.step() }
                let offset = scroll.scroller.standing.offset.y
                if target == 0 {
                    XCTAssertEqual(offset, 0, accuracy: 1)
                } else {
                    XCTAssertGreaterThan(offset, 240)
                }
                let visible = host.views(WinUIPlainButtonView.self).compactMap { button -> (Int, Point)? in
                    guard let label = button.sourceElement?.first(type: .text)?.string(.text), label.hasPrefix("Row "),
                          let row = Int(label.dropFirst(4)), let origin = button.layoutOffset(relativeTo: lazy),
                          origin.y >= offset + 24, origin.y < offset + min(150, scroll.laidOutFrame.height) else { return nil }
                    return (row, Point(origin.x + 100, origin.y + button.laidOutFrame.height / 2))
                }.sorted { $0.1.y < $1.1.y }
                let rows = visible.prefix(2).map(\.0)
                XCTAssertEqual(rows.count, 2)
                guard rows.count == 2 else { return }
                XCTAssertTrue(visited.isDisjoint(with: rows), "Scrolling must expose different rows")
                visited.formUnion(rows)
                let points = visible.prefix(2).map { ($0.1.x, $0.1.y) }
                let lazyOrigin = try XCTUnwrap(lazy.layoutOffset(relativeTo: scroll))
                let idle = lazy.pixels(at: points)
                let samples = points.map { ($0.0 + lazyOrigin.x, $0.1 + lazyOrigin.y - offset) }
                var idlePresented: [UInt32] = []
                host.settle {
                    idlePresented = scroll.presentedPixels(at: samples, in: window)
                    return idlePresented.count == 2
                }
                XCTAssertEqual(idlePresented.count, 2, "The test window must be unobscured at \(samples)")
                guard idlePresented.count == 2 else { return }

                for (index, row) in rows.enumerated() {
                    let (x, y) = points[index]
                    lazy.heard(.pointer(.pointerMoved, Point(x, y - 1)))
                    host.runtime.pump.turn()
                    host.frame()
                    XCTAssertEqual(tools[row], [true])
                    XCTAssertEqual(backgrounds[row], [true])
                    let current = lazy.pixels(at: points)
                    XCTAssertNotEqual(current[index], idle[index], "Row \(row) must paint the capsule on the first rendered frame")
                    XCTAssertEqual(current[1 - index], idle[1 - index], "The other row must not have a painted hover capsule")
                    var presented: [UInt32] = []
                    host.settle {
                        presented = scroll.presentedPixels(at: samples, in: window)
                        return presented.count == 2 && presented[index] != idlePresented[index]
                            && presented[1 - index] == idlePresented[1 - index]
                    }
                    XCTAssertEqual(presented.count, 2)
                    if presented.count == 2 {
                        XCTAssertNotEqual(presented[index], idlePresented[index], "The capsule must reach the desktop compositor")
                        XCTAssertEqual(presented[1 - index], idlePresented[1 - index])
                    }

                    lazy.heard(.pointer(.pointerMoved, Point(x, y)))
                    host.step()
                    XCTAssertEqual(tools[row], [true], "A small move inside the row must not emit a second enter")
                    XCTAssertEqual(backgrounds[row], [true])
                }
                lazy.heard(.pointer(.pointerExited, Point(-1, -1)))
                host.runtime.pump.turn()
                host.frame()
                XCTAssertEqual(lazy.pixels(at: points), idle)
                host.settle { scroll.presentedPixels(at: samples, in: window) == idlePresented }
                XCTAssertEqual(scroll.presentedPixels(at: samples, in: window), idlePresented)
            }
            XCTAssertEqual(tools, Dictionary(uniqueKeysWithValues: visited.map { ($0, [true, false]) }))
            XCTAssertEqual(backgrounds, tools)
        }
    }

    func testSingleLineTruncationModesAndWidthExpansionNoStaleCache() throws {
        try onUIThread {
            let boxWidth = State(wrappedValue: 220.0)
            let sample = "fix: ObservableUndoManager 的通知回调显式按主 actor 执行"
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 640, height: 320)) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(sample)
                        .lineLimit(1)
                        .frame(width: boxWidth.wrappedValue, alignment: .leading)
                    Text(sample)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .frame(width: boxWidth.wrappedValue, alignment: .leading)
                    Text(sample)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(width: boxWidth.wrappedValue, alignment: .leading)
                }
                .padding(.all, 16)
            }
            host.settle { host.views(WinUILabelView.self).count == 3 }
            host.frame()
            host.step()

            let labels = host.views(WinUILabelView.self).sorted { $0.origin.y < $1.origin.y }
            XCTAssertEqual(labels.count, 3)
            XCTAssertEqual(labels[0].writtenTruncation, 0, "default single-line truncation must be tail (0)")
            XCTAssertEqual(labels[1].writtenTruncation, 1, ".truncationMode(.head) must set truncation=1")
            XCTAssertEqual(labels[2].writtenTruncation, 2, ".truncationMode(.middle) must set truncation=2")
            for label in labels {
                XCTAssertTrue(label.isLayoutOnly && !label.hasNativeHandle, "truncated labels must stay zero-COM GPU rendered")
                XCTAssertEqual(label.laidOutFrame.width, 220, accuracy: 2)
            }

            // Expand width so the full string fits: previously, the trimmed 220px layout
            // poisoned `singleLineLeading` and kept rendering the stale narrow truncated text!
            boxWidth.wrappedValue = 560.0
            host.runtime.pump.turn()
            host.step()
            host.frame()
            host.step()

            let expanded = host.views(WinUILabelView.self).sorted { $0.origin.y < $1.origin.y }
            XCTAssertEqual(expanded.count, 3)
            for label in expanded {
                XCTAssertGreaterThan(label.laidOutFrame.width, 320, "widened label must expand beyond the previous trimmed width")
            }

            // Verify pixels on the tail-truncated row paint ink past x=300 (well beyond the old 220px trim point).
            let container = try XCTUnwrap(host.views(WinUILayoutView.self).first { !$0.isLayoutOnly && $0.hasNativeDisplayList })
            let tailLabel = expanded[0]
            let midY = tailLabel.origin.y + tailLabel.laidOutFrame.height * 0.5
            let probePoints = stride(from: 260.0, through: 360.0, by: 4.0).map { (tailLabel.origin.x + $0, midY) }
            let pixels = container.pixels(at: probePoints)
            XCTAssertTrue(
                pixels.contains { ($0 & 0xFF00_0000) != 0 && $0 != 0xFFFF_FFFF && $0 != 0x0000_0000 },
                "widened single-line label must paint full characters past the old 220px truncation boundary (no stale trimmed cache)")
        }
    }

    private struct DiamondClipShape: Shape {
        func path(in rect: Rect) -> Path {
            var p = Path()
            p.move(to: Point(x: rect.width * 0.5, y: 0))
            p.addLine(to: Point(x: rect.width, y: rect.height * 0.5))
            p.addLine(to: Point(x: rect.width * 0.5, y: rect.height))
            p.addLine(to: Point(x: 0, y: rect.height * 0.5))
            p.closeSubpath()
            return p
        }
    }

    func testFlattenedGPUClipShapesAllClipAccurately() throws {
        try onUIThread {
            let blue: UInt32 = 0xFF00_00FF
            let red: UInt32 = 0xFFFF_0000
            let green: UInt32 = 0xFF00_FF00
            let host = WinUIRenderer.running(reducesMotion: true) {
                VStack(alignment: .leading, spacing: 10) {
                    // 1. Capsule (e.g. progress bar)
                    HStack(spacing: 0) {
                        Rectangle().fill(Color("#FF0000"))
                        Rectangle().fill(Color("#00FF00"))
                    }
                    .frame(width: 120, height: 40)
                    .clipShape(Capsule())

                    // 2. Circle
                    HStack(spacing: 0) {
                        Rectangle().fill(Color("#FF0000"))
                    }
                    .frame(width: 60, height: 60)
                    .clipShape(Circle())

                    // 3. UnevenRoundedRectangle (TL & BR rounded 24, TR & BL sharp 0)
                    HStack(spacing: 0) {
                        Rectangle().fill(Color("#FF0000"))
                    }
                    .frame(width: 60, height: 60)
                    .clipShape(UnevenRoundedRectangle(
                        topLeadingRadius: 24,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 24,
                        topTrailingRadius: 0,
                        style: .circular))

                    // 4. Custom Path clip (Diamond)
                    HStack(spacing: 0) {
                        Rectangle().fill(Color("#FF0000"))
                    }
                    .frame(width: 60, height: 60)
                    .clipShape(DiamondClipShape())
                }
                .padding(.all, 10)
                .background(Color("#0000FF"))
                .frame(width: 200, height: 300)
            }
            host.frame()
            host.step()
            host.frame()

            let root = try XCTUnwrap(host.views(WinUILayoutView.self).first { !$0.isLayoutOnly && $0.hasNativeDisplayList })
            let clippedStacks = host.views(WinUIStackView.self).filter { $0.axis == .horizontal }
                .sorted { $0.flattenedOriginInHost.y < $1.flattenedOriginInHost.y }
            XCTAssertEqual(clippedStacks.count, 4)
            for stack in clippedStacks {
                XCTAssertTrue(stack.isLayoutOnly && !stack.hasNativeHandle,
                              "pure GPU clipped container must stay zero-COM flattened")
            }

            // 1. Capsule: corner clipped to blue, left interior red, right interior green
            let cap = clippedStacks[0].flattenedOriginInHost
            XCTAssertEqual(root.pixels(at: [
                (cap.x + 2, cap.y + 2),
                (cap.x + 25, cap.y + 20),
                (cap.x + 95, cap.y + 20),
                (cap.x + 118, cap.y + 38),
            ]), [blue, red, green, blue], "Capsule GPU clip must round all four corners")

            // 2. Circle: corner clipped to blue, center red
            let cir = clippedStacks[1].flattenedOriginInHost
            XCTAssertEqual(root.pixels(at: [
                (cir.x + 3, cir.y + 3),
                (cir.x + 30, cir.y + 30),
                (cir.x + 57, cir.y + 57),
            ]), [blue, red, blue], "Circle GPU clip must clip corners outside circle")

            // 3. UnevenRoundedRectangle: TL & BR blue, TR & BL red
            let uneven = clippedStacks[2].flattenedOriginInHost
            XCTAssertEqual(root.pixels(at: [
                (uneven.x + 2, uneven.y + 2),
                (uneven.x + 58, uneven.y + 2),
                (uneven.x + 2, uneven.y + 58),
                (uneven.x + 58, uneven.y + 58),
            ]), [blue, red, red, blue], "UnevenRoundedRectangle GPU clip must respect per-corner radii")

            // 4. Custom Path (Diamond): corners blue, center red
            let dia = clippedStacks[3].flattenedOriginInHost
            XCTAssertEqual(root.pixels(at: [
                (dia.x + 4, dia.y + 4),
                (dia.x + 30, dia.y + 30),
                (dia.x + 56, dia.y + 56),
            ]), [blue, red, blue], "Custom Path GPU clip must clip to diamond geometry")
        }
    }

    /// Mirrors `AgentDialogueView`: a composed `ForEach` view with a custom
    /// `Hashable & CustomStringConvertible` enum ID plus a trailing `Color.clear`
    /// spacer inside `LazyVStack`. `onLazyVisibleItemsChange` must report unwrapped
    /// public IDs (never `"AnyHashable(...)"` or `"0."`-prefixed internal tokens)
    /// and update as the user scrolls from top to middle/bottom.
    func testLazyVisibleItemsChangeUnwrapsScopedCustomIDsAndTracksBottomVisibleItem() throws {
        try onUIThread {
            enum RowID: Hashable, CustomStringConvertible, Sendable {
                case turn(Int)
                case snapshotRow(Int, Int)

                var description: String {
                    switch self {
                    case .turn(let n): "turn-\(n)"
                    case .snapshotRow(let n, let r): "turn-\(n)#r\(r)"
                    }
                }
            }
            struct Row: Identifiable {
                let id: RowID
                let title: String
            }
            struct ComposedList: View {
                let rows: [Row]
                var body: some View {
                    ForEach(rows) { row in
                        Text(row.title)
                            .frame(height: 80, alignment: .leading)
                    }
                }
            }

            var rows: [Row] = []
            for i in 0..<40 {
                rows.append(Row(id: i % 3 == 1 ? .snapshotRow(i / 3, i) : .turn(i), title: "Row \(i)"))
            }
            final class ReportedHolder {
                var value: [String] = []
            }
            let reported = ReportedHolder()
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 500, height: 320)) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ComposedList(rows: rows)
                        Color.clear.frame(height: 128)
                    }
                    .onLazyVisibleItemsChange { ids in
                        reported.value = ids
                    }
                }
            }
            host.settle { !reported.value.isEmpty }

            let topIDs = reported.value
            XCTAssertFalse(topIDs.isEmpty, "visible items must be reported on initial mount")
            XCTAssertFalse(topIDs.contains { $0.contains("AnyHashable") },
                           "visible IDs must never contain AnyHashable(...) wrapper: \(topIDs)")
            XCTAssertEqual(topIDs.first, "turn-0", "first visible ID must be clean public ID without segment prefix: \(topIDs)")
            XCTAssertTrue(topIDs.contains("turn-0#r1"), "snapshot row ID must be preserved cleanly: \(topIDs)")

            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)
            scroll.scroller.move(to: Point(0, 1600))
            host.settle { reported.value != topIDs && reported.value.contains { $0.hasPrefix("turn-2") } }
            let midIDs = reported.value
            XCTAssertFalse(midIDs.contains("turn-0"), "scrolled visible IDs must reflect the new viewport: \(midIDs)")
            XCTAssertFalse(midIDs.contains { $0.contains("AnyHashable") }, "scrolled visible IDs must remain unwrapped: \(midIDs)")
        }
    }

    func testAnimatedDialogueReplyKeepsTimestampAndSummaryBelowAllParagraphs() throws {
        try onUIThread {
            struct ReplyMarkdown: View {
                let paragraphs: [String]

                var body: some View {
                    ForEach(paragraphs.indices, id: \.self) { index in
                        (Text(paragraphs[index].prefix(8)) + Text(paragraphs[index].dropFirst(8)).bold())
                            .backgroundPreferenceValue(Text.LayoutKey.self) { _ in Color.clear }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .foregroundStyle(.primary)
                }
            }

            let paragraphs = [
                "Paragraph one reports which files are changed and confirms that the implementation has been configured and verified in a clean workspace.",
                "Paragraph two documents the exact order of operations and the changes still pending before the requested release can be prepared.",
                "Paragraph three notes that no unrelated work was changed and that the verification results are ready for the final review."
            ]
            let stamp = "22:54"
            let summary = "Updated 6 files"
            let eventTransition = AnyTransition.blur.combined(with: .offset(x: -48, y: 80))

            for startsWithTool in [false, true] {
                let phase = State(wrappedValue: 0)
                let host = WinUIRenderer.running(room: LayoutSize(width: 540, height: 520)) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach((startsWithTool ? [-1] : []) + (phase.wrappedValue > 0 ? [0] : [])
                                    + (phase.wrappedValue > 1 ? [1] : []), id: \.self) { event in
                                switch event {
                                case -1:
                                    Text("Tool completed")
                                        .transition(eventTransition)
                                case 0:
                                    ReplyMarkdown(paragraphs: startsWithTool && phase.wrappedValue < 3
                                                  ? Array(paragraphs.prefix(1)) : paragraphs)
                                        .transition(eventTransition)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    HStack {
                                        Text(stamp)
                                        Button("Copy") {}.buttonStyle(.plain)
                                    }
                                    .font(.footnote)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.bottom, 8)
                                    .transition(eventTransition)
                                default:
                                    VStack(alignment: .leading) {
                                        Text(summary)
                                        Text("Undo changes")
                                    }
                                    .transition(eventTransition)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            Color.clear.frame(height: 128)
                        }
                        .padding(.all, 16)
                        .padding(.horizontal, 16)
                        .lineSpacing(12)
                        .animation(.snappy, value: phase.wrappedValue)
                    }
                }

                @MainActor func absoluteTop(_ view: WinUIView) -> Double {
                    var top = view.placed?.y ?? 0
                    var parent = view.placingLayout
                    while let current = parent {
                        top += current.placed?.y ?? 0
                        parent = current.placingLayout
                    }
                    return top
                }

                @MainActor func verticalBounds(_ label: WinUILabelView) -> (top: Double, bottom: Double)? {
                    guard let placement = label.placed, placement.height > 0 else { return nil }
                    let top = absoluteTop(label)
                    var clipTop = -Double.infinity
                    var clipBottom = Double.infinity
                    var parent = label.placingLayout
                    while let current = parent {
                        if current.box.clips,
                           let frame = current.placed {
                            let ancestorTop = absoluteTop(current)
                            clipTop = max(clipTop, ancestorTop)
                            clipBottom = min(clipBottom, ancestorTop + frame.height)
                        }
                        parent = current.placingLayout
                    }
                    let visibleTop = max(top, clipTop)
                    let visibleBottom = min(top + placement.height, clipBottom)
                    guard visibleBottom > visibleTop + 0.5 else { return nil }
                    return (visibleTop, visibleBottom)
                }

                for _ in 0..<8 { host.step() }
                XCTAssertFalse(host.views(WinUILabelView.self).contains { $0.text == stamp })
                for step in 1...(startsWithTool ? 3 : 2) {
                    phase.wrappedValue = step
                    let expectedParagraphs = startsWithTool && step < 3 ? 1 : 3
                    let expected = Array(paragraphs.prefix(expectedParagraphs)) + [stamp] + (step > 1 ? [summary] : [])
                    var samples = 0
                    for frame in 0..<30 {
                        host.step()
                        host.frame()
                        let labels = host.views(WinUILabelView.self)
                        let bounds = expected.compactMap { text in
                            labels.first { $0.text == text }.flatMap(verticalBounds)
                        }
                        guard bounds.count == expected.count else { continue }
                        samples += 1
                        for (index, pair) in zip(bounds, bounds.dropFirst()).enumerated() {
                            XCTAssertLessThanOrEqual(pair.0.bottom, pair.1.top + 0.5,
                                                     "tool=\(startsWithTool) phase=\(step) frame=\(frame): \(expected[index]) ends at \(pair.0.bottom), next starts at \(pair.1.top)")
                        }
                    }
                    XCTAssertGreaterThan(samples, 10, "The dynamically published paragraphs, timestamp and summary must all be laid out")
                    for _ in 0..<12 { host.step(); host.frame() }
                    let settledLabels = host.views(WinUILabelView.self)
                    let settled = expected.compactMap { text in
                        settledLabels.first { $0.text == text }.flatMap(verticalBounds)
                    }
                    XCTAssertEqual(settled.count, expected.count, "settled reply must show every paragraph, timestamp and summary")
                    for (index, pair) in zip(settled, settled.dropFirst()).enumerated() {
                        XCTAssertLessThanOrEqual(pair.0.bottom, pair.1.top + 0.5,
                                                 "settled tool=\(startsWithTool) phase=\(step): \(expected[index]) ends at \(pair.0.bottom), next starts at \(pair.1.top)")
                    }
                }
            }
        }
    }

    func testMarkdownWrappedParagraphWithLineSpacingDoesNotClipBottomLine() throws {
        try onUIThread {
            let box = LineSpacingClipBox()
            struct BubbleHost: View {
                let box: LineSpacingClipBox
                let p1a = "The worktree contains a very large set of changes, including widespread replacement of SPDX copyright and license headers, WinUI implementation changes, and a new untracked "
                let p1b = "GlassEffect.swift"
                let p1c = ". I couldn't safely separate and review these into atomic commits with the available Git tools; in particular, I also cannot read the untracked file's contents or safely split changes."
                let p2 = "The worktree remains unchanged. Please confirm whether the SPDX header replacements are intentional, and provide the intended grouping or make the untracked file available for review."
                var body: some View {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 12) {
                                (box.step == 0
                                    ? (Text("The worktree contains ") + Text("initial").font(.system(.body, design: .monospaced)))
                                    : (Text(p1a) + Text(p1b).font(.system(.body, design: .monospaced)) + Text(p1c)))
                                    .backgroundPreferenceValue(Text.LayoutKey.self) { _ in Color.clear }
                                (box.step == 0
                                    ? (Text("The worktree remains ") + Text("unchanged.").bold())
                                    : (Text(p2) + Text(" Thanks.").bold()))
                                    .backgroundPreferenceValue(Text.LayoutKey.self) { _ in Color.clear }
                            }
                            .padding(EdgeInsets(top: 10, leading: 16, bottom: 15, trailing: 16))
                            .background {
                                GeometryReader { geo in
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(Color.white)
                                        .frame(width: geo.size.width, height: geo.size.height)
                                }
                            }
                            .padding(.trailing, 48)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.all, 16)
                        .padding(.horizontal, 16)
                        .lineSpacing(12)
                    }
                }
            }
            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 900, height: 600)) {
                BubbleHost(box: box)
            }
            for _ in 0..<8 { host.step() }
            let initialLabels = host.views(WinUILabelView.self)
            XCTAssertEqual(initialLabels.count, 2)
            let initialHeights = try initialLabels.map { try XCTUnwrap($0.placed).height }

            box.step = 1
            for _ in 0..<12 { host.step() }
            let labels = host.views(WinUILabelView.self)
            XCTAssertEqual(labels.count, 2)
            for (idx, label) in labels.enumerated() {
                let placed = try XCTUnwrap(label.placed)
                let remeasured = label.measure(width: placed.width, height: nil)
                XCTAssertGreaterThan(
                    placed.height, initialHeights[idx],
                    "Streaming rich-text runs in Label[\(idx)] must grow placed height from \(initialHeights[idx])"
                )
                XCTAssertGreaterThanOrEqual(
                    placed.height + 0.5, remeasured.height,
                    "Label[\(idx)] placed height \(placed.height) < remeasured \(remeasured.height) at width \(placed.width)"
                )
            }
        }
    }

    func testSidebarResizeWrapAndRestoreAndStreamingNeverClipLineSpacedMarkdown() throws {
        try onUIThread {
            let box = LineSpacingClipBox()
            let p1Full = "我们已在 Markdown 的代码引用和对话引用中，为图标与文字加了一点间距，系统符号现在沿用文字的蓝色，文字和彩色文件图标保持原样。"
            let p2Full = "我们也为图标和标题接入了同一个点击目标。点击文件引用会打开对应文件，点击对话引用会进入对应会话，跨项目对话会在所属项目窗口打开。复制时仍保留引用原文。"
            let p3Full = "我们已通过 Swift 语法检查。运行 Markdown 测试时，SwiftOmniUI 依赖编译失败，尚未验证实际点击效果。"
            let streamSteps = [
                "正在分析变更",
                "正在分析变更：当前工作区包含多个模块的修改",
                "正在分析变更：当前工作区包含多个模块的修改，我们将按模块整理 commit 方案并逐项确认改动范围与测试覆盖情况。",
                "正在分析变更：当前工作区包含多个模块的修改，我们将按模块整理 commit 方案并逐项确认改动范围与测试覆盖情况。另外检测到若干未跟踪文件，将在确认后再决定是否纳入本次提交记录中。",
            ]

            struct DialogueHost: View {
                let box: LineSpacingClipBox
                let p1: String
                let p2: String
                let p3: String
                let streamSteps: [String]
                @State private var visibility = NavigationSplitViewVisibility.all
                var body: some View {
                    NavigationSplitView(columnVisibility: $visibility) {
                        VStack {
                            Text("Sidebar")
                        }
                        .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 600)
                    } detail: {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 12) {
                                // Exact InlineContentView + MakeTextSelectable (GPU flattened multi-run Text)
                                (Text(p1.prefix(12)).foregroundStyle(.black) + Text(p1.dropFirst(12)).foregroundStyle(.black))
                                    .font(.system(size: 14))
                                    .foregroundStyle(.black)
                                    .backgroundPreferenceValue(Text.LayoutKey.self) { _ in Color.clear }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id("gpu-p1")
                                (Text(p2.prefix(12)).foregroundStyle(.black) + Text(p2.dropFirst(12)).foregroundStyle(.black))
                                    .font(.system(size: 14))
                                    .foregroundStyle(.black)
                                    .backgroundPreferenceValue(Text.LayoutKey.self) { _ in Color.clear }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id("gpu-p2")
                                (Text(p3.prefix(12)).foregroundStyle(.black) + Text(p3.dropFirst(12)).foregroundStyle(.black))
                                    .font(.system(size: 14))
                                    .foregroundStyle(.black)
                                    .backgroundPreferenceValue(Text.LayoutKey.self) { _ in Color.clear }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id("gpu-p3")
                                // Native XAML TextBlock (.textSelection(.enabled)) with .lineSpacing(12)
                                Text(p1)
                                    .font(.system(size: 14))
                                    .foregroundStyle(.black)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id("xaml-p1")
                                // Streaming row (GPU flattened multi-run)
                                (Text(streamSteps[min(box.step, streamSteps.count - 1)].prefix(4)).foregroundStyle(.black)
                                 + Text(streamSteps[min(box.step, streamSteps.count - 1)].dropFirst(4)).foregroundStyle(.black))
                                    .font(.system(size: 14))
                                    .foregroundStyle(.black)
                                    .backgroundPreferenceValue(Text.LayoutKey.self) { _ in Color.clear }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id("gpu-stream")
                                // Streaming row (Native XAML TextBlock)
                                Text(streamSteps[min(box.step, streamSteps.count - 1)])
                                    .font(.system(size: 14))
                                    .foregroundStyle(.black)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id("xaml-stream")
                            }
                            .background {
                                GeometryReader { _ in Color.clear }
                            }
                            .padding(.all, 16)
                            .padding(.horizontal, 16)
                            .lineSpacing(12)
                        }
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            Color.clear.frame(height: 60)
                        }
                    }
                }
            }

            let host = WinUIRenderer.running(reducesMotion: true, room: LayoutSize(width: 1220, height: 700)) {
                DialogueHost(box: box, p1: p1Full, p2: p2Full, p3: p3Full, streamSteps: streamSteps)
            }
            for _ in 0..<10 { host.step(); host.layOut() }

            let split = try XCTUnwrap(host.views(WinUISplitView.self).first)
            let scroll = try XCTUnwrap(host.views(WinUIScrollView.self).first)

            @MainActor func verifyAllLabels(_ phase: String, expectSingleLineP1: Bool? = nil) throws {
                XCTAssertEqual(
                    scroll.document.allocatedBounds.width, scroll.allocatedBounds.width, accuracy: 1.0,
                    "\(phase): ScrollDocument width \(scroll.document.allocatedBounds.width) drifted from ScrollView width \(scroll.allocatedBounds.width)"
                )
                let currentLabels = host.views(WinUILabelView.self).filter { $0.text != "Sidebar" }
                XCTAssertEqual(currentLabels.count, 6, "\(phase): expected 6 labels")
                for (idx, label) in currentLabels.enumerated() {
                    let placed = try XCTUnwrap(label.placed, "\(phase) label[\(idx)] not placed")
                    if let expectSingle = expectSingleLineP1, idx == 0 || idx == 3 {
                        if expectSingle {
                            XCTAssertLessThan(placed.height, 24.0, "\(phase) label[\(idx)] should unwrap to 1 line, got \(placed)")
                            XCTAssertGreaterThan(placed.width, 860.0, "\(phase) label[\(idx)] should restore full 1-line width, got \(placed)")
                        } else {
                            XCTAssertGreaterThan(placed.height, 40.0, "\(phase) label[\(idx)] should wrap to >=2 lines, got \(placed)")
                        }
                    }
                    if label.isLayoutOnly {
                        let utf16Count = label.text.utf16.count
                        var rects = [Double](repeating: 0, count: utf16Count * 4)
                        let filled = label.fillZeroComSelectionRectangles(
                            text: label.text, innerWidth: placed.width, innerHeight: placed.height,
                            count: utf16Count, into: &rects)
                        XCTAssertEqual(Int(filled), utf16Count, "\(phase) gpu label[\(idx)] selection geometry count")
                        var maxBottom = 0.0
                        var maxRight = 0.0
                        for c in 0..<utf16Count {
                            let x = rects[c * 4 + 0]
                            let y = rects[c * 4 + 1]
                            let w = rects[c * 4 + 2]
                            let h = rects[c * 4 + 3]
                            if h > 0 {
                                maxRight = max(maxRight, x + w)
                                maxBottom = max(maxBottom, y + h)
                            }
                        }
                        XCTAssertLessThanOrEqual(
                            maxBottom, placed.height + 1.5,
                            "\(phase) GPU label[\(idx)] vertically clipped! maxBottom=\(maxBottom) > placed.height=\(placed.height) placed=\(placed)"
                        )
                        XCTAssertLessThanOrEqual(
                            maxRight, placed.width + 1.5,
                            "\(phase) GPU label[\(idx)] horizontally clipped! maxRight=\(maxRight) > placed.width=\(placed.width) placed=\(placed)"
                        )
                    } else {
                        let utf16Count = label.text.utf16.count
                        var rects = [Double](repeating: 0, count: utf16Count * 4)
                        var isNative = false
                        let filled = swiftomniui_winui_text_selection_geometry(
                            label.handle, &rects, Int32(utf16Count), &isNative)
                        XCTAssertEqual(Int(filled), utf16Count, "\(phase) xaml label[\(idx)] selection geometry count")
                        var maxBottom = 0.0
                        var maxRight = 0.0
                        for c in 0..<utf16Count {
                            let x = rects[c * 4 + 0]
                            let y = rects[c * 4 + 1]
                            let w = rects[c * 4 + 2]
                            let h = rects[c * 4 + 3]
                            if h > 0 {
                                maxRight = max(maxRight, x + w)
                                maxBottom = max(maxBottom, y + h)
                            }
                        }
                        XCTAssertLessThanOrEqual(
                            maxBottom, placed.height + 2.0,
                            "\(phase) XAML label[\(idx)] vertically clipped! maxBottom=\(maxBottom) > placed.height=\(placed.height) placed=\(placed) desired=\(label.desiredSize)"
                        )
                        XCTAssertLessThanOrEqual(
                            maxRight, placed.width + 2.0,
                            "\(phase) XAML label[\(idx)] horizontally clipped! maxRight=\(maxRight) > placed.width=\(placed.width) placed=\(placed) desired=\(label.desiredSize)"
                        )
                    }
                }
            }

            try verifyAllLabels("initial-wide(220)", expectSingleLineP1: true)

            // Drag sidebar wider via native WinUISplitView resize so p1 wraps to 2 lines, then drag back to 220.
            var currentSidebar = 220.0
            let targets: [Double] = [260, 310, 360, 420, 480, 420, 360, 310, 260, 220]
            for target in targets {
                swiftomniui_winui_split_resize(split.sidebar.handle, target - currentSidebar)
                currentSidebar = target
                host.layOut()
                WinUITestHost.pump(0.01)
                host.layOut()
                let expectSingle: Bool? = target == 220 ? true : (target >= 360 ? false : nil)
                try verifyAllLabels("split=\(Int(target))", expectSingleLineP1: expectSingle)
            }

            // Stream text across 1 -> 2 -> 3 lines at fixed width.
            for step in 1..<streamSteps.count {
                box.step = step
                for _ in 0..<6 {
                    host.step()
                    host.layOut()
                    WinUITestHost.pump(0.01)
                }
                try verifyAllLabels("stream=\(step)", expectSingleLineP1: true)
            }
        }
    }
}

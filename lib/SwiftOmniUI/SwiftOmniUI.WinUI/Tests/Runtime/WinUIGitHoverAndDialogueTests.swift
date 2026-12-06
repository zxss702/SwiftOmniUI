// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIWinUI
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

            hovered.wrappedValue = true
            host.runtime.pump.turn()
            for _ in 0..<10 { host.step() }
            XCTAssertTrue(capsule.drawsInk)
            XCTAssertEqual(zstack.readNative("panelHasDisplayBackground"), "1",
                           "Hovered Capsule should render on its host DisplayLayer")
            XCTAssertEqual(button.readNative("panelHasBackground"), "1",
                           "Outer plain button must keep its hit-test background after its DisplayLayer clears")

            hovered.wrappedValue = false
            host.runtime.pump.turn()
            for _ in 0..<10 { host.step() }
            XCTAssertFalse(capsule.drawsInk)
            XCTAssertEqual(zstack.readNative("panelHasDisplayBackground"), "0",
                           "Unhovered Capsule must clear its DisplayLayer background immediately")
            XCTAssertEqual(button.readNative("panelHasBackground"), "1",
                           "Outer plain button must still have its hit-test background after hover exit")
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
}

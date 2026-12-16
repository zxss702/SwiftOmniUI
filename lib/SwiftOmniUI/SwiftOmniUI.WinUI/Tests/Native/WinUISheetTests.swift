//
//  WinUISheetTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import XCTest

private enum Sheet: Hashable {
    case first, second
}

/// A page that presents sheets over its window, saying where it stands.
private struct SheetsPage: View {
    let log: Received<String>
    @State private var sheets: [Sheet] = []
    @Environment private var window: WindowSession
    @Environment private var page: PageSession

    var body: some View {
        let log = log
        let window = window
        let page = page
        let sheets = $sheets
        return VStack {
            Text("beneath")
            Button("Present").onClicked { sheets.wrappedValue.append(.first) }
        }
        .onAppear {
            window.modalStack = ModalStack(sheets) { sheet in SheetPage(name: "\(sheet)", sheets: sheets) }
        }
        .onChange(of: page.phase) { log.values.append("beneath \(page.phase)") }
    }
}

/// A page presented on a sheet, which presents another.
private struct SheetPage: View {
    let name: String
    @Binding var sheets: [Sheet]
    @Environment private var page: PageSession

    var body: some View {
        let page = page
        let name = name
        return VStack {
            Text("on \(name)")
            Button("Another").onClicked { sheets.append(.second) }
        }
        .onAppear { page.title = name }
    }
}

final class WinUISheetTests: XCTestCase {
    /// Escape takes the top sheet away and the way back of a sheet with none of its own takes it away too: the
    /// window hears how many remain, and the page beneath shows again.
    func testEscapeAndTheWayBackTakeTheTopSheetAway() throws {
        try onUIThread {
            let log = Received<String>()
            let host = WinUIRenderer.running { SheetsPage(log: log) }
            let window = try XCTUnwrap(host.window)
            try XCTUnwrap(host.views(WinUIButtonView.self).first).invoke()
            host.settle { swiftomniui_winui_window_sheets(window.handle) == 1 }
            try XCTUnwrap(host.views(WinUIButtonView.self).last).invoke()
            host.settle { swiftomniui_winui_window_sheets(window.handle) == 2 }

            window.titleBar.chose(-3)
            host.settle { swiftomniui_winui_window_sheets(window.handle) == 1 }
            XCTAssertEqual(swiftomniui_winui_window_sheets(window.handle), 1, "Escape took the top away")

            window.titleBar.chose(-1)
            host.settle { swiftomniui_winui_window_sheets(window.handle) == 0 }
            XCTAssertEqual(swiftomniui_winui_window_sheets(window.handle), 0, "the way back took the last away")
            XCTAssertEqual(Array(log.values.suffix(2)), ["beneath appearing", "beneath navigatedTo"], "shown again, as a move")
        }
    }
}

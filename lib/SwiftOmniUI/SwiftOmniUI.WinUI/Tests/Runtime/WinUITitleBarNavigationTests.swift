// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import CSwiftOmniUIWinUI
@_spi(Host) import SwiftOmniUICore
@testable import SwiftOmniUIWinUI
import SwiftOmniUIConformance
import XCTest

final class WinUITitleBarNavigationTests: XCTestCase {
    func testLeadingToolbarButtonsStayInNativeTitleBarWhenSidebarAppears() throws {
        try onUIThread {
            let day = State(wrappedValue: false)
            let actions = Received<String>()
            let ids = ["Previous", "Today", "Next"]
            let host = WinUIRenderer.running(reducesMotion: true, room: WinUITestHost.wideRoom) {
                NavigationStack {
                    HStack(spacing: 0) {
                        if day.wrappedValue {
                            Text("Month").frame(width: 320).id("calendar-sidebar")
                            Divider()
                        }
                        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .toolbar {
                        ToolbarItem(placement: .navigation) {
                            HStack(spacing: 4) {
                                ForEach(ids, id: \.self) { id in
                                    Button { actions.values.append(id) } label: {
                                        Text(id).frame(width: 64, height: 27)
                                    }
                                    .id(id)
                                }
                            }
                            .buttonStyle(.plain)
                            .padding(.leading, 16)
                        }
                        ToolbarItem(placement: .principal) { Text("Mode") }
                    }
                }
            }
            let bar = try XCTUnwrap(host.window?.titleBar)
            for showsSidebar in [false, true] {
                day.wrappedValue = showsSidebar
                host.settle {
                    bar.chrome.leadingActions.count == 1
                        && (host.view(id: .manual("calendar-sidebar")) != nil) == showsSidebar
                }
                host.layOut()
                XCTAssertEqual(bar.chrome.leadingActions.count, 1)
                for id in ids {
                    let button = try XCTUnwrap(host.view(id: .manual(id)) as? WinUIButtonView)
                    var origin = [0.0, 0.0]
                    var bounds = [0.0, 0.0, 0.0, 0.0]
                    XCTAssertTrue(swiftomniui_winui_point_from_root(button.handle, 0, 0, &origin))
                    swiftomniui_winui_frame(button.handle, &bounds)
                    XCTAssertGreaterThan(bounds[2], 0)
                    XCTAssertGreaterThan(bounds[3], 0)
                    let x = bounds[2] / 2 - origin[0]
                    let y = bounds[3] / 2 - origin[1]
                    XCTAssertGreaterThan(x, 0)
                    XCTAssertLessThan(x, 320)
                    XCTAssertGreaterThan(y, 0)
                    XCTAssertLessThan(y, bar.layoutHeight)
                    XCTAssertTrue(swiftomniui_winui_content_reaches(button.handle, x, y))
                    button.invoke()
                }
            }
            host.settle { actions.values.count == ids.count * 2 }
            XCTAssertEqual(actions.values, ids + ids)
        }
    }
}

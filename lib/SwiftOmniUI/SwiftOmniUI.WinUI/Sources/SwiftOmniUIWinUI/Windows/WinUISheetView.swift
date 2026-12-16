//
//  WinUISheetView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

import CSwiftOmniUIWinUI

/// A sheet: a page the window's modal stack presents. Design: docs/design/platforms/winui/pages.md#the-modal-stack
@MainActor
final class WinUISheetView: WinUIView {
    init() {
        super.init { _ in swiftomniui_winui_sheet_make() }
    }

    /// Shows `page` under `title`, the card `height` tall - under 0 the window's height minus it, 0 the content's.
    func show(title: String, page: WinUIView?, height: Double = 0) {
        swiftomniui_winui_sheet_set_height(handle, height)
        swiftomniui_winui_sheet_set(handle, title, page?.presentationHandle)
    }
}

//
//  WinUISearchFieldView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
import CSwiftOmniUIWinUI

/// A SearchField: WinUI's `AutoSuggestBox` with its search glyph, whose query submits. The box types in the text box
/// its template holds, which takes what the box says of it: whether it is read only, and the case typing takes.
@MainActor
final class WinUISearchFieldView: WinUIInputView {
    private var readOnly = false
    private var textCase = TextCase.none

    init() {
        super.init { number in swiftomniui_winui_search_make(number) }
    }

    override func setCasing(_ textCase: TextCase) {
        self.textCase = textCase
        swiftomniui_winui_search_set_box(handle, readOnly, textCase.rawValue)
    }

    /// Whether the user can change the words.
    func setReadOnly(_ readOnly: Bool) {
        self.readOnly = readOnly
        swiftomniui_winui_search_set_box(handle, readOnly, textCase.rawValue)
    }
}

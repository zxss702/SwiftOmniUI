//
//  WinUITextFieldView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/11/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A TextField: a WinUI `TextBox` on one line, whose Enter submits.
@MainActor
final class WinUITextFieldView: WinUIInputView {
    init() {
        super.init { number in
            swiftomniui_winui_field_make(number) { number in
                MainActor.assumeIsolated {
                    guard let field = WinUIView.find(number) as? WinUITextFieldView else { return }
                    WinUIDoorbell.afterPass { [weak field] in
                        guard let field, !field.isDetached, field.isAttached else { return }
                        // The plain TextBox can measure zero before its template loads.
                        if field.refreshMeasurementsAfterAttachment() {
                            WinUILayoutView.commitAttachedTextMeasurements([field])
                        }
                    }
                }
            }
        }
    }

    override func measure(width: Double?, height: Double?) -> LayoutSize {
        let native = super.measure(width: width, height: height)
        // Keep the stock 64-DIP WinUI width as an ideal for an empty field,
        // but let the parent's finite proposal make it smaller.
        let offered = width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? .infinity
        return LayoutSize(width: max(native.width, min(64, offered)), height: native.height)
    }

    /// The logical style, mapped to the box's own chrome.
    func setStyle(_ style: TextFieldStyleKind?) {
        swiftomniui_winui_field_set_style(handle, (style ?? .automatic).rawValue)
    }
}

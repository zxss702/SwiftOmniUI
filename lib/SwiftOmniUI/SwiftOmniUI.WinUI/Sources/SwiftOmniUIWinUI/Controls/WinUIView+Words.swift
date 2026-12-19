//
//  WinUIView+Words.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// How words look on any element showing them - a text block or a control: their font, their colour and the room
/// around them.
/// Design: docs/design/platforms/winui/controls.md#words
extension WinUIView {
    /// The font: its size in DIPs, its weight and slant, and its family; nil and empty for the platform's.
    @discardableResult func setFont(size: Double?, attributes: FontAttributes?, family: String?,
                                    textStyle: FontTextStyle? = nil, weight: Double? = nil) -> Double {
        if cachesIntrinsicMeasurements { discardMeasurementResults() }
        let attributes = attributes ?? []
        return swiftomniui_winui_set_font(
            handle, size ?? 0, attributes.contains(.bold), attributes.contains(.italic), family ?? "",
            textStyle?.rawValue ?? -1, weight ?? 0)
    }

    /// The words' colour; nil puts back the platform's.
    func setForeground(_ color: HostValue?) {
        let argb = color?.argb
        guard argb != writtenForegroundArgb || (!isLayoutOnly && hasNativeHandle) else { return }
        writtenForegroundArgb = argb
        if isLayoutOnly {
            invalidateHostDisplayList()
            if hasNativeHandle {
                swiftomniui_winui_set_foreground(handle, argb != nil, argb ?? 0)
            }
            return
        }
        swiftomniui_winui_set_foreground(handle, argb != nil, argb ?? 0)
    }

    /// The room kept around the words, in DIPs.
    func setPadding(_ padding: EdgeInsets?) {
        let room = padding ?? EdgeInsets(0)
        if room == writtenPaddingInsets && isLayoutOnly { return }
        if cachesIntrinsicMeasurements { discardMeasurementResults() }
        writtenPaddingInsets = room
        if isLayoutOnly {
            invalidateHostDisplayList()
            return
        }
        swiftomniui_winui_set_padding(handle, room.left, room.top, room.right, room.bottom)
    }

    /// How the words look, as WinUI holds it.
    var wordsStyle: (size: Double, weight: Int, lines: Int, alignment: Int, color: UInt32) {
        var style = [Double](repeating: 0, count: 5)
        swiftomniui_winui_text_style(handle, &style)
        return (style[0], Int(style[1]), Int(style[2]), Int(style[3]), UInt32(style[4]))
    }
}

/// Match the same native family resolution used by Font.metrics.
extension TextLook {
    var winUIFontFamily: String? {
        if let family, !family.isEmpty { return family }
        switch design {
        case .monospaced: return "Consolas"
        case .serif: return "Cambria"
        default: return nil
        }
    }
}

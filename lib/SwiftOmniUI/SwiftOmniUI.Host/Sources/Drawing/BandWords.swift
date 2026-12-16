//
//  BandWords.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

/// Words on a band the tree paints - a bar, a row of tabs - the same on every host: light on a dark band, dark on a
/// light one, where the tree writes no colour for them.
/// Design: docs/design/host/layout.md#words-on-a-painted-band
@_spi(Host) public enum BandWords {
    /// Whether words on `band` are drawn light: its relative luminance, Rec. 709, below a half. Nil for a value that
    /// is no colour.
    public static func light(on band: HostValue) -> Bool? {
        guard let color = band.color, color.alpha > 0 else { return nil }
        let luminance = 0.2126 * Double(color.red) + 0.7152 * Double(color.green) + 0.0722 * Double(color.blue)
        return luminance / 255 < 0.5
    }

    /// The colour of words on `band`: the one the tree writes, `written`, else white on a dark band and black on a
    /// light one; nil where nothing is written and the band is no colour.
    public static func color(on band: HostValue?, written: HostValue?) -> HostValue? {
        if let written { return written }
        guard let light = band.flatMap(light(on:)) else { return nil }
        let shade: UInt8 = light ? 255 : 0
        return .color(red: shade, green: shade, blue: shade, alpha: 255)
    }
}

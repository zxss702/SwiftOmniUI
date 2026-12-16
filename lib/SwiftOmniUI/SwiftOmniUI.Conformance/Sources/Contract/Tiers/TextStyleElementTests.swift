//
//  TextStyleElementTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/11/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `TextStyleElementContract` on a host: words stand in the colour and with the spacing between their letters the
/// tree gives them, and those it changes them to - on every element wearing the tier.
@_spi(Host) public enum TextStyleElementTests: ConformanceFamily {
    public static let name = "TextStyleElement"

    public static var cases: [ConformanceCase] {
        Specimens.wearing(TextStyleElementContract.self).flatMap { element in
            [
                Aspects.holds(TextStyleElementContract.foregroundStyle, on: element, .red, then: .blue, with: Words.on(element)),
                Aspects.holds(TextStyleElementContract.characterSpacing, on: element, 0, then: 2, with: Words.on(element)),
            ]
        }
    }
}

/// The words a specimen shows, where it shows words of its own.
@MainActor enum Words {
    /// What `element`'s specimen wears to show words: its text where it has one, its choices where it chooses.
    static func on(_ element: String) -> [any Worn] {
        switch element {
        case "Picker": [Write(PickerContract.options, ["Some words"]), Write(PickerContract.selectedIndex, 0)]
        #if os(Windows)
        // Tint applies to a native glyph. An empty Image has no brush to read.
        case "Image": [Write(ImageContract.source, ImageSource.symbol("\u{E8B7}"))]
        #endif
        case "DatePicker", "TimePicker": []
        default: [Write(TextElementContract.text, "Some words")]
        }
    }
}

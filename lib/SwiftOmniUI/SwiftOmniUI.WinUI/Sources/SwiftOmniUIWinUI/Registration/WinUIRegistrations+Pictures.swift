//
//  WinUIRegistrations+Pictures.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/11/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension WinUIRegistrations {
    /// A picture from the application's folder, and the box of colour beside it.
    static func pictures(_ registry: Registry<WinUIView>) {
        registry.add(ImageContract.self, create: { _ in WinUIRecyclePool.dequeueImage() }) { image in
            image.applies([
                ImageContract.source, ImageElementContract.aspect, ImageContract.isResizable,
                FontElementContract.fontSize, FontElementContract.fontTextStyle,
                FontElementContract.fontWeight, FontElementContract.fontAttributes,
                TextStyleElementContract.foregroundStyle,
            ]) { view, values in
                view.apply(source: values[ImageContract.source], aspect: values[ImageElementContract.aspect] ?? .stretch,
                           resizable: values[ImageContract.isResizable] ?? false, font: TextMembers.look(of: values))
            }
        }

        registry.add(ColorPickerContract.self, create: { _ in WinUIColorBoxView() }) { box in
            box.applies([ColorPickerContract.color, ColorPickerContract.cornerRadius]) { view, values in
                view.apply(
                    color: values[ColorPickerContract.color]?.propValue,
                    corners: values[ColorPickerContract.cornerRadius]?.propValue)
            }
        }
    }
}

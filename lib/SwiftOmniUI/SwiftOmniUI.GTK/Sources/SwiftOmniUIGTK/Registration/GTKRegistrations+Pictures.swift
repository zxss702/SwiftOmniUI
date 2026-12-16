//
//  GTKRegistrations+Pictures.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension GTKRegistrations {
    /// An Image: its picture and how it fills its room. A ColorPicker: its colour and its corners.
    static func pictures(_ registry: Registry<GTKView>) {
        registry.add(ImageContract.self, create: { _ in GTKImageView() }) { image in
            image.applies([
                ImageContract.source, ImageElementContract.aspect, ImageContract.isResizable,
                FontElementContract.fontSize, FontElementContract.fontTextStyle,
                TextStyleElementContract.foregroundStyle,
            ]) { view, values in
                view.apply(source: values[ImageContract.source], aspect: values[ImageElementContract.aspect] ?? .stretch,
                           resizable: values[ImageContract.isResizable] ?? false, font: TextMembers.look(of: values))
            }
        }
        registry.add(ColorPickerContract.self, create: { _ in GTKColorBoxView() }) { box in
            box.applies([ColorPickerContract.color, ColorPickerContract.cornerRadius]) { view, values in
                view.apply(
                    color: values[ColorPickerContract.color]?.propValue,
                    corners: values[ColorPickerContract.cornerRadius]?.propValue)
            }
        }
    }
}

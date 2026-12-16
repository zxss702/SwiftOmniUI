//
//  WinUISliderView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

/// A Slider: a WinUI `Slider` over the range, stepping by a ten-thousandth of it.
@MainActor
final class WinUISliderView: WinUIValueView {
    /// The range's ends, the lower first.
    private(set) var minimum = 0.0
    private(set) var maximum = 1.0

    init() {
        super.init { number in swiftomniui_winui_slider_make(number) }
    }

    override func measure(width: Double?, height: Double?) -> LayoutSize {
        let native = super.measure(width: width, height: height)
        // WinUI's detached Slider may report only its thumb, with zero
        // height until its template is loaded. Give the track its offered
        // width and reserve the native Slider's regular touch row meanwhile.
        let trackWidth = width.flatMap { $0.isFinite ? $0 : nil } ?? native.width
        let offeredHeight = height.flatMap { $0.isFinite ? $0 : nil } ?? .infinity
        let trackHeight = native.height > 0 ? native.height : min(swiftomniui_winui_track_minimum_height(handle, true), max(0, offeredHeight))
        return LayoutSize(width: max(0, trackWidth), height: trackHeight)
    }

    /// The value the thumb stands at.
    var value: Double { swiftomniui_winui_slider_value(handle) }

    /// How far an arrow key, Page Up and a drag move the thumb, as WinUI holds them.
    var steps: (key: Double, page: Double, drag: Double) {
        var values = [0.0, 0.0, 0.0]
        swiftomniui_winui_slider_steps(handle, &values)
        return (values[0], values[1], values[2])
    }

    /// The range, then `value`, kept inside it.
    func apply(value: Double, minimum: Double, maximum: Double) {
        (self.minimum, self.maximum) = ValueArithmetic.range(minimum, maximum)
        let steps = ValueArithmetic.sliderSteps(lower: self.minimum, upper: self.maximum)
        // A drag lands on a ten-thousandth of the range.
        let drag = self.maximum > self.minimum ? (self.maximum - self.minimum) / 10000 : 1
        swiftomniui_winui_slider_set(handle, value, self.minimum, self.maximum, steps.key, steps.page, drag)
    }

    override func prepareForRecycle() {
        // Nil before the thumb moves so a reset reaches no old element.
        onValueChanged = nil
        apply(value: 0, minimum: 0, maximum: 1)
        super.prepareForRecycle()
    }
}

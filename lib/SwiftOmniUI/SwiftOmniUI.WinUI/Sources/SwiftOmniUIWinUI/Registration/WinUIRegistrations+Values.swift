//
//  WinUIRegistrations+Values.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension WinUIRegistrations {
    /// A Slider and a Stepper: one number the user moves inside its range. The value is written only where the tree
    /// changed it, so a hand on the thumb or the spin buttons is never argued with.
    static func values(_ registry: Registry<WinUIView>) {
        registry.add(SliderContract.self, create: { reports in
            let slider = WinUIRecyclePool.dequeueSlider()
            slider.onValueChanged = { moved in
                reports.report(SliderContract.value, moved, as: SliderContract.valueChanged)
            }
            return slider
        }, members: { slider in
            slider.applies([SliderContract.value, SliderContract.minimum, SliderContract.maximum]) { view, values in
                view.apply(
                    value: values.written(
                        SliderContract.value, within: [SliderContract.minimum, SliderContract.maximum],
                        standing: view.value),
                    minimum: values[SliderContract.minimum] ?? 0,
                    maximum: values[SliderContract.maximum] ?? 1)
            }
            slider.property(VisualElementContract.isEnabled) { view, enabled in view.setEnabled(enabled ?? true) }
            slider.property(TintElementContract.tint) { view, tint in view.setTint(tint?.propValue) }
            slider.raises(SliderContract.valueChanged)
        })
        registry.add(StepperContract.self, create: { reports in
            let stepper = WinUIStepperView()
            stepper.onValueChanged = { stepped in
                reports.report(StepperContract.value, stepped, as: StepperContract.valueChanged)
            }
            return stepper
        }, members: { stepper in
            stepper.applies([
                StepperContract.value, StepperContract.minimum, StepperContract.maximum, StepperContract.step,
            ]) { view, values in
                view.apply(
                    value: values.written(
                        StepperContract.value, within: [StepperContract.minimum, StepperContract.maximum],
                        standing: view.value),
                    minimum: values[StepperContract.minimum] ?? 0,
                    maximum: values[StepperContract.maximum] ?? 100,
                    step: values[StepperContract.step] ?? 1)
            }
            stepper.property(VisualElementContract.isEnabled) { view, enabled in view.setEnabled(enabled ?? true) }
            stepper.raises(StepperContract.valueChanged)
        })
    }
}

//
//  AndroidRegistrations+Buttons.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension AndroidRegistrations {
    /// A Button: its caption and its icon, its look, and the three moments of a press.
    static func buttons(_ registry: Registry<AndroidView>) {
        registry.add(ButtonContract.self, create: { reports in
            let button = AndroidButtonView()
            button.onClicked = { reports.raise(ButtonContract.clicked) }
            button.onPressed = { reports.raise(ButtonContract.pressed) }
            button.onReleased = { reports.raise(ButtonContract.released) }
            button.onToggled = { on in
                reports.report(ButtonContract.isOn, on, as: ButtonContract.toggled)
            }
            return button
        }, members: { button in
            button.applies(TextMembers.members) { view, values in applyText(view, values) }
            button.applies([
                ButtonContract.icon, ButtonContract.iconPosition, ButtonContract.iconSpacing,
                ImageElementContract.aspect,
            ]) { view, values in
                view.setIcon(
                    values[ButtonContract.icon], position: values[ButtonContract.iconPosition] ?? .leading,
                    spacing: values[ButtonContract.iconSpacing], aspect: values[ImageElementContract.aspect] ?? .fit)
            }
            button.applies([
                BorderElementContract.shape, BorderElementContract.stroke, BorderElementContract.strokeWidth,
            ]) { view, values in
                view.setOutline(
                    stroke: values[BorderElementContract.stroke]?.propValue,
                    width: values[BorderElementContract.strokeWidth],
                    shape: values[BorderElementContract.shape]?.propValue)
            }
            button.property(ButtonContract.buttonStyle) { view, style in
                view.setStyle(style)
            }
            button.property(ButtonContract.lineBreak) { view, breaking in
                view.setLines(breaking: breaking ?? .wordWrap, maximum: nil)
            }
            button.property(VisualElementContract.isEnabled) { view, enabled in
                view.setEnabled(enabled ?? true)
            }
            button.property(ButtonContract.isOn) { view, on in
                view.setOn(on)
            }
            button.raises(ButtonContract.clicked)
            button.raises(ButtonContract.pressed)
            button.raises(ButtonContract.released)
            button.raises(ButtonContract.toggled)
        })
    }
}

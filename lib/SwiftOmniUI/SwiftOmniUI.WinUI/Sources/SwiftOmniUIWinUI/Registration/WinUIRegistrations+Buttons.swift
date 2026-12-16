//
//  WinUIRegistrations+Buttons.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension WinUIRegistrations {
    /// A Button: its caption and its look, whether it takes a press, and the click.
    static func buttons(_ registry: Registry<WinUIView>) {
        // A Menu living in the view: the `Menu` view makes the element and a press on the button opens its entries.
        registry.add(MenuButtonContract.self, create: { _ in WinUIMenuButtonView() }) { menu in
            menu.property(VisualElementContract.isEnabled) { view, enabled in
                view.setEnabled(enabled ?? true)
            }
            menu.applies([MenuButtonContract.menuStyle, MenuButtonContract.buttonStyle]) { view, values in
                let style = values[MenuButtonContract.buttonStyle] ?? .automatic
                view.setBorderless(style == .plain || style == .borderless
                    || (style == .automatic && values[MenuButtonContract.menuStyle] == "borderlessButton"))
            }
            menu.property(MenuButtonContract.menuIndicator) { view, indicator in
                view.setIndicator((indicator ?? .automatic) != .hidden)
            }
            menu.raises(MenuButtonContract.contentRequested)
        }

        registry.add(ButtonContract.self, create: { reports in
            let button = WinUIRecyclePool.dequeueButton()
            button.onClicked = { reports.raise(ButtonContract.clicked) }
            button.onToggled = { on in
                reports.report(ButtonContract.isOn, on, as: ButtonContract.toggled)
            }
            button.onPressed = { reports.raise(ButtonContract.pressed) }
            button.onReleased = { reports.raise(ButtonContract.released) }
            return button
        }, members: { button in
            button.applies(TextMembers.members) { view, values in applyText(view, values) }
            button.applies([
                ButtonContract.buttonStyle, VisualElementContract.background,
                BorderElementContract.stroke, BorderElementContract.strokeWidth,
            ]) { view, values in
                // Apply the native foundation first. Style-only updates must
                // not erase author-supplied paint on this same control.
                view.setStyle(values[ButtonContract.buttonStyle])
                view.setLook(
                    background: values[VisualElementContract.background]?.propValue,
                    stroke: values[BorderElementContract.stroke]?.propValue,
                    strokeWidth: values[BorderElementContract.strokeWidth])
            }
            button.applies([BorderElementContract.shape, ButtonContract.buttonStyle]) { view, values in
                view.setCornerRadius(
                    shape: values[BorderElementContract.shape]?.propValue,
                    style: values[ButtonContract.buttonStyle])
            }
            button.property(VisualElementContract.isEnabled) { view, enabled in
                view.setEnabled(enabled ?? true)
            }
            button.property(ButtonContract.shortcut) { view, shortcut in
                view.setShortcut(shortcut)
            }
            button.property(ButtonContract.isOn) { view, on in
                view.setOn(on)
            }
            button.applies([
                ButtonContract.icon, ButtonContract.iconWidth, ButtonContract.iconHeight,
                ButtonContract.iconPosition, ButtonContract.iconSpacing, ImageElementContract.aspect,
            ]) { view, values in
                view.setIcon(values[ButtonContract.icon], width: values[ButtonContract.iconWidth],
                             height: values[ButtonContract.iconHeight],
                             position: values[ButtonContract.iconPosition] ?? .leading,
                             spacing: values[ButtonContract.iconSpacing], aspect: values[ImageElementContract.aspect] ?? .fit)
            }
            button.raises(ButtonContract.clicked)
            button.raises(ButtonContract.pressed)
            button.raises(ButtonContract.released)
            button.raises(ButtonContract.toggled)
        })
    }
}

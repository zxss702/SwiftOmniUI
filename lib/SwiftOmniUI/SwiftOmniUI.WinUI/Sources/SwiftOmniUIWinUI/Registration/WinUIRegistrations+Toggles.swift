//
//  WinUIRegistrations+Toggles.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension WinUIRegistrations {
    /// A Switch, a CheckBox and a RadioButton: whether it is on, whether it can be turned, what it is drawn over,
    /// and the turn the user makes; a radio button's words beside it.
    static func toggles(_ registry: Registry<WinUIView>) {
        registry.add(SwitchContract.self, create: { reports in
            let toggle = WinUIRecyclePool.dequeueSwitch()
            toggle.onToggled = { on in reports.report(SwitchContract.isOn, on, as: SwitchContract.toggled) }
            return toggle
        }, members: { toggle in
            toggle.property(SwitchContract.isOn) { view, on in view.setOn(on ?? false) }
            toggle.property(VisualElementContract.isEnabled) { view, enabled in view.setEnabled(enabled ?? true) }
            toggle.property(TintElementContract.tint) { view, tint in view.setTint(tint?.propValue) }
            toggle.applies([VisualElementContract.background]) { view, values in
                view.setBackground(values[VisualElementContract.background]?.propValue)
            }
            toggle.raises(SwitchContract.toggled)
        })
        registry.add(CheckBoxContract.self, create: { reports in
            let box = WinUIRecyclePool.dequeueCheckBox()
            box.onToggled = { on in reports.report(CheckBoxContract.isOn, on, as: CheckBoxContract.toggled) }
            return box
        }, members: { box in
            box.property(CheckBoxContract.isOn) { view, on in view.setOn(on ?? false) }
            box.property(VisualElementContract.isEnabled) { view, enabled in view.setEnabled(enabled ?? true) }
            box.property(TintElementContract.tint) { view, tint in view.setTint(tint?.propValue) }
            box.applies([VisualElementContract.background]) { view, values in
                view.setBackground(values[VisualElementContract.background]?.propValue)
            }
            box.raises(CheckBoxContract.toggled)
        })
    }
}

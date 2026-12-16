//
//  WebRegistrations+Pickers.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension WebRegistrations {
    /// A Picker: its choices, the one chosen, their words' look, and the choice the user makes.
    static func pickers(_ registry: Registry<WebDOMView>) {
        registry.add(PickerContract.self, create: { reports in
            let picker = WebPickerView()
            picker.onChosen = { index in
                reports.report(PickerContract.selectedIndex, index, as: PickerContract.selectedIndexChanged)
            }
            return picker
        }, members: { picker in
            picker.applies([PickerContract.options, PickerContract.selectedIndex, PickerContract.title]) { view, values in
                view.setChoices(
                    values[PickerContract.options] ?? [], chosen: values[PickerContract.selectedIndex] ?? -1,
                    writeChosen: values.changed(PickerContract.selectedIndex), title: values[PickerContract.title])
            }
            picker.applies([
                FontElementContract.fontSize, FontElementContract.fontAttributes, FontElementContract.fontFamily,
                TextStyleElementContract.foregroundStyle,
            ]) { view, values in view.setLook(TextMembers.look(of: values)) }
            picker.property(VisualElementContract.isEnabled) { view, enabled in view.setEnabled(enabled ?? true) }
            picker.raises(PickerContract.selectedIndexChanged)
        })
    }
}

// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

// `.buttonStyle`, `.textFieldStyle`, `.pickerStyle`, `.listStyle`: the logical
// look a control wears, mapped on each platform to its own drawing.
// Design: docs/design/types/styles.md

extension View {
    /// The look every `Button` under this view wears - the platform's own
    /// drawing of the kind:
    ///
    ///     Button("Save", action: save)
    ///         .buttonStyle(.borderedProminent)
    ///
    /// Written on the button it shapes, or above the buttons it shapes; the
    /// member written nearest wins.
    public func buttonStyle(_ style: ButtonStyle) -> ModifiedContent {
        environment(style).setting(ButtonContract.buttonStyle, style.kind)
    }

    /// The look every `TextField` under this view wears - the platform's own
    /// box of the kind, or none:
    ///
    ///     TextField("Host", text: $host)
    ///         .textFieldStyle(.roundedBorder)
    public func textFieldStyle(_ style: TextFieldStyle) -> ModifiedContent {
        environment(style).setting(TextFieldContract.textFieldStyle, style.kind)
    }

    /// How every `Picker` under this view presents its choices:
    ///
    ///     Picker("Sort", selection: $sort) { … }
    ///         .pickerStyle(.segmented)
    public func pickerStyle(_ style: PickerStyle) -> ModifiedContent {
        environment(style).setting(PickerContract.pickerStyle, style.kind)
    }

    /// How every `List` under this view draws its rows:
    ///
    ///     List { … }
    ///         .listStyle(.sidebar)
    public func listStyle(_ style: ListStyle) -> ModifiedContent {
        environment(style).setting(ListContract.listStyle, style.kind)
    }

}

// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

/// What `TextField`, `TextEditor` and `SearchField` share: the placeholder
/// and its colour, the keyboard, the caret and selection, the length cap and
/// read-only.
public protocol InputViewProperties: ViewProperties {}

/// A view the user types into.
public protocol InputView: VisualElement, InputViewProperties {}

extension InputViewProperties {

    /// What the field says while it is empty.
    @_disfavoredOverload internal func placeholder(_ value: String) -> Modified {
        setValue(InputViewContract.placeholder, value)
    }

    /// What the field says while it is empty, looked up - the caption's key
    /// beside its `displayString` fallback, which the host's answer stands in
    /// for.
    internal func placeholder(_ key: LocalizedStringKey) -> Modified {
        modified {
            $0.props[InputViewContract.placeholder.token] = key.displayString.propValue
            $0.props[InputViewContract.placeholderKey.token] = key.propValue
        }
    }

    /// What the field is for - an email address, a number, a url and the rest -
    /// which picks the keyboard the platform offers.
    public func textContentType(_ value: InputPurpose) -> Modified {
        setValue(InputViewContract.textContentType, value)
    }

}


//
//  InputView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

/// A view the user types into: `TextField`, `TextEditor`, and `SearchField`.
public protocol InputView: VisualElement {}

extension InputView {

    /// What the field says while it is empty.
    @_disfavoredOverload package func placeholder(_ value: String) -> Modified {
        setValue(InputViewContract.placeholder, value)
    }

    /// What the field says while it is empty, looked up - the caption's key
    /// beside its `displayString` fallback, which the host's answer stands in
    /// for.
    package func placeholder(_ key: LocalizedStringKey) -> Modified {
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


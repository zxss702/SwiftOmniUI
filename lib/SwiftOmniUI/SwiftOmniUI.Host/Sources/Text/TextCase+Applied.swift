//
//  TextCase+Applied.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

/// Words in the case the tree asks for, the same on every host.
@_spi(Host) extension TextCase {
    /// `text` as written, or in one case throughout.
    public func applied(to text: String) -> String {
        switch self {
        case .lowercase: text.lowercased()
        case .uppercase: text.uppercased()
        case .none, .default: text
        }
    }
}

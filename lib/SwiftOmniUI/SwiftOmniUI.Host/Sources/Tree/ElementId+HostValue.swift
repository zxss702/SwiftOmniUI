//
//  ElementId+HostValue.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

extension ElementId {
    /// The key as an event carries it: an author's name as its text, a counted key as its number.
    @_spi(Host) public var hostValue: HostValue {
        switch self {
        case .manual(let name): .string(name)
        case .auto(let number): .number(Double(number))
        }
    }
}

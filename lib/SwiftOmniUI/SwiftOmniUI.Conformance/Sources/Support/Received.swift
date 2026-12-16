//
//  Received.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore

/// What a handler heard, in order.
public final class Received<Value>: Sendable {
    private let received = State(wrappedValue: [Value]())

    /// Nothing heard yet.
    public init() {}

    /// Everything heard, in order.
    public var values: [Value] {
        get { received.wrappedValue }
        set { received.wrappedValue = newValue }
    }
}

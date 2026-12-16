//
//  ElementLayer.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

/// Which layer realizes an element or one of its members.
public enum ElementLayer: Sendable {
    /// Every base host presents it with its native toolkit.
    case native

    /// Every base host presents it by its platform's conventions, keeping
    /// SwiftOmniUI's state contract.
    case adaptive

    /// SwiftOmniUI composes it from smaller primitives before a host receives the
    /// tree.
    case stateUI

    /// It carries structure or protocol data rather than configuring a visual
    /// platform object.
    case structure

    /// An optional provider supplies it: a package, or the application that
    /// registers it with its hosts.
    case provider
}

//
//  BarElement.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/8/19.
//  Update by 知阳 on 2026/12/7.
//

/// The bar over a stack or a set of tabs. It belongs to the arrangement and
/// looks the same whichever page shows; what one page asks of the bar - to be
/// hidden, or to carry a view instead of its title - is written on its
/// `PageSession`.
@preconcurrency @MainActor public protocol BarElement: PropertyContainer {}


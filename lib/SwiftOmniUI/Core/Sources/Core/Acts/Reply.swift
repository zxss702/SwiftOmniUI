//
//  Reply.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

/// What the host answered an act with: values to resume with, or a reason to throw.
enum Reply: Equatable, Sendable {
    /// The act ran; these are the values it returned - empty for a method
    /// that returns nothing.
    case finished([PropValue])

    /// The act could not be performed, and this is why.
    case failed(String)
}

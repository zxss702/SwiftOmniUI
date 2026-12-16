//
//  ContractMember.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/10/30.
//

/// One member of a contract - a property, an event or an act - as a list of
/// members holds it.
public protocol ContractMember: Sendable {
    /// The member's name: what crosses the boundary.
    var name: String { get }
}

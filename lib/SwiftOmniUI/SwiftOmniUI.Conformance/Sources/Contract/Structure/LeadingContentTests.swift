//
//  LeadingContentTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/12/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `LeadingContentContract` on a host: the view a title bar holds before its title stands there, and takes the user's
/// hand.
@_spi(Host) public enum LeadingContentTests: ConformanceFamily {
    public static let name = "LeadingContent"

    public static var cases: [ConformanceCase] {
        [TitleBarSlots.stands(LeadingContentContract.self) { bar, button in bar.modified { $0.children.append(Node(contract: LeadingContentContract.self, children: [button.node])) } }]
    }
}

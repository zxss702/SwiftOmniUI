//
//  MainPageTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/11/30.
//

import SwiftOmniUI
import Testing
@testable import HelloWorldUI

@MainActor
@Test func mainPageBuildsItsContent() {
    _ = MainPage().body.node
}

// SPDX-License-Identifier: Apache-2.0

import SwiftOmniUI
import Testing
@testable import HelloWorldUI

@MainActor
@Test func mainPageBuildsItsContent() {
    _ = MainPage().body.node
}

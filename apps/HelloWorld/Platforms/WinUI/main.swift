// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import HelloWorldUI
import SwiftOmniUIWinUI

// Register the application on the UI thread, then hand WinUI this thread until
// the last window closes. A repeated plain launch activates the first window.
exit(SwiftOmniUIWinUI.run(applicationID: "com.swiftomniui.helloworld") {
    HelloWorldApp.main()
})

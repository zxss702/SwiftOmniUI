// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import HelloWorldUI
import SwiftOmniUIGTK

// Register the application on the UI thread, then hand GTK this thread until
// the last window closes. A repeated plain launch activates the first window.
exit(SwiftOmniUIGTK.run(applicationID: "com.swiftomniui.helloworld") {
    HelloWorldApp.main()
})

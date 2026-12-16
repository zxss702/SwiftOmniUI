//
//  main.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/4.
//

import Foundation
import HelloWorldUI
import SwiftOmniUIWinUI

// Register the application on the UI thread, then hand WinUI this thread until
// the last window closes. A repeated plain launch activates the first window.
exit(SwiftOmniUIWinUI.run(applicationID: "com.swiftomniui.helloworld") {
    HelloWorldApp.main()
})

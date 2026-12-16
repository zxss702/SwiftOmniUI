//
//  main.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/4.
//

import Foundation
import HelloWorldUI
import SwiftOmniUIGTK

// Register the application on the UI thread, then hand GTK this thread until
// the last window closes. A repeated plain launch activates the first window.
exit(SwiftOmniUIGTK.run(applicationID: "com.swiftomniui.helloworld") {
    HelloWorldApp.main()
})

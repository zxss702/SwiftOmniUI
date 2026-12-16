//
//  main.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/4.
//

import PerfBenchmarkUI
import SwiftOmniUIGTK

// Register the application module, then hand GTK this thread until the last
// window closes.
swiftomniui_app_register()
SwiftOmniUIGTK.run(applicationID: "com.swiftomniui.perfbenchmark")

// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

import PerfBenchmarkUI
import SwiftOmniUIWinUI

// Register the application module, then hand WinUI this thread until the last
// window closes.
swiftomniui_app_register()
SwiftOmniUIWinUI.run()

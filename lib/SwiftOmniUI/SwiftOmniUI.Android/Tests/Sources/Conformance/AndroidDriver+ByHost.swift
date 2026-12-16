//
//  AndroidDriver+ByHost.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/27.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUIConformance

/// What the Android driver reaches past Android: the activity's lifecycle handed to the host's own entry, and the
/// reads of what the host or its relay keeps. A member proven only that way is the host's own - 🔌.
/// Design: docs/design/platforms/android/conformance.md#what-goes-past-android
extension AndroidDriver {
    func byHost(_ ability: String) -> String? {
        switch Ability(ability).act {
        case "switchAway", "switchBack", "bringToFront", "minimize", "restore", "close":
            return "the host told the activity's phase, no activity moved"
        case "toggle" where Ability(ability).element == "NavigationSplitView":
            return "the host's own entry the scrim's tap and the bar's button call"
        default: break
        }
        switch ability {
        case "read minimum of Slider", "read maximum of Slider":
            return "the host's own range; the SeekBar holds only steps"
        case "read options of Picker", "read title of Picker": return "the rows the relay keeps, not the spinner's"
        case "read isSidebarVisible of NavigationSplitView": return "the split's own flag; the drawer slides on it"
        case "read selectionMode of List": return "the mode the relay keeps, which its cells tell TalkBack"
        case "read a question": return "what the relay keeps of the dialog it showed"
        default: return nil
        }
    }
}

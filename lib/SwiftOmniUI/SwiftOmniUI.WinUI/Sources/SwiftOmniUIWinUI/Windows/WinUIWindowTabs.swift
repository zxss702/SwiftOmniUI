//
//  WinUIWindowTabs.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

/// The tabs a window shows beneath its chrome - those of the tabbed view on the visible page path - and the split
/// view whose detail they stand across, if any: beside a sidebar, never over it.
@MainActor
struct WinUIWindowTabs {
    let titles: [String]
    let selected: Int
    let select: (Int) -> Void
    weak var split: WinUISplitView?
}

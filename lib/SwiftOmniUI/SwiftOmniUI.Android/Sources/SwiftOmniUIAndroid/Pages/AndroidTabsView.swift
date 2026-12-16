//
//  AndroidTabsView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/24.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIAndroid

/// A tabbed view's row of tabs: the host's `SwiftOmniUITabs`, a tap on a tab handed on by its place.
@MainActor
final class AndroidTabsView: AndroidView {
    /// What the row does when the user taps a tab.
    var onChosen: ((Int) -> Void)?

    init() {
        super.init { number in
            Java.new(JavaAPI.tabs, JavaAPI.newTabs, .object(AndroidRenderer.context), .long(number))
        }
    }

    /// Shows `row`'s tabs, `chosen` in its own colour.
    func show(_ row: AndroidTabbedView.Row, chosen: Int) {
        Java.frame {
            let titles = Java.array(of: JavaAPI.string, row.tabs.map { Java.string($0.title) })
            let bitmaps = row.tabs.map { $0.picture.flatMap(AndroidPictures.bitmap(named:)) }
            let pictures = Java.array(of: JavaAPI.bitmap, bitmaps.map { $0?.reference })
            withExtendedLifetime(bitmaps) {
                Java.call(
                    reference, JavaAPI.setTabs, .object(titles), .object(pictures), .int(Int32(chosen)),
                    .int(row.background.flatMap(Self.argb) ?? 0), .int(row.color.flatMap(Self.argb) ?? 0),
                    .int(row.chosenColor.flatMap(Self.argb) ?? 0))
            }
        }
    }

    override func detach() {
        super.detach()
        onChosen = nil
    }
}

//
//  GTKRegistrations+Indicators.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension GTKRegistrations {
    /// A ProgressBar and an ActivityIndicator: how far the work went, whether it runs, and the tint it shows in.
    static func indicators(_ registry: Registry<GTKView>) {
        registry.add(ProgressBarContract.self, create: { _ in GTKProgressBarView() }) { bar in
            bar.property(ProgressBarContract.progress) { view, progress in view.setProgress(progress ?? 0) }
            bar.property(TintElementContract.tint) { view, tint in view.setTint(tint?.propValue) }
        }
        registry.add(ActivityIndicatorContract.self, create: { _ in GTKActivityIndicatorView() }) { activity in
            activity.property(ActivityIndicatorContract.isRunning) { view, running in view.setRunning(running ?? false) }
            activity.property(TintElementContract.tint) { view, tint in view.setTint(tint?.propValue) }
        }
    }
}

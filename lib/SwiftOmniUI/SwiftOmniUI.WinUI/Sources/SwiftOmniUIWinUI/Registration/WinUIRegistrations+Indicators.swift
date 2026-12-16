//
//  WinUIRegistrations+Indicators.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension WinUIRegistrations {
    /// What shows work: a ProgressBar, how far along, and an ActivityIndicator, whether it turns - each in its tint.
    static func indicators(_ registry: Registry<WinUIView>) {
        registry.add(ProgressBarContract.self, create: { _ in WinUIRecyclePool.dequeueProgressBar() }) { bar in
            bar.property(ProgressBarContract.progress) { view, progress in view.setProgress(progress ?? 0) }
            bar.property(ProgressBarContract.progressStyle) { view, style in view.setProgressStyle(style) }
            bar.property(TintElementContract.tint) { view, tint in view.setTint(tint?.propValue) }
        }
        registry.add(ActivityIndicatorContract.self, create: { _ in WinUIActivityIndicatorView() }) { activity in
            activity.property(ControlSizeElementContract.controlSize) { view, size in view.setControlSize(size) }
            activity.property(ActivityIndicatorContract.isRunning) { view, running in view.setRunning(running ?? false) }
            activity.property(ActivityIndicatorContract.progressStyle) { view, style in view.setProgressStyle(style) }
            activity.property(TintElementContract.tint) { view, tint in view.setTint(tint?.propValue) }
        }
    }
}

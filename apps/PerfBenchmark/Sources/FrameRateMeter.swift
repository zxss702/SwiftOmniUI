//
//  FrameRateMeter.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUI

/// An effective-frame-rate readout.
///
/// It drives a 8 ms (≈125 Hz) repeating `Ticker`. Every tick the UI thread manages
/// to service is one it had free cycles for; a `Ticker` that sleeps to a deadline
/// so its count over one second IS the number of frames the app sustained that
/// second. When the main actor saturates under a heavy scenario, this number drops
/// below 120 - exactly the "掉帧" being measured, with no internal API and no
/// dependency on a host callback. It samples itself once a second.
struct FrameRateMeter: View {
    @State private var clock = Ticker(every: .milliseconds(8))
    @State private var sample = Ticker(every: .seconds(1))
    @State private var fps = 0

    var body: some View {
        Text("≈\(fps) fps")
            .font(.system(size: 13))
            .bold()
            .foregroundStyle(fps >= 80 ? Color(light: .green, dark: .green)
                                  : fps >= 45 ? .orange
                                  : .red)
            .onAppear {
                sample.onTick = {
                    fps = clock.ticks
                    clock.reset()
                    clock.start()
                }
                clock.start()
                sample.start()
            }
            .onDisappear {
                clock.stop()
                sample.stop()
            }
    }
}

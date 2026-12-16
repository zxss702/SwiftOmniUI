//
//  AnimationPage.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/12/4.
//

@_spi(Host) import SwiftOmniUI

/// The animation scenario.
///
/// A `Ticker` at 8 ms writes a phase into one `@State`; because the body reads
/// `ticker.ticks`, only this page's subtree rebuilds each frame - which is the hot
/// update path: 100+ rows carry fresh color, transform and shadow values through
/// `revisit` -> `applyFrame` every frame, while their identities and private state
/// stay. If the UI thread cannot keep up the header's frame-rate meter drops below
/// 120, reproducing the "只有几十 Hz" symptom directly.
struct AnimationPage: View {
    @State private var ticker = Ticker(every: .milliseconds(8))
    @State private var count = 120
    @State private var running = false

    var body: some View {
        VStack {
            HStack {
                Button(running ? "Pause" : "Play").onClicked {
                    running ? ticker.stop() : ticker.start()
                    running.toggle()
                }
                Button("-20").onClicked { count = max(20, count - 20) }
                Button("+20").onClicked { count = min(600, count + 20) }
                Text("t=\(ticker.ticks)")
                Spacer()
                Text("phase-driven color + transform on \(count) rows")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .spacing(8)

            ScrollView {
                // The one read that subscribes this subtree to the clock.
                let t = ticker.ticks
                let phase = Double(t % 120) / 120.0
                let scale = 0.85 + 0.35 * (phase < 0.5 ? phase * 2 : 2 - phase * 2)
                let spin = Double(t % 360)

                LazyVGrid(columns: Array(repeating: GridItem(.fixed(150), spacing: 8), count: 5), spacing: 8) {
                    ForEach(0..<count, id: \.self) { i in
                        tile(index: i, hue: t / 6, scale: scale, spin: spin)
                    }
                }
            }
        }
        .spacing(10)
        .onDisappear { ticker.stop() }
    }

    /// A tile whose whole visual is a function of the frame - color, scale, rotation
    /// and shadow all move at once, so a frame carries every animated property for
    /// every element.
    private func tile(index: Int, hue: Int, scale: Double, spin: Double) -> some View {
        let tint = Palette.color(index + hue)
        return ZStack {
            Rectangle()
                .fill(.linearGradient(
                    [GradientStop(tint, 0), GradientStop(.indigo, 1)],
                    startPoint: Point(0, 0),
                    endPoint: Point(1, 1)))
                .cornerRadius(12)

            Text("\(index)")
                .font(.system(size: 15))
                .bold()
                .foregroundStyle(.white)
        }
        .frame(width: 120, height: 70)
        .scaleEffect(scale)
        .rotationEffect(.degrees(spin + Double(index) * 3))
        .shadow(radius: 4 * scale)
        .animation(.none)
    }
}

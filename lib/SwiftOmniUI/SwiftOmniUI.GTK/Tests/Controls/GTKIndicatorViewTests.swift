//
//  GTKIndicatorViewTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/11/27.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIGTK
import XCTest

final class GTKIndicatorViewTests: XCTestCase {
    func testLabeledSettingsRowWithHiddenToggleAndLinearProgress() throws {
        try onUIThread {
            let host = GTKRenderer.running {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Fast")
                        Toggle(true) { Text("Duplicate fast label") }
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Usage")
                            Spacer()
                            Text("Reset time")
                        }
                        ProgressView(value: 70, total: 100)
                            .progressViewStyle(.linear)
                            .tint(Color("#FF0000"))
                    }
                    .frame(width: 200)
                }
            }
            XCTAssertFalse(host.views(GTKLabelView.self).contains { $0.text == "Duplicate fast label" })
            XCTAssertEqual(host.views(GTKSwitchView.self).count, 1)
            let bar = try XCTUnwrap(host.views(GTKProgressBarView.self).first)
            XCTAssertEqual(bar.progress, 0.7, accuracy: 0.001)
            XCTAssertEqual(bar.laidOutFrame.width, 200, accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(bar.laidOutFrame.height, 4)
            guard bar.laidOutFrame.width >= 180, bar.laidOutFrame.height >= 4 else { return }
            let y = bar.laidOutFrame.height / 2
            host.settle { bar.pixels(at: [(20, y)]) == [0xFFFF_0000] }
            XCTAssertEqual(bar.pixels(at: [(20, y), (180, y)]).map { $0 == 0xFFFF_0000 }, [true, false])
        }
    }

    /// A bar fills in its tint as far as its work went, and no further.
    func testABarFillsInItsTintAsFarAsItsWorkWent() {
        onUIThread {
            let host = GTKRenderer.running {
                VStack {
                    ProgressBar(0.5).tint(Color("#FF0000")).frame(width: 200).frame(height: 8)
                    ProgressBar(1.5).frame(width: 200).frame(height: 8)
                }
                .horizontalAlignment(.start)
                .verticalAlignment(.start)
            }
            let bars = host.views(GTKProgressBarView.self)
            host.settle { bars[0].pixels(at: [(20, 4)]) == [0xFFFF_0000] }

            XCTAssertEqual(bars[0].pixels(at: [(20, 4), (180, 4)]).map { $0 == 0xFFFF_0000 }, [true, false])
        }
    }
}

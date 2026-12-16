//
//  AndroidGridViewTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/24.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIAndroid
import XCTest

final class AndroidGridViewTests: XCTestCase {
    static var allTests: [(String, (AndroidGridViewTests) -> () throws -> Void)] {
        [
            ("testAGridStandsEachChildInItsCell", testAGridStandsEachChildInItsCell),
            ("testWordsThatWrapInAColumnMakeTheirRowTall", testWordsThatWrapInAColumnMakeTheirRowTall),
            ("testAProportionalRowTakesWhatTheOthersLeave", testAProportionalRowTakesWhatTheOthersLeave),
        ]
    }

    /// A fixed and a proportional column, two automatic rows, the spacing, the padding and a span, at two pixels a point.
    func testAGridStandsEachChildInItsCell() {
        onMainActor {
            let host = AndroidRenderer.running {
                Grid {
                    Text("A").frame(width: 50).frame(height: 20).horizontalAlignment(.start)
                    Text("B").frame(height: 20).gridColumn(1)
                    Text("C").frame(width: 30).frame(height: 40).gridRow(1).gridColumnSpan(2).horizontalAlignment(.end)
                }
                .columns(.fixed(100), .fill)
                .rows(.auto, .auto)
                .rowSpacing(10)
                .columnSpacing(5)
                .contentPadding(10)
            }

            host.layOut(width: 1080, height: 1920)

            let labels = host.views(AndroidLabelView.self)
            XCTAssertEqual(labels.count, 3)
            XCTAssertTrue(labels[0].frame == (20, 20, 100, 40), "\(labels[0].frame)")
            XCTAssertTrue(labels[1].frame == (230, 20, 830, 40), "\(labels[1].frame)")
            XCTAssertTrue(labels[2].frame == (1000, 80, 60, 80), "\(labels[2].frame)")
        }
    }

    /// A card's words wrap in its proportional column, and their row, the grid and the card are as tall as the
    /// words stand.
    func testWordsThatWrapInAColumnMakeTheirRowTall() throws {
        try onMainActor {
            let host = AndroidRenderer.running {
                VStack {
                    ZStack {
                        Grid {
                            Text("one two three four five six seven eight nine ten eleven twelve").lineLimit(2)
                            Text("›").gridColumn(1)
                        }
                        .columns(.fill, .auto)
                    }
                    .frame(width: 150)
                    .horizontalAlignment(.start)
                    Text("one").horizontalAlignment(.start)
                }
            }
            host.layOut()

            let labels = host.views(AndroidLabelView.self)
            let line = labels[2].frame.height
            XCTAssertGreaterThan(labels[0].frame.height, line * 3 / 2, "two lines, \(labels[0].frame)")
            XCTAssertLessThan(labels[0].frame.height, line * 5 / 2, "no more than two")
            let card = try XCTUnwrap(host.views(AndroidZStackView.self).first)
            XCTAssertGreaterThanOrEqual(card.frame.height, labels[0].frame.height)
        }
    }

    /// The gallery's menu: a header and a footer keep their height, and the row between them takes the rest.
    func testAProportionalRowTakesWhatTheOthersLeave() throws {
        try onMainActor {
            let host = AndroidRenderer.running {
                Grid {
                    Text("head").frame(height: 30)
                    ColorPicker(.red).gridRow(1)
                    Text("foot").frame(height: 20).gridRow(2)
                }
                .rows(.auto, .fill, .auto)
            }

            host.layOut(width: 1080, height: 1920)

            let box = try XCTUnwrap(host.views(AndroidColorBoxView.self).first)
            XCTAssertTrue(box.frame == (0, 60, 1080, 1820), "\(box.frame)")
        }
    }
}

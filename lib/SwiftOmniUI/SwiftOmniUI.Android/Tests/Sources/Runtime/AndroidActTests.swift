//
//  AndroidActTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/24.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIAndroid
import SwiftOmniUIConformance
import XCTest

final class AndroidActTests: XCTestCase {
    static var allTests: [(String, (AndroidActTests) -> () throws -> Void)] {
        [
            ("testTheClockAndTheZoneAnswerFromThePlatform", testTheClockAndTheZoneAnswerFromThePlatform),
            ("testFocusPutsTheKeyboardOnTheAimedField", testFocusPutsTheKeyboardOnTheAimedField),
        ]
    }

    /// `ClockTime.now()` and `TimeZoneInfo.local()` are acts the host answers from the platform's clock and zone.
    func testTheClockAndTheZoneAnswerFromThePlatform() {
        onMainActor {
            let said = State(wrappedValue: "")
            let host = AndroidRenderer.running {
                Text(said.wrappedValue).onAppear {
                    let time = try await ClockTime.now()
                    let zone = try await TimeZoneInfo.local()
                    said.wrappedValue = "\(time.hour) \(time.minute) \(zone)"
                }
            }
            host.settle { !said.wrappedValue.isEmpty }

            let parts = said.wrappedValue.split(separator: " ")
            XCTAssertEqual(parts.count, 3, said.wrappedValue)
            XCTAssertTrue((0..<24).contains(Int(parts.first ?? "") ?? -1), said.wrappedValue)
            XCTAssertFalse(parts.last?.isEmpty ?? true)
        }
    }

    func testFocusPutsTheKeyboardOnTheAimedField() throws {
        try onMainActor {
            let answers = Received<Bool>()
            let host = AndroidRenderer.running { FocusPage(answers: answers) }
            host.layOut()
            let field = try XCTUnwrap(host.views(AndroidTextFieldView.self).first)

            try XCTUnwrap(host.views(AndroidButtonView.self).first).click()
            host.settle { !answers.values.isEmpty }

            XCTAssertEqual(answers.values, [true])
            XCTAssertTrue(Java.callBool(field.reference, TestJava.hasFocus))
        }
    }
}

/// A field, and a button that aims the focus at it.
private struct FocusPage: View {
    @Aim(TextField.self) private var field
    let answers: Received<Bool>

    var body: some View {
        let answers = self.answers
        let field = self.field
        return VStack {
            TextField("").aim(field)
            Button("Focus").onClicked { answers.values.append(try await field.focus()) }
        }
    }
}

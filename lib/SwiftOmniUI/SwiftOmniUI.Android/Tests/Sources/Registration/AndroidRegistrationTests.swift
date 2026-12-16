//
//  AndroidRegistrationTests.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
@testable import SwiftOmniUIAndroid
import XCTest

final class AndroidRegistrationTests: XCTestCase {
    static var allTests: [(String, (AndroidRegistrationTests) -> () throws -> Void)] {
        [
            ("testTheRegistryRealizesWhatTheHostPresents", testTheRegistryRealizesWhatTheHostPresents),
        ]
    }

    /// What the host presents is what its registry says it realizes, member by member.
    func testTheRegistryRealizesWhatTheHostPresents() {
        onMainActor {
            let realization = AndroidRegistrations.registry.realization

            XCTAssertEqual(
                realization.elements,
                [
                    "ActivityIndicator", "Button", "Canvas", "CheckBox", "ColorPicker", "DatePicker", "Ellipse", "Grid",
                    "HStack", "Image", "List", "Text", "Path", "Rectangle",
                    "Picker", "ProgressBar", "ScrollView", "SearchField", "Slider", "Stepper",
                    "Switch", "TextEditor", "TextField", "TimePicker", "VStack", "WebView", "ZStack",
                ])
            for member in [
                HostRealizedMember(element: "Button", owner: "Button", member: "clicked"),
                HostRealizedMember(element: "Text", owner: "TextElement", member: "text"),
                HostRealizedMember(element: "Switch", owner: "Switch", member: "toggled"),
                HostRealizedMember(element: "CheckBox", owner: "CheckBox", member: "toggled"),
                HostRealizedMember(element: "CheckBox", owner: "TintElement", member: "tint"),
                HostRealizedMember(element: "Slider", owner: "Slider", member: "valueChanged"),
                HostRealizedMember(element: "Slider", owner: "Slider", member: "dragCompleted"),
                HostRealizedMember(element: "TextField", owner: "InputView", member: "textChanged"),
                HostRealizedMember(element: "TextField", owner: "TextField", member: "submitted"),
                HostRealizedMember(element: "Grid", owner: "Grid", member: "rows"),
                HostRealizedMember(element: "Text", owner: "View", member: "gridRow"),
                HostRealizedMember(element: "Text", owner: "View", member: "area"),
                HostRealizedMember(element: "ZStack", owner: "BorderElement", member: "shape"),
                HostRealizedMember(element: "Image", owner: "Image", member: "source"),
                HostRealizedMember(element: "ColorPicker", owner: "ColorPicker", member: "cornerRadius"),
            ] {
                XCTAssertTrue(realization.members.contains(member), "\(member)")
            }
        }
    }
}

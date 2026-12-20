//
//  TextDateStyleTests.swift
//  SwiftOmniUI
//

import Foundation
import XCTest
@_spi(Host) @testable import SwiftOmniUICore
#if os(Windows)
import WinSDK
#endif

@MainActor final class TextDateStyleTests: XCTestCase {
    /// Date text follows the operating system's local zone, including on
    /// Windows where Foundation reports GMT.
    func testDateAndTimeStylesUseTheSystemTimeZone() {
        let date = Date(timeIntervalSince1970: 1_797_764_220)
        let time = DateFormatter()
        time.dateStyle = .none
        time.timeStyle = .short
        time.timeZone = osTimeZone(for: date)
        let day = DateFormatter()
        day.dateStyle = .medium
        day.timeStyle = .none
        day.timeZone = osTimeZone(for: date)

        XCTAssertEqual(Text(date, style: .time).words, time.string(from: date))
        XCTAssertEqual(Text(date, style: .date).words, day.string(from: date))
    }
}

private func osTimeZone(for date: Date) -> TimeZone {
    #if os(Windows)
    let utcDate = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: utcDate)
    var utc = SYSTEMTIME(
        wYear: UInt16(components.year ?? 0),
        wMonth: UInt16(components.month ?? 0),
        wDayOfWeek: 0,
        wDay: UInt16(components.day ?? 0),
        wHour: UInt16(components.hour ?? 0),
        wMinute: UInt16(components.minute ?? 0),
        wSecond: UInt16(components.second ?? 0),
        wMilliseconds: 0
    )
    var local = SYSTEMTIME()
    if SystemTimeToTzSpecificLocalTimeEx(nil, &utc, &local),
       let localDate = calendar.date(from: DateComponents(
        year: Int(local.wYear), month: Int(local.wMonth), day: Int(local.wDay),
        hour: Int(local.wHour), minute: Int(local.wMinute), second: Int(local.wSecond)
       )),
       let timeZone = TimeZone(secondsFromGMT: Int(localDate.timeIntervalSince(utcDate))) {
        return timeZone
    }
    #endif
    return .current
}

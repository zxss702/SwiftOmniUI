// SPDX-FileCopyrightText: 2026 Paweł Krzywdziński and Contributors
// SPDX-License-Identifier: Apache-2.0

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIGTK
import Glibc

/// What the machine says of the user's locale, its power and its network, as the desktop's own services keep them:
/// the C library's locale, UPower and the power profiles, GIO's network monitor and NetworkManager.
/// Design: docs/design/platforms/gtk/runtime.md#the-environment
extension GTKEnvironment {
    /// The user's locale: the language and region GLib reads from the environment, the local zone, and the clock,
    /// the week and the measures of the C library's locale.
    static var locale: HostLocaleInfo {
        let name = g_get_language_names()?.pointee.map { String(cString: $0) } ?? "C"
        let tag = name.split(whereSeparator: { $0 == "." || $0 == "@" }).first.map(String.init) ?? name
        let parts = tag.split(separator: "_").map(String.init)
        let zone = g_time_zone_new_local()!
        defer { g_time_zone_unref(zone) }
        let time = String(cString: nl_langinfo(nl_item(T_FMT)))
        return HostLocaleInfo(
            language: parts.first ?? "", region: parts.count > 1 ? parts[1] : "",
            name: parts.joined(separator: "-"), timeZone: String(cString: g_time_zone_get_identifier(zone)),
            uses24HourClock: !time.contains("%r") && !time.contains("%I") && !time.contains("%p"),
            firstDayOfWeek: firstDayOfWeek,
            isMetric: nl_langinfo(nl_item(_NL_MEASUREMENT_MEASUREMENT)).pointee != 2,
            layoutDirection: gtk_get_locale_direction() == GTK_TEXT_DIR_RTL ? .rightToLeft : .leftToRight)
    }

    /// The first day of the week as the C library's locale counts it, from the week's origin - a Sunday or a Monday
    /// in 1997 - as GTK's own calendar reads it.
    private static var firstDayOfWeek: Weekday {
        let first = Int(nl_langinfo(nl_item(_NL_TIME_FIRST_WEEKDAY)).pointee)
        let origin = Int(bitPattern: UnsafeRawPointer(nl_langinfo(nl_item(_NL_TIME_WEEK_1STDAY))))
        let originDay = origin == 19_971_201 ? 1 : 0
        return Weekday(rawValue: Int32((originDay + first - 1 + 7) % 7)) ?? .sunday
    }
}

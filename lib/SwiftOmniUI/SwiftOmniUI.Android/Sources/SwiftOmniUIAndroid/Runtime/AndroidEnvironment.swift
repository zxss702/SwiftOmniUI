//
//  AndroidEnvironment.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/24.
//  Update by 知阳 on 2026/12/16.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIAndroid

/// What the device, its display, the application and the system's color scheme are, told to the core as the host
/// starts and whenever the activity's configuration changes; the locale, the battery and the network whenever one
/// changes too.
/// Design: docs/design/platforms/android/runtime.md#the-environment
@MainActor
enum AndroidEnvironment {
    /// The smallest width, in density-independent pixels, from which a device is a tablet.
    static let tabletWidth: Float = 600

    /// Tells `core` what the activity `activity` stands on, each group of facts read in one call; a context that
    /// is no activity - a test's - stands in the light color scheme alone.
    static func report(to core: CoreLink, activity: jobject) {
        reportChanging(to: core, context: activity)
        guard Java.jni.IsInstanceOf(Java.env, activity, JavaAPI.androidActivity) != 0 else {
            return core.setColorScheme(.light)
        }

        Java.frame {
            let display = floats(Java.callStaticObject(JavaAPI.environment, JavaAPI.displayFacts, .object(activity)))
            let application = Java.texts(
                Java.callStaticObject(JavaAPI.environment, JavaAPI.applicationFacts, .object(activity)))
            guard display.count == 7, application.count == 4 else { return }

            core.setApplicationInfo(HostApplicationInfo(
                name: application[0], packageName: application[1],
                versionString: application[2], buildString: application[3]))
            core.setColorScheme(display[6] == 1 ? .dark : .light)
        }
    }

    /// Tells `core` the user's locale, as `context` reads it.
    static func reportChanging(to core: CoreLink, context: jobject) {
        Java.frame {
            let locale = Java.texts(Java.callStaticObject(JavaAPI.environment, JavaAPI.localeFacts, .object(context)))
            if locale.count == 8 {
                core.setLocaleInfo(HostLocaleInfo(
                    language: locale[0], region: locale[1], name: locale[2], timeZone: locale[3],
                    uses24HourClock: locale[4] == "1",
                    firstDayOfWeek: Weekday(rawValue: (Int32(locale[5]) ?? 1) - 1) ?? .sunday,
                    isMetric: locale[6] == "1",
                    layoutDirection: locale[7] == "1" ? .rightToLeft : .leftToRight))
            }
        }
    }

    private static func floats(_ array: jobject?) -> [Float] {
        guard let array else { return [] }

        let count = Int(Java.jni.GetArrayLength(Java.env, array))
        var values = [Float](repeating: 0, count: count)
        values.withUnsafeMutableBufferPointer {
            Java.jni.GetFloatArrayRegion(Java.env, array, 0, jsize(count), $0.baseAddress)
        }
        return values
    }
}

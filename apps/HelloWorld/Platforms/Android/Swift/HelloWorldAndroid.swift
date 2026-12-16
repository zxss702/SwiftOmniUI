//
//  HelloWorldAndroid.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/4.
//

import HelloWorldUI
import SwiftOmniUIAndroid

// What Android calls as it loads this library: the application is named to
// the host, and the host registers the native methods its activity calls.
@_cdecl("JNI_OnLoad")
public func JNI_OnLoad(_ machine: UnsafeMutableRawPointer?, _ reserved: UnsafeMutableRawPointer?) -> Int32 {
    MainActor.assumeIsolated { HelloWorldApp.main() }
    return SwiftOmniUIAndroid.load(machine)
}

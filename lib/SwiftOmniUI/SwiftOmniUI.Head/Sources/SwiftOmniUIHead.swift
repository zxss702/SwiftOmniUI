//
//  SwiftOmniUIHead.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/7.
//

// The host this build is for, to the head that depends on SwiftOmniUIHead.

#if os(Android)
@_exported import SwiftOmniUIAndroid
#elseif os(Windows)
@_exported import SwiftOmniUIWinUI
#elseif os(Linux)
@_exported import SwiftOmniUIGTK
#elseif os(WASI)
@_exported import SwiftOmniUIWeb
#endif

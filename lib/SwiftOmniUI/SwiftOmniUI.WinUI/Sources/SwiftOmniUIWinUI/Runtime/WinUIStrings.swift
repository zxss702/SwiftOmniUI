//
//  WinUIStrings.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/12/1.
//

import ucrt
@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// Words handed to the relay as C strings.
public enum WinUIStrings {
    /// Answers a lookup key's pattern with its translation; nil leaves the key's own fallback drawn. Written once
    /// at the application's start - the relay keeps no string tables of the application's own.
    nonisolated(unsafe) public static var lookup: (String) -> String? = { _ in nil }

    /// What `key` looks up through `lookup`, formatted with its arguments.
    static func resolve(_ key: LocalizedStringKey) -> String {
        HostLocalizedStrings.resolve(key, lookup: lookup)
    }

    /// Runs `body` with `strings` as C strings, packed into one contiguous Swift buffer.
    static func withCStrings<Result>(_ strings: [String], _ body: ([UnsafePointer<CChar>?]) -> Result) -> Result {
        if strings.isEmpty { return body([]) }
        var totalBytes = 0
        for s in strings { totalBytes += s.utf8.count + 1 }
        var buffer = [CChar]()
        buffer.reserveCapacity(totalBytes)
        var offsets = [Int]()
        offsets.reserveCapacity(strings.count)
        for s in strings {
            offsets.append(buffer.count)
            for byte in s.utf8 {
                buffer.append(CChar(bitPattern: byte))
            }
            buffer.append(0)
        }
        return buffer.withUnsafeBufferPointer { buf in
            let base = buf.baseAddress!
            let pointers: [UnsafePointer<CChar>?] = offsets.map { base.advanced(by: $0) }
            return body(pointers)
        }
    }

    /// Words the relay writes into a buffer the caller hands it, answering how long they are: asked once for the
    /// length, then written.
    static func read(_ fill: (UnsafeMutablePointer<CChar>?, Int32) -> Int32) -> String {
        let length = Int(fill(nil, 0))
        var bytes = [CChar](repeating: 0, count: length + 1)
        _ = bytes.withUnsafeMutableBufferPointer { fill($0.baseAddress, Int32($0.count)) }
        return String(decoding: bytes.prefix(length).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

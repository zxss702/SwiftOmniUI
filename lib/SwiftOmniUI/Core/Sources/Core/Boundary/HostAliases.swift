//
//  HostAliases.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// The core's own types, under the names a Swift host reads them by.
// Design: docs/design/core/README.md#the-typed-boundary

/// A property value delivered directly to a native Swift host.
@_spi(Host) public typealias HostValue = PropValue

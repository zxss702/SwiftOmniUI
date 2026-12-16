//
//  PropValue+ARGB.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/26.
//  Update by 知阳 on 2026/10/30.
//

/// A colour as one number, the way a relay beneath a host takes it.
@_spi(Host) extension PropValue {
    /// The colour as ARGB, eight bits a channel, alpha highest; nil for a value that is no colour.
    public var argb: UInt32? {
        guard let channels = color else { return nil }
        return UInt32(channels.alpha) << 24 | UInt32(channels.red) << 16
            | UInt32(channels.green) << 8 | UInt32(channels.blue)
    }
}

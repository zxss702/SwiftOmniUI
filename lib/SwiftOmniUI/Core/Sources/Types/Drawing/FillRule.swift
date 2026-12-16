//
//  FillRule.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/23.
//  Update by 知阳 on 2026/12/16.
//

// A closed vocabulary, numbered by SwiftOmniUI: append a case, never insert one.
// Design: docs/design/types/vocabularies.md#written-out-and-appended

/// Which parts of a self-crossing outline count as inside it.
public enum FillRule: Int32, Sendable {
    /// Inside where a ray out of the shape crosses an odd number of edges - so
    /// the middle of a five-pointed star is a hole. The default.
    case evenOdd = 0

    /// Inside where the edges crossed do not cancel out by direction - so the
    /// middle of a star is filled.
    case nonzero = 1
}

extension FillRule: HostRepresentable {}

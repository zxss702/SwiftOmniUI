//
//  PipelineMarksTests.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/11.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

/// `PipelineMarksContract` on a host: the marks the library's pipeline reads before a node mounts, which never reach
/// it - no element wears the tier, so the family holds no case of its own.
@_spi(Host) public enum PipelineMarksTests: ConformanceFamily {
    public static let name = "PipelineMarks"

    public static var cases: [ConformanceCase] {
        Specimens.wearing(PipelineMarksContract.self).flatMap { _ in [] }
    }
}

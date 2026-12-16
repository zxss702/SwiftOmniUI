//
//  CanvasTextMeasurement.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/22.
//

/// Native text measurement used by GraphicsContext.ResolvedText.
@_spi(Host) public enum CanvasTextMeasurement {
    public nonisolated(unsafe) static var read: (@MainActor (String, FontMetrics.Descriptor, Size) -> Size?)?
}

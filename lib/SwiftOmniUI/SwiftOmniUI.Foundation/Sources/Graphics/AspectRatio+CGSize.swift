//
//  AspectRatio+CGSize.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/22.
//

import Foundation
import SwiftOmniUICore

public extension View {
    func aspectRatio(_ aspectRatio: CGSize, contentMode: ContentMode) -> some View {
        self.aspectRatio(Double(aspectRatio.width / aspectRatio.height), contentMode: contentMode)
    }
}

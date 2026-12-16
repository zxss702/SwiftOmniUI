//
//  FailureReport.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/13.
//

/// Reports an operation that failed after the caller handled its thrown error.
func reportFailure(_ message: String) {
    print("SwiftOmniUI: \(message)")
}

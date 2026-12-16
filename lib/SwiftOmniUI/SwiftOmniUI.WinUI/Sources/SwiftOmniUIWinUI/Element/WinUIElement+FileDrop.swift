//
//  WinUIElement+FileDrop.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/11/27.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost
import CSwiftOmniUIWinUI

extension WinUIView {
    func setFileDrop(_ enabled: Bool) {
        let receive: SwiftOmniUIFileDropCallback = { number, phase, paths, count, x, y in
            MainActor.assumeIsolated {
                guard let view = WinUIView.find(number), !view.isDetached,
                      let element = view.sourceElement, element.value(.allowDrop)?.bool == true else { return }
                switch phase {
                case 0: element.winUI.send(.dragOver, [])
                case 1: element.winUI.send(.dragLeave, [])
                case 2:
                    guard let paths, count > 0 else { return }
                    let strings = (0..<Int(count)).compactMap { paths[$0].map { String(cString: $0) } }
                    guard !strings.isEmpty else { return }
                    element.winUI.send(.dropPaths, [.strings(strings), .numbers([x, y])])
                default: break
                }
            }
        }
        swiftomniui_winui_file_drop(handle, number, enabled ? receive : nil)
    }
}

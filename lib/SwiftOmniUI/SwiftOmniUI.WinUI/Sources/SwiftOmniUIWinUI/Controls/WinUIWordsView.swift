//
//  WinUIWordsView.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/25.
//  Update by 知阳 on 2026/10/30.
//

/// A view showing the words the text tier writes: a label's own, a button's or a radio button's caption.
@MainActor
protocol WinUIWordsView: WinUIView {
    /// The words shown.
    func setText(_ text: String)
}

extension WinUITextView: WinUIWordsView {}
extension WinUIButtonView: WinUIWordsView {}

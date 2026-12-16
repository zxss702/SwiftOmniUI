//
//  WebRegistrations+Web.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/7.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension WebRegistrations {
    /// A WebView: the page it shows, and what the page does - as far as the browser lets the page know.
    static func web(_ registry: Registry<WebDOMView>) {
        registry.add(WebViewContract.self, create: { reports in
            let frame = WebFrameView()
            frame.onNavigating = { event, address in reports.raise(WebViewContract.navigating, event, address) }
            frame.onNavigated = { result, event, address in
                reports.raise(WebViewContract.navigated, result, event, address)
            }
            frame.onCanGoBack = { can in reports.raise(WebViewContract.canGoBackChanged, can) }
            frame.onCanGoForward = { can in reports.raise(WebViewContract.canGoForwardChanged, can) }
            return frame
        }, members: { frame in
            frame.property(WebViewContract.source) { view, source in view.show(source) }
            frame.raises(WebViewContract.navigating)
            frame.raises(WebViewContract.navigated)
            frame.raises(WebViewContract.canGoBackChanged)
            frame.raises(WebViewContract.canGoForwardChanged)
        })
    }
}

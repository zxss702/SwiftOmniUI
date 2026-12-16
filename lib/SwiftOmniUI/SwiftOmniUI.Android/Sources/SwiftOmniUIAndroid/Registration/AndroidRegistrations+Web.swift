//
//  AndroidRegistrations+Web.swift
//  SwiftOmniUI
//
//  Created by Paweł Krzywdziński on 2026/9/24.
//  Update by 知阳 on 2026/10/30.
//

@_spi(Host) import SwiftOmniUICore
@_spi(Host) import SwiftOmniUIHost

extension AndroidRegistrations {
    /// A WebView: the page it shows and what it calls itself, and what the page does.
    static func web(_ registry: Registry<AndroidView>) {
        registry.add(WebViewContract.self, create: { reports in
            let web = AndroidWebView()
            web.onNavigating = { event, address in reports.raise(WebViewContract.navigating, event, address) }
            web.onNavigated = { result, event, address in
                reports.raise(WebViewContract.navigated, result, event, address)
            }
            web.onCanGoBack = { can in reports.raise(WebViewContract.canGoBackChanged, can) }
            web.onCanGoForward = { can in reports.raise(WebViewContract.canGoForwardChanged, can) }
            web.onProcessGone = { reports.raise(WebViewContract.processTerminated) }
            return web
        }, members: { web in
            web.applies([WebViewContract.userAgent, WebViewContract.source]) { view, values in
                if values.changed(WebViewContract.source) {
                    view.show(values[WebViewContract.source], userAgent: values[WebViewContract.userAgent])
                } else if values.changed(WebViewContract.userAgent) {
                    view.setUserAgent(values[WebViewContract.userAgent])
                }
            }
            web.raises(WebViewContract.navigating)
            web.raises(WebViewContract.navigated)
            web.raises(WebViewContract.canGoBackChanged)
            web.raises(WebViewContract.canGoForwardChanged)
            web.raises(WebViewContract.processTerminated)
        })
    }
}

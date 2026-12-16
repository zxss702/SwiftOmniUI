//
//  SwiftOmniUIWebViewWinUI.swift
//  SwiftOmniUI
//
//  Created by 知阳 on 2026/10/7.
//

import SwiftOmniUIWinUI
import SwiftOmniUICore

/// The web view's WinUI backend: WinUI's WebView2, made by this package's relay and realized through the WinUI host's
/// registration of an application's own controls.
@MainActor
public enum SwiftOmniUIWebViewWinUI {
    /// Registers the web view with the WinUI host - its control, the members it takes and tells, and its four acts.
    /// Said once, from the application's WinUI head, before `SwiftOmniUIWinUI.run()`.
    ///
    ///     SwiftOmniUIWebViewWinUI.register()
    public static func register() {
        SwiftOmniUIControls.add(WebViewContract.self, create: { reports -> WinUIWebView in
            let web = WinUIWebView()
            web.onNavigating = { event, address in reports.raise(WebViewContract.navigating, event, address) }
            web.onNavigated = { result, event, address in
                reports.raise(WebViewContract.navigated, result, event, address)
            }
            web.onCanGoBack = { can in reports.raise(WebViewContract.canGoBackChanged, can) }
            web.onCanGoForward = { can in reports.raise(WebViewContract.canGoForwardChanged, can) }
            web.onProcessGone = { reports.raise(WebViewContract.processTerminated) }
            return web
        }) { web in
            web.property(WebViewContract.userAgent) { control, agent in control.setUserAgent(agent) }
            web.property(WebViewContract.source) { control, source in control.show(source) }
            web.raises(WebViewContract.navigating)
            web.raises(WebViewContract.navigated)
            web.raises(WebViewContract.canGoBackChanged)
            web.raises(WebViewContract.canGoForwardChanged)
            web.raises(WebViewContract.processTerminated)
        }
        SwiftOmniUIActs.add(WebViewContract.goBack, on: WinUIWebView.self) { web in web.step(.back) }
        SwiftOmniUIActs.add(WebViewContract.goForward, on: WinUIWebView.self) { web in web.step(.forward) }
        SwiftOmniUIActs.add(WebViewContract.reload, on: WinUIWebView.self) { web in web.step(.refresh) }
        SwiftOmniUIActs.add(WebViewContract.evaluateJavaScript, on: WinUIWebView.self) { web, script in
            try await web.evaluate(script)
        }
    }
}

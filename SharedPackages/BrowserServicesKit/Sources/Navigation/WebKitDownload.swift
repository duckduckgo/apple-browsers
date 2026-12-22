//
//  WebKitDownload.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import WebKit

@objc public protocol WebKitDownload: AnyObject, NSObjectProtocol {
    var originalRequest: URLRequest? { get }
    /// The WebView that initiated this download
    var originatingWebView: WKWebView? { get }
    /// The WebView that is loading this download
    var targetWebView: WKWebView? { get }
    var delegate: WKDownloadDelegate? { get set }
    @MainActor func cancel(_ completionHandler: (@MainActor @Sendable (Data?) -> Void)?)
}

extension WebKitDownload {
    @MainActor public func cancel() {
        cancel(/*completionHandler:*/ nil)
    }
}

extension WKDownload: WebKitDownload {

    /// The WebView that initiated this download
    public var originatingWebView: WKWebView? {
        webView
    }

}

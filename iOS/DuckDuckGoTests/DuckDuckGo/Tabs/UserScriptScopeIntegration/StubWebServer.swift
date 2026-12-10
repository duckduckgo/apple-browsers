//
//  StubWebServer.swift
//  DuckDuckGo
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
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

import Foundation
import ObjectiveC
import WebKit

/// Serves the http and https loads of web views it is installed in, without the network.
/// WebKit handles both schemes itself, so `WKWebView.handlesURLScheme` is swizzled while `isStubbingHTTP` is on.
@MainActor
final class StubWebServer: NSObject, WKURLSchemeHandler {

    enum Reply {
        case html(String)
        /// A server redirect, the way a 302 response would make it.
        case redirect(to: URL)
        case noContent
        case download(filename: String)
        /// Holds the request until WebKit stops it.
        case hang
        case fail(Error)
    }

    private let route: (URLRequest) -> Reply
    private(set) var requestedURLs: [URL] = []
    private(set) var requests: [URLRequest] = []
    private var hangingTasks: [ObjectIdentifier: any WKURLSchemeTask] = [:]
    /// Kept alive, so that a new task can't take a stopped one's address.
    private var stoppedTasks: [any WKURLSchemeTask] = []

    init(route: @escaping (URLRequest) -> Reply) {
        self.route = route
        super.init()
    }

    /// Call before the web view is made from `configuration`.
    func install(in configuration: WKWebViewConfiguration) {
        WKWebView.isStubbingHTTP = true
        configuration.setURLSchemeHandler(self, forURLScheme: "http")
        configuration.setURLSchemeHandler(self, forURLScheme: "https")
    }

    var hangingRequestCount: Int { hangingTasks.count }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else { return }
        requestedURLs.append(url)
        requests.append(urlSchemeTask.request)
        reply(to: urlSchemeTask, request: urlSchemeTask.request, redirects: 0)
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        hangingTasks[ObjectIdentifier(urlSchemeTask)] = nil
        stoppedTasks.append(urlSchemeTask)
    }

    private func reply(to task: any WKURLSchemeTask, request: URLRequest, redirects: Int) {
        guard let url = request.url else { return }
        switch route(request) {
        case .html(let html):
            finish(task, url: url, status: 200, headers: ["Content-Type": "text/html; charset=utf-8"], body: Data(html.utf8))
        case .redirect(let target):
            precondition(redirects < 5, "Redirect loop at \(url)")
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString])!
            let newRequest = URLRequest(url: target)
            // WKURLSchemeTaskPrivate; the public API has no redirects.
            let selector = NSSelectorFromString("_didPerformRedirection:newRequest:")
            precondition((task as AnyObject).responds(to: selector), "WKURLSchemeTask cannot redirect")
            _ = (task as AnyObject).perform(selector, with: response, with: newRequest)
            requestedURLs.append(target)
            reply(to: task, request: newRequest, redirects: redirects + 1)
        case .noContent:
            finish(task, url: url, status: 204, headers: [:], body: nil)
        case .download(let filename):
            finish(task, url: url, status: 200,
                   headers: ["Content-Type": "application/octet-stream", "Content-Disposition": "attachment; filename=\"\(filename)\""],
                   body: Data(repeating: 0x2A, count: 1024))
        case .hang:
            hangingTasks[ObjectIdentifier(task)] = task
        case .fail(let error):
            task.didFailWithError(error)
        }
    }

    private func finish(_ task: any WKURLSchemeTask, url: URL, status: Int, headers: [String: String], body: Data?) {
        guard !stoppedTasks.contains(where: { $0 === task }) else { return }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        task.didReceive(response)
        if let body { task.didReceive(body) }
        task.didFinish()
    }

}

extension WKWebView {

    /// While on, web view configurations accept scheme handlers for http and https.
    /// WebKit asks `handlesURLScheme` on any thread; tests set this on the main thread only.
    nonisolated(unsafe) static var isStubbingHTTP = false {
        didSet { _ = swizzleHandlesURLSchemeOnce }
    }

    private static let swizzleHandlesURLSchemeOnce: Void = {
        let original = class_getClassMethod(WKWebView.self, #selector(WKWebView.handlesURLScheme(_:)))!
        let swizzled = class_getClassMethod(WKWebView.self, #selector(WKWebView.stub_handlesURLScheme(_:)))!
        method_exchangeImplementations(original, swizzled)
    }()

    @objc dynamic private class func stub_handlesURLScheme(_ urlScheme: String) -> Bool {
        if isStubbingHTTP, ["http", "https"].contains(urlScheme) { return false }
        return stub_handlesURLScheme(urlScheme)
    }

}

//
//  ExtensionIconSchemeHandler.swift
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

import WebKit

/// The autofill overlay only needs extension icons. The New Tab Page delegates its icon requests to the same responder.
final class ExtensionIconSchemeHandler: NSObject, WKURLSchemeHandler {

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }

        let data = icon(for: url)?.data
        let headers = data.map { ["Content-Type": "image/png", "Content-Length": String($0.count)] }
        guard let response = HTTPURLResponse(url: url, statusCode: data == nil ? 404 : 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
            task.didFailWithError(URLError(.badServerResponse))
            return
        }
        task.didReceive(response)
        task.didReceive(data ?? Data())
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private func icon(for url: URL) -> ExtensionIcon? {
        // The filename stem identifies the icon. Only serve it at its exact duck://extension-icon/<name>.png URL.
        let name = url.deletingPathExtension().lastPathComponent
        guard let icon = ExtensionIcon(rawValue: name), icon.url == url else { return nil }
        return icon
    }
}

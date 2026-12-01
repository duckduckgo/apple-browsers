//
//  ExternalPDFSchemeHandler.swift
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
import WebKit

@MainActor
final class ExternalPDFSchemeHandler: NSObject, WKURLSchemeHandler {

    nonisolated static let scheme = "ddg-external-pdf"

    private let tabs = NSMapTable<WKWebView, Tab>.weakToWeakObjects()
    private var loads: [ObjectIdentifier: Task<Void, Never>] = [:]

    static func install(on configuration: WKWebViewConfiguration) -> ExternalPDFSchemeHandler {
        if let installed = configuration.urlSchemeHandler(forURLScheme: scheme) as? ExternalPDFSchemeHandler {
            return installed
        }
        let handler = ExternalPDFSchemeHandler()
        configuration.setURLSchemeHandler(handler, forURLScheme: scheme)
        return handler
    }

    func register(_ webView: WKWebView, for tab: Tab) {
        tabs.setObject(tab, forKey: webView)
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let request = urlSchemeTask.request
        guard let contentURL = request.url,
              (request.httpMethod ?? "GET") == "GET",
              request.mainDocumentURL == nil || request.mainDocumentURL == contentURL,
              let pdf = tabs.object(forKey: webView)?.externalPDF(forContentURL: contentURL) else {
            urlSchemeTask.didFailWithError(URLError(.resourceUnavailable))
            return
        }

        let id = ObjectIdentifier(urlSchemeTask)
        let fileURL = pdf.url
        loads[id] = Task { [weak self, pdf] in
            defer { self?.loads[id] = nil }
            do {
                let bytes = try await Task.detached {
                    try Self.readPDF(at: fileURL)
                }.value
                withExtendedLifetime(pdf) {}
                guard !Task.isCancelled else { return }

                let response = URLResponse(url: contentURL, mimeType: "application/pdf",
                                           expectedContentLength: bytes.count, textEncodingName: nil)
                urlSchemeTask.didReceive(response)
                urlSchemeTask.didReceive(bytes)
                urlSchemeTask.didFinish()
            } catch {
                guard !Task.isCancelled else { return }
                urlSchemeTask.didFailWithError(URLError(.cannotOpenFile))
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        loads.removeValue(forKey: ObjectIdentifier(urlSchemeTask))?.cancel()
    }

    private nonisolated static func readPDF(at url: URL) throws -> Data {
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { readableURL in
            result = Result { try Data(contentsOf: readableURL) }
        }
        if let coordinationError {
            throw coordinationError
        }
        guard let result else { throw URLError(.cannotOpenFile) }
        return try result.get()
    }
}

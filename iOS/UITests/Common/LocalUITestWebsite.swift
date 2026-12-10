//
//  LocalUITestWebsite.swift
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

import Swifter
import UITestingSupport
import XCTest

final class LocalUITestWebsite {
    static let childLinkTitle = "Open child test page"
    static let refreshedHeading = "Refreshed browsing test page"
    static let duckAISettingsHeading = "Duck.ai Settings route reached"

    struct Page {
        let path: String
        let title: String

        static let first = Page(path: "/first-test-page", title: "First test page")
        static let second = Page(path: "/second-test-page", title: "Second test page")
        static let child = Page(path: "/child-test-page", title: "Child test page")
        static let browsing = Page(path: "/browsing-test", title: "Browsing test page")
        static let autoRefresh = Page(path: "/features/auto-refresh.html", title: "Website that refreshes every 3 seconds.")
        static let storage = Page(path: "/storage-test", title: "Storage test page")

        static func bookmark(_ index: Int) -> Page {
            Page(path: "/bookmark-\(index)", title: "Bookmark test page \(index)")
        }
    }

    private let server: HttpServer
    private let state: PageState
    let hostAndPort: String

    init(serveDuckAISettings: Bool = false) throws {
        let server = HttpServer()
        let state = PageState()
        let pages: [Page] = [.first, .second, .child] + (0..<4).map(Page.bookmark)
        for page in pages {
            // The child-tab test opens the link through the browser's context menu.
            let childLink = page.path == Page.first.path
                ? "<a href=\"\(Page.child.path)\" onclick=\"event.preventDefault()\">\(Self.childLinkTitle)</a>"
                : ""
            let html = "<title>\(page.title)</title><h1>\(page.title)</h1>\(childLink)"
            server[page.path] = { _ in
                state.receivedRequest(for: page.path)
                return .ok(.htmlBody(html))
            }
        }
        server[Page.browsing.path] = { _ in
            state.receivedRequest(for: Page.browsing.path)
            let heading = state.browsingHeading
            let body = Array("<!doctype html><title>Browsing test</title><h1>\(heading)</h1>".utf8)
            return .raw(200, "OK", [
                "Cache-Control": "no-store",
                "Content-Type": "text/html; charset=utf-8",
                "Content-Length": String(body.count),
            ]) { try $0.write(body) }
        }
        let autoRefreshResource = Bundle(for: LocalUITestWebsite.self).url(forResource: "auto-refresh", withExtension: "html")
        server.GET[Page.autoRefresh.path] = { request in
            Self.autoRefreshResponse(for: request, resource: autoRefreshResource, state: state)
        }
        server.GET["/features/auto-refresh-loaded"] = { request in
            guard let token = request.queryParams.first(where: { $0.0 == "run" })?.1,
                  let run = UUID(uuidString: token) else {
                return .badRequest(nil)
            }
            let generation = request.queryParams.first(where: { $0.0 == "generation" })?.1
            if let generation, UUID(uuidString: generation) == nil {
                return .badRequest(nil)
            }
            state.recordAutoRefreshLoad(for: run, generation: generation)
            return .raw(204, "No Content", ["Cache-Control": "no-store"], nil)
        }
        server.GET["/features/auto-refresh-reload"] = { request in
            guard let token = request.queryParams.first(where: { $0.0 == "run" })?.1,
                  let run = UUID(uuidString: token) else {
                return .badRequest(nil)
            }
            let body = Array((state.autoRefreshReloadGeneration(for: run) ?? "").utf8)
            return .raw(200, "OK", [
                "Cache-Control": "no-store",
                "Content-Type": "text/plain; charset=utf-8",
                "Content-Length": "\(body.count)",
            ]) { try $0.write(body) }
        }
        // Cookies are shared across ports. Give each fixture server its own counter cookie.
        let storageCookie = "storageCounter-\(UUID().uuidString)"
        let storageHTML = """
            <!doctype html>
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>\(Page.storage.title)</title>
            <h1>\(Page.storage.title)</h1>
            <button id="increment" type="button">Manual Increment</button>
            <p id="storage-counter"></p>
            <p id="cookie-counter"></p>
            <script>
              const cookiePrefix = '\(storageCookie)=';
              function showCounters() {
                const cookie = document.cookie.split('; ').find(value => value.startsWith(cookiePrefix));
                document.getElementById('storage-counter').textContent =
                  'Storage Counter: ' + (localStorage.getItem('counter') ?? 'undefined');
                document.getElementById('cookie-counter').textContent =
                  'Cookie Counter: ' + (cookie?.slice(cookiePrefix.length) ?? '');
              }
              document.getElementById('increment').addEventListener('click', () => {
                const count = Number(localStorage.getItem('counter')) + 1;
                localStorage.setItem('counter', count);
                document.cookie = cookiePrefix + count + '; Path=/';
                showCounters();
              });
              showCounters();
            </script>
            """
        let storageBody = Array(storageHTML.utf8)
        server[Page.storage.path] = { _ in
            state.receivedRequest(for: Page.storage.path)
            return .raw(200, "OK", [
                "Cache-Control": "no-store",
                "Content-Type": "text/html; charset=utf-8",
                "Content-Length": String(storageBody.count),
            ]) { try $0.write(storageBody) }
        }

        for download in Download.all {
            server[download.path] = { request in
                state.receivedRequest(for: download.path)
                let filename = request.queryParams.first { $0.0 == "name" }?.1 ?? download.filename
                let body = download.body
                var headers = [
                    "Cache-Control": "no-store",
                    "Content-Type": download.contentType,
                    "Content-Length": String(body.count),
                ]
                if download.isAttachment {
                    headers["Content-Disposition"] = "attachment; filename=\"\(filename)\""
                }
                return .raw(200, "OK", headers) { writer in
                    var offset = 0
                    while offset < body.count {
                        let end = min(offset + download.chunkSize, body.count)
                        try writer.write(body.subdata(in: offset..<end))
                        offset = end
                        if download.chunkDelay > 0 {
                            Thread.sleep(forTimeInterval: download.chunkDelay)
                        }
                    }
                }
            }
        }
        Self.configureDuckAISettingsPage(on: server, enabled: serveDuckAISettings)
        server.listenAddressIPv4 = "127.0.0.1"
        try server.start(0, forceIPv4: true, priority: .userInitiated)
        do {
            hostAndPort = "127.0.0.1:\(try server.port())"
        } catch {
            server.stop()
            throw error
        }
        self.server = server
        self.state = state
    }

    private static func configureDuckAISettingsPage(on server: HttpServer, enabled: Bool) {
        guard enabled else { return }
        server["/"] = { request in
            guard request.queryParams.count == 1,
                  request.queryParams.first?.0 == "settings",
                  request.queryParams.first?.1 == "open" else { return .notFound }
            let html = """
            <!doctype html>
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <h1>\(Self.duckAISettingsHeading)</h1>
            """
            let body = Array(html.utf8)
            return .raw(200, "OK", [
                "Content-Type": "text/html; charset=utf-8",
                "Content-Length": String(body.count),
            ]) { try $0.write(body) }
        }
    }

    deinit {
        server.stop()
    }

    private static func autoRefreshResponse(for request: HttpRequest, resource: URL?, state: PageState) -> HttpResponse {
        guard let runValue = request.queryParams.first(where: { $0.0 == "run" })?.1,
              let run = UUID(uuidString: runValue),
              let resource,
              let template = try? String(contentsOf: resource, encoding: .utf8) else {
            return .internalServerError
        }
        let generation = request.queryParams.first(where: { $0.0 == "generation" })?.1
        guard generation.map({ UUID(uuidString: $0) != nil }) ?? true,
              state.recordAutoRefreshRequest(for: run, generation: generation) else {
            return .badRequest(nil)
        }
        let html = template.replacingOccurrences(of: "__AUTO_REFRESH_GENERATION__", with: generation ?? "")
        let body = Array(html.utf8)
        return .raw(200, "OK", [
            "Cache-Control": "no-store",
            "Content-Type": "text/html; charset=utf-8",
            "Content-Length": String(body.count),
        ]) { try $0.write(body) }
    }

    func open(_ page: Page, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        navigate(to: page, in: app, file: file, line: line)
        app.assertPageContains(page.title, file: file, line: line)
    }

    func navigate(to page: Page, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            request(page, in: app, timeout: UITestTimeouts.navigation, file: file, line: line),
            "Browser did not request the local page \(page.path).",
            file: file,
            line: line)
    }

    func request(_ page: Page, in app: XCUIApplication, timeout: TimeInterval, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let request = state.expectRequest(for: page.path)
        app.enterSearchText("http://\(hostAndPort)\(page.path)\r", file: file, line: line)
        return XCTWaiter.wait(for: [request], timeout: timeout) == .completed
    }

    func updateBrowsingPage() {
        state.updateBrowsingPage()
    }

    func autoRefreshURL(run: UUID) -> String {
        "http://\(hostAndPort)\(Page.autoRefresh.path)?run=\(run.uuidString)"
    }

    func requestAutoRefreshReload(for run: UUID, generation: UUID) {
        state.requestAutoRefreshReload(for: run, generation: generation.uuidString)
    }

    func didAutoRefreshLoad(for run: UUID, generation: String) -> Bool {
        state.didAutoRefreshLoad(for: run, generation: generation)
    }

    @discardableResult
    func startDownload(_ download: Download,
                       in app: XCUIApplication,
                       file: StaticString = #filePath,
                       line: UInt = #line) -> String {
        let name = download.uniqueFilename()
        let request = state.expectRequest(for: download.path)
        app.enterSearchText("http://\(hostAndPort)\(download.path)?name=\(name)\r", file: file, line: line)
        XCTAssertTrue(XCTWaiter.wait(for: [request], timeout: UITestTimeouts.navigation) == .completed,
                      "Browser did not request the download \(download.path).",
                      file: file,
                      line: line)
        return name
    }

    private final class PageState {
        private let lock = NSLock()
        private var pending: [String: XCTestExpectation] = [:]
        private var didUpdateBrowsingPage = false
        private var autoRefreshRequestGenerations: [UUID: Set<String>] = [:]
        private var autoRefreshLoads: [UUID: Set<String>] = [:]
        private var autoRefreshReloadGenerations: [UUID: String] = [:]

        var browsingHeading: String {
            lock.withLock { didUpdateBrowsingPage ? LocalUITestWebsite.refreshedHeading : Page.browsing.title }
        }

        func updateBrowsingPage() {
            lock.withLock { didUpdateBrowsingPage = true }
        }

        func recordAutoRefreshRequest(for run: UUID, generation: String?) -> Bool {
            lock.withLock {
                let requestGeneration = generation ?? "initial"
                let wasPreviouslyRequested = autoRefreshRequestGenerations[run, default: []].contains(requestGeneration)
                guard requestGeneration == "initial"
                    || wasPreviouslyRequested
                    || autoRefreshReloadGenerations[run] == requestGeneration else {
                    return false
                }
                autoRefreshRequestGenerations[run, default: []].insert(requestGeneration)
                return true
            }
        }

        func recordAutoRefreshLoad(for run: UUID, generation: String?) {
            lock.withLock {
                let reportedGeneration = generation ?? "initial"
                guard autoRefreshRequestGenerations[run, default: []].contains(reportedGeneration) else { return }
                autoRefreshLoads[run, default: []].insert(reportedGeneration)
                if autoRefreshReloadGenerations[run] == generation {
                    autoRefreshReloadGenerations.removeValue(forKey: run)
                }
            }
        }

        func requestAutoRefreshReload(for run: UUID, generation: String) {
            lock.withLock { autoRefreshReloadGenerations[run] = generation }
        }

        func autoRefreshReloadGeneration(for run: UUID) -> String? {
            lock.withLock { autoRefreshReloadGenerations[run] }
        }

        func didAutoRefreshLoad(for run: UUID, generation: String) -> Bool {
            lock.withLock { autoRefreshLoads[run, default: []].contains(generation) }
        }

        func expectRequest(for path: String) -> XCTestExpectation {
            let expectation = XCTestExpectation(description: "Request for \(path)")
            lock.withLock { pending[path] = expectation }
            return expectation
        }

        func receivedRequest(for path: String) {
            let expectation = lock.withLock { pending.removeValue(forKey: path) }
            expectation?.fulfill()
        }
    }
}

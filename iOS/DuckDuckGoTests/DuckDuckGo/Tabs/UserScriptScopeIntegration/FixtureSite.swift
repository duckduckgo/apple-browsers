//
//  FixtureSite.swift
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

/// Pages served by `StubWebServer` for the user script scope tests.
///
/// `https://example.com/page/<name>` has a login form and three iframes: `same` (same origin), `cross`
/// (`https://other.example`) and `blank` (about:blank, filled by the page). Every frame posts its name and the page's
/// `load` to `FrameScriptProbe`. `addLateFrame()` adds a `late` same-origin iframe to the displayed page, which gets
/// the scripts the tab's user content controller has at that moment. Other paths: `/login` (the form's target),
/// `/redirect?to=<url>` (302), `/nocontent` (204), `/download` (attachment), `/hang` (never answers) and
/// `/unreachable` (fails to load). `move(_:to:)` makes a page redirect from then on.
@MainActor
final class FixtureSite {

    nonisolated static let host = "example.com"
    nonisolated static let otherHost = "other.example"
    nonisolated static let mainFrameName = "main"
    nonisolated static let frameNames = [mainFrameName, "same", "cross", "blank"]
    nonisolated static let subframeNames = ["same", "cross", "blank"]
    /// The same-origin frame `addLateFrame()` adds to a displayed page.
    nonisolated static let lateFrameName = "late"

    private(set) var loadCount = 0
    private var moves: [URL: URL] = [:]

    /// Requests for `page` redirect to `target` from now on, as for a page its site moved.
    func move(_ page: URL, to target: URL) {
        moves[page] = target
    }

    nonisolated static func pageURL(_ name: String, host: String = host) -> URL {
        URL(string: "https://\(host)/page/\(name)")!
    }

    nonisolated static func redirectURL(to target: URL) -> URL {
        var components = URLComponents(string: "https://\(host)/redirect")!
        components.queryItems = [URLQueryItem(name: "to", value: target.absoluteString)]
        return components.url!
    }

    nonisolated static let noContentURL = URL(string: "https://\(host)/nocontent")!
    nonisolated static let downloadURL = URL(string: "https://\(host)/download")!
    nonisolated static let hangURL = URL(string: "https://\(host)/hang")!
    nonisolated static let unreachableURL = URL(string: "https://\(host)/unreachable")!

    /// `url` on `otherHost`: every host gets the same answers.
    nonisolated static func onOtherSite(_ url: URL) -> URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.host = otherHost
        return components.url!
    }

    func reply(to request: URLRequest) -> StubWebServer.Reply {
        guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return .noContent
        }
        if let target = moves[url] { return .redirect(to: target) }
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        switch url.path {
        case let path where path.hasPrefix("/page/") || path == "/login":
            loadCount += 1
            return .html(Self.page(load: loadCount))
        case "/frame":
            return .html(Self.frame(name: query["name"] ?? "?", load: Int(query["load"] ?? "") ?? -1))
        case "/redirect":
            return .redirect(to: URL(string: query["to"] ?? "")!)
        case "/nocontent":
            return .noContent
        case "/download":
            return .download(filename: "fixture.bin")
        case "/hang":
            return .hang
        case "/unreachable":
            return .fail(URLError(.cannotFindHost))
        default:
            return .html("<!doctype html><title>not found</title>")
        }
    }

    private static let loginForm = """
        <form action="/login" method="post">\
        <input type="email" name="email" autocomplete="username">\
        <input type="password" name="password" autocomplete="current-password">\
        <button type="submit">Log in</button></form>
        """

    private static func report(name: String, load: Int) -> String {
        """
        function report(persisted) {
            window.webkit.messageHandlers.\(FrameScriptProbe.handlerName).postMessage({ name: '\(name)', load: \(load), persisted });
        }
        report(false);
        window.addEventListener('pageshow', event => { if (event.persisted) { report(true); } });
        """
    }

    private static func page(load: Int) -> String {
        """
        <!doctype html>
        <html><head><meta name="viewport" content="width=device-width"><title>page \(load)</title></head>
        <body>
        \(loginForm)
        <iframe id="same" src="/frame?name=same&load=\(load)"></iframe>
        <iframe id="cross" src="https://\(otherHost)/frame?name=cross&load=\(load)"></iframe>
        <iframe id="blank"></iframe>
        <a id="next" href="/page/next">next</a>
        <a id="popup" href="/page/popup" target="_blank">popup</a>
        <script>
        \(report(name: mainFrameName, load: load))
        function addLateFrame() {
            const frame = document.createElement('iframe');
            frame.src = '/frame?name=\(lateFrameName)&load=\(load)';
            document.body.appendChild(frame);
        }
        const blank = document.getElementById('blank').contentDocument;
        blank.body.innerHTML = `\(loginForm)`;
        const blankReport = blank.createElement('script');
        blankReport.textContent = "window.webkit.messageHandlers.\(FrameScriptProbe.handlerName).postMessage({ name: 'blank', load: \(load), persisted: false })";
        blank.body.appendChild(blankReport);
        </script>
        </body></html>
        """
    }

    private static func frame(name: String, load: Int) -> String {
        """
        <!doctype html>
        <html><head><meta name="viewport" content="width=device-width"></head>
        <body>\(loginForm)<script>\(report(name: name, load: load))</script></body></html>
        """
    }

}

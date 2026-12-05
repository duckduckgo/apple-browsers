//
//  GPCNavigationUITests.swift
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

final class GPCNavigationUITests: UITestCase {

    override var launchesAppInSetUp: Bool { false }
    override var additionalLaunchEnvironment: [String: String] { ["UITEST_DISABLE_ANIMATIONS": "1"] }

    func testHeaderPathWithGPCEnabled() throws {
        try checkNavigation(useNativeAPI: false, gpcEnabled: true)
    }

    func testHeaderPathWithGPCDisabled() throws {
        try checkNavigation(useNativeAPI: false, gpcEnabled: false)
    }

    func testNativePathWithGPCEnabled() throws {
        guard #available(iOS 27, *) else { throw XCTSkip("Native GPC requires iOS 27") }
        try checkNavigation(useNativeAPI: true, gpcEnabled: true)
    }

    func testNativePathWithGPCDisabled() throws {
        guard #available(iOS 27, *) else { throw XCTSkip("Native GPC requires iOS 27") }
        try checkNavigation(useNativeAPI: true, gpcEnabled: false)
    }

    private func checkNavigation(useNativeAPI: Bool, gpcEnabled: Bool) throws {
        let server = HttpServer()
        defer { server.stop() }
        let configServed = XCTestExpectation(description: "App fetched the local GPC privacy configuration")
        Self.addRoutes(to: server, configServed: configServed)
        server.listenAddressIPv4 = "127.0.0.1"
        try server.start(0, forceIPv4: true, priority: .userInitiated)
        let port = try server.port()
        app.launchArguments += [
            "-isInternalUser", "true", "-privacyConfigURL", "http://127.0.0.1:\(port)/config",
            "-ff.gpcApiMigration", String(useNativeAPI),
            // AppSettings reads a typed Bool. A bare "false" in the argument domain is a String.
            "-com.duckduckgo.ios.sendDoNotSell", gpcEnabled ? "<true/>" : "<false/>"
        ]
        app.launch()
        wait(for: [configServed], timeout: UITestTimeouts.navigation)

        for host in ["localhost", "127.0.0.1"] {
            app.openURL("http://\(host):\(port)/page", expecting: "GPC check complete: \(host)")
            let sendsDocumentHeader = host == "127.0.0.1" && gpcEnabled
            // WebKit applies the main frame's preference to its frames and resources. The legacy path rewrites only the main request.
            let embeddedHeader = useNativeAPI && sendsDocumentHeader ? "1" : "absent"
            let expected = [
                "Document header: \(sendsDocumentHeader ? "1" : "absent")",
                "Document JS: \(gpcEnabled)",
                "Frame header: \(embeddedHeader); JS: \(gpcEnabled)",
                "Resource header: \(embeddedHeader)"
            ]
            let labels = app.webViews.staticTexts.allElementsBoundByIndex.map(\.label)
            let signals = labels.filter { $0.hasPrefix("Document ") || $0.hasPrefix("Frame ") || $0.hasPrefix("Resource ") }
            XCTAssertEqual(signals.sorted(), expected.sorted(), "GPC signals observed on \(host)")
        }
    }

    private static func addRoutes(to server: HttpServer, configServed: XCTestExpectation) {
        let config = """
        {"features":{"gpc":{"state":"enabled","exceptions":[],"settings":{"gpcHeaderEnabledSites":["127.0.0.1"]}}}}
        """
        server["/config"] = { _ in
            .raw(200, "OK", ["Content-Type": "application/json", "ETag": #""gpc-test""#, "Content-Length": String(config.utf8.count)]) {
                try $0.write(Array(config.utf8))
                configServed.fulfill()
            }
        }
        // Both hosts reach this listener. Only 127.0.0.1 is allowlisted. Embedded requests always go to localhost.
        server["/page"] = { request in
            let header = Self.gpcHeader(in: request)
            return response("""
            <p>Document header: \(header)</p><p id="signal"></p><p id="resource"></p><p id="frame"></p>
            <p id="complete"></p>
            <script>
              function checkComplete() {
                if (document.getElementById('resource').textContent && document.getElementById('frame').textContent)
                  document.getElementById('complete').textContent = 'GPC check complete: ' + location.hostname;
              }
              document.getElementById('signal').textContent = 'Document JS: ' + navigator.globalPrivacyControl;
              window.addEventListener('message', event => {
                if (event.source === document.querySelector('iframe').contentWindow)
                  document.getElementById('frame').textContent = event.data;
                checkComplete();
              });
              const peer = 'http://localhost:' + location.port;
              const frame = document.createElement('iframe');
              frame.src = peer + '/frame';
              document.body.appendChild(frame);
              const script = document.createElement('script');
              script.onload = checkComplete;
              script.src = peer + '/resource.js';
              document.body.appendChild(script);
            </script>
            """, contentType: "text/html")
        }
        server["/frame"] = { request in
            response("""
            <script>parent.postMessage('Frame header: \(Self.gpcHeader(in: request)); JS: ' + navigator.globalPrivacyControl, '*')</script>
            """, contentType: "text/html")
        }
        server["/resource.js"] = { request in
            let script = "document.getElementById('resource').textContent = 'Resource header: \(Self.gpcHeader(in: request))'"
            return response(script, contentType: "application/javascript")
        }
    }

    // Both pages embed the same URLs. Each result must describe a new request received by this server.
    private static func response(_ body: String, contentType: String) -> HttpResponse {
        let bytes = Array(body.utf8)
        return .raw(200, "OK", ["Content-Type": contentType, "Cache-Control": "no-store", "Content-Length": String(bytes.count)]) {
            try $0.write(bytes)
        }
    }

    private static func gpcHeader(in request: HttpRequest) -> String {
        switch request.headers["sec-gpc"] {
        case nil: return "absent"
        case "1": return "1"
        default: return "unexpected value"
        }
    }
}

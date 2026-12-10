//
//  FrameScriptProbe.swift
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

import BrowserServicesKit
import Foundation
import UserScript
import WebKit
import XCTest

/// The content blocking assets' user scripts, by the id each one leaves in `navigator._duckduckgoloader_` of the
/// frame and content world it ran in (`UserScript.prepareScriptSource`).
struct UserScriptCatalog {

    struct Entry: Hashable {
        let id: String
        /// The script's type and content world, like `ContentScopeUserScript (page)`.
        let name: String
        let isPageWorld: Bool
        let isForMainFrameOnly: Bool
        let isEssential: Bool
    }

    let entries: [Entry]

    @MainActor
    init(_ assets: UserContentController.ContentBlockingAssets) throws {
        let essential = Set(assets.userScripts.essentialProtections.map { ObjectIdentifier($0) })
        entries = try assets.wkUserScripts.compactMap { wkUserScript in
            guard let userScript = wkUserScript.userScript else { return nil }
            let id = try XCTUnwrap(Self.loaderID(in: wkUserScript.source), "\(type(of: userScript)) has no loader id")
            let isPageWorld = userScript.getContentWorld() == .page
            return Entry(id: id,
                         name: "\(type(of: userScript)) (\(isPageWorld ? "page" : "isolated"))",
                         isPageWorld: isPageWorld,
                         isForMainFrameOnly: wkUserScript.isForMainFrameOnly,
                         isEssential: essential.contains(ObjectIdentifier(userScript)))
        }
    }

    /// Every script, as the main frame runs them.
    var mainFrame: Set<String> { Set(entries.map(\.name)) }
    /// The scripts a subframe runs with every script in all frames.
    var allInSubframes: Set<String> { Set(entries.filter { !$0.isForMainFrameOnly }.map(\.name)) }
    /// The scripts a subframe runs with essential protections only.
    var essentialInSubframes: Set<String> { Set(entries.filter { !$0.isForMainFrameOnly && $0.isEssential }.map(\.name)) }

    func names(ids: [String], pageWorld: Bool) -> Set<String> {
        Set(entries.filter { $0.isPageWorld == pageWorld && ids.contains($0.id) }.map(\.name))
    }

    private static func loaderID(in source: String) -> String? {
        guard let range = source.range(of: #"_duckduckgoloader_\.includes\('(-?\d+)'\)"#, options: .regularExpression) else { return nil }
        return source[range].components(separatedBy: "'")[1]
    }

}

/// Fixture pages report their frames here; the probe then checks which user scripts run in each frame.
/// Every frame of a page shares the page's `load`, a number the server gives each main frame response.
@MainActor
final class FrameScriptProbe: NSObject, WKScriptMessageHandler {

    static let handlerName = "scopeProbe"

    struct Report {
        let name: String
        let load: Int
        let persisted: Bool
        let frame: WKFrameInfo
    }

    private(set) var reports: [Report] = []

    func install(in userContentController: WKUserContentController) {
        userContentController.add(self, contentWorld: .page, name: Self.handlerName)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let name = body["name"] as? String,
              let load = body["load"] as? Int else { return }
        reports.append(Report(name: name, load: load, persisted: body["persisted"] as? Bool ?? false, frame: message.frameInfo))
    }

    /// The `load` of the page the main frame shows last.
    var currentLoad: Int? { reports.last { $0.name == FixtureSite.mainFrameName }?.load }

    /// Waits for frame `name` of page `load` to report.
    func waitForFrame(_ name: String, load: Int, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) async throws {
        let reported: Bool? = try await wait(timeout: timeout, file: file, line: line) {
            self.frame(named: name, load: load) != nil ? true : nil
        }
        XCTAssertEqual(reported, true, "Frame \(name) of page \(load) did not report", file: file, line: line)
    }

    /// Waits for a page newer than `load` to report all its frames, and returns its `load`.
    func waitForPage(after load: Int?, timeout: TimeInterval = 10,
                     file: StaticString = #filePath, line: UInt = #line) async throws -> Int {
        let page: Int? = try await wait(timeout: timeout, file: file, line: line) {
            guard let current = self.currentLoad, current > (load ?? -1) else { return nil }
            return self.hasAllFrames(of: current) ? current : nil
        }
        return try XCTUnwrap(page, "No new page after load \(load ?? -1)", file: file, line: line)
    }

    /// Waits for a page to load and report all its frames after the first `reportCount` reports, and returns its
    /// `load`. A reload can open the subframes at the addresses its history entry has, with an earlier `load`:
    /// those count as frames of the new page.
    func waitForPage(since reportCount: Int, timeout: TimeInterval = 10,
                     file: StaticString = #filePath, line: UInt = #line) async throws -> Int {
        let page: Int? = try await wait(timeout: timeout, file: file, line: line) {
            let fresh = self.reports.dropFirst(reportCount)
            guard let main = fresh.last(where: { $0.name == FixtureSite.mainFrameName && !$0.persisted }) else { return nil }
            guard Set(fresh.map(\.name)).isSuperset(of: FixtureSite.frameNames) else { return nil }
            for name in FixtureSite.subframeNames where !fresh.contains(where: { $0.name == name && $0.load == main.load }) {
                self.restoredSubframes[Self.key(name, main.load)] = fresh.last { $0.name == name }
            }
            return main.load
        }
        return try XCTUnwrap(page, "No new page after report \(reportCount)", file: file, line: line)
    }

    /// The catalog's scripts that ran in every frame of page `load`, by frame name.
    func scripts(in webView: WKWebView, load: Int, catalog: UserScriptCatalog, frames: [String] = FixtureSite.frameNames,
                 file: StaticString = #filePath, line: UInt = #line) async throws -> [String: Set<String>] {
        var result: [String: Set<String>] = [:]
        for name in frames {
            let frame = try XCTUnwrap(frame(named: name, load: load), "Frame \(name) of page \(load) did not report", file: file, line: line)
            var names = Set<String>()
            for world in [WKContentWorld.page, .defaultClient] {
                let ids = try await evaluate(Self.loaderIDs, in: webView, frame: frame, world: world) as? [String] ?? []
                names.formUnion(catalog.names(ids: ids, pageWorld: world == .page))
            }
            result[name] = names
        }
        return result
    }

    /// Runs `functionBody` in the page world of frame `name` of page `load`.
    func run(_ functionBody: String, inFrame name: String, load: Int, of webView: WKWebView,
             file: StaticString = #filePath, line: UInt = #line) async throws -> Any? {
        let frame = try XCTUnwrap(frame(named: name, load: load), "Frame \(name) of page \(load) did not report", file: file, line: line)
        return try await evaluate(functionBody, in: webView, frame: frame, world: .page)
    }

    private static let loaderIDs = "return Array.from(navigator._duckduckgoloader_ || [])"

    private func frame(named name: String, load: Int) -> WKFrameInfo? {
        (reports.last { $0.name == name && $0.load == load } ?? restoredSubframes[Self.key(name, load)])?.frame
    }

    private var restoredSubframes: [String: Report] = [:]

    private static func key(_ name: String, _ load: Int) -> String { "\(name)#\(load)" }

    private func hasAllFrames(of load: Int) -> Bool {
        FixtureSite.frameNames.allSatisfy { frame(named: $0, load: load) != nil }
    }

    /// `callAsyncJavaScript`: the Swift overlay of `evaluateJavaScript` traps on a nil result.
    private func evaluate(_ functionBody: String, in webView: WKWebView, frame: WKFrameInfo, world: WKContentWorld) async throws -> Any? {
        try await webView.callAsyncJavaScript(functionBody, in: frame, contentWorld: world)
    }

    private func wait<T>(timeout: TimeInterval, file: StaticString = #filePath, line: UInt = #line,
                         _ condition: @MainActor () async -> T?) async throws -> T? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let value = await condition() { return value }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return await condition()
    }

}

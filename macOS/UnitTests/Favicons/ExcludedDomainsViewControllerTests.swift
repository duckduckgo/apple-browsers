//
//  ExcludedDomainsViewControllerTests.swift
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

import AppKit
import Combine
import PrivacyConfig
import PrivacyConfigTestsUtils
import XCTest
@testable import DuckDuckGo_Privacy_Browser

final class ExcludedDomainsViewControllerTests: XCTestCase {

    @MainActor
    func testDecodedImageUpdatePreservesSelectionWithoutAnotherCacheLookup() async throws {
        let fixture = try makeFixture(domains: ["example.com"])
        defer { fixture.window.close() }
        let cell = try cell(in: fixture.controller)
        fixture.controller.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        let lookupCount = fixture.imageCache.getFaviconWithURLCalls.count
        let image = NSImage(size: NSSize(width: 32, height: 32))
        let faviconURL = try XCTUnwrap(URL(string: "https://example.com/favicon.ico"))

        NotificationCenter.default.postFaviconCacheUpdated(faviconURLs: [faviconURL],
                                                         documentURLs: [URL(string: "https://example.com")!],
                                                         imagesByURL: [faviconURL: image])
        await drainMainQueue()

        XCTAssertTrue(cell.imageView?.image === image)
        XCTAssertEqual(fixture.imageCache.getFaviconWithURLCalls.count, lookupCount)
        XCTAssertEqual(fixture.controller.tableView.selectedRow, 0)
        XCTAssertTrue(fixture.controller.tableView.view(atColumn: 0, row: 0, makeIfNecessary: false) === cell)
    }

    @MainActor
    func testSubdomainUpdateUsesResolvedFaviconURL() async throws {
        let fixture = try makeFixture(domains: ["example.com"])
        defer { fixture.window.close() }
        let cell = try cell(in: fixture.controller)
        let lookupCount = fixture.imageCache.getFaviconWithURLCalls.count
        let image = NSImage(size: NSSize(width: 32, height: 32))
        let faviconURL = try XCTUnwrap(URL(string: "https://example.com/favicon.ico"))

        NotificationCenter.default.postFaviconCacheUpdated(faviconURLs: [faviconURL],
                                                         documentURLs: [URL(string: "https://www.example.com/page")!],
                                                         imagesByURL: [faviconURL: image])
        await drainMainQueue()

        XCTAssertTrue(cell.imageView?.image === image)
        XCTAssertEqual(fixture.imageCache.getFaviconWithURLCalls.count, lookupCount)
    }

    @MainActor
    func testUnrelatedUpdateDoesNotChangeImageOrRequestFavicon() async throws {
        let fixture = try makeFixture(domains: ["example.com"])
        defer { fixture.window.close() }
        let cell = try cell(in: fixture.controller)
        let originalImage = cell.imageView?.image
        let lookupCount = fixture.imageCache.getFaviconWithURLCalls.count
        let faviconURL = try XCTUnwrap(URL(string: "https://other.example/favicon.ico"))

        NotificationCenter.default.postFaviconCacheUpdated(faviconURLs: [faviconURL],
                                                         documentURLs: [URL(string: "https://other.example")!],
                                                         imagesByURL: [faviconURL: NSImage(size: NSSize(width: 32, height: 32))])
        await drainMainQueue()

        XCTAssertTrue(cell.imageView?.image === originalImage)
        XCTAssertEqual(fixture.imageCache.getFaviconWithURLCalls.count, lookupCount)
    }

    @MainActor
    func testLateUpdateDoesNotOverwriteFilteredRowForAnotherDomain() async throws {
        let fixture = try makeFixture(domains: ["example.com", "other.example"])
        defer { fixture.window.close() }
        _ = try cell(in: fixture.controller)
        fixture.controller.searchField.stringValue = "other.example"
        fixture.controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: fixture.controller.searchField))
        fixture.controller.view.layoutSubtreeIfNeeded()
        let cell = try cell(in: fixture.controller)
        let originalImage = cell.imageView?.image
        let lookupCount = fixture.imageCache.getFaviconWithURLCalls.count
        let faviconURL = try XCTUnwrap(URL(string: "https://example.com/favicon.ico"))

        NotificationCenter.default.postFaviconCacheUpdated(faviconURLs: [faviconURL],
                                                         documentURLs: [URL(string: "https://example.com")!],
                                                         imagesByURL: [faviconURL: NSImage(size: NSSize(width: 32, height: 32))])
        await drainMainQueue()

        XCTAssertEqual(cell.textField?.stringValue, "other.example")
        XCTAssertTrue(cell.imageView?.image === originalImage)
        XCTAssertEqual(fixture.imageCache.getFaviconWithURLCalls.count, lookupCount)
    }

    @MainActor
    private func makeFixture(domains: [String]) throws -> (controller: ExcludedDomainsViewController,
                                                          window: NSWindow,
                                                          imageCache: CapturingFaviconImageCache) {
        let imageCache = CapturingFaviconImageCache()
        let referenceCache = CapturingFaviconReferenceCache()
        referenceCache.getFaviconURLForHost = { host, _ in URL(string: "https://\(host)/favicon.ico") }
        imageCache.getFaviconWithURL = { url in
            Favicon(identifier: UUID(), url: url, image: nil, relation: .favicon, documentUrl: url, dateCreated: Date())
        }
        let featureFlagger = MockFeatureFlagger()
        let manager = FaviconManager(cacheType: .inMemory,
                                     bookmarkManager: MockBookmarkManager(),
                                     fireproofDomains: MockFireproofDomains(domains: []),
                                     privacyConfigurationManager: MockPrivacyConfigurationManager(),
                                     featureFlagger: featureFlagger,
                                     faviconRasterizer: FaviconTestFixtures.makeRasterizer(featureFlagger: featureFlagger),
                                     imageCache: { _ in imageCache },
                                     referenceCache: { _ in referenceCache })
        let controller = ExcludedDomainsViewController(model: ExcludedDomainsModelStub(domains: domains), faviconManagement: manager)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 475, height: 307),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        controller.view.layoutSubtreeIfNeeded()
        return (controller, window, imageCache)
    }

    @MainActor
    private func cell(in controller: ExcludedDomainsViewController) throws -> NSTableCellView {
        try XCTUnwrap(controller.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView)
    }

    @MainActor
    private func drainMainQueue() async {
        let drained = expectation(description: "Favicon update delivered on main queue")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 1)
    }
}

private final class ExcludedDomainsModelStub: ExcludedDomainsViewModel {
    var domains: [String]
    var needsReconnectToApplyChangesPublisher: AnyPublisher<Bool, Never> {
        Just(false).eraseToAnyPublisher()
    }

    init(domains: [String]) {
        self.domains = domains
    }

    func add(domain: String) { domains.append(domain) }
    func remove(domain: String) { domains.removeAll { $0 == domain } }

    @MainActor
    func askUserToReportIssues(withDomain domain: String, in window: NSWindow?) async { }
}

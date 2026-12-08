//
//  OfflineGamesTabTests.swift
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
import XCTest
@testable import Core
@testable import DuckDuckGo

final class OfflineGamesTabTests: XCTestCase {

    @MainActor
    func testWhenOfflineGamesFlagIsOnThenTheOfflineErrorPageOffersAGame() {
        let sut = TabViewController.fake(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.offlineGames]))

        failWithoutConnection(sut)

        XCTAssertFalse(sut.errorReportBrokenSiteButton.isHidden)
        XCTAssertEqual(sut.errorReportBrokenSiteButton.title(for: .normal), UserText.offlineGamesPlayButton)
    }

    @MainActor
    func testWhenOfflineGamesFlagIsOffThenTheOfflineErrorPageOffersNoGame() {
        let sut = TabViewController.fake(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: []))

        failWithoutConnection(sut)

        XCTAssertTrue(sut.errorReportBrokenSiteButton.isHidden)
    }

    @MainActor
    private func failWithoutConnection(_ sut: TabViewController) {
        sut.loadViewIfNeeded()
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet,
                            userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "https://example.com")!])
        sut.webView(sut.webView, didFailProvisionalNavigation: nil, withError: error)
        // The tab waits 0.3 s before it shows an error, in case the load recovers.
        let shown = expectation(description: "Error page shown")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { shown.fulfill() }
        wait(for: [shown], timeout: 2)
    }
}

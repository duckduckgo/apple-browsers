//
//  SearchBarUITests.swift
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

import XCTest
import UITestingSupport

final class SearchBarUITests: UITestCase {

    func testTypedAddressBarTextSurvivesPageReloadAndCanBeAppended() throws {
        let site = try localWebsite()
        let run = UUID()
        app.openURL(site.autoRefreshURL(run: run), expecting: LocalUITestWebsite.Page.autoRefresh.title)
        XCTAssertTrue(waitForAutoRefreshLoad("initial", for: run, at: site))

        let addressBar = app.searchEntry
        addressBar.tapWhenHittable(in: app)
        addressBar.typeText("abcd")
        XCTAssertEqual(addressBar.value as? String, "abcd")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard disappeared while editing the address bar.")

        let firstReload = UUID()
        site.requestAutoRefreshReload(for: run, generation: firstReload)
        XCTAssertTrue(waitForAutoRefreshLoad(firstReload.uuidString, for: run, at: site), "The fixture did not record the first requested reload.")
        XCTAssertTrue(addressBar.wait(for: NSPredicate(format: "value == %@", "abcd"), timeout: UITestTimeouts.navigation))
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard disappeared after the page reloaded.")

        addressBar.typeText("efgh")
        XCTAssertEqual(addressBar.value as? String, "abcdefgh")
        let secondReload = UUID()
        site.requestAutoRefreshReload(for: run, generation: secondReload)
        XCTAssertTrue(waitForAutoRefreshLoad(secondReload.uuidString, for: run, at: site), "The fixture did not record the second requested reload.")
        XCTAssertTrue(addressBar.wait(for: NSPredicate(format: "value == %@", "abcdefgh"), timeout: UITestTimeouts.navigation))

        addressBar.typeText("ijkl")
        XCTAssertEqual(addressBar.value as? String, "abcdefghijkl")
    }

    private func waitForAutoRefreshLoad(_ generation: String, for run: UUID, at site: LocalUITestWebsite) -> Bool {
        let predicate = NSPredicate { _, _ in site.didAutoRefreshLoad(for: run, generation: generation) }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        return XCTWaiter.wait(for: [expectation], timeout: UITestTimeouts.navigation) == .completed
    }
}

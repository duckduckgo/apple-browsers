//
//  ContentBlockerRulesIdentifierTests.swift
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
@testable import BrowserServicesKit

final class ContentBlockerRulesIdentifierTests: XCTestCase {

    private func identifier(unblockSurrogateRules: Bool) -> ContentBlockerRulesIdentifier {
        ContentBlockerRulesIdentifier(name: "TrackerDataSet",
                                      tdsEtag: "etag",
                                      tempListId: "temp",
                                      allowListId: "allow",
                                      unprotectedSitesHash: "sites",
                                      unblockSurrogateRules: unblockSurrogateRules)
    }

    func testWhenSurrogateRulesAreUnblockedThenRulesAreStoredSeparately() {
        let blocking = identifier(unblockSurrogateRules: false)
        let unblocking = identifier(unblockSurrogateRules: true)

        XCTAssertNotEqual(blocking.stringValue, unblocking.stringValue)
        XCTAssertEqual(blocking.compare(with: unblocking), .unblockSurrogateRules)
        XCTAssertNotEqual(blocking, unblocking)
    }

    func testWhenSurrogateRulesAreBlockedThenStringValueIsUnchanged() {
        XCTAssertEqual(identifier(unblockSurrogateRules: false).stringValue, "\"TrackerDataSet\"\"etag\"\"temp\"\"allow\"\"sites\"")
    }

    func testWhenIdentifierIsEncodedThenItDecodesToTheSameValue() throws {
        let original = identifier(unblockSurrogateRules: true)
        let decoded = try JSONDecoder().decode(ContentBlockerRulesIdentifier.self, from: JSONEncoder().encode(original))

        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.stringValue, original.stringValue)
    }

    func testWhenIdentifierWasStoredBeforeSurrogateSettingThenItDecodesAsBlocking() throws {
        let stored = #"{"name":"\"TrackerDataSet\"","tdsEtag":"\"etag\"","tempListId":"\"temp\"","#
            + #""allowListId":"\"allow\"","unprotectedSitesHash":"\"sites\""}"#
        let decoded = try JSONDecoder().decode(ContentBlockerRulesIdentifier.self, from: Data(stored.utf8))

        XCTAssertEqual(decoded, identifier(unblockSurrogateRules: false))
    }
}

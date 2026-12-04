//
//  ProtectionStatusTests.swift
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
@testable import PrivacyDashboard

final class ProtectionStatusTests: XCTestCase {

    func testWhenUserScriptsAreNotLimitedThenTheDashboardGetsFalse() throws {
        let status = ProtectionStatus(unprotectedTemporary: false, enabledFeatures: ["contentBlocking"], allowlisted: false, denylisted: false)

        let json = try encoded(status)

        XCTAssertEqual(json["userScriptsMainFrameOnly"] as? Bool, false)
    }

    func testWhenUserScriptsRunInTheMainFrameOnlyThenTheDashboardGetsItNextToAnUnchangedToggleState() throws {
        let status = ProtectionStatus(unprotectedTemporary: false,
                                      enabledFeatures: ["contentBlocking"],
                                      allowlisted: false,
                                      denylisted: false,
                                      userScriptsMainFrameOnly: true)

        let json = try encoded(status)

        XCTAssertEqual(json["userScriptsMainFrameOnly"] as? Bool, true)
        XCTAssertEqual(json["unprotectedTemporary"] as? Bool, false)
        XCTAssertEqual(json["allowlisted"] as? Bool, false)
        XCTAssertEqual(json["denylisted"] as? Bool, false)
        XCTAssertEqual(json["enabledFeatures"] as? [String], ["contentBlocking"])
    }

    private func encoded(_ status: ProtectionStatus) throws -> [String: Any] {
        let data = try JSONEncoder().encode(status)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

}

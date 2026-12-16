//
//  AIChatUserScriptResponsesTests.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
@testable import AIChat

final class AIChatUserScriptResponsesTests: XCTestCase {

    func testResponsesAreCodableRoundTrip() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        // AIChatOKResponse
        let ok = AIChatOKResponse()
        let okData = try encoder.encode(ok)
        let okDecoded = try decoder.decode(AIChatOKResponse.self, from: okData)
        XCTAssertEqual(okDecoded, ok)

        // AIChatErrorResponse
        let error = AIChatErrorResponse(reason: "invalid index")
        let errorData = try encoder.encode(error)
        let errorDecoded = try decoder.decode(AIChatErrorResponse.self, from: errorData)
        XCTAssertEqual(errorDecoded, error)
    }
}

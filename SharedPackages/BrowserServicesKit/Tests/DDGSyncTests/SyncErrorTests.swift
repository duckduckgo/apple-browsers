//
//  SyncErrorTests.swift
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
@testable import DDGSync

final class SyncErrorTests: XCTestCase {

    func testWhenUnexpectedStatusCodeIsBridgedToNSErrorThenStatusCodeIsTheUnderlyingError() {
        let nsError = SyncError.unexpectedStatusCode(503) as NSError

        XCTAssertEqual(nsError.domain, "DDGSync.SyncError")
        XCTAssertEqual(nsError.code, 1)
        let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        XCTAssertEqual(underlying?.domain, "HTTPStatusCode")
        XCTAssertEqual(underlying?.code, 503)
    }
}

//
//  SyncAuditLogPixelTests.swift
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
import DDGSync
@_spi(Testing) import PixelKit
@testable import DuckDuckGo_Privacy_Browser

final class SyncAuditLogPixelTests: XCTestCase {
    func testDiagnosticsMapToDailyMacOSPixels() {
        let pixelFiring = PixelKitMock()
        let mapping = SyncAuditLogPixelHandler(pixelFiring: pixelFiring)

        mapping.fire(.fetchError(statusCode: 418))
        mapping.fire(.unknownVersion)
        mapping.fire(.undecryptable(.deviceInfoDecryptError))

        XCTAssertEqual(pixelFiring.actualFireCalls.map(\.pixel.name), [
            "sync_audit_log_fetch_error_mac",
            "sync_audit_log_unknown_version_mac",
            "sync_audit_log_undecryptable_mac"
        ])
        XCTAssertEqual(pixelFiring.actualFireCalls.map(\.frequency), [.daily, .daily, .daily])
        XCTAssertEqual(pixelFiring.actualFireCalls.map(\.pixel.parameters),
                       [["status_code": "418"], nil, ["reason": "device_info_decrypt_error"]])
        XCTAssertTrue(pixelFiring.actualFireCalls.allSatisfy { $0.pixel.namePrefix == PixelKitNamePrefix.none })
    }
}

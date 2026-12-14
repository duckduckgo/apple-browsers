//
//  AutofillPreferencesIntegrationTests.swift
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
@testable import DuckDuckGo_Privacy_Browser

/// Each part of the app makes its own `AutofillPreferences`. A setting that one instance writes must be the setting
/// that all the others read. Unit tests cannot check this, because there the default store is a stub.
final class AutofillPreferencesIntegrationTests: XCTestCase {

    func testWhenAutoLockThresholdChanges_ThenAnotherInstanceReadsTheNewValue() {
        let reader = AutofillPreferences()
        let writer = AutofillPreferences()
        let originalThreshold = reader.autoLockThreshold
        addTeardownBlock {
            writer.autoLockThreshold = originalThreshold
        }

        let newThreshold: AutofillAutoLockThreshold = originalThreshold == .oneMinute ? .fiveMinutes : .oneMinute
        writer.autoLockThreshold = newThreshold

        XCTAssertEqual(reader.autoLockThreshold, newThreshold)
    }

    func testWhenAutoLockIsTurnedOnOrOff_ThenAnotherInstanceReadsTheNewValue() {
        let reader = AutofillPreferences()
        let writer = AutofillPreferences()
        let wasAutoLockEnabled = reader.isAutoLockEnabled
        addTeardownBlock {
            writer.isAutoLockEnabled = wasAutoLockEnabled
        }

        writer.isAutoLockEnabled = !wasAutoLockEnabled

        XCTAssertEqual(reader.isAutoLockEnabled, !wasAutoLockEnabled)
    }

}

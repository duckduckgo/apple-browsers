//
//  DuckAiVoiceChatShieldScopeTests.swift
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

final class DuckAiVoiceChatShieldScopeTests: XCTestCase {

    private let duckAiHost = URL.duckAi.host!

    private func isOnlyMicInPlay(
        domain: String = "duck.ai",
        used: Permissions = Permissions(),
        persisted: [PermissionType] = [],
        aiChatHost: String? = "duck.ai"
    ) -> Bool {
        DuckAiVoiceChatShieldScope.isOnlyMicInPlay(
            domain: domain,
            usedPermissions: used,
            persistedPermissionTypes: persisted,
            aiChatHost: aiChatHost
        )
    }

    // MARK: - Domain scoping

    func testWhenDomainIsNotAiChatHostThenReturnsFalse() {
        XCTAssertFalse(isOnlyMicInPlay(domain: "example.com"))
        XCTAssertFalse(isOnlyMicInPlay(domain: "duckduckgo.com"))
    }

    func testWhenAIChatHostIsNilThenReturnsFalse() {
        XCTAssertFalse(isOnlyMicInPlay(aiChatHost: nil))
    }

    // MARK: - Positive cases (only mic, or nothing)

    func testWhenDuckAiAndNoPermissionsThenReturnsTrue() {
        XCTAssertTrue(isOnlyMicInPlay())
    }

    func testWhenDuckAiAndOnlyMicUsedThenReturnsTrue() {
        var used = Permissions()
        used[.microphone] = .active

        XCTAssertTrue(isOnlyMicInPlay(used: used))
    }

    func testWhenDuckAiAndOnlyMicPersistedThenReturnsTrue() {
        XCTAssertTrue(isOnlyMicInPlay(persisted: [.microphone]))
    }

    func testWhenDuckAiAndMicUsedAndPersistedThenReturnsTrue() {
        var used = Permissions()
        used[.microphone] = .active

        XCTAssertTrue(isOnlyMicInPlay(used: used, persisted: [.microphone]))
    }

    // MARK: - Non-mic permissions block the short-circuit

    func testWhenNonMicPermissionUsedThenReturnsFalse() {
        var used = Permissions()
        used[.notification] = .active

        XCTAssertFalse(isOnlyMicInPlay(used: used))
    }

    func testWhenNonMicPermissionPersistedThenReturnsFalse() {
        XCTAssertFalse(isOnlyMicInPlay(persisted: [.notification]))
    }

    /// Guards the click-routing regression: with OS mic denied AND another permission in
    /// play, the predicate must return `false` so the shield-click reaches the Permission
    /// Center instead of being short-circuited to the OS-disabled mic popover.
    func testWhenMicPlusNonMicInPlayThenReturnsFalse() {
        var used = Permissions()
        used[.microphone] = .active
        used[.notification] = .active

        XCTAssertFalse(isOnlyMicInPlay(used: used, persisted: [.microphone, .notification]))
    }

    func testWhenAnyExternalSchemePersistedThenReturnsFalse() {
        XCTAssertFalse(isOnlyMicInPlay(persisted: [.externalScheme(scheme: "zoom")]))
    }
}

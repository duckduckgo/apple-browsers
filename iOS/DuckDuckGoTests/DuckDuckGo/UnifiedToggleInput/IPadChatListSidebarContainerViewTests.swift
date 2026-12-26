//
//  IPadChatListSidebarContainerViewTests.swift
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

import UIKit
import XCTest
@testable import DuckDuckGo

@MainActor
final class IPadChatListSidebarContainerViewTests: XCTestCase {

    func testWhenOnboardingLocksTheSidebarThenItsButtonsAndListAreDimmedAndDisabled() {
        let sut = IPadChatListSidebarContainerView()

        sut.setOnboardingLocked(true)

        XCTAssertTrue(sut.isOnboardingLocked)
        for button in [sut.showChatsButton, sut.newChatButton, sut.upgradeButton] {
            XCTAssertFalse(button.isEnabled)
            XCTAssertEqual(button.alpha, 0.5)
        }
        XCTAssertFalse(sut.isUserInteractionEnabled)
        XCTAssertEqual(sut.alpha, 0.5)
    }

    func testWhenOnboardingUnlocksTheSidebarThenItsButtonsAndListAreRestored() {
        let sut = IPadChatListSidebarContainerView()
        sut.setOnboardingLocked(true)

        sut.setOnboardingLocked(false)

        XCTAssertFalse(sut.isOnboardingLocked)
        for button in [sut.showChatsButton, sut.newChatButton, sut.upgradeButton] {
            XCTAssertTrue(button.isEnabled)
            XCTAssertEqual(button.alpha, 1)
        }
        XCTAssertTrue(sut.isUserInteractionEnabled)
        XCTAssertEqual(sut.alpha, 1)
    }

    func testWhenTheButtonsAreShownAgainWhileLockedThenTheyStayDimmedAndDisabled() {
        let sut = IPadChatListSidebarContainerView()
        sut.setOnboardingLocked(true)

        // A narrow window hides the floating buttons, and a wider one shows them again.
        sut.setFloatingButtonsHidden(chats: true, bottom: true)
        sut.setFloatingButtonsHidden(chats: false, bottom: false)

        XCTAssertFalse(sut.showChatsButton.isEnabled)
        XCTAssertEqual(sut.showChatsButton.alpha, 0.5)
    }
}

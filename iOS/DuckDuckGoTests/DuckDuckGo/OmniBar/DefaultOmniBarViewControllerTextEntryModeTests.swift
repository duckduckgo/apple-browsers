//
//  DefaultOmniBarViewControllerTextEntryModeTests.swift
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
import UIKit
@testable import DuckDuckGo

/// `beginEditing(animated:forTextEntryMode:)` on iPad, where the address bar has its own Search/Duck.ai toggle.
@MainActor
final class DefaultOmniBarViewControllerTextEntryModeTests: XCTestCase {

    private var window: UIWindow?

    override func tearDown() {
        window?.isHidden = true
        window = nil
        super.tearDown()
    }

    func testWhenModeToggleIsShownAndAIChatModeIsRequestedThenDuckAIModeIsSelected() {
        let sut = makeSUT(isModeToggleShown: true)

        sut.beginEditing(animated: false, forTextEntryMode: .aiChat)

        XCTAssertEqual(sut.selectedTextEntryMode, .aiChat)
    }

    func testWhenModeToggleIsShownAndNoModeIsRequestedThenSearchModeIsKept() {
        let sut = makeSUT(isModeToggleShown: true)

        sut.beginEditing(animated: false, forTextEntryMode: nil)

        XCTAssertEqual(sut.selectedTextEntryMode, .search)
    }

    func testWhenModeToggleIsHiddenAndAIChatModeIsRequestedThenSearchModeIsKept() {
        let sut = makeSUT(isModeToggleShown: false)

        sut.beginEditing(animated: false, forTextEntryMode: .aiChat)

        XCTAssertEqual(sut.selectedTextEntryMode, .search)
    }

    // MARK: - Helpers

    /// The text field must be in a window to become first responder.
    private func makeSUT(isModeToggleShown: Bool) -> DefaultOmniBarViewController {
        let experience = StubAIChatAddressBarExperience(shouldShowModeToggle: isModeToggleShown,
                                                        isIPadAIToggleExperienceEnabled: isModeToggleShown)
        let sut = DefaultOmniBarViewController(dependencies: MockOmnibarDependency(aiChatAddressBarExperience: experience),
                                               isFloatingUIEnabled: false)
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = sut
        window.makeKeyAndVisible()
        self.window = window
        sut.loadViewIfNeeded()
        return sut
    }
}

private struct StubAIChatAddressBarExperience: AIChatAddressBarExperienceProviding {
    var shouldShowDuckAIAddressBarButton = true
    let shouldShowModeToggle: Bool
    let isIPadAIToggleExperienceEnabled: Bool
}

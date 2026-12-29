//
//  SubscriptionUITests.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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
@testable import SubscriptionUI
import Combine
import PreferencesUI_macOS

final class SubscriptionUITests: XCTestCase {

    func testPreferencesPaidAIChatModel_Initialization() {
        var receivedEvents: [PreferencesPaidAIChatModel.UserEvent] = []
        let statusSubject = CurrentValueSubject<StatusIndicator, Never>(.off)

        let model = PreferencesPaidAIChatModel(
            userEventHandler: { event in
                receivedEvents.append(event)
            },
            statusUpdates: statusSubject.eraseToAnyPublisher(),
            aiFeaturesEnabledUpdates: Just(true).eraseToAnyPublisher()
        )

        XCTAssertEqual(model.status, .off)
    }

    @MainActor
    func testPreferencesPaidAIChatModel_UserEvents() {
        var receivedEvents: [PreferencesPaidAIChatModel.UserEvent] = []

        let model = PreferencesPaidAIChatModel(
            userEventHandler: { event in
                receivedEvents.append(event)
            },
            statusUpdates: Just(.off).eraseToAnyPublisher(),
            aiFeaturesEnabledUpdates: Just(true).eraseToAnyPublisher()
        )

        // Test didAppear
        model.didAppear()
        XCTAssertEqual(receivedEvents.count, 1)
        if case .didOpenAICPreferencePane = receivedEvents[0] {
            // Expected event
        } else {
            XCTFail("Unexpected event type")
        }

        // Test openPaidAIChat
        model.openPaidAIChat()
        XCTAssertEqual(receivedEvents.count, 2)
        if case .openAIC = receivedEvents[1] {
            // Expected event
        } else {
            XCTFail("Unexpected event type")
        }

        // Test openFAQ
        model.openFAQ()
        XCTAssertEqual(receivedEvents.count, 3)
        if case .openURL(let url) = receivedEvents[2] {
            XCTAssertEqual(url, .faq)
        } else {
            XCTFail("Unexpected event type")
        }

        // Test open AI Features settings
        model.openAIFeaturesSettings()
        XCTAssertEqual(receivedEvents.count, 4)
        if case .openAIFeaturesSettings = receivedEvents[3] {
            // Expected event
        } else {
            XCTFail("Unexpected event type")
        }

    }

    @MainActor
    func testAIFeaturesSettingsButtonFollowsFlagOnEachAppearance() {
        var flagOn = false
        let model = PreferencesPaidAIChatModel(
            userEventHandler: { _ in },
            statusUpdates: Just(.off).eraseToAnyPublisher(),
            aiFeaturesEnabledUpdates: Just(true).eraseToAnyPublisher(),
            isNativeSettingsEnabled: { flagOn }
        )

        model.didAppear()
        XCTAssertFalse(model.showsAIFeaturesSettingsButton)

        flagOn = true
        model.didAppear()
        XCTAssertTrue(model.showsAIFeaturesSettingsButton)

        flagOn = false
        model.didAppear()
        XCTAssertFalse(model.showsAIFeaturesSettingsButton)
    }

    func testPreferencesPaidAIChatModel_StatusUpdates() {
        let statusSubject = CurrentValueSubject<StatusIndicator, Never>(.off)

        let model = PreferencesPaidAIChatModel(
            userEventHandler: { _ in },
            statusUpdates: statusSubject.eraseToAnyPublisher(),
            aiFeaturesEnabledUpdates: Just(true).eraseToAnyPublisher()
        )

        XCTAssertEqual(model.status, .off)

        statusSubject.send(.on)
        XCTAssertEqual(model.status, .on)

        statusSubject.send(.off)
        XCTAssertEqual(model.status, .off)
    }

    func testPreferencesPaidAIChatModel_AIFeaturesEnabledUpdates() {
        let aiFeaturesSubject = CurrentValueSubject<Bool, Never>(false)

        let model = PreferencesPaidAIChatModel(
            userEventHandler: { _ in },
            statusUpdates: Just(.off).eraseToAnyPublisher(),
            aiFeaturesEnabledUpdates: aiFeaturesSubject.eraseToAnyPublisher()
        )

        XCTAssertEqual(model.isAIFeaturesEnabled, false)

        aiFeaturesSubject.send(true)
        XCTAssertEqual(model.isAIFeaturesEnabled, true)

        aiFeaturesSubject.send(false)
        XCTAssertEqual(model.isAIFeaturesEnabled, false)
    }

}

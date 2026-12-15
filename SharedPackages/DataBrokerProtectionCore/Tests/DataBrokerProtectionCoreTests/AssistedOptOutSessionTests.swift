//
//  AssistedOptOutSessionTests.swift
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

import Foundation
import Testing
@testable import DataBrokerProtectionCore

@MainActor
struct AssistedOptOutSessionTests {
    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func privateEmailShowsOnlyDuringTheStepThatGetsTheEmailAndClearsOnRetry() {
        let session = makeSession()
        session.begin()
        session.attemptWillRun(fillForm(["firstName", "lastName"], step: "Search"))
        #expect(!session.isOnPrivateEmailStep)

        session.attemptWillRun(fillForm(["email"], step: "Search"))
        #expect(session.isOnPrivateEmailStep)

        session.attemptWillRun(fillForm(["firstName"], step: "Confirm"))
        #expect(!session.isOnPrivateEmailStep)

        session.markFailed()
        session.begin()
        #expect(session.privateEmailStepIndex == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func lastStepIsTheWaitForTheBrokerToConfirm() {
        let session = makeSession()
        session.begin()
        session.attemptWillRun(fillForm(["firstName"], step: "Search"))
        #expect(!session.isOnLastStep)

        session.attemptWillRun(fillForm(["firstName"], step: "Confirm"))
        #expect(session.isOnLastStep)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)), arguments: [
        ("Search", false, AssistedOptOutFailure.stopped),
        ("Confirm", false, .unconfirmed),
        ("Search", true, .timedOut),
        ("Confirm", true, .timedOut),
    ])
    func failureSaysWhyTheRunStopped(step: String, timedOut: Bool, expected: AssistedOptOutFailure) {
        let session = makeSession()
        session.begin()
        session.attemptWillRun(fillForm(["firstName"], step: step))

        session.markFailed(timedOut: timedOut)

        #expect(session.failure == expected)
        session.begin()
        #expect(session.failure == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func userTurnShowsTheVerificationTitleAndKeepsTheStepPosition() {
        let session = AssistedOptOutSession(id: .init(brokerId: 1, profileQueryId: 2, extractedProfileId: 3),
                                            broker: .init(name: "Broker", url: "broker.com"),
                                            steps: .init(titles: ["Search", "Verify", "Confirm"], userTurnTitle: "Verify"))
        session.begin()
        session.attemptWillRun(fillForm(["firstName"], step: "Search"))
        session.attemptNeedsUser(actionID: "assist")

        #expect(session.currentStepTitle == "Verify")
        #expect(session.dashboardItem.step == AssistedOptOut.Step(index: 0, count: 3, title: "Verify"))

        session.attemptUserTurnEnded(actionID: "assist")
        #expect(session.currentStepTitle == "Search")
    }

    private func makeSession() -> AssistedOptOutSession {
        AssistedOptOutSession(id: .init(brokerId: 1, profileQueryId: 2, extractedProfileId: 3),
                              broker: .init(name: "Broker", url: "broker.com"),
                              steps: .init(titles: ["Search", "Confirm"]))
    }

    private func fillForm(_ types: [String], step: String) -> FillFormAction {
        FillFormAction(id: UUID().uuidString, actionType: .fillForm, elements: types.map(PageElement.init(type:)),
                       json: Data("{\"step\":\"\(step)\"}".utf8))
    }
}

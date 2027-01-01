//
//  OptOutActionPacingTests.swift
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

import ConcurrencyExtensions
import Foundation
import Testing
import WebKit
@testable import DataBrokerProtectionCore
import DataBrokerProtectionCoreTestsUtils

@MainActor
@Suite("Opt-out action pacing")
struct OptOutActionPacingTests {

    private let fill = FillFormAction(id: "fill", actionType: .fillForm, elements: [])
    private let click = ClickAction(id: "click", actionType: .click)

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func assistedRunDoesNotWaitThreeSecondsBetweenActionsOrBeforeClicks() async throws {
        let dependencies = Self.makeDependencies()
        let runner = try #require(dependencies.createAssistedOptOutRunner(
            profileQuery: BrokerProfileQueryData.mock(with: [Step(type: .optOut, actions: [fill, click])]),
            stageDurationCalculator: MockStageDurationCalculator(),
            observer: PacingObserver(),
            shouldRunNextStep: { true }) as? BrokerProfileOptOutSubJobWebRunner)

        let sleeps = try await Self.recordSleeps(of: runner, running: [fill, click])

        #expect(runner.pacing == .userAssisted)
        #expect(sleeps == [0.15, 0.5])
    }

    @available(iOS 16, macOS 13, *)
    @Test(.timeLimit(.minutes(1)))
    func regularRunStillWaitsThreeSecondsBetweenActionsAndBeforeClicks() async throws {
        let dependencies = Self.makeDependencies()
        let runner = try #require(dependencies.createOptOutRunner(
            profileQuery: BrokerProfileQueryData.mock(with: [Step(type: .optOut, actions: [fill, click])]),
            stageDurationCalculator: MockStageDurationCalculator(),
            shouldRunNextStep: { true }) as? BrokerProfileOptOutSubJobWebRunner)

        let sleeps = try await Self.recordSleeps(of: runner, running: [fill, click])

        #expect(BrokerJobExecutionConfig().clickAwaitTimeForOptOut == 3)
        #expect(runner.pacing == OptOutActionPacing(betweenActions: 3, beforeClick: 3))
        #expect(sleeps == [3, 3, 3, 3])
    }

    private static func makeDependencies() -> BrokerProfileJobDependencies {
        BrokerProfileJobDependencies(database: MockDatabase(),
                                     contentScopeProperties: .mock,
                                     privacyConfig: PrivacyConfigurationManagingMock(),
                                     executionConfig: BrokerJobExecutionConfig(),
                                     notificationCenter: .default,
                                     pixelHandler: MockDataBrokerProtectionPixelsHandler(),
                                     eventsHandler: MockOperationEventsHandler(),
                                     dataBrokerProtectionSettings: DataBrokerProtectionSettings(defaults: .standard),
                                     emailConfirmationDataService: MockEmailConfirmationDataServiceProvider(),
                                     captchaService: CaptchaServiceMock(),
                                     featureFlagger: MockDBPFeatureFlagger())
    }

    private static func recordSleeps(of runner: BrokerProfileOptOutSubJobWebRunner,
                                     running actions: [Action]) async throws -> [TimeInterval] {
        let recorder = SleepRecorder()
        runner.sleeper = Sleeper { recorder.record($0) }
        runner.webViewHandler = WebViewHandlerMock()
        runner.actionsHandler = ActionsHandler(stepType: .optOut, actions: actions)

        await runner.executeNextStep()
        for action in actions {
            await runner.success(actionId: action.id, actionType: action.actionType)
        }
        return recorder.intervals
    }
}

private final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [TimeInterval] = []

    var intervals: [TimeInterval] { lock.withLock { recorded } }

    func record(_ interval: TimeInterval) {
        lock.withLock { recorded.append(interval) }
    }
}

@MainActor
private final class PacingObserver: OptOutAssistanceObserving {
    func attemptDidCreate(webView: WKWebView) {}
    func attemptWillRun(_ action: Action) {}
    func attemptNeedsUser(actionID: String) {}
}

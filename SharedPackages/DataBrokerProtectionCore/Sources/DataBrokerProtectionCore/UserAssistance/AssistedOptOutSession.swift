//
//  AssistedOptOutSession.swift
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

import Combine
import Foundation
import WebKit

/// Why an assisted opt-out stopped, so the window can say what happened.
public enum AssistedOptOutFailure: Equatable, Sendable {
    /// The attempt ran past its time limit.
    case timedOut
    /// The last step failed, so the broker page never confirmed it received the request.
    case unconfirmed
    case stopped
}

@MainActor
/// One assisted opt-out from the moment its window opens until it closes. The window observes it, and the running
/// opt-out reports each action to it so it knows whose turn it is on the broker page.
public final class AssistedOptOutSession: ObservableObject, OptOutAssistanceObserving, Identifiable {
    public let id: AssistedOptOutID
    public let broker: AssistedOptOut.DataBroker
    public let record: AssistedOptOut.Record?
    @Published public private(set) var steps: AssistedOptOutSteps

    @Published public private(set) var phase: AssistedAttemptPhase = .ready
    @Published public private(set) var currentStepIndex = 0
    @Published public private(set) var webView: WKWebView?
    @Published public private(set) var failure: AssistedOptOutFailure?
    /// The step whose form got the private email PIR generated for this opt-out.
    @Published public private(set) var privateEmailStepIndex: Int?

    public var isOnPrivateEmailStep: Bool {
        privateEmailStepIndex == currentStepIndex
    }

    /// Whether the attempt's window is in front, meaning the user is looking at it.
    @Published public var isWindowKey = false

    public var onBeginRequested: ((AssistedOptOutSession) -> Void)?
    public var onUserTurnStarted: ((AssistedOptOutSession) -> Void)?
    public var onCancelRequested: ((AssistedOptOutSession) -> Void)?

    private let instrumentation: AssistedOptOutInstrumentation?
    private let now: () -> Date
    private var startedAt: Date?
    private var firstUserTurnRecorded = false
    private var userTurnStartedAt: Date?
    private var userTurnDuration: TimeInterval = 0
    private var ended = false
    private var userTurnActionID: String?
    public private(set) var isCancelled = false

    public init(id: AssistedOptOutID, broker: AssistedOptOut.DataBroker, record: AssistedOptOut.Record? = nil, steps: AssistedOptOutSteps,
                instrumentation: AssistedOptOutInstrumentation? = nil, now: @escaping () -> Date = Date.init) {
        self.id = id
        self.broker = broker
        self.record = record
        self.steps = steps
        self.instrumentation = instrumentation
        self.now = now
    }

    /// The run is over and nothing is running, whether it submitted or failed.
    public var isFinished: Bool { phase == .submitted || phase == .failed }

    /// The broker's last step, where the request is already sent and the run waits for the broker to confirm it.
    public var isOnLastStep: Bool {
        currentStepIndex == steps.titles.indices.last
    }

    public var currentStepTitle: String? {
        if phase == .userTurn, let title = steps.userTurnTitle { return title }
        return steps.titles.indices.contains(currentStepIndex) ? steps.titles[currentStepIndex] : nil
    }

    public var dashboardItem: AssistedOptOut {
        let step = currentStepTitle.flatMap { title -> AssistedOptOut.Step? in
            guard phase == .agentInControl || phase == .userTurn else { return nil }
            return AssistedOptOut.Step(index: currentStepIndex, count: steps.titles.count, title: title)
        }
        return AssistedOptOut(id: id.description,
                              dataBroker: broker,
                              state: AssistedOptOut.State(phase: phase, isWindowKey: isWindowKey),
                              step: step)
    }

    func update(steps: AssistedOptOutSteps) { self.steps = steps }

    /// Called when the user presses start in the window, or Try again after the run failed.
    public func begin() {
        guard phase == .ready || phase == .failed, !isCancelled else { return }
        if phase == .failed {
            ended = false
            firstUserTurnRecorded = false
            userTurnDuration = 0
            currentStepIndex = 0
            failure = nil
            privateEmailStepIndex = nil
        }
        startedAt = now()
        instrumentation?.started()
        phase = .queued
        onBeginRequested?(self)
    }

    /// Called when the user stops the attempt or closes the window of a finished one. The queue then drops it.
    public func requestCancel() {
        guard !isCancelled else { return }
        isCancelled = true
        onCancelRequested?(self)
    }

    /// Called by the queue when it cancels the attempt, so late reports from the page are ignored.
    public func markCancelled() { isCancelled = true }

    func finish(outcome: AssistedOptOutOutcome) {
        guard !ended else { return }
        ended = true
        endUserTurn()
        webView = nil
        if let startedAt {
            instrumentation?.ended(outcome: outcome, totalDuration: max(0, now().timeIntervalSince(startedAt)),
                                   userTurnDuration: userTurnDuration)
        }
    }

    private func endUserTurn() {
        if let userTurnStartedAt {
            userTurnDuration += max(0, now().timeIntervalSince(userTurnStartedAt))
            self.userTurnStartedAt = nil
        }
    }

    public func markFailed(timedOut: Bool = false) {
        endUserTurn()
        userTurnActionID = nil
        if timedOut {
            failure = .timedOut
        } else {
            failure = isOnLastStep ? .unconfirmed : .stopped
        }
        phase = .failed
    }

    public func markSubmitted() {
        endUserTurn()
        phase = .submitted
        userTurnActionID = nil
        if let lastStep = steps.titles.indices.last {
            currentStepIndex = lastStep + 1
        }
    }

    public func attemptDidCreate(webView: WKWebView) {
        guard !ended, !isCancelled else { return }
        self.webView = webView
    }

    public func attemptWillRun(_ action: Action) {
        guard !ended, !isCancelled, phase != .submitted, phase != .failed else { return }
        if let index = steps.index(of: action) {
            currentStepIndex = index
        }
        if (action as? FillFormAction)?.fillsEmail == true {
            privateEmailStepIndex = currentStepIndex
        }
        if action.id != userTurnActionID {
            endUserTurn()
            userTurnActionID = nil
            phase = .agentInControl
        }
    }

    public func attemptNeedsUser(actionID: String) {
        guard !ended, !isCancelled, phase != .submitted, phase != .failed, userTurnActionID != actionID else { return }
        endUserTurn()
        userTurnStartedAt = now()
        if !firstUserTurnRecorded, let startedAt {
            firstUserTurnRecorded = true
            instrumentation?.reachedUserTurn(after: max(0, now().timeIntervalSince(startedAt)))
        }
        userTurnActionID = actionID
        phase = .userTurn
        onUserTurnStarted?(self)
    }

    public func attemptUserTurnEnded(actionID: String) {
        guard !ended, !isCancelled, phase == .userTurn, userTurnActionID == actionID else { return }
        endUserTurn()
        userTurnActionID = nil
        phase = .agentInControl
    }
}

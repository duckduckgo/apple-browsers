//
//  ActionsHandler.swift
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

import Foundation

/// Web runners call this from overlapping tasks (script message callbacks, timers, cancellation),
/// so the action list and position are locked.
public class ActionsHandler {
    private let lock = NSLock()
    private var lastExecutedActionIndex: Int?
    private var lockedActions: [Action]

    var captchaTransactionId: CaptchaTransactionId?

    public let stepType: StepType

    var actions: [Action] {
        lock.withLock { lockedActions }
    }

    public init(stepType: StepType, actions: [Action]) {
        self.stepType = stepType
        self.lockedActions = actions
    }

    public func currentAction() -> Action? {
        lock.withLock {
            guard let lastExecutedActionIndex, lastExecutedActionIndex < lockedActions.count else { return nil }

            return lockedActions[lastExecutedActionIndex]
        }
    }

    public func nextAction() -> Action? {
        lock.withLock {
            guard let lastExecutedActionIndex else {
                // If last executed action index is nil. Means we didn't execute any action, so we return the first action.
                self.lastExecutedActionIndex = 0
                return lockedActions.first
            }

            let nextActionIndex = lastExecutedActionIndex + 1

            if nextActionIndex < lockedActions.count {
                self.lastExecutedActionIndex = nextActionIndex
                return lockedActions[nextActionIndex]
            } else {
                return nil // No more actions to execute
            }
        }
    }

    public func insert(actions: [Action]) {
        lock.withLock {
            if let lastExecutedActionIndex, (lastExecutedActionIndex + 1) < lockedActions.count {
                lockedActions.insert(contentsOf: actions, at: lastExecutedActionIndex + 1)
            } else {
                lockedActions.append(contentsOf: actions)
            }
        }
    }

    // MARK: - Factory Methods

    /// Creates an ActionsHandler for scan steps - always uses all actions
    public static func forScan(_ step: Step) -> ActionsHandler {
        guard step.type == .scan else {
            assertionFailure("Expected scan step but got \(step.type)")
            return ActionsHandler(stepType: step.type, actions: step.actions)
        }
        return ActionsHandler(stepType: .scan, actions: step.actions)
    }

    /// Creates an ActionsHandler for opt-out steps - halts before the email confirmation action.
    /// The EmailConfirmationJob handles the confirmation link separately and resumes from that point.
    public static func forOptOut(_ step: Step) -> ActionsHandler {
        guard step.type == .optOut else {
            assertionFailure("Expected optOut step but got \(step.type)")
            return ActionsHandler(stepType: step.type, actions: step.actions)
        }

        let actions: [Action]
        if let emailConfirmIndex = step.actions.firstIndex(where: { $0 is EmailConfirmationAction }) {
            actions = Array(step.actions.prefix(emailConfirmIndex))
        } else {
            actions = step.actions
        }

        return ActionsHandler(stepType: .optOut, actions: actions)
    }

    /// Creates an ActionsHandler for email confirmation continuation - starts at email confirmation action,
    /// but replacing it with a navigate action to open the confirmation URL
    public static func forEmailConfirmationContinuation(_ step: Step, confirmationURL: URL) -> ActionsHandler {
        guard step.type == .optOut else {
            assertionFailure("Expected optOut step but got \(step.type)")
            return ActionsHandler(stepType: step.type, actions: step.actions)
        }

        guard let emailConfirmIndex = step.actions.firstIndex(where: { $0 is EmailConfirmationAction }),
              let emailConfirmationAction = step.actions[emailConfirmIndex] as? EmailConfirmationAction else {
            assertionFailure("Opt-out has no emailConfirmation step")
            return ActionsHandler(stepType: step.type, actions: step.actions)
        }

        let afterIndex = step.actions.index(after: emailConfirmIndex)
        var actions: [Action] = [NavigateAction(id: emailConfirmationAction.id, actionType: .navigate, url: confirmationURL.absoluteString)]
        actions.append(contentsOf: Array(step.actions.suffix(from: afterIndex)))

        return ActionsHandler(stepType: .optOut,
                              actions: actions)
    }

}

extension ActionsHandler {
    public var isForOptOut: Bool {
        stepType == .optOut
    }
}

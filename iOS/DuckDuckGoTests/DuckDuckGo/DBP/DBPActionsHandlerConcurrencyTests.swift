//
//  DBPActionsHandlerConcurrencyTests.swift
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

import Foundation
import Testing
import DataBrokerProtectionCore

/// The web runners call `ActionsHandler` from overlapping tasks (script message callbacks,
/// timers, cancellation), so it has to stay consistent under concurrent use.
@Suite("DBP actions handler under concurrent use")
struct DBPActionsHandlerConcurrencyTests {

    private struct TestAction: Action {
        let id: String
        let actionType: ActionType

        func with(json: Data?) -> TestAction { self }
    }

    @available(iOS 16, macOS 13, *)
    @Test("Concurrent inserts and next-action calls return every action exactly once", .timeLimit(.minutes(1)))
    func concurrentInsertsAndNextActionsReturnEveryActionOnce() {
        let originalIDs = (0..<10).map { "original-\($0)" }
        let handler = ActionsHandler(stepType: .scan,
                                     actions: originalIDs.map { TestAction(id: $0, actionType: .navigate) })

        let iterations = 20_000
        let returnedLock = NSLock()
        var returnedIDs: [String] = []

        DispatchQueue.concurrentPerform(iterations: iterations) { index in
            if index.isMultiple(of: 2) {
                handler.insert(actions: [TestAction(id: "inserted-\(index)", actionType: .expectation)])
            } else if let action = handler.nextAction() {
                returnedLock.withLock { returnedIDs.append(action.id) }
            }
        }

        while let action = handler.nextAction() {
            returnedIDs.append(action.id)
        }

        let insertedIDs = stride(from: 0, to: iterations, by: 2).map { "inserted-\($0)" }
        #expect(returnedIDs.count == originalIDs.count + insertedIDs.count)
        #expect(Set(returnedIDs) == Set(originalIDs + insertedIDs))
    }
}

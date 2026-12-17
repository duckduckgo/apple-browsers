//
//  SubJobRunnerContinuationState.swift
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

/// Ensures that only the first callback can finish the suspended operation.
public final class SubJobRunnerContinuationState<ReturnValue>: @unchecked Sendable {

    private let lock = NSLock()
    private var continuation: CheckedContinuation<ReturnValue, Error>?
    private var resumed = false

    public init() {}

    public func install(_ continuation: CheckedContinuation<ReturnValue, Error>) {
        lock.withLock {
            self.continuation = continuation
        }
    }

    public func take() -> CheckedContinuation<ReturnValue, Error>? {
        lock.withLock {
            defer { continuation = nil }
            if continuation != nil { resumed = true }
            return continuation
        }
    }

    /// `true` once a callback has taken the continuation to finish the operation.
    public var hasResumed: Bool {
        lock.withLock { resumed }
    }
}

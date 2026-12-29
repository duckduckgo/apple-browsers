//
//  CallbackCoalescer.swift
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

/// Runs one operation per key at a time and hands its result to every caller that asked meanwhile.
final class CallbackCoalescer<Key: Hashable, Value> {

    typealias Completion = (Value) -> Void

    private let lock = NSLock()
    private var waitingCompletions: [Key: [Completion]] = [:]

    func perform(key: Key, operation: (@escaping Completion) -> Void, completion: @escaping Completion) {
        guard registerAndCheckIfFirst(key: key, completion: completion) else { return }
        operation { value in
            self.complete(key: key, with: value)
        }
    }

    private func registerAndCheckIfFirst(key: Key, completion: @escaping Completion) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let isFirst = waitingCompletions[key] == nil
        waitingCompletions[key, default: []].append(completion)
        return isFirst
    }

    private func complete(key: Key, with value: Value) {
        lock.lock()
        let completions = waitingCompletions.removeValue(forKey: key) ?? []
        lock.unlock()
        completions.forEach { $0(value) }
    }

}

//
//  SuggestionDebounce.swift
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

import Combine
import FeatureFlags_iOS
import PrivacyConfig

struct SuggestionRequest: Equatable {
    let query: String
    let includeRemoteSuggestions: Bool
}

extension Publisher where Output == String, Failure == Never {

    func debounceSuggestions<S: Scheduler>(using featureFlagger: FeatureFlagger, scheduler: S) -> AnyPublisher<SuggestionRequest, Never> {
        Deferred {
            var sessionStart: S.SchedulerTimeType?
            return self.map { text -> AnyPublisher<SuggestionRequest, Never> in
                let remote = SuggestionRequest(query: text, includeRemoteSuggestions: true)
                guard featureFlagger.isFeatureOn(.debounceLogic2026) else {
                    sessionStart = nil
                    return Just(remote)
                        .delay(for: .milliseconds(100), scheduler: scheduler)
                        .eraseToAnyPublisher()
                }
                if text.isEmpty {
                    sessionStart = nil
                    return Just(remote).eraseToAnyPublisher()
                }

                let now = scheduler.now
                let isFirstQuery = sessionStart == nil
                let start = sessionStart ?? now
                sessionStart = start
                let firstSend = start.advanced(by: .milliseconds(150))
                let secondSend = start.advanced(by: .milliseconds(450))
                let nextSend = [firstSend, secondSend].first { $0 > now }
                let remoteDelay = nextSend.map { now.distance(to: $0) } ?? .milliseconds(300)
                let remoteRequest = Just(remote).delay(for: remoteDelay, scheduler: scheduler)
                let localDelay: S.SchedulerTimeType.Stride = .milliseconds(100)

                // The remote fetch also loads local suggestions.
                guard isFirstQuery || remoteDelay > localDelay else {
                    return remoteRequest.eraseToAnyPublisher()
                }
                let localRequest = Just(SuggestionRequest(query: text, includeRemoteSuggestions: false))
                let local = isFirstQuery ? localRequest.eraseToAnyPublisher() : localRequest
                    .delay(for: localDelay, scheduler: scheduler).eraseToAnyPublisher()
                return local.merge(with: remoteRequest)
                    .eraseToAnyPublisher()
            }
            .switchToLatest()
        }
        .eraseToAnyPublisher()
    }
}

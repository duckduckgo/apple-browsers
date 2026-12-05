//
//  OptOutActionPacing.swift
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

public struct OptOutActionPacing: Equatable, Sendable {
    public let betweenActions: TimeInterval
    public let beforeClick: TimeInterval
    public let pageLoadGraceAfterClick: TimeInterval?
    public let pageLoadLimitAfterClick: TimeInterval

    public init(betweenActions: TimeInterval,
                beforeClick: TimeInterval,
                pageLoadGraceAfterClick: TimeInterval? = nil,
                pageLoadLimitAfterClick: TimeInterval = 30) {
        self.betweenActions = betweenActions
        self.beforeClick = beforeClick
        self.pageLoadGraceAfterClick = pageLoadGraceAfterClick
        self.pageLoadLimitAfterClick = pageLoadLimitAfterClick
    }

    public static func regular(betweenActions: TimeInterval, executionConfig: BrokerJobExecutionConfig) -> OptOutActionPacing {
        OptOutActionPacing(betweenActions: betweenActions, beforeClick: executionConfig.clickAwaitTimeForOptOut)
    }

    public static let userAssisted = OptOutActionPacing(betweenActions: 0,
                                                        beforeClick: 0.15,
                                                        pageLoadGraceAfterClick: 0.5)
}

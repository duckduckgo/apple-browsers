//
//  MockProductSurfaceTelemetry.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
@testable import Core

public final class MockProductSurfaceTelemetry: ProductSurfaceTelemetry {
    public init() {}

    public var duckAIUsedCallCount = 0
    public private(set) var tabManagerUsedCallCount = 0

    public func menuUsed() {}
    public func dailyActiveUser() {}
    public func iPadUsed(isPad: Bool) {}
    public func landscapeModeUsed() {}
    public func keyboardActive() {}
    public func autocompleteUsed() {}
    public func navigationCompleted(url: URL?) {}
    public func duckAIUsed() { duckAIUsedCallCount += 1 }
    public func tabManagerUsed() { tabManagerUsedCallCount += 1 }
    public func dataClearingUsed() {}
    public func newTabPageUsed() {}
    public func settingsUsed() {}
    public func bookmarksPageUsed() {}
    public func passwordsPageUsed() {}
}

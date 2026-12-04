//
//  PageSignalsMonitorTests.swift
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

#if PRIVATE_PAGE_SIGNALS_ENABLED
import Common
import Foundation
import Testing

@testable import DDGNavigation

@MainActor
struct PageSignalsMonitorTests {

    private let monitor = PageSignalsMonitor(tld: TLD())

    @available(iOS 16, macOS 13, *)
    @Test("Commit starts collecting for the new page", .timeLimit(.minutes(1)))
    func commitStartsCollecting() {
        monitor.didCommitNavigation(to: URL(string: "https://www.previous.com")!)
        monitor.didCommitNavigation(to: URL(string: "https://www.example.com")!)
        monitor.didPerformContentRuleListAction(ContentRuleListAction(webKitAction: ContentRuleListActionStub(blockedLoad: true)), for: URL(string: "https://tracker.com/pixel.gif")!)

        #expect(monitor.pageSignals.host == "example.com")
        #expect(monitor.pageSignals.blockedDomains == ["tracker.com": 1])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Provisional failures without a URL leave signals untouched", .timeLimit(.minutes(1)))
    func provisionalFailureWithoutURLIsIgnored() {
        monitor.didCommitNavigation(to: URL(string: "https://www.example.com")!)
        monitor.didFailProvisionalNavigation(to: nil, with: URLError(.cannotFindHost))

        #expect(monitor.pageSignals.host == "example.com")
        #expect(monitor.pageSignals.resourceFailures.isEmpty)
    }
}

#endif

//
//  SurrogateRedirectionObserverTests.swift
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
import XCTest
@testable import WebExtensions

@MainActor
final class SurrogateRedirectionObserverTests: XCTestCase {

    private var changes: PassthroughSubject<Void, Never>!
    private var isEnabled = false
    private var reported: [Bool] = []
    private var observer: SurrogateRedirectionObserver!

    override func setUp() {
        super.setUp()
        changes = PassthroughSubject()
        isEnabled = false
        reported = []
        observer = SurrogateRedirectionObserver(changes: changes.eraseToAnyPublisher(),
                                                isEnabled: { [unowned self] in self.isEnabled },
                                                onChange: { [unowned self] in self.reported.append($0) })
    }

    override func tearDown() {
        observer = nil
        changes = nil
        super.tearDown()
    }

    /// Fires `changes` on the main thread, where the observer handles it straight away.
    private func fireChange() {
        changes.send()
    }

    func testWhenCreatedThenReportsInitialValue() {
        XCTAssertEqual(reported, [false])
        XCTAssertFalse(observer.isEnabled)
    }

    func testWhenRedirectionTurnsOnAndOffWhileRunningThenEachChangeIsReported() {
        isEnabled = true
        fireChange()
        XCTAssertEqual(reported, [false, true])
        XCTAssertTrue(observer.isEnabled)

        isEnabled = false
        fireChange()
        XCTAssertEqual(reported, [false, true, false])
        XCTAssertFalse(observer.isEnabled)
    }

    func testWhenValueIsUnchangedThenNothingIsReported() {
        fireChange()
        fireChange()
        XCTAssertEqual(reported, [false])
    }
}

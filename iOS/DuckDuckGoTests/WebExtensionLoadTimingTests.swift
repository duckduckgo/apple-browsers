//
//  WebExtensionLoadTimingTests.swift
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

import Testing
import UIKit
@testable import DuckDuckGo

struct WebExtensionLoadTimingTests {

    @available(iOS 16, macOS 13, *)
    @Test("A backgrounded app waits for the next foreground, whatever the protected data state",
          .timeLimit(.minutes(1)),
          arguments: [(true, true), (true, false), (false, true), (false, false)])
    func backgroundWaitsForNextForeground(isProtectedDataAvailable: Bool, isGateEnabled: Bool) {
        let timing = WebExtensionLoadTiming.resolve(applicationState: .background,
                                                    isProtectedDataAvailable: isProtectedDataAvailable,
                                                    isProtectedDataGateEnabled: isGateEnabled)

        #expect(timing == .nextForeground)
    }

    @available(iOS 16, macOS 13, *)
    @Test("An active or inactive app loads now when protected data is available",
          .timeLimit(.minutes(1)),
          arguments: [UIApplication.State.active, .inactive])
    func foregroundLoadsNow(state: UIApplication.State) {
        let timing = WebExtensionLoadTiming.resolve(applicationState: state,
                                                    isProtectedDataAvailable: true,
                                                    isProtectedDataGateEnabled: true)

        #expect(timing == .now)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A foreground app without protected data waits for it while the gate is on",
          .timeLimit(.minutes(1)),
          arguments: [UIApplication.State.active, .inactive])
    func foregroundWithoutProtectedDataWaitsForIt(state: UIApplication.State) {
        let timing = WebExtensionLoadTiming.resolve(applicationState: state,
                                                    isProtectedDataAvailable: false,
                                                    isProtectedDataGateEnabled: true)

        #expect(timing == .protectedDataAvailable)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A foreground app loads now without protected data when the gate is off",
          .timeLimit(.minutes(1)))
    func gateOffLoadsNow() {
        let timing = WebExtensionLoadTiming.resolve(applicationState: .active,
                                                    isProtectedDataAvailable: false,
                                                    isProtectedDataGateEnabled: false)

        #expect(timing == .now)
    }
}

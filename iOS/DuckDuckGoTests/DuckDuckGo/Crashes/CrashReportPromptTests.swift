//
//  CrashReportPromptTests.swift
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

@MainActor
struct CrashReportPromptTests {

    private let anchor = UIViewController()

    @available(iOS 16, macOS 13, *)
    @Test("A crash report that arrives during launch waits for launch prompts", .timeLimit(.minutes(1)))
    func waitsForLaunchPrompts() {
        let prompt = CrashReportPrompt()
        var isReady = false
        prompt.anchorProvider = { [anchor] in isReady ? anchor : nil }
        var presentedFrom: UIViewController?

        prompt.enqueue { anchor, _ in
            presentedFrom = anchor
            return true
        }
        #expect(presentedFrom == nil)
        #expect(!prompt.isPresenting)

        isReady = true
        #expect(prompt.presentIfNeeded())
        #expect(presentedFrom === anchor)
        #expect(prompt.isPresenting)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A crash report that arrives after launch prompts are shown is presented at once", .timeLimit(.minutes(1)))
    func presentsAtOnceWhenReady() {
        let prompt = CrashReportPrompt()
        prompt.anchorProvider = { [anchor] in anchor }
        var presentations = 0

        prompt.enqueue { _, _ in
            presentations += 1
            return true
        }

        #expect(presentations == 1)
        #expect(prompt.isPresenting)
        #expect(prompt.presentIfNeeded())
        #expect(presentations == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Actions waiting for the sheet run once, when it closes", .timeLimit(.minutes(1)))
    func runsActionsOnceOnClose() {
        let prompt = CrashReportPrompt()
        prompt.anchorProvider = { [anchor] in anchor }
        var didClose: (() -> Void)?
        prompt.enqueue { _, close in
            didClose = close
            return true
        }
        var runs = 0

        #expect(prompt.runOnceClosed { runs += 1 })
        #expect(runs == 0)

        didClose?()
        didClose?()
        #expect(runs == 1)
        #expect(!prompt.isPresenting)
        #expect(!prompt.runOnceClosed { runs += 1 })
    }

    @available(iOS 16, macOS 13, *)
    @Test("Nothing waits on a sheet that wasn't presented", .timeLimit(.minutes(1)))
    func nothingWaitsWithoutSheet() {
        let prompt = CrashReportPrompt()
        prompt.anchorProvider = { [anchor] in anchor }

        #expect(!prompt.presentIfNeeded())
        prompt.enqueue { _, _ in false }

        #expect(!prompt.isPresenting)
        #expect(!prompt.runOnceClosed {})
    }
}

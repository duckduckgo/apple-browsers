//
//  CrashCollectionOnboardingTests.swift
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
import BrowserServicesKit
@testable import DuckDuckGo

@MainActor
struct CrashCollectionOnboardingTests {

    @available(iOS 16, macOS 13, *)
    @Test("Swiping the sheet down closes it like the close button: undecided, no report, closed once",
          .timeLimit(.minutes(1)))
    func swipeDownClosesLikeCloseButton() {
        let settings = AppSettingsMock()
        let onboarding = CrashCollectionOnboarding(appSettings: settings, featureFlagger: MockFeatureFlagger())
        let anchor = UIViewController()
        let prompt = CrashReportPrompt()
        prompt.anchorProvider = { anchor }
        var reportsSent = 0
        var closes = 0

        onboarding.presentOnboardingIfNeeded(for: [], prompt: prompt, sendReport: { reportsSent += 1 })
        #expect(prompt.isPresenting)
        _ = prompt.runOnceClosed { closes += 1 }

        let swipe = UIPresentationController(presentedViewController: UIViewController(), presenting: anchor)
        onboarding.presentationControllerDidDismiss(swipe)
        onboarding.presentationControllerDidDismiss(swipe)

        #expect(closes == 1)
        #expect(!prompt.isPresenting)
        #expect(reportsSent == 0)
        #expect(settings.crashCollectionOptInStatus == .undetermined)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A report waiting for launch prompts isn't shown once the user has decided", .timeLimit(.minutes(1)))
    func waitingReportFollowsDecisionMadeMeanwhile() {
        let settings = AppSettingsMock()
        let onboarding = CrashCollectionOnboarding(appSettings: settings, featureFlagger: MockFeatureFlagger())
        let anchor = UIViewController()
        var isReady = false
        let prompt = CrashReportPrompt()
        prompt.anchorProvider = { isReady ? anchor : nil }
        var reportsSent = 0

        onboarding.presentOnboardingIfNeeded(for: [], prompt: prompt, sendReport: { reportsSent += 1 })
        settings.crashCollectionOptInStatus = .optedIn
        isReady = true

        #expect(!prompt.presentIfNeeded())
        #expect(!prompt.isPresenting)
        #expect(reportsSent == 1)
    }
}

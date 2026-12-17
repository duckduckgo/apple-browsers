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
    @Test("Closing the sheet without its buttons, as a swipe or a dismissal in code does, counts as undecided",
          .timeLimit(.minutes(1)))
    func closingWithoutButtonsCountsAsUndecided() async throws {
        let root = UIViewController()
        let window = try showWindow(root: root)
        defer { window.isHidden = true }
        let settings = AppSettingsMock()
        let onboarding = CrashCollectionOnboarding(appSettings: settings, featureFlagger: MockFeatureFlagger())
        let prompt = CrashReportPrompt()
        prompt.anchorProvider = { root }
        var reportsSent = 0
        var closes = 0

        onboarding.presentOnboardingIfNeeded(for: [], prompt: prompt, sendReport: { reportsSent += 1 })
        _ = prompt.runOnceClosed { closes += 1 }
        #expect(await waitUntil { root.presentedViewController is CrashCollectionOnboardingViewController })

        root.dismiss(animated: false)

        #expect(await waitUntil { !prompt.isPresenting })
        #expect(closes == 1)
        #expect(reportsSent == 0)
        #expect(settings.crashCollectionOptInStatus == .undetermined)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Closing the screen under the sheet, as a return after inactivity does, ends the prompt", .timeLimit(.minutes(1)))
    func closingScreenUnderSheetEndsPrompt() async throws {
        let root = UIViewController()
        let window = try showWindow(root: root)
        defer { window.isHidden = true }
        let screen = UIViewController()
        root.present(screen, animated: false)
        let onboarding = CrashCollectionOnboarding(appSettings: AppSettingsMock(), featureFlagger: MockFeatureFlagger())
        let prompt = CrashReportPrompt()
        prompt.anchorProvider = { screen }

        onboarding.presentOnboardingIfNeeded(for: [], prompt: prompt, sendReport: {})
        #expect(await waitUntil { screen.presentedViewController is CrashCollectionOnboardingViewController })

        root.dismiss(animated: false)

        #expect(await waitUntil { !prompt.isPresenting })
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

    private func showWindow(root: UIViewController) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = root
        window.isHidden = false
        return window
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<300 where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }
}

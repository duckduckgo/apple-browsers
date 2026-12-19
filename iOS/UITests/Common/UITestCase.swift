//
//  UITestCase.swift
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

import XCTest

class UITestCase: XCTestCase {

    private enum ConfigurationError: LocalizedError {
        case invalidInternalUserMode(String)

        var errorDescription: String? {
            switch self {
            case .invalidInternalUserMode(let value):
                return "INTERNAL_USER_MODE must be either 'true' or 'false'; received '\(value)'."
            }
        }
    }

    let app = XCUIApplication()
    private var website: LocalUITestWebsite?

    /// Launch profile keys this class adds to every launch, such as `["debug.disableAnimations": true]`.
    /// The keys are listed in the `ddg-ios-launch-profile` skill.
    var additionalLaunchProfile: [String: Any] {
        [:]
    }

    /// Environment values forwarded to the app for this UI-test launch.
    var additionalLaunchEnvironment: [String: String] {
        [:]
    }

    /// The launch profile sent on each app launch, including state-preserving relaunches.
    private var launchProfile: [String: Any] = [:]

    var launchesAppInSetUp: Bool {
        true
    }

    var attachesFailureDiagnostics: Bool {
        true
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false

        try configureAppLaunch()
        if launchesAppInSetUp {
            app.launch()
        }
    }

    override func tearDownWithError() throws {
        defer { website = nil }
        if attachesFailureDiagnostics, (testRun?.totalFailureCount ?? 0) > 0 {
            attachFailureDiagnostics()
        }
        app.terminate()
        try super.tearDownWithError()
    }

    func localWebsite() throws -> LocalUITestWebsite {
        if let website { return website }
        let website = try LocalUITestWebsite()
        self.website = website
        return website
    }

    /// Adds or replaces keys in the profile used for subsequent launches.
    func mergeLaunchProfile(_ keys: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        launchProfile.merge(keys) { _, new in new }
        applyLaunchProfile(file: file, line: line)
    }

    /// Relaunches without clearing defaults, reapplying the current profile and optional overrides.
    func relaunchAppPreservingState(overrides: [String: Any] = [:], file: StaticString = #filePath, line: UInt = #line) {
        app.terminate()
        app.launchArguments.removeAll { $0 == "-clearAllDefaults" }
        mergeLaunchProfile(overrides, file: file, line: line)
        app.launch()
    }

    private func configureAppLaunch() throws {
        app.launchArguments = [
            "-clearAllDefaults",
            "isRunningUITests",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launchEnvironment = ["UITEST_MODE": "1"]
        app.launchEnvironment.merge(additionalLaunchEnvironment) { _, classValue in classValue }

        launchProfile = [
            "onboardingCompleted": true,
            // Maestro's toolbar: the floating UI stays off unless a test turns it on.
            "featureFlags.floatingUIiOS26": false,
            "featureFlags.floatingUIiOS27": false,
        ]
        if try isInternalUserModeEnabled() {
            launchProfile["internalUser"] = true
        }
        launchProfile.merge(additionalLaunchProfile) { _, classValue in classValue }
        applyLaunchProfile()
    }

    /// Replaces the `-launchProfile` argument with the current profile.
    private func applyLaunchProfile(file: StaticString = #filePath, line: UInt = #line) {
        guard JSONSerialization.isValidJSONObject(launchProfile),
              let json = try? JSONSerialization.data(withJSONObject: launchProfile, options: [.sortedKeys]),
              let encodedProfile = String(bytes: json, encoding: .utf8) else {
            XCTFail("A launch profile holds only JSON values: \(launchProfile)", file: file, line: line)
            return
        }
        if let index = app.launchArguments.firstIndex(of: "-launchProfile") {
            app.launchArguments.removeSubrange(index...index + 1)
        }
        app.launchArguments += ["-launchProfile", encodedProfile]
    }

    private func isInternalUserModeEnabled() throws -> Bool {
        guard let value = ProcessInfo.processInfo.environment["INTERNAL_USER_MODE"] else {
            return false
        }

        switch value {
        case "true":
            return true
        case "false":
            return false
        default:
            throw ConfigurationError.invalidInternalUserMode(value)
        }
    }

    private func attachFailureDiagnostics() {
        let state = app.state
        let stateAttachment = XCTAttachment(string: "App process state before teardown: \(state)")
        stateAttachment.name = "App process state"
        stateAttachment.lifetime = .keepAlways
        add(stateAttachment)

        let screenshotAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshotAttachment.name = "Screen before teardown"
        screenshotAttachment.lifetime = .keepAlways
        add(screenshotAttachment)

        guard state == .runningForeground, app.windows.firstMatch.exists else { return }

        let hierarchyAttachment = XCTAttachment(string: app.debugDescription)
        hierarchyAttachment.name = "App accessibility hierarchy before teardown"
        hierarchyAttachment.lifetime = .keepAlways
        add(hierarchyAttachment)
    }
}

//
//  TabTerminationErrorPageTests.swift
//  DuckDuckGoTests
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

import FeatureFlags_iOS
import PixelKit
import PrivacyConfig
import PrivacyConfigTestsUtils
import WebKit
import XCTest
@testable import DuckDuckGo

@MainActor
final class TabTerminationErrorPageTests: XCTestCase {

    private var date = Date(timeIntervalSince1970: 1_000_000)

    func testWhenSettingsAreConfiguredThenValuesAreRead() {
        let settings = makeSettings(
            json: "{\"terminationCount\": 5, \"timeWindowSeconds\": 30, \"supportedFormFactors\": [\"phone\"]}")

        XCTAssertEqual(settings.terminationCount, 5)
        XCTAssertEqual(settings.timeWindow, 30)
        XCTAssertEqual(settings.supportedFormFactors, [.phone])
    }

    func testWhenSettingsAreMissingThenDefaultsAreUsed() {
        let settings = makeSettings(json: nil)

        XCTAssertEqual(settings.terminationCount, 3)
        XCTAssertEqual(settings.timeWindow, 60)
        XCTAssertEqual(settings.supportedFormFactors, [.phone, .tablet])
    }

    func testWhenSettingsAreMalformedThenDefaultsAreUsed() {
        let settings = makeSettings(json: "not json")

        XCTAssertEqual(settings.terminationCount, 3)
        XCTAssertEqual(settings.timeWindow, 60)
        XCTAssertEqual(settings.supportedFormFactors, [.phone, .tablet])
    }

    func testWhenIndividualSettingsAreInvalidThenEachFallsBackIndependently() {
        let settings = makeSettings(json: "{\"terminationCount\": -1, \"timeWindowSeconds\": 30}")

        XCTAssertEqual(settings.terminationCount, 3)
        XCTAssertEqual(settings.timeWindow, 30)
    }

    func testWhenSettingsHaveWrongTypesThenDefaultsAreUsed() {
        let settings = makeSettings(
            json: "{\"terminationCount\": true, \"timeWindowSeconds\": \"30\", \"supportedFormFactors\": \"phone\"}")

        XCTAssertEqual(settings.terminationCount, 3)
        XCTAssertEqual(settings.timeWindow, 60)
        XCTAssertEqual(settings.supportedFormFactors, [.phone, .tablet])
    }

    func testWhenFormFactorIsSupportedThenErrorPageIsShown() {
        let json = "{\"terminationCount\": 1, \"supportedFormFactors\": [\"tablet\"]}"
        XCTAssertEqual(makeSettings(json: json).supportedFormFactors, [.tablet])
        let detector = makeDetector(
            terminationCount: 1,
            supportedFormFactors: [.tablet],
            formFactor: .tablet)

        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .errorPage)
    }

    func testWhenFormFactorIsNotSupportedThenErrorPageIsNotShown() {
        let detector = makeDetector(
            terminationCount: 1,
            supportedFormFactors: [.phone],
            formFactor: .tablet)

        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
    }

    func testWhenThresholdIsReachedWithinWindowThenErrorPageIsShown() {
        let detector = makeDetector()

        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
        date.addTimeInterval(30)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
        date.addTimeInterval(30)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .errorPage)
    }

    func testWhenTerminationFallsOutsideWindowThenItIsPruned() {
        let detector = makeDetector()

        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
        date.addTimeInterval(61)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
    }

    func testWhenDifferentTabsTerminateThenHistoriesRemainIndependent() {
        let detector = makeDetector()

        XCTAssertEqual(detector.recordTermination(forTabID: "first").action, .reload)
        XCTAssertEqual(detector.recordTermination(forTabID: "first").action, .reload)
        XCTAssertEqual(detector.recordTermination(forTabID: "second").action, .reload)
        XCTAssertEqual(detector.recordTermination(forTabID: "first").action, .errorPage)
        XCTAssertEqual(detector.recordTermination(forTabID: "second").action, .reload)
    }

    func testWhenHistoryIsRemovedThenTabStartsFresh() {
        let detector = makeDetector()
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)

        detector.removeHistory(forTabID: "tab")

        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
    }

    func testWhenReducedReloadIsEnabledThenTheThresholdTerminationGetsAReducedReloadBeforeTheErrorPage() {
        let detector = makeDetector(isReducedReloadEnabled: { true })

        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reducedReload)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .errorPage)
    }

    func testWhenReducedReloadTurnsOnBetweenTerminationsThenTheNextThresholdTerminationGetsIt() {
        var isEnabled = false
        let detector = makeDetector(terminationCount: 2, isReducedReloadEnabled: { isEnabled })

        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .errorPage)
        isEnabled = true
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reducedReload)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .errorPage)
    }

    func testWhenTerminationsFallOutOfTheWindowThenTheTabCanGetAnotherReducedReload() {
        let detector = makeDetector(terminationCount: 2, isReducedReloadEnabled: { true })

        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reducedReload)
        date.addTimeInterval(61)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reducedReload)
    }

    func testWhenHistoryIsRemovedAfterAReducedReloadThenTheTabCanGetAnotherReducedReload() {
        let detector = makeDetector(terminationCount: 2, isReducedReloadEnabled: { true })
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reducedReload)

        detector.removeHistory(forTabID: "tab")

        XCTAssertEqual(detector.recordTermination(forTabID: "tab"), TabTerminationRecovery(action: .reload, terminationCount: 1))
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reducedReload)
    }

    func testWhenOneTabGotAReducedReloadThenAnotherTabStillGetsItsOwn() {
        let detector = makeDetector(terminationCount: 2, isReducedReloadEnabled: { true })
        XCTAssertEqual(detector.recordTermination(forTabID: "first").action, .reload)
        XCTAssertEqual(detector.recordTermination(forTabID: "first").action, .reducedReload)

        XCTAssertEqual(detector.recordTermination(forTabID: "second").action, .reload)
        XCTAssertEqual(detector.recordTermination(forTabID: "second").action, .reducedReload)
        XCTAssertEqual(detector.recordTermination(forTabID: "first").action, .errorPage)
    }

    func testWhenFormFactorIsNotSupportedThenReducedReloadIsNotUsed() {
        let detector = makeDetector(supportedFormFactors: [.phone], formFactor: .tablet, isReducedReloadEnabled: { true })

        for _ in 0..<4 {
            XCTAssertEqual(detector.recordTermination(forTabID: "tab").action, .reload)
        }
    }

    func testPixelNames() {
        XCTAssertEqual(TabTerminationErrorPagePixel.shown(reducedReload: false, blankFrameOptimizations: .notEnrolled, lastReload: .none).name,
                       "tab-termination_error-page_shown")
        XCTAssertEqual(TabTerminationErrorPagePixel.reload(reducedReload: false).name, "tab-termination_error-page_reload")
        XCTAssertEqual(TabTerminationErrorPagePixel.reloadWithoutProtections.name, "tab-termination_error-page_reload-without-protections")
        XCTAssertEqual(TabTerminationErrorPagePixel.sendFeedback.name, "tab-termination_error-page_send-feedback")
    }

    func testInstrumentationFiresPixelKitEvents() {
        let pixelFiring = MockTabTerminationErrorPagePixelFiring()
        let instrumentation = DefaultTabTerminationErrorPageInstrumentation(pixelFiring: pixelFiring)

        instrumentation.errorPageShown(reducedReload: true, blankFrameOptimizations: .treatment, lastReload: .mainFrameOnly)
        instrumentation.reloadSelected(reducedReload: false)
        instrumentation.reloadWithoutProtectionsSelected()
        instrumentation.sendFeedbackSelected()

        XCTAssertEqual(pixelFiring.calls.map(\.event.name), [
            "tab-termination_error-page_shown",
            "tab-termination_error-page_reload",
            "tab-termination_error-page_reload-without-protections",
            "tab-termination_error-page_send-feedback"
        ])
        XCTAssertTrue(pixelFiring.calls.allSatisfy { $0.frequency == .dailyAndCount })
        XCTAssertEqual(pixelFiring.calls.first?.event.parameters, ["reduced_reload": "true",
                                                                   "blank_frame_optimizations": "treatment",
                                                                   "mode": "main_frame_only"])
        XCTAssertEqual(pixelFiring.calls[1].event.parameters, ["reduced_reload": "false"])
        XCTAssertTrue(pixelFiring.calls.dropFirst(2).allSatisfy { $0.event.parameters == nil })
    }

    private func makeSettings(json: String?) -> TabTerminationErrorPageSettings {
        let configuration = MockPrivacyConfiguration()
        configuration.subfeatureSettings = json
        let manager = MockPrivacyConfigurationManager()
        manager.privacyConfig = configuration
        return TabTerminationErrorPageSettings(privacyConfigurationManager: manager)
    }

    // MARK: - Reduced reload scope

    private let reloadedPage = URL(string: "https://example.com/page?id=1")
    private let otherPage = URL(string: "https://example.com/other")

    func testWhenNavigationStaysOnThePageThenReducedReloadScopeIsKept() {
        let scope = ReducedTerminationReloadScope(site: "example.com", url: reloadedPage)

        XCTAssertFalse(scope.endsOnNavigation(type: .reload, isSameDocument: false, targetURL: reloadedPage, targetSite: "example.com"))
        XCTAssertFalse(scope.endsOnNavigation(type: .linkActivated, isSameDocument: true, targetURL: reloadedPage, targetSite: "example.com"))
        XCTAssertFalse(scope.endsOnNavigation(type: .backForward, isSameDocument: true, targetURL: reloadedPage, targetSite: "example.com"))
    }

    func testWhenScriptNavigationStaysOnTheSiteThenReducedReloadScopeIsKept() {
        let scope = ReducedTerminationReloadScope(site: "example.com", url: reloadedPage)

        XCTAssertFalse(scope.endsOnNavigation(type: .other, isSameDocument: false, targetURL: URL(string: "https://www.example.com/next"), targetSite: "example.com"))
    }

    func testWhenScriptNavigationGoesToAnotherSiteThenReducedReloadScopeEnds() {
        let scope = ReducedTerminationReloadScope(site: "example.com", url: reloadedPage)

        XCTAssertTrue(scope.endsOnNavigation(type: .other, isSameDocument: false, targetURL: URL(string: "https://other.com/"), targetSite: "other.com"))
        XCTAssertTrue(scope.endsOnNavigation(type: .other, isSameDocument: false, targetURL: nil, targetSite: nil))
    }

    func testWhenTheReloadedPageHasNoSiteThenScriptNavigationToASiteEndsTheReducedReloadScope() {
        let scope = ReducedTerminationReloadScope(site: nil, url: nil)

        XCTAssertTrue(scope.endsOnNavigation(type: .other, isSameDocument: false, targetURL: otherPage, targetSite: "example.com"))
    }

    func testWhenUserNavigatesToAnotherDocumentThenReducedReloadScopeEnds() {
        let scope = ReducedTerminationReloadScope(site: "example.com", url: reloadedPage)

        for type: WKNavigationType in [.linkActivated, .formSubmitted, .formResubmitted, .backForward] {
            let endsScope = scope.endsOnNavigation(type: type, isSameDocument: false, targetURL: otherPage, targetSite: "example.com")
            XCTAssertTrue(endsScope, "\(type.rawValue)")
        }
    }

    func testWhenWebKitReloadsTheTerminatedPageAsBackForwardThenReducedReloadScopeIsKept() {
        let scope = ReducedTerminationReloadScope(site: "example.com", url: reloadedPage)
        let samePageWithFragment = URL(string: "https://example.com/page?id=1#top")

        XCTAssertFalse(scope.endsOnNavigation(type: .backForward, isSameDocument: false, targetURL: reloadedPage, targetSite: "example.com"))
        XCTAssertFalse(scope.endsOnNavigation(type: .backForward, isSameDocument: false, targetURL: samePageWithFragment, targetSite: "example.com"))
    }

    // MARK: - Termination count

    func testTerminationCountFollowsTheTerminationsWithinTheWindow() {
        let detector = makeDetector(terminationCount: 4)

        XCTAssertEqual(detector.recordTermination(forTabID: "tab").terminationCount, 1)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").terminationCount, 2)
        date.addTimeInterval(61)
        XCTAssertEqual(detector.recordTermination(forTabID: "tab").terminationCount, 1)
    }

    func testWhenFormFactorIsNotSupportedThenTerminationsAreStillCounted() {
        let detector = makeDetector(supportedFormFactors: [.phone], formFactor: .tablet)

        _ = detector.recordTermination(forTabID: "tab")

        XCTAssertEqual(detector.recordTermination(forTabID: "tab"), TabTerminationRecovery(action: .reload, terminationCount: 2))
    }

    // MARK: - Blank frame optimizations cohort

    func testBlankFrameOptimizationsCohortComesFromTheAssignedCohort() {
        let featureFlagger = MockFeatureFlagger()
        XCTAssertEqual(BlankFrameOptimizationsCohort(featureFlagger: featureFlagger), .notEnrolled)

        featureFlagger.assignedCohorts = [.blankFrameOptimizations: FeatureFlag.BlankFrameOptimizationsCohort.control]
        XCTAssertEqual(BlankFrameOptimizationsCohort(featureFlagger: featureFlagger), .control)

        featureFlagger.assignedCohorts = [.blankFrameOptimizations: FeatureFlag.BlankFrameOptimizationsCohort.treatment]
        XCTAssertEqual(BlankFrameOptimizationsCohort(featureFlagger: featureFlagger), .treatment)
    }

    private func makeDetector(terminationCount: Int = 3,
                              timeWindow: TimeInterval = 60,
                              supportedFormFactors: Set<TabTerminationErrorPageSettings.FormFactor> = [.phone, .tablet],
                              formFactor: TabTerminationErrorPageSettings.FormFactor = .phone,
                              isReducedReloadEnabled: @escaping () -> Bool = { false }) -> TabTerminationErrorPageDetector {
        return TabTerminationErrorPageDetector(
            settings: MockTabTerminationErrorPageSettings(
                terminationCount: terminationCount,
                timeWindow: timeWindow,
                supportedFormFactors: supportedFormFactors),
            formFactor: formFactor,
            isReducedReloadEnabled: isReducedReloadEnabled,
            date: { self.date })
    }
}

private struct MockTabTerminationErrorPageSettings: TabTerminationErrorPageSettingsProviding {
    let terminationCount: Int
    let timeWindow: TimeInterval
    let supportedFormFactors: Set<TabTerminationErrorPageSettings.FormFactor>
}

private final class MockTabTerminationErrorPagePixelFiring: PixelFiring {

    struct Call {
        let event: PixelKit.Event
        let frequency: PixelKit.Frequency
    }

    private(set) var calls: [Call] = []

    func fire(event: PixelKit.Event,
              frequency: PixelKit.Frequency,
              options: PixelKit.Options,
              onComplete: @escaping PixelKit.CompletionBlock) {
        calls.append(.init(event: event, frequency: frequency))
        onComplete(true, nil)
    }
}

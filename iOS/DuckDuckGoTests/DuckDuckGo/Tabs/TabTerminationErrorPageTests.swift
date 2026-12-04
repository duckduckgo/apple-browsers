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

        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .errorPage)
    }

    func testWhenFormFactorIsNotSupportedThenErrorPageIsNotShown() {
        let detector = makeDetector(
            terminationCount: 1,
            supportedFormFactors: [.phone],
            formFactor: .tablet)

        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
    }

    func testWhenThresholdIsReachedWithinWindowThenErrorPageIsShown() {
        let detector = makeDetector()

        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
        date.addTimeInterval(30)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
        date.addTimeInterval(30)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .errorPage)
    }

    func testWhenTerminationFallsOutsideWindowThenItIsPruned() {
        let detector = makeDetector()

        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
        date.addTimeInterval(61)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
    }

    func testWhenDifferentTabsTerminateThenHistoriesRemainIndependent() {
        let detector = makeDetector()

        XCTAssertEqual(detector.recoveryAction(forTabID: "first"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "first"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "second"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "first"), .errorPage)
        XCTAssertEqual(detector.recoveryAction(forTabID: "second"), .reload)
    }

    func testWhenHistoryIsRemovedThenTabStartsFresh() {
        let detector = makeDetector()
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)

        detector.removeHistory(forTabID: "tab")

        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
    }

    func testWhenReducedReloadIsEnabledThenTheThresholdTerminationGetsAReducedReloadBeforeTheErrorPage() {
        let detector = makeDetector(isReducedReloadEnabled: { true })

        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reducedReload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .errorPage)
    }

    func testWhenReducedReloadTurnsOnBetweenTerminationsThenTheNextThresholdTerminationGetsIt() {
        var isEnabled = false
        let detector = makeDetector(terminationCount: 2, isReducedReloadEnabled: { isEnabled })

        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .errorPage)
        isEnabled = true
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reducedReload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .errorPage)
    }

    func testWhenTerminationsFallOutOfTheWindowThenTheTabCanGetAnotherReducedReload() {
        let detector = makeDetector(terminationCount: 2, isReducedReloadEnabled: { true })

        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reducedReload)
        date.addTimeInterval(61)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reducedReload)
    }

    func testWhenHistoryIsRemovedAfterAReducedReloadThenTheTabCanGetAnotherReducedReload() {
        let detector = makeDetector(terminationCount: 2, isReducedReloadEnabled: { true })
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reducedReload)

        detector.removeHistory(forTabID: "tab")

        XCTAssertEqual(detector.terminationCount(forTabID: "tab"), 0)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reducedReload)
    }

    func testWhenOneTabGotAReducedReloadThenAnotherTabStillGetsItsOwn() {
        let detector = makeDetector(terminationCount: 2, isReducedReloadEnabled: { true })
        XCTAssertEqual(detector.recoveryAction(forTabID: "first"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "first"), .reducedReload)

        XCTAssertEqual(detector.recoveryAction(forTabID: "second"), .reload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "second"), .reducedReload)
        XCTAssertEqual(detector.recoveryAction(forTabID: "first"), .errorPage)
    }

    func testWhenFormFactorIsNotSupportedThenReducedReloadIsNotUsed() {
        let detector = makeDetector(supportedFormFactors: [.phone], formFactor: .tablet, isReducedReloadEnabled: { true })

        for _ in 0..<4 {
            XCTAssertEqual(detector.recoveryAction(forTabID: "tab"), .reload)
        }
    }

    func testPixelNames() {
        XCTAssertEqual(TabTerminationErrorPagePixel.shown(reducedReload: false, blankFrameOptimizations: .notEnrolled).name,
                       "tab-termination_error-page_shown")
        XCTAssertEqual(TabTerminationErrorPagePixel.reload.name, "tab-termination_error-page_reload")
        XCTAssertEqual(TabTerminationErrorPagePixel.reloadWithoutProtections.name, "tab-termination_error-page_reload-without-protections")
        XCTAssertEqual(TabTerminationErrorPagePixel.sendFeedback.name, "tab-termination_error-page_send-feedback")
    }

    func testInstrumentationFiresPixelKitEvents() {
        let pixelFiring = MockTabTerminationErrorPagePixelFiring()
        let instrumentation = DefaultTabTerminationErrorPageInstrumentation(pixelFiring: pixelFiring)

        instrumentation.errorPageShown(reducedReload: true, blankFrameOptimizations: .treatment)
        instrumentation.reloadSelected()
        instrumentation.reloadWithoutProtectionsSelected()
        instrumentation.sendFeedbackSelected()

        XCTAssertEqual(pixelFiring.calls.map(\.event.name), [
            "tab-termination_error-page_shown",
            "tab-termination_error-page_reload",
            "tab-termination_error-page_reload-without-protections",
            "tab-termination_error-page_send-feedback"
        ])
        XCTAssertTrue(pixelFiring.calls.allSatisfy { $0.frequency == .dailyAndCount })
        XCTAssertEqual(pixelFiring.calls.first?.event.parameters, ["reduced_reload": "true", "blank_frame_optimizations": "treatment"])
        XCTAssertTrue(pixelFiring.calls.dropFirst().allSatisfy { $0.event.parameters == nil })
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

        XCTAssertEqual(detector.terminationCount(forTabID: "tab"), 0)
        _ = detector.recoveryAction(forTabID: "tab")
        XCTAssertEqual(detector.terminationCount(forTabID: "tab"), 1)
        _ = detector.recoveryAction(forTabID: "tab")
        XCTAssertEqual(detector.terminationCount(forTabID: "tab"), 2)
        date.addTimeInterval(61)
        _ = detector.recoveryAction(forTabID: "tab")
        XCTAssertEqual(detector.terminationCount(forTabID: "tab"), 1)
    }

    func testWhenFormFactorIsNotSupportedThenTerminationsAreStillCounted() {
        let detector = makeDetector(supportedFormFactors: [.phone], formFactor: .tablet)

        _ = detector.recoveryAction(forTabID: "tab")
        _ = detector.recoveryAction(forTabID: "tab")

        XCTAssertEqual(detector.terminationCount(forTabID: "tab"), 2)
    }

    // MARK: - Blank frame optimizations cohort

    func testBlankFrameOptimizationsCohortComesFromTheEnrolledExperiment() {
        let featureFlagger = MockFeatureFlagger()
        XCTAssertEqual(BlankFrameOptimizationsCohort(featureFlagger: featureFlagger), .notEnrolled)

        featureFlagger.allActiveExperiments = ["otherExperiment": experimentData(cohortID: "treatment")]
        XCTAssertEqual(BlankFrameOptimizationsCohort(featureFlagger: featureFlagger), .notEnrolled)

        featureFlagger.allActiveExperiments = ["blankFrameOptimizations": experimentData(cohortID: "control")]
        XCTAssertEqual(BlankFrameOptimizationsCohort(featureFlagger: featureFlagger), .control)

        featureFlagger.allActiveExperiments = ["blankFrameOptimizations": experimentData(cohortID: "treatment")]
        XCTAssertEqual(BlankFrameOptimizationsCohort(featureFlagger: featureFlagger), .treatment)
    }

    func testWhenTheBlankFrameOptimizationsCohortIsUnknownThenItIsReportedAsNotEnrolled() {
        let featureFlagger = MockFeatureFlagger()
        featureFlagger.allActiveExperiments = ["blankFrameOptimizations": experimentData(cohortID: "newCohort")]

        XCTAssertEqual(BlankFrameOptimizationsCohort(featureFlagger: featureFlagger), .notEnrolled)
    }

    private func experimentData(cohortID: String) -> ExperimentData {
        ExperimentData(parentID: "iOSBrowserConfig", cohortID: cohortID, enrollmentDate: Date())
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

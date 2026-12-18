//
//  MediaCapturePermissionRoutingTests.swift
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

import AVFoundation
import BrowserServicesKitTestsUtils
import Common
import CoreLocation
import ObjectiveC
@_spi(Testing) import Persistence
@testable import SitePermissions
import SwiftUI
import WebKit
import XCTest
@testable import DuckDuckGo

@MainActor
final class TabViewControllerMediaCapturePermissionRoutingTests: XCTestCase {

    func testWhenSitePermissionsAreEnabledThenFireCameraUsesSitePrompt() async {
        let sut = makeSUT(fireTab: true)
        defer { sut.closeSitePermissions() }
        XCTAssertTrue(sut.isMediaCapturePermissionHandlingEnabled)
        var receivedPrompt: SitePermissionPrompt?
        sut.sitePermissionsPromptHandlerOverride = { prompt, completion in
            receivedPrompt = prompt
            completion(.denyOnce)
        }

        let decision = await requestPermissionThroughBridge(on: sut,
                                                            originHost: "top-level.example",
                                                            captureType: .camera)

        XCTAssertEqual(receivedPrompt?.site.host, "top-level.example")
        XCTAssertEqual(receivedPrompt?.permissionTypes, [.camera])
        XCTAssertEqual(receivedPrompt?.isFireMode, true)
        XCTAssertEqual(decision, .deny)
    }

    func testWhenSitePermissionsAreDisabledThenFireCameraUsesLegacyRouting() async {
        let sut = makeSUT(featureEnabled: false, fireTab: true)
        defer { sut.closeSitePermissions() }
        XCTAssertFalse(sut.isMediaCapturePermissionHandlingEnabled)
        var didPrompt = false
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            didPrompt = true
            completion(.denyOnce)
        }

        let bridgeDecision = await requestPermissionThroughBridge(on: sut,
                                                                  originHost: "top-level.example",
                                                                  captureType: .camera)
        var nativeDecision: WKPermissionDecision?
        requestPermission(on: sut, originHost: "top-level.example", captureType: .camera) { nativeDecision = $0 }

        XCTAssertEqual(bridgeDecision, .bypass)
        XCTAssertEqual(nativeDecision, .prompt)
        XCTAssertFalse(didPrompt)
        XCTAssertNil(sut.sitePermissionsState.coordinator)
    }

    func testWhenPermissionRemovalUndoOutlivesPageThenOnlySavedDecisionsAreRestored() throws {
        let site = try XCTUnwrap(SitePermissionKey(committedURL: URL(string: "https://top-level.example")!))
        for fireTab in [false, true] {
            for invalidation in ["none", "navigation", "processReplacement", "close"] {
                let sut = makeSUT(featureEnabled: true, fireTab: fireTab)
                var restoredState = [String]()
                let undo = sut.makeSitePermissionsRemovalUndoAction(
                    site: site,
                    permissionTypes: [.camera],
                    restore: { restoredState.append("durable") },
                    restoreSessionState: { restoredState.append("session") }
                )
                switch invalidation {
                case "navigation":
                    sut.sitePermissionsDidStartProvisionalNavigation(sut.webView, navigation: nil)
                    // Returning to the same site must not restore a previous visit's Fire state.
                    sut.sitePermissionsDidCommit(sut.webView, navigation: nil)
                case "processReplacement":
                    sut.sitePermissionsWebContentProcessDidTerminate(sut.webView)
                    sut.sitePermissionsDidCommit(sut.webView, navigation: nil)
                case "close":
                    sut.closeSitePermissions()
                default:
                    break
                }

                undo()

                XCTAssertEqual(restoredState, invalidation == "none" ? ["session", "durable"] : ["durable"],
                               "Fire: \(fireTab), invalidation: \(invalidation)")
                XCTAssertNil(sut.presentedViewController)
                sut.closeSitePermissions()
            }
        }
    }

    func testWhenFireRemovalUndoFollowsNavigationThenOrdinaryTabUsesRestoredDecisionsWithoutReplacingNewerRecords() async throws {
        let site = try XCTUnwrap(SitePermissionKey(committedURL: URL(string: "https://top-level.example")!))
        let otherSite = try XCTUnwrap(SitePermissionKey(committedURL: URL(string: "https://other.example")!))
        for hasNewerRecord in [false, true] {
            let store = SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
            store.setPersistentDecision(.allow, for: .camera, at: site)
            store.resetDecision(for: .microphone, at: site)
            store.setPersistentDecision(.deny, for: .camera, at: otherSite)
            store.setGlobalDefault(.deny, for: .location)
            let fireTab = makeSUT(featureEnabled: true, fireTab: true, store: store)
            let ordinaryTab = makeSUT(featureEnabled: true, fireTab: false, store: store)
            defer {
                fireTab.closeSitePermissions()
                ordinaryTab.closeSitePermissions()
            }
            var ordinaryPromptCount = 0
            ordinaryTab.sitePermissionsPromptHandlerOverride = { _, completion in
                ordinaryPromptCount += 1
                completion(.denyOnce)
            }
            let beforeRemoval = await requestPermissionThroughBridge(on: ordinaryTab, originHost: site.host, captureType: .camera)
            XCTAssertEqual(beforeRemoval, .allow)
            XCTAssertEqual(ordinaryPromptCount, 0)

            let removed = store.removePermissions(for: site)
            let undo = fireTab.makeSitePermissionsRemovalUndoAction(
                site: site,
                permissionTypes: [.camera, .microphone],
                restore: { store.restore(removed) },
                restoreSessionState: { XCTFail("Navigation must prevent restoration of the old Fire session") }
            )
            XCTAssertTrue(store.permissions(for: site).isEmpty)
            XCTAssertEqual(ordinaryTab.sitePermissionsState.coordinator?.managementSnapshot(for: site).storedPermissions, [:])
            let afterRemoval = await requestPermissionThroughBridge(on: ordinaryTab, originHost: site.host, captureType: .camera)
            XCTAssertEqual(afterRemoval, .deny)
            XCTAssertEqual(ordinaryPromptCount, 1)
            fireTab.sitePermissionsDidStartProvisionalNavigation(fireTab.webView, navigation: nil)
            fireTab.sitePermissionsDidCommit(fireTab.webView, navigation: nil)
            if hasNewerRecord {
                store.setPersistentDecision(.deny, for: .camera, at: site)
            }

            undo()

            XCTAssertEqual(store.permissions(for: site), hasNewerRecord ? [.camera: .deny] : [.camera: .allow, .microphone: .ask])
            XCTAssertEqual(store.permissions(for: otherSite), [.camera: .deny])
            XCTAssertEqual(store.globalDefault(for: .location), .deny)
            XCTAssertTrue(ordinaryTab.isSitePermissionsManagementAvailable)
            ordinaryTab.sitePermissionsDidStartProvisionalNavigation(ordinaryTab.webView, navigation: nil)
            ordinaryTab.sitePermissionsDidCommit(ordinaryTab.webView, navigation: nil)
            let afterUndo = await requestPermissionThroughBridge(on: ordinaryTab, originHost: site.host, captureType: .camera)
            XCTAssertEqual(afterUndo, hasNewerRecord ? .deny : .allow)
            XCTAssertEqual(ordinaryPromptCount, 1)
        }
    }

    func testWhenLastTabReferenceIsReleasedOnBackgroundQueueThenDeinitRunsOnMainThread() async {
        let didDeinit = expectation(description: "Tab deinitializes on the main thread")
        let retainedTab: Unmanaged<TabViewController> = autoreleasepool {
            let tab = makeSUT()
            // The fake error-page handler retains its delegate, unlike the production handler.
            tab.specialErrorPageNavigationHandler.delegate = nil
            tab.onDeinit {
                XCTAssertTrue(Thread.isMainThread)
                didDeinit.fulfill()
            }
            return .passRetained(tab)
        }

        DispatchQueue.global().async {
            XCTAssertFalse(Thread.isMainThread)
            retainedTab.release()
        }

        await fulfillment(of: [didDeinit], timeout: 3)
    }

    func testWhenTabTearsDownWhileWaitingForScriptsThenEveryNavigationIsCancelled() async {
        for teardown in ["close", "dataClearing", "replacement", "processTermination", "deinit"] {
            var tab: TabViewController? = makeSUT()
            tab?.specialErrorPageNavigationHandler.delegate = nil
            let cancelled = expectation(description: "Pending navigations cancelled on \(teardown)")
            cancelled.expectedFulfillmentCount = 2
            for url in [URL(string: "https://example.com")!, URL(string: "https://duckduckgo.com/?q=maps")!] {
                XCTAssertEqual(tab?.shouldWaitUntilContentBlockingIsLoaded({ shouldContinue in
                    XCTAssertFalse(shouldContinue)
                    cancelled.fulfill()
                }, for: url), true)
            }
            await Task.yield()
            if let tab {
                let pendingTasks = Array(tab.sitePermissionsState.contentBlockingWaitTasks.values)
                tab.sitePermissionsDidStartProvisionalNavigation(tab.webView, navigation: nil)
                XCTAssertEqual(pendingTasks.count, 2)
                XCTAssertTrue(pendingTasks.allSatisfy { !$0.isCancelled }, "An ordinary navigation must not cancel other pending decisions")
            }
            switch teardown {
            case "close": tab?.closeSitePermissions()
            case "dataClearing": tab?.prepareSitePermissionsForDataClearing()
            case "replacement": tab?.sitePermissionsDidAttachWebView(replacingWebView: true)
            case "processTermination":
                if let tab { tab.sitePermissionsWebContentProcessDidTerminate(tab.webView) }
            default: tab = nil
            }
            await fulfillment(of: [cancelled], timeout: 3)
        }
    }

    func testWhenTabDeinitializesThenRecoveryToastIsDismissed() async throws {
        let originalWindow = UIApplication.shared.firstKeyWindow
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            originalWindow?.makeKey()
        }

        var tab: TabViewController? = makeSUT(systemAuthorizationStatus: .notDetermined,
                                              avRequestAccess: { _, completion in completion(false) })
        tab?.specialErrorPageNavigationHandler.delegate = nil // Break the test double's strong delegate cycle.
        tab?.sitePermissionsPromptHandlerOverride = { _, completion in completion(.allowOnce) }
        let decision = await requestPermissionThroughBridge(on: try XCTUnwrap(tab),
                                                             originHost: "top-level.example",
                                                             captureType: .camera)
        XCTAssertEqual(decision, .deny)

        let toastReleased = expectation(description: "Recovery toast released during tab cleanup")
        try autoreleasepool {
            let toast = try XCTUnwrap(window.subviews.compactMap { $0 as? ActionMessageView }.first)
            toast.onDeinit { toastReleased.fulfill() }
        }
        weak let releasedTab = tab
        let retainedTab = Unmanaged.passRetained(try XCTUnwrap(tab))
        tab = nil
        DispatchQueue.global().async {
            retainedTab.release()
        }

        // Cleanup must dismiss the toast before its normal three-second timeout.
        await fulfillment(of: [toastReleased], timeout: 2)
        XCTAssertNil(releasedTab)
    }

    func testWhenEnabledThenOrdinaryCaptureTypesRouteUsingCommittedTopLevelSite() async {
        let scenarios: [(WKMediaCaptureType, Set<SitePermissionType>)] = [
            (.camera, [.camera]),
            (.microphone, [.microphone]),
            (.cameraAndMicrophone, [.camera, .microphone])
        ]

        for (captureType, expectedPermissionTypes) in scenarios {
            let sut = makeSUT()
            var receivedPrompt: SitePermissionPrompt?
            sut.sitePermissionsPromptHandlerOverride = { prompt, completion in
                receivedPrompt = prompt
                completion(.denyOnce)
            }

            let decision = await requestPermissionThroughBridge(on: sut,
                                                                originHost: "top-level.example",
                                                                captureType: captureType)

            XCTAssertEqual(receivedPrompt?.site.host, "top-level.example", "capture type: \(captureType)")
            XCTAssertEqual(receivedPrompt?.permissionTypes, expectedPermissionTypes, "capture type: \(captureType)")
            XCTAssertEqual(decision, .deny, "capture type: \(captureType)")
        }
    }

    func testCombinedRequestWithEitherTypeBlockedDeclinesWithoutPromptingButSeparateRequestWorks() async throws {
        let site = try XCTUnwrap(SitePermissionKey(committedURL: URL(string: "https://top-level.example")!))
        for blockedType: SitePermissionType in [.camera, .microphone] {
            for isSiteDecision in [false, true] {
                for isRemainingTypeAllowed in [false, true] {
                    let remainingType: SitePermissionType = blockedType == .camera ? .microphone : .camera
                    let remainingCaptureType: WKMediaCaptureType = blockedType == .camera ? .microphone : .camera
                    let store = SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
                    if isSiteDecision {
                        store.setPersistentDecision(.deny, for: blockedType, at: site)
                    } else {
                        store.setGlobalDefault(.deny, for: blockedType)
                    }
                    if isRemainingTypeAllowed {
                        store.setPersistentDecision(.allow, for: remainingType, at: site)
                    }
                    let authorizationState = AVAuthorizationStateBox(status: isRemainingTypeAllowed ? .authorized : .notDetermined)
                    var requestedMediaTypes = [AVMediaType]()
                    let sut = makeSUT(store: store, avAuthorizationStatus: { _ in authorizationState.status }, avRequestAccess: { type, completion in
                        requestedMediaTypes.append(type)
                        authorizationState.status = .authorized
                        completion(true)
                    })
                    defer { sut.closeSitePermissions() }
                    var prompts = [SitePermissionPrompt]()
                    sut.sitePermissionsPromptHandlerOverride = { prompt, completion in
                        prompts.append(prompt)
                        completion(.allowOnce)
                    }

                    let decision = await requestPermissionThroughBridge(on: sut, originHost: site.host, captureType: .cameraAndMicrophone)

                    XCTAssertEqual(decision, .deny)
                    XCTAssertTrue(prompts.isEmpty)
                    XCTAssertTrue(requestedMediaTypes.isEmpty)
                    XCTAssertEqual(store.decision(for: blockedType, at: site), isSiteDecision ? .deny : nil)
                    XCTAssertEqual(store.decision(for: remainingType, at: site), isRemainingTypeAllowed ? .allow : nil)
                    XCTAssertEqual(store.globalDefault(for: blockedType), isSiteDecision ? .ask : .deny)

                    // Rejecting the combined call must leave no preapproval for either device.
                    var nativeDecisions = [WKPermissionDecision]()
                    let blockedCaptureType: WKMediaCaptureType = blockedType == .camera ? .camera : .microphone
                    for captureType in [WKMediaCaptureType.cameraAndMicrophone, blockedCaptureType, remainingCaptureType] {
                        requestPermission(on: sut, originHost: site.host, captureType: captureType) { nativeDecisions.append($0) }
                    }
                    XCTAssertEqual(nativeDecisions, [.deny, .deny, .deny])

                    let separateDecision = await requestPermissionThroughBridge(on: sut, originHost: site.host, captureType: remainingCaptureType)
                    XCTAssertEqual(separateDecision, .allow)
                    XCTAssertEqual(prompts, isRemainingTypeAllowed ? [] : [SitePermissionPrompt(site: site, permissionTypes: [remainingType], isFireMode: false)])
                    XCTAssertEqual(requestedMediaTypes, isRemainingTypeAllowed ? [] : [remainingType == .camera ? .video : .audio])
                    requestPermission(on: sut, originHost: site.host, captureType: remainingCaptureType) { XCTAssertEqual($0, .grant) }
                    requestPermission(on: sut, originHost: site.host, captureType: remainingCaptureType) { XCTAssertEqual($0, .deny) }
                }
            }
        }
    }

    func testCombinedRequestWithBothTypesBlockedDeclinesWithoutPromptingOrSystemAuthorization() async {
        let store = SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
        store.setGlobalDefault(.deny, for: .camera)
        store.setGlobalDefault(.deny, for: .microphone)
        let sut = makeSUT(store: store, avRequestAccess: { _, _ in XCTFail("Blocked devices must not request system authorization") })
        sut.sitePermissionsPromptHandlerOverride = { _, _ in XCTFail("Both devices are blocked") }

        let decision = await requestPermissionThroughBridge(on: sut, originHost: "top-level.example", captureType: .cameraAndMicrophone)

        XCTAssertEqual(decision, .deny)
        requestPermission(on: sut, originHost: "top-level.example", captureType: .cameraAndMicrophone) { XCTAssertEqual($0, .deny) }
    }

    func testCombinedRequestWithBlockedTypeStillAppliesFramePolicy() async {
        let store = SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
        store.setGlobalDefault(.deny, for: .camera)
        let sut = makeSUT(store: store)
        sut.sitePermissionsPromptHandlerOverride = { _, _ in XCTFail("Original request violates frame policy") }
        sut.webView(sut.webView, didStartProvisionalNavigation: nil)
        let response = HTTPURLResponse(url: URL(string: "https://top-level.example/path")!, statusCode: 200,
                                       httpVersion: nil, headerFields: ["Permissions-Policy": "camera=()"])!
        sut.captureSitePermissionsMediaPolicy(from: response, isForMainFrame: true)
        sut.webView(sut.webView, didCommit: nil)

        let decision = await requestPermissionThroughBridge(on: sut, originHost: "top-level.example", captureType: .cameraAndMicrophone)

        XCTAssertEqual(decision, .deny)
    }

    func testSingleMediaRequestCannotGrantAfterNavigationOrRevocation() async throws {
        let site = try XCTUnwrap(SitePermissionKey(committedURL: URL(string: "https://top-level.example")!))
        for isNavigation in [false, true] {
            let store = SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
            store.setGlobalDefault(.deny, for: .camera)
            let sut = makeSUT(store: store)
            defer { sut.closeSitePermissions() }
            let prompted = expectation(description: "Microphone prompt appears")
            var respond: ((SitePermissionPromptDecision) -> Void)?
            sut.sitePermissionsPromptHandlerOverride = { prompt, completion in
                XCTAssertEqual(prompt.permissionTypes, [.microphone])
                respond = completion
                prompted.fulfill()
            }
            let request = makeBridgeRequestTask(on: sut, originHost: site.host, captureType: .microphone)
            await fulfillment(of: [prompted], timeout: 1)

            if isNavigation {
                sut.webView(sut.webView, didStartProvisionalNavigation: nil)
            } else {
                sut.revokeSitePermissions([.microphone], for: site)
            }
            let decision = await request.value
            respond?(.allowWhileUsingSite)

            XCTAssertEqual(decision, .deny)
            XCTAssertTrue(store.permissions(for: site).isEmpty)
            requestPermission(on: sut, originHost: site.host, captureType: .microphone) { XCTAssertEqual($0, .deny) }
        }
    }

    func testWhenEnabledThenOnlyDuckAIMainFrameMicrophoneIsGrantedWithoutConstructingCoordinator() throws {
        let sut = makeSUT()
        var didRequestDependencies = false
        sut.sitePermissionsDependenciesProvider = {
            didRequestDependencies = true
            return nil
        }

        let hosts = ["duck.ai", "duckduckgo.com", "subdomain.duckduckgo.com"]
        let captureTypes = [WKMediaCaptureType.camera, .microphone, .cameraAndMicrophone]
        let audioStatuses = [AVAuthorizationStatus.notDetermined, .restricted, .denied, .authorized]

        for host in hosts {
            for captureType in captureTypes {
                for isMainFrame in [true, false] {
                    for audioStatus in audioStatuses {
                        try Phase3AVCaptureAuthorizationStatusStub.withAudioStatus(audioStatus) {
                            var decisions = [WKPermissionDecision]()

                            requestPermission(on: sut,
                                              originHost: host,
                                              captureType: captureType,
                                              isMainFrame: isMainFrame,
                                              decisionHandler: { decisions.append($0) })

                            let isEligible = host != "subdomain.duckduckgo.com" && captureType == .microphone && isMainFrame
                            // Ineligible requests take the normal path, which denies without a bridge preapproval.
                            let expectedDecision: WKPermissionDecision = isEligible && audioStatus == .authorized ? .grant : .deny
                            let expectedMediaTypes: [AVMediaType] = isEligible ? [.audio] : []
                            let message = "\(host) \(captureType) mainFrame: \(isMainFrame) with audio status \(audioStatus)"
                            XCTAssertEqual(decisions, [expectedDecision], message)
                            XCTAssertEqual(Phase3AVCaptureAuthorizationStatusStub.requestedMediaTypes, expectedMediaTypes, message)
                        }
                    }
                }
            }
        }

        XCTAssertFalse(didRequestDependencies)
    }

    func testDuckAIMicrophoneAutoGrantEligibilityIsLimitedToHTTPSMainFrameMicrophoneOnExactHosts() {
        func isEligible(_ protocolName: String = "https",
                        _ host: String = "duck.ai",
                        isMainFrame: Bool = true,
                        _ permissionTypes: Set<SitePermissionType>? = [.microphone]) -> Bool {
            TabViewController.isDuckAIMicrophoneAutoGrantEligible(protocolName: protocolName,
                                                                  host: host,
                                                                  isMainFrame: isMainFrame,
                                                                  permissionTypes: permissionTypes)
        }

        XCTAssertTrue(isEligible())
        XCTAssertTrue(isEligible("HTTPS", "Duck.AI"))
        XCTAssertTrue(isEligible("https", "duckduckgo.com"))

        XCTAssertFalse(isEligible("http"))
        XCTAssertFalse(isEligible("https", "subdomain.duckduckgo.com"))
        XCTAssertFalse(isEligible("https", "subdomain.duck.ai"))
        XCTAssertFalse(isEligible("https", "duck.ai.example"))
        XCTAssertFalse(isEligible(isMainFrame: false))
        XCTAssertFalse(isEligible("https", "duck.ai", [.camera]))
        XCTAssertFalse(isEligible("https", "duck.ai", [.camera, .microphone]))
        XCTAssertFalse(isEligible("https", "duck.ai", nil))
    }

    func testDuckAIBridgeBypassesOnlyMainFrameMicrophoneAndPromptsForCamera() async {
        let committedURL = URL(string: "https://duck.ai/chat")!
        let scenarios: [(WKMediaCaptureType, Bool, Bool)] = [
            (.microphone, true, false),
            (.microphone, false, true),
            (.camera, true, true),
            (.cameraAndMicrophone, true, true)
        ]

        for (captureType, isMainFrame, expectsPrompt) in scenarios {
            let sut = makeSUT(committedURL: committedURL)
            var didPrompt = false
            sut.sitePermissionsPromptHandlerOverride = { _, completion in
                didPrompt = true
                completion(.denyOnce)
            }

            let decision = await makeBridgeRequestTask(on: sut,
                                                       originURL: URL(string: "https://duck.ai")!,
                                                       captureType: captureType,
                                                       isMainFrame: isMainFrame).value

            let message = "\(captureType) mainFrame: \(isMainFrame)"
            XCTAssertEqual(didPrompt, expectsPrompt, message)
            XCTAssertEqual(decision, expectsPrompt ? .deny : .bypass, message)
        }
    }

    func testWhenUnsupportedOSThenReplacedWebViewKeepsLegacyRouting() throws {
        let sut = makeSUT(featureEnabled: false)
        let tabDelegate = MockTabDelegate()
        sut.delegate = tabDelegate
        let staleWebView = WKWebView()
        var decisions = [WKPermissionDecision]()

        requestPermission(on: sut,
                          webView: staleWebView,
                          originHost: "ordinary.example",
                          captureType: .camera,
                          decisionHandler: { decisions.append($0) })

        try Phase3AVCaptureAuthorizationStatusStub.withAudioStatus(.authorized) {
            requestPermission(on: sut,
                              webView: staleWebView,
                              originHost: "duck.ai",
                              captureType: .microphone,
                              isMainFrame: true,
                              decisionHandler: { decisions.append($0) })
        }

        XCTAssertEqual(decisions, [.prompt, .grant])
        XCTAssertTrue(tabDelegate.grantedSitePermissions.isEmpty)
    }

    func testWhenEnabledThenBridgeRequestIsRejectedBeforeMainFrameCommit() async {
        let sut = makeSUT(hasCommittedMainFrame: false)
        var didPrompt = false
        sut.sitePermissionsPromptHandlerOverride = { _, _ in
            didPrompt = true
        }

        let decision = await requestPermissionThroughBridge(on: sut,
                                                            originHost: "top-level.example",
                                                            captureType: .camera)

        XCTAssertEqual(decision, .deny)
        XCTAssertFalse(didPrompt)
    }

    func testBridgeRejectsUntrustedFrameOriginsWithoutPrompting() async {
        let untrustedOrigins = [
            URL(string: "http://top-level.example")!,
            URL(string: "about:blank")!
        ]

        for originURL in untrustedOrigins {
            let sut = makeSUT()
            var didPrompt = false
            sut.sitePermissionsPromptHandlerOverride = { _, completion in
                didPrompt = true
                completion(.denyOnce)
            }

            let decision = await requestPermissionThroughBridge(on: sut,
                                                                originURL: originURL,
                                                                captureType: .camera)

            XCTAssertEqual(decision, .deny, "origin: \(originURL)")
            XCTAssertFalse(didPrompt, "origin: \(originURL)")
        }
    }

    func testCrossOriginSubframeIsPromptedForTopLevelSiteAndItsPreapprovalIsConsumed() async {
        let crossOrigins = [
            URL(string: "https://subdomain.top-level.example")!,
            URL(string: "https://top-level.example:444")!,
            URL(string: "https://cross-site.example")!
        ]

        for originURL in crossOrigins {
            let sut = makeSUT()
            var receivedPrompt: SitePermissionPrompt?
            sut.sitePermissionsPromptHandlerOverride = { prompt, completion in
                receivedPrompt = prompt
                completion(.allowOnce)
            }

            let decision = await requestPermissionThroughBridge(on: sut,
                                                                originURL: originURL,
                                                                captureType: .camera)

            XCTAssertEqual(decision, .allow, "origin: \(originURL)")
            XCTAssertEqual(receivedPrompt?.site.host, "top-level.example", "origin: \(originURL)")
            // WebKit reports the top-level origin to the delegate and the requester in the frame.
            let frame = WKFrameInfo.mock(isMainFrame: false,
                                         securityOrigin: MockWKSecurityOrigin.new(url: originURL),
                                         webView: sut.webView,
                                         request: URLRequest(url: originURL))
            var webKitDecision: WKPermissionDecision?
            sut.webView(sut.webView,
                        requestMediaCapturePermissionFor: MockWKSecurityOrigin.new(url: URL(string: "https://top-level.example")!),
                        initiatedByFrame: frame,
                        type: .camera,
                        decisionHandler: { webKitDecision = $0 })
            XCTAssertEqual(webKitDecision, .grant, "origin: \(originURL)")
        }
    }

    func testRequestFromPageTheTabLeftIsDeniedWithoutPrompting() async {
        let previousPage = URL(string: "https://previous.example")!
        let requests: [(originURL: URL, isMainFrame: Bool)] = [
            (previousPage, true),
            (previousPage, false),
            (URL(string: "https://cross-site.example")!, false)
        ]

        for request in requests {
            let sut = makeSUT()
            var didPrompt = false
            sut.sitePermissionsPromptHandlerOverride = { _, completion in
                didPrompt = true
                completion(.allowOnce)
            }

            let decision = await requestPermissionThroughBridge(on: sut,
                                                                originURL: request.originURL,
                                                                topLevelURL: previousPage,
                                                                captureType: .camera,
                                                                isMainFrame: request.isMainFrame)

            XCTAssertEqual(decision, .deny, "request: \(request)")
            XCTAssertFalse(didPrompt, "request: \(request)")
        }
    }

    func testBridgeAllowsPotentiallyTrustworthyHTTPOriginsWhenTheyMatchTopLevel() async {
        let origins = [
            URL(string: "http://localhost")!,
            URL(string: "http://subdomain.localhost:8080")!,
            URL(string: "http://127.42.0.1")!,
            URL(string: "http://[::1]")!
        ]

        for originURL in origins {
            let sut = makeSUT(committedURL: originURL)
            var receivedPrompt: SitePermissionPrompt?
            sut.sitePermissionsPromptHandlerOverride = { prompt, completion in
                receivedPrompt = prompt
                completion(.denyOnce)
            }

            let decision = await requestPermissionThroughBridge(on: sut,
                                                                originURL: originURL,
                                                                captureType: .camera)

            XCTAssertEqual(decision, .deny, "origin: \(originURL)")
            XCTAssertEqual(receivedPrompt?.site.host, originURL.host, "origin: \(originURL)")
        }
    }

    func testMainFramePermissionsPolicyHeaderDeniesBeforePrompt() async {
        let sut = makeSUT()
        var didPrompt = false
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            didPrompt = true
            completion(.denyOnce)
        }
        sut.webView(sut.webView, didStartProvisionalNavigation: nil)
        let response = HTTPURLResponse(
            url: URL(string: "https://top-level.example/path")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Permissions-Policy": "camera=(), microphone=(self)"]
        )!
        sut.captureSitePermissionsMediaPolicy(from: response, isForMainFrame: true)
        sut.webView(sut.webView, didCommit: nil)

        let decision = await requestPermissionThroughBridge(on: sut,
                                                            originHost: "top-level.example",
                                                            captureType: .camera)

        XCTAssertEqual(decision, .deny)
        XCTAssertFalse(didPrompt)
    }

    func testWebContentProcessTerminationRetainsHandlerForReinjectedNewDocument() async throws {
        let sut = makeSUT()
        var userScript: MediaCaptureUserScript? = MediaCaptureUserScript()
        weak let retainedUserScript = userScript
        sut.configureSitePermissionsMediaCapture(with: try XCTUnwrap(userScript))
        userScript = nil

        sut.webViewWebContentProcessDidTerminate(sut.webView)
        sut.webView(sut.webView, didCommit: nil)

        let installedScript = try XCTUnwrap(retainedUserScript)
        let delegate = try XCTUnwrap(installedScript.delegate)
        var didPrompt = false
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            didPrompt = true
            completion(.denyOnce)
        }
        let originURL = URL(string: "https://top-level.example/frame")!
        let origin = MockWKSecurityOrigin.new(url: originURL)
        let frame = WKFrameInfo.mock(isMainFrame: false,
                                     securityOrigin: origin,
                                     webView: sut.webView,
                                     request: URLRequest(url: originURL))
        let decision = await delegate.mediaCaptureUserScript(
            installedScript,
            requestPermissionFor: [.camera],
            requestID: "0123456789abcdef0123456789abcdef:1",
            topLevelOrigin: SitePermissionSecurityOrigin(URL(string: "https://top-level.example")!)!,
            in: frame,
            webView: sut.webView
        )

        XCTAssertTrue(didPrompt)
        XCTAssertEqual(decision, .deny)
    }

    func testNavigationDrainsPendingRequestExactlyOnceAndIgnoresStaleCallbacks() async {
        let sut = makeSUT()
        var promptCompletion: ((SitePermissionPromptDecision) -> Void)?
        let promptExpectation = expectation(description: "Site prompt presented")
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            promptCompletion = completion
            promptExpectation.fulfill()
        }

        let request = makeBridgeRequestTask(on: sut,
                                            originHost: "top-level.example",
                                            captureType: .camera)
        await fulfillment(of: [promptExpectation], timeout: 1)

        sut.webView(WKWebView(), didStartProvisionalNavigation: nil)

        sut.webView(sut.webView, didStartProvisionalNavigation: nil)
        let decision = await request.value
        XCTAssertEqual(decision, .deny)

        promptCompletion?(.allowOnce)
        requestPermission(on: sut, originHost: "top-level.example", captureType: .camera) { decision in
            XCTAssertEqual(decision, .deny)
        }
    }

    func testFailedProvisionalNavigationReenablesRequestsForCommittedPage() async {
        let sut = makeSUT()
        var didPrompt = false
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            didPrompt = true
            completion(.denyOnce)
        }

        sut.webView(sut.webView, didStartProvisionalNavigation: nil)
        let provisionalDecision = await requestPermissionThroughBridge(on: sut,
                                                                        originHost: "top-level.example",
                                                                        captureType: .camera)
        XCTAssertEqual(provisionalDecision, .deny)
        XCTAssertFalse(didPrompt)

        let downloadHandoffError = NSError(domain: "WebKitErrorDomain", code: 102)
        sut.webView(sut.webView,
                    didFailProvisionalNavigation: nil,
                    withError: downloadHandoffError)
        let decision = await requestPermissionThroughBridge(on: sut,
                                                            originHost: "top-level.example",
                                                            captureType: .camera)

        XCTAssertTrue(didPrompt)
        XCTAssertEqual(decision, .deny)
    }

    func testStaleProvisionalFailureDoesNotReenableRequestsDuringNewerNavigation() async throws {
        let sut = makeSUT()
        let navigationWebView = WKWebView()
        let firstNavigation = try XCTUnwrap(navigationWebView.load(URLRequest(url: URL(string: "https://first.example")!)))
        let secondNavigation = try XCTUnwrap(navigationWebView.load(URLRequest(url: URL(string: "https://second.example")!)))
        var didPrompt = false
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            didPrompt = true
            completion(.denyOnce)
        }

        sut.webView(sut.webView, didStartProvisionalNavigation: firstNavigation)
        sut.webView(sut.webView, didStartProvisionalNavigation: secondNavigation)

        let downloadHandoffError = NSError(domain: "WebKitErrorDomain", code: 102)
        sut.webView(sut.webView,
                    didFailProvisionalNavigation: firstNavigation,
                    withError: downloadHandoffError)
        let staleFailureDecision = await requestPermissionThroughBridge(on: sut,
                                                                        originHost: "top-level.example",
                                                                        captureType: .camera)
        XCTAssertEqual(staleFailureDecision, .deny)
        XCTAssertFalse(didPrompt)

        sut.webView(sut.webView,
                    didFailProvisionalNavigation: secondNavigation,
                    withError: downloadHandoffError)
        let decision = await requestPermissionThroughBridge(on: sut,
                                                            originHost: "top-level.example",
                                                            captureType: .camera)

        XCTAssertTrue(didPrompt)
        XCTAssertEqual(decision, .deny)
        navigationWebView.stopLoading()
    }

    func testClosingTabDrainsPendingRequestExactlyOnceAndRejectsLaterRequests() async {
        let sut = makeSUT()
        var promptCompletion: ((SitePermissionPromptDecision) -> Void)?
        let promptExpectation = expectation(description: "Site prompt presented")
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            promptCompletion = completion
            promptExpectation.fulfill()
        }

        let request = makeBridgeRequestTask(on: sut,
                                            originHost: "top-level.example",
                                            captureType: .microphone)
        await fulfillment(of: [promptExpectation], timeout: 1)

        sut.closeSitePermissions()
        let decision = await request.value
        XCTAssertEqual(decision, .deny)

        promptCompletion?(.allowOnce)

        let laterDecision = await requestPermissionThroughBridge(on: sut,
                                                                 originHost: "top-level.example",
                                                                 captureType: .microphone)
        XCTAssertEqual(laterDecision, .deny)
    }

    func testTabDismissalKeepsPendingRequestInItsPerTabFIFO() async {
        let sut = makeSUT()
        var promptCompletion: ((SitePermissionPromptDecision) -> Void)?
        let promptExpectation = expectation(description: "Site prompt presented")
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            promptCompletion = completion
            promptExpectation.fulfill()
        }

        let request = makeBridgeRequestTask(on: sut,
                                            originHost: "top-level.example",
                                            captureType: .camera)
        await fulfillment(of: [promptExpectation], timeout: 1)

        sut.dismiss()

        promptCompletion?(.denyOnce)
        let decision = await request.value
        XCTAssertEqual(decision, .deny)
    }

    func testPendingRequestsInSeparateTabsResolveIndependentlyAcrossTabDismissal() async {
        let firstTab = makeSUT()
        let secondTab = makeSUT()
        var firstPromptCompletion: ((SitePermissionPromptDecision) -> Void)?
        var secondPromptCompletion: ((SitePermissionPromptDecision) -> Void)?
        let firstPromptExpectation = expectation(description: "First tab site prompt presented")
        let secondPromptExpectation = expectation(description: "Second tab site prompt presented")
        firstTab.sitePermissionsPromptHandlerOverride = { _, completion in
            firstPromptCompletion = completion
            firstPromptExpectation.fulfill()
        }
        secondTab.sitePermissionsPromptHandlerOverride = { _, completion in
            secondPromptCompletion = completion
            secondPromptExpectation.fulfill()
        }

        let firstRequest = makeBridgeRequestTask(on: firstTab,
                                                 originHost: "top-level.example",
                                                 captureType: .camera)
        let secondRequest = makeBridgeRequestTask(on: secondTab,
                                                  originHost: "top-level.example",
                                                  captureType: .camera)
        await fulfillment(of: [firstPromptExpectation, secondPromptExpectation], timeout: 1)

        firstTab.dismiss()
        secondPromptCompletion?(.denyOnce)
        let secondDecision = await secondRequest.value
        XCTAssertEqual(secondDecision, .deny)

        firstPromptCompletion?(.denyOnce)
        let firstDecision = await firstRequest.value
        XCTAssertEqual(firstDecision, .deny)
    }

    func testRequestFromReplacedWebViewIsDeniedWithoutConstructingCoordinator() {
        let sut = makeSUT()
        let staleWebView = WKWebView()
        let origin = MockWKSecurityOrigin.new(host: "requesting-frame.example")
        let frame = WKFrameInfo.mock(isMainFrame: true, securityOrigin: origin, webView: staleWebView)
        var didRequestDependencies = false
        var decisions = [WKPermissionDecision]()
        sut.sitePermissionsDependenciesProvider = {
            didRequestDependencies = true
            return nil
        }

        sut.webView(staleWebView,
                    requestMediaCapturePermissionFor: origin,
                    initiatedByFrame: frame,
                    type: .camera,
                    decisionHandler: { decisions.append($0) })

        XCTAssertEqual(decisions, [.deny])
        XCTAssertFalse(didRequestDependencies)
    }

    func testLinkPreviewRequestIsDeniedWithoutConstructingCoordinator() {
        let sut = makeSUT()
        sut.isLinkPreview = true
        var didRequestDependencies = false
        var decisions = [WKPermissionDecision]()
        sut.sitePermissionsDependenciesProvider = {
            didRequestDependencies = true
            return nil
        }

        requestPermission(on: sut,
                          originHost: "top-level.example",
                          captureType: .camera,
                          decisionHandler: { decisions.append($0) })

        XCTAssertEqual(decisions, [.deny])
        XCTAssertFalse(didRequestDependencies)
    }

    func testGeolocationContextAllowsTopLevelAndSameOriginIframeUsingNativeFrameAttribution() throws {
        let sut = makeSUT(committedURL: URL(string: "https://www.example.com/page")!)
        let topLevelFrame = geolocationFrame(on: sut.webView,
                                             originURL: URL(string: "https://www.example.com/page")!,
                                             isMainFrame: true)
        let sameOriginFrame = geolocationFrame(on: sut.webView,
                                               originURL: URL(string: "https://www.example.com/frame")!)

        let topLevelContext = try XCTUnwrap(sut.makeGeolocationSitePermissionContext(for: topLevelFrame))
        let iframeContext = try XCTUnwrap(sut.makeGeolocationSitePermissionContext(for: sameOriginFrame))

        XCTAssertEqual(topLevelContext.tabID, sut.tabModel.uid)
        XCTAssertEqual(topLevelContext.topLevelSite.host, "example.com")
        XCTAssertEqual(topLevelContext.requestingFrameID, topLevelFrame.requestingFrameID)
        XCTAssertEqual(iframeContext.topLevelSite, topLevelContext.topLevelSite)
        XCTAssertEqual(iframeContext.requestingFrameID, sameOriginFrame.requestingFrameID)
    }

    func testGeolocationContextRejectsSameSiteAndCrossSiteOriginsDifferentPortsInsecureOpaqueAndReplacedFrames() {
        let sut = makeSUT(committedURL: URL(string: "https://www.example.com/page")!)
        let scenarios: [(URL, WKWebView)] = [
            (URL(string: "https://maps.example.com/frame")!, sut.webView),
            (URL(string: "https://unrelated.test/frame")!, sut.webView),
            (URL(string: "https://www.example.com:8443/frame")!, sut.webView),
            (URL(string: "http://www.example.com/frame")!, sut.webView),
            (URL(string: "file:///tmp/frame.html")!, sut.webView),
            (URL(string: "about:blank")!, sut.webView),
            (URL(string: "https://www.example.com/frame")!, WKWebView())
        ]

        for (originURL, webView) in scenarios {
            let frame = geolocationFrame(on: webView, originURL: originURL)
            XCTAssertNil(sut.makeGeolocationSitePermissionContext(for: frame), "origin: \(originURL)")
        }

        sut.isLinkPreview = true
        let sameSiteFrame = geolocationFrame(on: sut.webView,
                                             originURL: URL(string: "https://www.example.com/frame")!)
        XCTAssertNil(sut.makeGeolocationSitePermissionContext(for: sameSiteFrame))

        sut.isLinkPreview = false
        sut.error.isHidden = false
        XCTAssertNil(sut.makeGeolocationSitePermissionContext(for: sameSiteFrame))
    }

    func testGeolocationContextTrustsNativeSecurityOriginAndNeverFrameRequestURL() throws {
        let pageURL = URL(string: "https://www.example.com/page")!
        let sut = makeSUT(committedURL: pageURL)
        let sameOrigin = MockWKSecurityOrigin.new(url: pageURL)
        let crossOrigin = MockWKSecurityOrigin.new(url: URL(string: "https://unrelated.test/frame")!)
        let misleadingCrossOriginRequest = WKFrameInfo.mock(isMainFrame: false,
                                                            securityOrigin: sameOrigin,
                                                            webView: sut.webView,
                                                            request: URLRequest(url: URL(string: "https://unrelated.test/frame")!))
        let misleadingSameOriginRequest = WKFrameInfo.mock(isMainFrame: false,
                                                           securityOrigin: crossOrigin,
                                                           webView: sut.webView,
                                                           request: URLRequest(url: pageURL))

        XCTAssertNotNil(sut.makeGeolocationSitePermissionContext(for: GeolocationFrame(misleadingCrossOriginRequest)))
        XCTAssertNil(sut.makeGeolocationSitePermissionContext(for: GeolocationFrame(misleadingSameOriginRequest)))
    }

    func testGeolocationActivationRejectsEmptyOpaqueAndInsecureNativeOrigins() throws {
        let sut = makeSUT(committedURL: URL(string: "https://www.example.com/page")!)
        let userScript = GeolocationUserScript()
        sut.configureSitePermissionsGeolocation(with: userScript)
        let activationHandler = try XCTUnwrap(userScript.activationHandler)
        let secureFrame = geolocationFrame(on: sut.webView,
                                           originURL: URL(string: "https://www.example.com/frame")!)
        let emptyHostFrame = GeolocationFrame(WKFrameInfo.mock(isMainFrame: false,
                                                               securityOrigin: MockWKSecurityOrigin.new(host: ""),
                                                               webView: sut.webView))
        let opaqueFrame = geolocationFrame(on: sut.webView, originURL: URL(string: "about:blank")!)
        let insecureFrame = geolocationFrame(on: sut.webView,
                                             originURL: URL(string: "http://www.example.com/frame")!)

        XCTAssertTrue(activationHandler(secureFrame))
        XCTAssertFalse(activationHandler(emptyHostFrame))
        XCTAssertFalse(activationHandler(opaqueFrame))
        XCTAssertFalse(activationHandler(insecureFrame))
    }

    func testGeolocationContextAllowsPotentiallyTrustworthyLocalhostHTTP() {
        let sut = makeSUT(committedURL: URL(string: "http://localhost:8080/page")!)
        let frame = geolocationFrame(on: sut.webView,
                                     originURL: URL(string: "http://localhost:8080/frame")!)

        XCTAssertNotNil(sut.makeGeolocationSitePermissionContext(for: frame))

        let nonLoopbackSUT = makeSUT(committedURL: URL(string: "http://127.evil.example/page")!)
        let nonLoopbackFrame = geolocationFrame(on: nonLoopbackSUT.webView,
                                                originURL: URL(string: "http://127.evil.example/frame")!)
        XCTAssertNil(nonLoopbackSUT.makeGeolocationSitePermissionContext(for: nonLoopbackFrame))
    }

    func testPermissionsPolicyHeaderIsPromotedOnlyOnCommitAndFailedProvisionalNavigationRestoresCommittedPage() {
        let pageURL = URL(string: "https://www.example.com/page")!
        let sut = makeSUT(committedURL: pageURL)
        let frame = geolocationFrame(on: sut.webView, originURL: pageURL)
        let deniedResponse = HTTPURLResponse(url: pageURL,
                                             statusCode: 200,
                                             httpVersion: nil,
                                             headerFields: ["Permissions-Policy": "geolocation=()"])!
        let navigationError = NSError(domain: "WebKitErrorDomain", code: 102)

        XCTAssertNotNil(sut.makeGeolocationSitePermissionContext(for: frame))

        sut.webView(sut.webView, didStartProvisionalNavigation: nil)
        sut.captureSitePermissionsGeolocationPolicy(from: deniedResponse, isForMainFrame: false)
        sut.webView(sut.webView, didCommit: nil)
        XCTAssertNotNil(sut.makeGeolocationSitePermissionContext(for: frame))

        sut.webView(sut.webView, didStartProvisionalNavigation: nil)
        sut.captureSitePermissionsGeolocationPolicy(from: deniedResponse, isForMainFrame: true)
        XCTAssertNil(sut.makeGeolocationSitePermissionContext(for: frame), "All provisional contexts are denied")
        sut.webView(sut.webView, didFailProvisionalNavigation: nil, withError: navigationError)
        XCTAssertNotNil(sut.makeGeolocationSitePermissionContext(for: frame))

        sut.webView(sut.webView, didStartProvisionalNavigation: nil)
        sut.captureSitePermissionsGeolocationPolicy(from: deniedResponse, isForMainFrame: true)
        sut.webView(sut.webView, didCommit: nil)
        XCTAssertNil(sut.makeGeolocationSitePermissionContext(for: frame))

        sut.webView(sut.webView, didStartProvisionalNavigation: nil)
        sut.webView(sut.webView, didFailProvisionalNavigation: nil, withError: navigationError)
        XCTAssertNil(sut.makeGeolocationSitePermissionContext(for: frame))
    }

    func testNativePolicyDenialsOverrideStoredAllowAndKeepQueryAndRequestInAgreementWithoutPromptOrPixel() async throws {
        let deniedConstraints = GeolocationRequestConstraints(isSecureContext: true,
                                                              isSandboxed: false,
                                                              isPolicyAllowed: true)

        func assertDenied(committedURL: URL,
                          frameURL: URL,
                          constraints: GeolocationRequestConstraints,
                          permissionsPolicy: String? = nil,
                          message: String) async throws {
            var events = [SitePermissionsEvent]()
            let store = SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
            let site = try XCTUnwrap(SitePermissionKey(committedURL: committedURL))
            store.setPersistentDecision(.allow, for: .location, at: site)
            let locationManager = MockLocationManager()
            let systemPermissionClient = SystemPermissionClient(
                locationManager: locationManager,
                avAuthorizationStatus: { _ in .authorized },
                avRequestAccess: { _, completion in completion(true) },
                notificationCenter: NotificationCenter()
            )
            let sut = makeSUT(systemPermissionClient: systemPermissionClient,
                              store: store,
                              committedURL: committedURL,
                              eventHandler: { events.append($0) })
            var didPrompt = false
            sut.sitePermissionsPromptHandlerOverride = { _, completion in
                didPrompt = true
                completion(.denyOnce)
            }
            if let permissionsPolicy {
                let response = try XCTUnwrap(HTTPURLResponse(url: committedURL,
                                                            statusCode: 200,
                                                            httpVersion: nil,
                                                            headerFields: ["Permissions-Policy": permissionsPolicy]))
                sut.webView(sut.webView, didStartProvisionalNavigation: nil)
                sut.captureSitePermissionsGeolocationPolicy(from: response, isForMainFrame: true)
                sut.webView(sut.webView, didCommit: nil)
            }

            let userScript = GeolocationUserScript()
            sut.configureSitePermissionsGeolocation(with: userScript)
            let delegate = try XCTUnwrap(userScript.delegate)
            let frame = geolocationFrame(on: sut.webView, originURL: frameURL)

            XCTAssertEqual(delegate.geolocationUserScript(userScript,
                                                          permissionStatusID: "policy-status",
                                                          constraints: constraints,
                                                          permissionStateIn: frame),
                           .denied,
                           message)
            let result = await delegate.geolocationUserScript(userScript,
                                                              getCurrentPositionWith: .init(),
                                                              constraints: constraints,
                                                              in: frame)
            guard case .failure(let error) = result else {
                XCTFail("Expected a denied position request: \(message)")
                return
            }
            XCTAssertEqual(error.code, .permissionDenied, message)
            XCTAssertFalse(didPrompt, message)
            XCTAssertTrue(events.isEmpty, message)
            XCTAssertEqual(locationManager.startUpdatingCallCount, 0, message)
        }

        let topLevelURL = URL(string: "https://www.example.com/page")!
        try await assertDenied(committedURL: topLevelURL,
                               frameURL: URL(string: "https://maps.example.com/frame")!,
                               constraints: deniedConstraints,
                               message: "same-site cross-origin")
        try await assertDenied(committedURL: topLevelURL,
                               frameURL: URL(string: "https://unrelated.test/frame")!,
                               constraints: deniedConstraints,
                               message: "cross-site")
        try await assertDenied(committedURL: URL(string: "http://www.example.com/page")!,
                               frameURL: URL(string: "http://www.example.com/frame")!,
                               constraints: .init(isSecureContext: false, isSandboxed: false, isPolicyAllowed: true),
                               message: "insecure context")
        try await assertDenied(committedURL: topLevelURL,
                               frameURL: URL(string: "about:blank")!,
                               constraints: deniedConstraints,
                               message: "opaque origin")
        try await assertDenied(committedURL: topLevelURL,
                               frameURL: topLevelURL,
                               constraints: deniedConstraints,
                               permissionsPolicy: "geolocation=()",
                               message: "main-frame Permissions-Policy")
    }

    func testDuckDuckGoSERPPersistentAllowDoesNotRepromptForRepeatedLocationRequests() async throws {
        let committedURL = URL(string: "https://duckduckgo.com/?q=coffee")!
        let store = SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
        let site = try XCTUnwrap(SitePermissionKey(committedURL: committedURL))
        store.setPersistentDecision(.allow, for: .location, at: site)
        let locationManager = MockLocationManager()
        let systemPermissionClient = SystemPermissionClient(
            locationManager: locationManager,
            avAuthorizationStatus: { _ in .authorized },
            avRequestAccess: { _, completion in completion(true) },
            notificationCenter: NotificationCenter()
        )
        var promptCount = 0
        let sut = makeSUT(systemPermissionClient: systemPermissionClient,
                          store: store,
                          committedURL: committedURL)
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            promptCount += 1
            completion(.denyOnce)
        }
        let userScript = GeolocationUserScript()
        sut.configureSitePermissionsGeolocation(with: userScript)
        let delegate = try XCTUnwrap(userScript.delegate)
        let frame = geolocationFrame(on: sut.webView, originURL: committedURL, isMainFrame: true)
        let constraints = GeolocationRequestConstraints(isSecureContext: true,
                                                        isSandboxed: false,
                                                        isPolicyAllowed: true)

        XCTAssertEqual(delegate.geolocationUserScript(userScript,
                                                      permissionStatusID: "serp-status",
                                                      constraints: constraints,
                                                      permissionStateIn: frame),
                       .granted)

        // SERP's Clear location control removes only its page-owned value. Its next native request
        // must continue to use the existing app-level decision instead of presenting another prompt.
        for requestNumber in 1...2 {
            let resultTask = Task { @MainActor in
                await delegate.geolocationUserScript(userScript,
                                                     getCurrentPositionWith: .init(),
                                                     constraints: constraints,
                                                     in: frame)
            }
            for _ in 0..<100 where locationManager.startUpdatingCallCount < requestNumber {
                await Task.yield()
            }
            let location = CLLocation(latitude: 52.2297 + Double(requestNumber), longitude: 21.0122)
            locationManager.send(location)
            let result = await resultTask.value
            XCTAssertEqual(result, .success(.init(location: location)))
        }

        XCTAssertEqual(promptCount, 0)
        XCTAssertEqual(locationManager.startUpdatingCallCount, 2)
        XCTAssertEqual(locationManager.stopUpdatingCallCount, 2)
        XCTAssertEqual(store.decision(for: .location, at: site), .allow)
    }

    func testGeolocationProviderRoutesThroughCoordinatorReturnsLocationAndFiresFlowPixels() async throws {
        for isMainFrame in [true, false] {
            let locationManager = MockLocationManager()
            let systemPermissionClient = SystemPermissionClient(
                locationManager: locationManager,
                avAuthorizationStatus: { _ in .authorized },
                avRequestAccess: { _, completion in completion(true) },
                notificationCenter: NotificationCenter()
            )
            var events = [SitePermissionsEvent]()
            let sut = makeSUT(systemPermissionClient: systemPermissionClient,
                              committedURL: URL(string: "https://www.example.com/page")!,
                              eventHandler: { events.append($0) })
            let tabDelegate = MockTabDelegate()
            sut.delegate = tabDelegate
            let userScript = GeolocationUserScript()
            sut.configureSitePermissionsGeolocation(with: userScript)
            let delegate = try XCTUnwrap(userScript.delegate)
            let frame = geolocationFrame(on: sut.webView,
                                         originURL: URL(string: "https://www.example.com/frame")!,
                                         isMainFrame: isMainFrame)
            let constraints = GeolocationRequestConstraints(isSecureContext: true,
                                                            isSandboxed: false,
                                                            isPolicyAllowed: true)

            XCTAssertEqual(delegate.geolocationUserScript(userScript,
                                                          permissionStatusID: "status-before-request",
                                                          constraints: constraints,
                                                          permissionStateIn: frame),
                           .prompt,
                           "isMainFrame: \(isMainFrame)")

            let resultTask = Task { @MainActor in
                await delegate.geolocationUserScript(userScript,
                                                     getCurrentPositionWith: .init(),
                                                     constraints: constraints,
                                                     in: frame)
            }

            for _ in 0..<100 where sut.children.compactMap({
                $0 as? UIHostingController<SitePermissionDialogView>
            }).isEmpty {
                await Task.yield()
            }
            let dialog = try XCTUnwrap(sut.children.compactMap {
                ($0 as? UIHostingController<SitePermissionDialogView>)?.rootView
            }.first)
            XCTAssertEqual(events, [.permissionDialogImpression(type: .geolocation)])
            dialog.onAction(.allowOnce)

            for _ in 0..<100 where locationManager.startUpdatingCallCount == 0 {
                await Task.yield()
            }
            XCTAssertEqual(locationManager.startUpdatingCallCount, 1, "isMainFrame: \(isMainFrame)")
            XCTAssertEqual(tabDelegate.grantedSitePermissions, [[.location]])

            let location = CLLocation(latitude: 52.2297, longitude: 21.0122)
            locationManager.send(location)

            guard case .success(let position) = await resultTask.value else {
                XCTFail("Expected a successful geolocation result; isMainFrame: \(isMainFrame)")
                return
            }
            XCTAssertEqual(position.coordinates.latitude, location.coordinate.latitude)
            XCTAssertEqual(position.coordinates.longitude, location.coordinate.longitude)
            XCTAssertEqual(locationManager.stopUpdatingCallCount, 1, "isMainFrame: \(isMainFrame)")
            XCTAssertEqual(tabDelegate.grantedSitePermissions, [[.location]])
            // Location Allow Once lasts for the page, so a completed request keeps it granted.
            XCTAssertEqual(delegate.geolocationUserScript(userScript,
                                                          permissionStatusID: "status-after-request",
                                                          constraints: constraints,
                                                          permissionStateIn: frame),
                           .granted,
                           "isMainFrame: \(isMainFrame)")
            XCTAssertEqual(events, [
                .permissionDialogImpression(type: .geolocation),
                .permissionDialogClick(type: .geolocation, selection: .allowOnce)
            ], "isMainFrame: \(isMainFrame)")
        }
    }

    func testManagerLocationDenyRefreshesLiveStatusAndRevokesWatchImmediately() async throws {
        let committedURL = URL(string: "https://www.example.com/page")!
        let site = try XCTUnwrap(SitePermissionKey(committedURL: committedURL))
        let store = SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
        store.setPersistentDecision(.allow, for: .location, at: site)
        let locationManager = MockLocationManager()
        let systemPermissionClient = SystemPermissionClient(
            locationManager: locationManager,
            avAuthorizationStatus: { _ in .authorized },
            avRequestAccess: { _, completion in completion(true) },
            notificationCenter: NotificationCenter()
        )
        let sut = makeSUT(systemPermissionClient: systemPermissionClient,
                          store: store,
                          committedURL: committedURL)
        let userScript = GeolocationUserScript()
        sut.configureSitePermissionsGeolocation(with: userScript)
        let provider = try XCTUnwrap(userScript.delegate as? GeolocationProvider)
        let frame = geolocationFrame(on: sut.webView,
                                     originURL: URL(string: "https://www.example.com/frame")!)
        let context = try XCTUnwrap(sut.makeGeolocationSitePermissionContext(for: frame))
        var statusStates = [GeolocationPermissionState]()
        var watchResults = [GeolocationPositionResult]()

        XCTAssertEqual(provider.permissionState(withID: "status", context: context) {
            statusStates.append($0)
            return true
        }, .granted)
        provider.startWatch(withID: "watch", context: context) {
            watchResults.append($0)
            return true
        }
        for _ in 0..<100 where locationManager.startUpdatingCallCount == 0 {
            await Task.yield()
        }

        store.setPersistentDecision(.deny, for: .location, at: site)
        sut.revokeSitePermissionsFromManagement([.location], for: site)

        let denied = GeolocationPositionResult.failure(
            .init(code: .permissionDenied, message: "Location permission was denied")
        )
        XCTAssertEqual(statusStates, [.denied])
        XCTAssertEqual(watchResults, [denied])
        XCTAssertEqual(locationManager.stopUpdatingCallCount, 1)
    }

    func testPreparingForDataClearingCancelsActiveGeolocationRequest() async throws {
        let locationManager = MockLocationManager()
        let systemPermissionClient = SystemPermissionClient(
            locationManager: locationManager,
            avAuthorizationStatus: { _ in .authorized },
            avRequestAccess: { _, completion in completion(true) },
            notificationCenter: NotificationCenter()
        )
        let sut = makeSUT(systemPermissionClient: systemPermissionClient,
                          committedURL: URL(string: "https://www.example.com/page")!)
        sut.sitePermissionsPromptHandlerOverride = { _, completion in completion(.allowOnce) }
        let userScript = GeolocationUserScript()
        sut.configureSitePermissionsGeolocation(with: userScript)
        let delegate = try XCTUnwrap(userScript.delegate)
        let frame = geolocationFrame(on: sut.webView,
                                     originURL: URL(string: "https://www.example.com/frame")!)
        let resultTask = Task { @MainActor in
            await delegate.geolocationUserScript(
                userScript,
                getCurrentPositionWith: .init(),
                constraints: .init(isSecureContext: true, isSandboxed: false, isPolicyAllowed: true),
                in: frame
            )
        }
        for _ in 0..<100 where locationManager.startUpdatingCallCount == 0 {
            await Task.yield()
        }

        sut.prepareForDataClearing()

        XCTAssertNil(sut.makeGeolocationSitePermissionContext(for: frame))
        let result = await resultTask.value
        XCTAssertEqual(result, .failure(.init(code: .positionUnavailable, message: "Location is unavailable")))
        XCTAssertEqual(locationManager.stopUpdatingCallCount, 1)
    }

    func testNavigationAndProcessReplacementCancelActiveGeolocationWatches() async throws {
        enum PageChange: String, CaseIterable {
            case navigation
            case processReplacement
            case tabSwitch
        }

        for pageChange in PageChange.allCases {
            let locationManager = MockLocationManager()
            let systemPermissionClient = SystemPermissionClient(
                locationManager: locationManager,
                avAuthorizationStatus: { _ in .authorized },
                avRequestAccess: { _, completion in completion(true) },
                notificationCenter: NotificationCenter()
            )
            let sut = makeSUT(systemPermissionClient: systemPermissionClient,
                              committedURL: URL(string: "https://www.example.com/page")!)
            sut.sitePermissionsPromptHandlerOverride = { _, completion in completion(.allowOnce) }
            let userScript = GeolocationUserScript()
            sut.configureSitePermissionsGeolocation(with: userScript)
            let delegate = try XCTUnwrap(userScript.delegate)
            let frame = geolocationFrame(on: sut.webView,
                                         originURL: URL(string: "https://www.example.com/frame")!)

            delegate.geolocationUserScript(
                userScript,
                didStartWatchWithID: String(repeating: "a", count: 32) + ":1",
                options: .init(),
                constraints: .init(isSecureContext: true, isSandboxed: false, isPolicyAllowed: true),
                in: frame
            )
            for _ in 0..<100 where locationManager.startUpdatingCallCount == 0 {
                await Task.yield()
            }
            XCTAssertEqual(locationManager.startUpdatingCallCount, 1, pageChange.rawValue)

            switch pageChange {
            case .navigation:
                sut.webView(sut.webView, didStartProvisionalNavigation: nil)
            case .processReplacement:
                sut.webViewWebContentProcessDidTerminate(sut.webView)
            case .tabSwitch:
                sut.dismiss()
            }

            XCTAssertEqual(locationManager.stopUpdatingCallCount, 1, pageChange.rawValue)
            locationManager.send(CLLocation(latitude: 52.2297, longitude: 21.0122))
            XCTAssertEqual(locationManager.stopUpdatingCallCount, 1, pageChange.rawValue)
            if pageChange == .tabSwitch {
                sut.viewWillAppear(false)
                XCTAssertEqual(locationManager.startUpdatingCallCount, 2)
                sut.closeSitePermissions()
                XCTAssertEqual(locationManager.stopUpdatingCallCount, 2)
            }
        }
    }

    func testAppBackgroundPausesGeolocationAndForegroundResumesOnlyVisibleTabs() async throws {
        let notificationCenter = NotificationCenter()
        func post(_ name: Notification.Name) async {
            notificationCenter.post(name: name, object: nil)
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }

        for isVisible in [true, false] {
            let locationManager = MockLocationManager()
            let systemPermissionClient = SystemPermissionClient(
                locationManager: locationManager,
                avAuthorizationStatus: { _ in .authorized },
                avRequestAccess: { _, completion in completion(true) },
                notificationCenter: NotificationCenter()
            )
            let sut = makeSUT(systemPermissionClient: systemPermissionClient)
            var promptCount = 0
            sut.sitePermissionsPromptHandlerOverride = { _, completion in
                promptCount += 1
                completion(.allowOnce)
            }
            let userScript = GeolocationUserScript()
            sut.configureSitePermissionsGeolocation(with: userScript, notificationCenter: notificationCenter)
            let delegate = try XCTUnwrap(userScript.delegate)
            let frame = geolocationFrame(on: sut.webView, originURL: URL(string: "https://top-level.example/frame")!)
            delegate.geolocationUserScript(
                userScript,
                didStartWatchWithID: String(repeating: "a", count: 32) + ":1",
                options: .init(),
                constraints: .init(isSecureContext: true, isSandboxed: false, isPolicyAllowed: true),
                in: frame
            )
            for _ in 0..<100 where locationManager.startUpdatingCallCount == 0 {
                await Task.yield()
            }
            XCTAssertEqual(locationManager.startUpdatingCallCount, 1)

            await post(UIApplication.willResignActiveNotification)
            XCTAssertEqual(locationManager.stopUpdatingCallCount, 0, "System permission sheets must not pause location")
            sut.setSitePermissionsGeolocationActive(isVisible)
            await post(UIApplication.didEnterBackgroundNotification)
            XCTAssertEqual(locationManager.stopUpdatingCallCount, 1)

            await post(UIApplication.didBecomeActiveNotification)
            XCTAssertEqual(locationManager.startUpdatingCallCount, isVisible ? 2 : 1)
            XCTAssertEqual(promptCount, 1, "Resuming must preserve the existing grant")
            sut.closeSitePermissions()
        }
    }

    func testDismissingPermissionDialogDeniesWithoutPersistingOrPromptingAgain() async throws {
        var events = [SitePermissionsEvent]()
        let store = SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
        let promptPresented = expectation(description: "Site prompt presented")
        let sut = makeSUT(store: store, eventHandler: { event in
            events.append(event)
            if event == .permissionDialogImpression(type: .camera) {
                promptPresented.fulfill()
            }
        })
        defer { sut.closeSitePermissions() }

        let request = makeBridgeRequestTask(on: sut, originHost: "top-level.example", captureType: .camera)
        await fulfillment(of: [promptPresented], timeout: 1)
        let dialog = try XCTUnwrap(sut.children.compactMap {
            ($0 as? UIHostingController<SitePermissionDialogView>)?.rootView
        }.first)

        dialog.onAction(.dismissed)

        let decision = await request.value
        XCTAssertEqual(decision, .deny)
        XCTAssertFalse(sut.children.contains { $0 is UIHostingController<SitePermissionDialogView> })
        XCTAssertFalse(sut.isSitePermissionsManagementAvailable)
        let site = try XCTUnwrap(SitePermissionKey(committedURL: URL(string: "https://top-level.example")!))
        XCTAssertTrue(store.permissions(for: site).isEmpty)

        let repeatedDecision = await requestPermissionThroughBridge(on: sut, originHost: "top-level.example", captureType: .camera)
        XCTAssertEqual(repeatedDecision, .deny)
        XCTAssertEqual(events, [
            .permissionDialogImpression(type: .camera),
            .permissionDialogClick(type: .camera, selection: .dismissed)
        ])
    }

    func testVisibleDialogRemovedWithoutChoiceReportsReasonVisibleTimeAndFrame() async throws {
        func navigate(to url: String) -> (TabViewController) -> Void {
            return { sut in
                (sut.webView as? SitePermissionURLWebView)?.fixedURL = URL(string: url)!
                sut.webView(sut.webView, didStartProvisionalNavigation: nil)
            }
        }
        let cases: [(name: String,
                     isMainFrame: Bool,
                     remove: (TabViewController) -> Void,
                     reason: SitePermissionsEvent.DialogCloseReason)] = [
            ("reload", true, navigate(to: "https://top-level.example/path"), .navigationReload),
            ("same site", false, navigate(to: "https://www.top-level.example/other"), .navigationSameSite),
            ("cross site", true, navigate(to: "https://other.example/"), .navigationCrossSite),
            ("process", false, { $0.sitePermissionsWebContentProcessDidTerminate($0.webView) }, .processTerminated),
            ("data clearing", true, { $0.prepareSitePermissionsForDataClearing() }, .dataCleared),
            ("tab close", false, { $0.closeSitePermissions() }, .tabClosed)
        ]

        for testCase in cases {
            var events = [SitePermissionsEvent]()
            var uptime: TimeInterval = 100
            let impression = expectation(description: "Impression: \(testCase.name)")
            let sut = makeSUT(eventHandler: { event in
                events.append(event)
                if event == .permissionDialogImpression(type: .camera) { impression.fulfill() }
            })
            sut.sitePermissionsUptimeProvider = { uptime }

            let request = makeBridgeRequestTask(on: sut,
                                                originHost: "top-level.example",
                                                captureType: .camera,
                                                isMainFrame: testCase.isMainFrame)
            await fulfillment(of: [impression], timeout: 1)
            uptime += 7
            testCase.remove(sut)
            _ = await request.value
            sut.closeSitePermissions()

            XCTAssertEqual(events, [
                .permissionDialogImpression(type: .camera),
                .permissionDialogClosedWithoutChoice(type: .camera,
                                                     reason: testCase.reason,
                                                     visibleFor: .fiveToThirtySeconds,
                                                     frame: testCase.isMainFrame ? .main : .iframe)
            ], testCase.name)
        }
    }

    func testDialogVisibleDurationExcludesHiddenIntervalsAcrossAppearanceAndSwipeUpdates() async throws {
        for useAppearance in [false, true] {
            for resume in [false, true] {
                var events = [SitePermissionsEvent]()
                var uptime: TimeInterval = 100
                var isVisible = true
                let impression = expectation(description: "Dialog impression")
                let sut = makeSUT(eventHandler: { event in
                    events.append(event)
                    if event == .permissionDialogImpression(type: .camera) { impression.fulfill() }
                })
                sut.sitePermissionsUptimeProvider = { uptime }
                sut.sitePermissionsDialogVisibilityOverride = { isVisible }
                let request = makeBridgeRequestTask(on: sut, originHost: "top-level.example", captureType: .camera)
                await fulfillment(of: [impression], timeout: 1)
                let host = try XCTUnwrap(sut.children.compactMap { $0 as? UIHostingController<SitePermissionDialogView> }.first)

                uptime += 2
                if useAppearance {
                    host.viewWillDisappear(false)
                    host.viewWillDisappear(false)
                } else {
                    isVisible = false
                    sut.updateSitePermissionDialogVisibility()
                    sut.updateSitePermissionDialogVisibility()
                }
                uptime += 40
                NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
                sut.updateSitePermissionDialogVisibility()
                uptime += 40
                if resume {
                    isVisible = true
                    host.viewWillAppear(false)
                    host.viewDidAppear(false)
                    sut.updateSitePermissionDialogVisibility()
                    uptime += 4
                }

                sut.closeSitePermissions()
                _ = await request.value
                uptime += 100
                host.viewWillAppear(false)
                host.viewDidAppear(false)
                NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
                sut.closeSitePermissions()

                XCTAssertEqual(events, [
                    .permissionDialogImpression(type: .camera),
                    .permissionDialogClosedWithoutChoice(type: .camera,
                                                         reason: .tabClosed,
                                                         visibleFor: resume ? .fiveToThirtySeconds : .oneToFiveSeconds,
                                                         frame: .iframe)
                ], "appearance: \(useAppearance), resume: \(resume)")
            }
        }
    }

    func testDialogVisibleDurationExcludesInactiveIntervals() async throws {
        for resume in [false, true] {
            var events = [SitePermissionsEvent]()
            var uptime: TimeInterval = 100
            let impression = expectation(description: "Dialog impression")
            let sut = makeSUT(eventHandler: { event in
                events.append(event)
                if event == .permissionDialogImpression(type: .camera) { impression.fulfill() }
            })
            sut.sitePermissionsUptimeProvider = { uptime }
            let request = makeBridgeRequestTask(on: sut, originHost: "top-level.example", captureType: .camera)
            await fulfillment(of: [impression], timeout: 1)

            uptime += 0.2
            NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
            uptime += 40
            NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
            sut.updateSitePermissionDialogVisibility()
            if resume {
                NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
                NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
                uptime += 0.2
            }
            sut.closeSitePermissions()
            _ = await request.value
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

            XCTAssertEqual(events, [
                .permissionDialogImpression(type: .camera),
                .permissionDialogClosedWithoutChoice(type: .camera,
                                                     reason: .tabClosed,
                                                     visibleFor: .lessThanOneSecond,
                                                     frame: .iframe)
            ], "resume: \(resume)")
        }
    }

    func testGeolocationDialogReportsCurrentNativeFrameClassificationWhenIdentityIsReused() async throws {
        for isMainFrame in [true, false] {
            var events = [SitePermissionsEvent]()
            let impression = expectation(description: "Impression; isMainFrame: \(isMainFrame)")
            let systemPermissionClient = SystemPermissionClient(
                locationManager: MockLocationManager(),
                avAuthorizationStatus: { _ in .authorized },
                avRequestAccess: { _, completion in completion(true) },
                notificationCenter: NotificationCenter()
            )
            let sut = makeSUT(systemPermissionClient: systemPermissionClient,
                              committedURL: URL(string: "https://www.example.com/page")!,
                              eventHandler: { event in
                                  events.append(event)
                                  if event == .permissionDialogImpression(type: .geolocation) { impression.fulfill() }
                              })
            sut.sitePermissionsUptimeProvider = { 100 }
            let userScript = GeolocationUserScript()
            sut.configureSitePermissionsGeolocation(with: userScript)
            let delegate = try XCTUnwrap(userScript.delegate)
            let originURL = URL(string: "https://www.example.com/frame")!
            let nativeFrame = MockWKFrameInfoObject(isMainFrame: false,
                                                    securityOrigin: MockWKSecurityOrigin.new(url: originURL),
                                                    webView: sut.webView,
                                                    request: URLRequest(url: originURL))
            let iframeContext = try XCTUnwrap(sut.makeGeolocationSitePermissionContext(for: GeolocationFrame(nativeFrame.frameInfo)))
            nativeFrame.isMainFrame = isMainFrame
            let frame = GeolocationFrame(nativeFrame.frameInfo)
            XCTAssertEqual(frame.requestingFrameID, iframeContext.requestingFrameID)
            let constraints = GeolocationRequestConstraints(isSecureContext: true, isSandboxed: false, isPolicyAllowed: true)
            let request = Task { @MainActor in
                await delegate.geolocationUserScript(userScript, getCurrentPositionWith: .init(), constraints: constraints, in: frame)
            }
            await fulfillment(of: [impression], timeout: 1)

            sut.webView(sut.webView, didStartProvisionalNavigation: nil)
            _ = await request.value
            sut.closeSitePermissions()

            XCTAssertEqual(events, [
                .permissionDialogImpression(type: .geolocation),
                .permissionDialogClosedWithoutChoice(type: .geolocation,
                                                     reason: .navigationReload,
                                                     visibleFor: .lessThanOneSecond,
                                                     frame: isMainFrame ? .main : .iframe)
            ], "isMainFrame: \(isMainFrame)")
        }
    }

    func testPermissionDialogImpressionWaitsUntilTabIsVisibleAndSkipsDialogsRemovedWhileHidden() async throws {
        var events = [SitePermissionsEvent]()
        var isVisible = false
        var presented = expectation(description: "First dialog presented")
        let impression = expectation(description: "Impression after becoming active")
        let sut = makeSUT(eventHandler: { event in
            events.append(event)
            if event == .permissionDialogImpression(type: .camera) { impression.fulfill() }
        })
        // Presenting a dialog checks visibility, so the check doubles as the "presented" signal.
        sut.sitePermissionsDialogVisibilityOverride = {
            presented.fulfill()
            return isVisible
        }
        defer { sut.closeSitePermissions() }

        // Hidden tab: the page asks, then reloads before anyone could see the dialog.
        let firstRequest = makeBridgeRequestTask(on: sut, originHost: "top-level.example", captureType: .camera)
        await fulfillment(of: [presented], timeout: 1)
        let removedHostingController = try XCTUnwrap(sut.children.compactMap {
            $0 as? UIHostingController<SitePermissionDialogView>
        }.first)
        sut.webView(sut.webView, didStartProvisionalNavigation: nil)
        let firstDecision = await firstRequest.value
        XCTAssertEqual(firstDecision, .deny)
        sut.webView(sut.webView, didCommit: nil)

        // The removed dialog stays uncounted even once the tab becomes visible.
        isVisible = true
        removedHostingController.viewDidAppear(false)
        sut.updateSitePermissionDialogVisibility()
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertTrue(events.isEmpty)
        isVisible = false

        // The reloaded page asks again; the impression fires only once the app becomes active with the tab visible.
        presented = expectation(description: "Second dialog presented")
        let secondRequest = makeBridgeRequestTask(on: sut, originHost: "top-level.example", captureType: .camera)
        await fulfillment(of: [presented], timeout: 1)
        XCTAssertTrue(events.isEmpty)

        isVisible = true
        presented = expectation(description: "Visibility rechecked")
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await fulfillment(of: [presented, impression], timeout: 1)
        XCTAssertEqual(events, [.permissionDialogImpression(type: .camera)])

        let dialog = try XCTUnwrap(sut.children.compactMap {
            ($0 as? UIHostingController<SitePermissionDialogView>)?.rootView
        }.first)
        dialog.onAction(.dismissed)
        let secondDecision = await secondRequest.value
        XCTAssertEqual(secondDecision, .deny)
        XCTAssertEqual(events, [
            .permissionDialogImpression(type: .camera),
            .permissionDialogClick(type: .camera, selection: .dismissed)
        ])
    }

    func testPermissionDialogAppearanceRecordsImpressionOnlyOnceAcrossRetries() async throws {
        var events = [SitePermissionsEvent]()
        var isVisible = false
        let presented = expectation(description: "Dialog presented while hidden")
        let sut = makeSUT(eventHandler: { events.append($0) })
        defer { sut.closeSitePermissions() }
        sut.sitePermissionsDialogVisibilityOverride = {
            presented.fulfill()
            return isVisible
        }

        let request = makeBridgeRequestTask(on: sut, originHost: "top-level.example", captureType: .camera)
        await fulfillment(of: [presented], timeout: 1)
        let hostingController = try XCTUnwrap(sut.children.compactMap {
            $0 as? UIHostingController<SitePermissionDialogView>
        }.first)
        sut.sitePermissionsDialogVisibilityOverride = { isVisible }
        XCTAssertTrue(events.isEmpty)

        isVisible = true
        hostingController.viewDidAppear(false)
        XCTAssertEqual(events, [.permissionDialogImpression(type: .camera)])

        hostingController.viewDidAppear(false)
        sut.updateSitePermissionDialogVisibility()
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertEqual(events, [.permissionDialogImpression(type: .camera)])

        sut.closeSitePermissions()
        _ = await request.value
    }

    func testPermissionDialogActionRecordsPendingImpressionBeforeClick() async throws {
        var events = [SitePermissionsEvent]()
        let presented = expectation(description: "Dialog presented while hidden")
        let sut = makeSUT(eventHandler: { events.append($0) })
        defer { sut.closeSitePermissions() }
        sut.sitePermissionsDialogVisibilityOverride = {
            presented.fulfill()
            return false
        }

        let request = makeBridgeRequestTask(on: sut, originHost: "top-level.example", captureType: .camera)
        await fulfillment(of: [presented], timeout: 1)
        let dialog = try XCTUnwrap(sut.children.compactMap {
            ($0 as? UIHostingController<SitePermissionDialogView>)?.rootView
        }.first)
        XCTAssertTrue(events.isEmpty)

        dialog.onAction(.allowOnce)

        let decision = await request.value
        XCTAssertEqual(decision, .allow)
        XCTAssertEqual(events, [
            .permissionDialogImpression(type: .camera),
            .permissionDialogClick(type: .camera, selection: .allowOnce)
        ])
    }

    func testCancellingTabSwipeRecordsPendingPermissionDialogImpression() async {
        var events = [SitePermissionsEvent]()
        let presented = expectation(description: "Dialog presented while off screen")
        let sut = makeSUT(eventHandler: { events.append($0) })
        defer { sut.closeSitePermissions() }
        sut.view.transform = CGAffineTransform(translationX: -390, y: 0)
        sut.sitePermissionsDialogVisibilityOverride = { [weak sut] in
            if sut?.view.transform.isIdentity == true { return true }
            presented.fulfill()
            return false
        }

        let parent = UIViewController()
        let coordinator = MainViewCoordinator(parentController: parent)
        let collection = MainViewFactory.NavigationBarCollectionView(
            frame: CGRect(x: 0, y: 0, width: 390, height: DefaultOmniBarView.expectedHeight),
            collectionViewLayout: UICollectionViewFlowLayout()
        )
        coordinator.navigationBarCollectionView = collection
        coordinator.omniBar = MockOmniBar()
        coordinator.toolbar = BrowserToolbarView(frame: .zero)
        let tabsModel = TabsModel(tabs: [sut.tabModel], desktop: false)
        let previewsSource = MockTabPreviewsSource()
        let appSettings = AppSettingsMock()
        let swipeCoordinator = SwipeTabsCoordinator(
            coordinator: coordinator,
            tabPreviewsSource: previewsSource,
            appSettings: appSettings,
            omnibarDependencies: MockOmnibarDependency(),
            floatingUIManager: FloatingUIManager(
                isFloatingUIFeatureEnabled: true,
                isPadProvider: { false },
                isSupportedOSProvider: { true },
                unifiedToggleInputFeature: MockUnifiedToggleInputFeatureProvider(isAvailable: true)
            ),
            liveTabControllerProvider: { $0 === sut.tabModel ? sut : nil },
            inputStateProvider: { _ in TabInputState() },
            placeholderStateProvider: { _ in .newChat },
            isPaidAIChatEnabledProvider: { false },
            allowsSubscriptionUpsellProvider: { false },
            pixelFiring: nil,
            selectTab: { _ in },
            newTab: {},
            onSwipeStarted: {}
        )
        swipeCoordinator.tabsModel = tabsModel
        swipeCoordinator.isEnabled = true
        collection.layoutIfNeeded()
        swipeCoordinator.currentView = sut.view
        swipeCoordinator.state = .swiping(.zero, .minus)

        let request = makeBridgeRequestTask(on: sut, originHost: "top-level.example", captureType: .camera)
        await fulfillment(of: [presented], timeout: 1)
        XCTAssertTrue(events.isEmpty)

        swipeCoordinator.scrollViewDidEndDecelerating(collection)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }

        XCTAssertTrue(sut.view.transform.isIdentity)
        XCTAssertEqual(events, [.permissionDialogImpression(type: .camera)])
        sut.closeSitePermissions()
        _ = await request.value
    }

    func testPermissionDialogFiresImpressionAndClickEventsAndRoutesSelectedAction() async throws {
        var events = [SitePermissionsEvent]()
        var decisions = [WKPermissionDecision]()
        let decisionExpectation = expectation(description: "WebKit permission resolved")
        let promptExpectation = expectation(description: "Site prompt presented")
        let sut = makeSUT(eventHandler: { event in
            events.append(event)
            if event == .permissionDialogImpression(type: .camera) {
                promptExpectation.fulfill()
            }
        })

        let bridgeRequest = makeBridgeRequestTask(on: sut,
                                                  originHost: "top-level.example",
                                                  captureType: .camera)
        await fulfillment(of: [promptExpectation], timeout: 1)

        XCTAssertEqual(events, [.permissionDialogImpression(type: .camera)])
        XCTAssertTrue(decisions.isEmpty)

        let dialog = try XCTUnwrap(sut.children.compactMap {
            ($0 as? UIHostingController<SitePermissionDialogView>)?.rootView
        }.first)
        dialog.onAction(.allowOnce)

        let bridgeDecision = await bridgeRequest.value
        XCTAssertEqual(bridgeDecision, .allow)
        requestPermission(on: sut,
                          originHost: "top-level.example",
                          captureType: .camera,
                          decisionHandler: {
                              decisions.append($0)
                              decisionExpectation.fulfill()
                          })
        await fulfillment(of: [decisionExpectation], timeout: 1)
        XCTAssertEqual(decisions, [.grant])
        XCTAssertEqual(events, [
            .permissionDialogImpression(type: .camera),
            .permissionDialogClick(type: .camera, selection: .allowOnce)
        ])
    }

    func testPreexistingSystemDenialRejectsBridgeRequestAndSettingsActionUsesInjectedOpener() async throws {
        var events = [SitePermissionsEvent]()
        var settingsOpenCount = 0
        let promptExpectation = expectation(description: "Site prompt presented")
        let reminderExpectation = expectation(description: "Case B reminder shown")
        let sut = makeSUT(systemAuthorizationStatus: .denied, eventHandler: { event in
            events.append(event)
            if event == .permissionDialogImpression(type: .camera) {
                promptExpectation.fulfill()
            }
            if event == .permissionReminderDialog(type: .camera, action: .shown) {
                reminderExpectation.fulfill()
            }
        })
        sut.sitePermissionsSystemSettingsOpenerOverride = {
            settingsOpenCount += 1
        }

        let bridgeRequest = makeBridgeRequestTask(on: sut,
                                                  originHost: "top-level.example",
                                                  captureType: .camera)
        await fulfillment(of: [promptExpectation], timeout: 1)

        let dialog = try XCTUnwrap(sut.children.compactMap {
            ($0 as? UIHostingController<SitePermissionDialogView>)?.rootView
        }.first)
        dialog.onAction(.allowWhileUsingSite)

        let bridgeDecision = await bridgeRequest.value
        XCTAssertEqual(bridgeDecision, .deny)
        await fulfillment(of: [reminderExpectation], timeout: 1)
        XCTAssertEqual(events, [
            .permissionDialogImpression(type: .camera),
            .permissionDialogClick(type: .camera, selection: .allowAlways),
            .permissionReminderDialog(type: .camera, action: .shown)
        ])

        let reminder = try XCTUnwrap(sut.children.compactMap {
            ($0 as? UIHostingController<PermissionReminderDialogView>)?.rootView
        }.first)
        reminder.onAction(.changePermissions)

        XCTAssertEqual(settingsOpenCount, 1)
        XCTAssertEqual(events, [
            .permissionDialogImpression(type: .camera),
            .permissionDialogClick(type: .camera, selection: .allowAlways),
            .permissionReminderDialog(type: .camera, action: .shown),
            .permissionReminderDialog(type: .camera, action: .settings),
            .permissionSystemSettingsOpened(type: .camera)
        ])
        XCTAssertFalse(sut.children.contains { $0 is UIHostingController<PermissionReminderDialogView> })
    }

    func testWhenOpeningSystemSettingsForCameraAndLocationThenSettingsOpenWithoutPixel() {
        var events: [SitePermissionsEvent] = []
        var settingsOpenCount = 0
        let sut = makeSUT(featureEnabled: true, eventHandler: { events.append($0) })
        defer { sut.closeSitePermissions() }
        sut.configureSitePermissionsGeolocation(with: GeolocationUserScript())
        sut.sitePermissionsSystemSettingsOpenerOverride = { settingsOpenCount += 1 }

        sut.openSitePermissionsSystemSettings(for: [.camera, .location])

        XCTAssertEqual(settingsOpenCount, 1)
        XCTAssertTrue(events.isEmpty)
    }

    func testWhenOpeningSystemSettingsForLocationThenSettingsOpenAndGeolocationPixelFires() {
        var events: [SitePermissionsEvent] = []
        var settingsOpenCount = 0
        let sut = makeSUT(featureEnabled: true, eventHandler: { events.append($0) })
        defer { sut.closeSitePermissions() }
        sut.configureSitePermissionsGeolocation(with: GeolocationUserScript())
        sut.sitePermissionsSystemSettingsOpenerOverride = { settingsOpenCount += 1 }

        sut.openSitePermissionsSystemSettings(for: [.location])

        XCTAssertEqual(settingsOpenCount, 1)
        XCTAssertEqual(events, [.permissionSystemSettingsOpened(type: .geolocation)])
    }

    func testWhenNavigationReplacesFadingToastWithReminderThenCancelDismissesReminder() async throws {
        let originalWindow = UIApplication.shared.firstKeyWindow
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            originalWindow?.makeKey()
        }

        let authorizationState = AVAuthorizationStateBox(status: .notDetermined)
        let sut = makeSUT(
            avAuthorizationStatus: { _ in authorizationState.status },
            avRequestAccess: { _, completion in
                authorizationState.status = .denied
                completion(false)
            }
        )
        defer { sut.closeSitePermissions() }
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            completion(.allowWhileUsingSite)
        }
        let firstDecision = await requestPermissionThroughBridge(on: sut,
                                                                 originHost: "top-level.example",
                                                                 captureType: .camera)
        XCTAssertEqual(firstDecision, .deny)
        let toast = try XCTUnwrap(window.subviews.compactMap { $0 as? ActionMessageView }.first)

        sut.webView(sut.webView, didStartProvisionalNavigation: nil)
        sut.webView(sut.webView,
                    didFailProvisionalNavigation: nil,
                    withError: NSError(domain: "WebKitErrorDomain", code: 102))

        let frame = WKFrameInfo.mock(isMainFrame: true,
                                     securityOrigin: MockWKSecurityOrigin.new(host: "top-level.example"),
                                     webView: sut.webView,
                                     request: URLRequest(url: URL(string: "https://top-level.example/path")!))
        // Stored Allow resolves synchronously, so the new reminder overlaps the old toast's fade.
        let secondDecision = await sut.mediaCaptureUserScript(
            MediaCaptureUserScript(),
            requestPermissionFor: [.camera],
            requestID: "0123456789abcdef0123456789abcdef:2",
            topLevelOrigin: SitePermissionSecurityOrigin(URL(string: "https://top-level.example")!)!,
            in: frame,
            webView: sut.webView
        )
        XCTAssertEqual(secondDecision, .deny)
        XCTAssertNotNil(toast.superview)
        let reminder = try XCTUnwrap(sut.children.compactMap {
            ($0 as? UIHostingController<PermissionReminderDialogView>)?.rootView
        }.first)
        reminder.onAction(.cancel)

        XCTAssertFalse(sut.children.contains { $0 is UIHostingController<PermissionReminderDialogView> })
    }

    func testSitePromptPrecedesSystemPromptAndPreapprovalIsConsumedOnce() async {
        enum TimelineEntry: Equatable {
            case sitePrompt
            case systemPrompt
        }

        let authorizationState = AVAuthorizationStateBox(status: .notDetermined)
        var timeline = [TimelineEntry]()
        var promptCompletion: ((SitePermissionPromptDecision) -> Void)?
        let promptExpectation = expectation(description: "Site prompt presented")
        let sut = makeSUT(
            avAuthorizationStatus: { _ in authorizationState.status },
            avRequestAccess: { _, completion in
                timeline.append(.systemPrompt)
                authorizationState.status = .authorized
                completion(true)
            }
        )
        let tabDelegate = MockTabDelegate()
        sut.delegate = tabDelegate
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            timeline.append(.sitePrompt)
            promptCompletion = completion
            promptExpectation.fulfill()
        }

        let bridgeRequest = makeBridgeRequestTask(on: sut,
                                                  originHost: "top-level.example",
                                                  captureType: .camera)
        await fulfillment(of: [promptExpectation], timeout: 1)
        XCTAssertEqual(timeline, [.sitePrompt])

        promptCompletion?(.allowOnce)
        let bridgeDecision = await bridgeRequest.value

        XCTAssertEqual(bridgeDecision, .allow)
        XCTAssertEqual(timeline, [.sitePrompt, .systemPrompt])
        XCTAssertTrue(tabDelegate.grantedSitePermissions.isEmpty)

        var decisions = [WKPermissionDecision]()
        requestPermission(on: sut,
                          originHost: "top-level.example",
                          captureType: .camera,
                          decisionHandler: { decisions.append($0) })
        requestPermission(on: sut,
                          originHost: "top-level.example",
                          captureType: .camera,
                          decisionHandler: { decisions.append($0) })

        XCTAssertEqual(decisions, [.grant, .deny])
        XCTAssertEqual(tabDelegate.grantedSitePermissions, [[.camera]])

        sut.sitePermissionsDidStartProvisionalNavigation(sut.webView, navigation: nil)
        XCTAssertEqual(tabDelegate.sitePermissionAnimationCancellationCount, 1)
    }

    func testPreapprovalIsBoundToTrustedFrameOriginAndCaptureType() async {
        let sut = makeSUT()
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            completion(.allowOnce)
        }

        let bridgeDecision = await requestPermissionThroughBridge(on: sut,
                                                                  originHost: "top-level.example",
                                                                  captureType: .camera)
        XCTAssertEqual(bridgeDecision, .allow)

        var decisions = [WKPermissionDecision]()
        requestPermission(on: sut,
                          originHost: "other-frame.example",
                          captureType: .camera,
                          decisionHandler: { decisions.append($0) })
        requestPermission(on: sut,
                          originHost: "top-level.example",
                          captureType: .microphone,
                          decisionHandler: { decisions.append($0) })
        requestPermission(on: sut,
                          originHost: "top-level.example",
                          captureType: .camera,
                          decisionHandler: { decisions.append($0) })

        XCTAssertEqual(decisions, [.deny, .deny, .grant])
    }

    func testWhenPermissionIsRevokedThenOnlyItsOutstandingPreapprovalsAreDiscarded() async throws {
        let sut = makeSUT()
        sut.sitePermissionsPromptHandlerOverride = { _, completion in completion(.allowOnce) }
        let site = try XCTUnwrap(SitePermissionKey(committedURL: URL(string: "https://top-level.example")!))
        for captureType: WKMediaCaptureType in [.camera, .microphone] {
            let decision = await requestPermissionThroughBridge(on: sut, originHost: site.host, captureType: captureType)
            XCTAssertEqual(decision, .allow)
        }

        sut.revokeSitePermissions([.camera], for: site)

        var decisions = [WKPermissionDecision]()
        for captureType: WKMediaCaptureType in [.camera, .microphone] {
            requestPermission(on: sut, originHost: site.host, captureType: captureType,
                              decisionHandler: { decisions.append($0) })
        }
        XCTAssertEqual(decisions, [.deny, .grant])
    }

    func testWhenInactiveSiteIsRevokedThenFireSessionOverrideClearsWithoutAffectingCurrentPage() async throws {
        let store = SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring())
        let sut = makeSUT(fireTab: true, store: store)
        let currentSite = try XCTUnwrap(SitePermissionKey(committedURL: URL(string: "https://top-level.example")!))
        let otherSite = try XCTUnwrap(SitePermissionKey(committedURL: URL(string: "https://other.example")!))
        sut.sitePermissionsPromptHandlerOverride = { _, completion in completion(.allowOnce) }
        let initialDecision = await requestPermissionThroughBridge(on: sut, originHost: currentSite.host, captureType: .camera)
        XCTAssertEqual(initialDecision, .allow)
        let coordinator = try XCTUnwrap(sut.sitePermissionsState.coordinator)
        coordinator.applyFireModeManagementDecision(.allow, for: .camera, at: otherSite)
        coordinator.pageDidChange(.navigation)
        let currentDecision = await requestPermissionThroughBridge(on: sut, originHost: currentSite.host, captureType: .camera)
        XCTAssertEqual(currentDecision, .allow)

        store.setPersistentDecision(.deny, for: .camera, at: otherSite)
        sut.revokeSitePermissions([.camera], for: otherSite)

        XCTAssertEqual(coordinator.managementSnapshot(for: otherSite).storedPermissions[.camera], .deny)
        XCTAssertEqual(coordinator.managementSnapshot(for: currentSite).ephemeralPermissionTypes, [.camera])
        XCTAssertTrue(sut.isSitePermissionsManagementAvailable)
        sut.closeSitePermissions()
    }

    func testWhenPermissionIsRevokedWhilePromptingThenBridgeCompletesWithDenial() async throws {
        let sut = makeSUT()
        let site = try XCTUnwrap(SitePermissionKey(committedURL: URL(string: "https://top-level.example")!))
        var responder: ((SitePermissionPromptDecision) -> Void)?
        let prompted = expectation(description: "Permission prompt is presented")
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            responder = completion
            prompted.fulfill()
        }
        let request = makeBridgeRequestTask(on: sut, originHost: site.host, captureType: .camera)
        await fulfillment(of: [prompted], timeout: 1)

        sut.revokeSitePermissions([.camera], for: site)
        let decision = await request.value
        XCTAssertEqual(decision, .deny)
        responder?(.allowOnce)

        var nativeDecision: WKPermissionDecision?
        requestPermission(on: sut, originHost: site.host, captureType: .camera,
                          decisionHandler: { nativeDecision = $0 })
        XCTAssertEqual(nativeDecision, .deny)
    }

    func testWhenCombinedPromptIsNeverAllowedThenRunningAllowOnceCameraIsRevoked() async throws {
        for fireTab in [false, true] {
            var revocations = [(site: SitePermissionKey, permissionTypes: Set<SitePermissionType>, sourceTabID: String)]()
            let sut = makeSUT(featureEnabled: true, fireTab: fireTab, revokePermissionsInOtherTabs: { site, permissionTypes, sourceTabID in
                revocations.append((site, permissionTypes, sourceTabID))
            })
            var promptCount = 0
            sut.sitePermissionsPromptHandlerOverride = { _, completion in
                promptCount += 1
                completion(promptCount == 1 ? .allowOnce : .neverAllow)
            }
            let site = try XCTUnwrap(SitePermissionKey(committedURL: URL(string: "https://top-level.example")!))
            let cameraDecision = await requestPermissionThroughBridge(on: sut, originHost: site.host, captureType: .camera)
            XCTAssertEqual(cameraDecision, .allow)
            let webView = try XCTUnwrap(sut.webView as? SitePermissionURLWebView)
            webView.setCameraCaptureStateForTesting(.active)

            let combinedDecision = await requestPermissionThroughBridge(on: sut, originHost: site.host, captureType: .cameraAndMicrophone)

            XCTAssertEqual(combinedDecision, .deny)
            XCTAssertEqual(webView.requestedCameraCaptureStates, [.none])
            // Revoking the camera also discards its outstanding Allow Once approval, so WebKit can no longer use it.
            var nativeDecision: WKPermissionDecision?
            requestPermission(on: sut, originHost: site.host, captureType: .camera,
                              decisionHandler: { nativeDecision = $0 })
            XCTAssertEqual(nativeDecision, .deny)
            XCTAssertEqual(promptCount, 2)
            XCTAssertEqual(revocations.map(\.site), fireTab ? [] : [site])
            XCTAssertEqual(revocations.map(\.permissionTypes), fireTab ? [] : [[.camera, .microphone]])
            XCTAssertEqual(revocations.map(\.sourceTabID), fireTab ? [] : [sut.tabModel.uid])
        }
    }

    func testWhenCombinedPromptIsNeverAllowedWithoutCaptureThenOtherTabsAreRevoked() async throws {
        var revocations = [(site: SitePermissionKey, permissionTypes: Set<SitePermissionType>, sourceTabID: String)]()
        let sut = makeSUT(featureEnabled: true, revokePermissionsInOtherTabs: { site, permissionTypes, sourceTabID in
            revocations.append((site, permissionTypes, sourceTabID))
        })
        sut.sitePermissionsPromptHandlerOverride = { _, completion in completion(.neverAllow) }
        let site = try XCTUnwrap(SitePermissionKey(committedURL: URL(string: "https://top-level.example")!))

        let decision = await requestPermissionThroughBridge(on: sut, originHost: site.host, captureType: .cameraAndMicrophone)

        XCTAssertEqual(decision, .deny)
        XCTAssertEqual(revocations.map(\.site), [site])
        XCTAssertEqual(revocations.map(\.permissionTypes), [[.camera, .microphone]])
        XCTAssertEqual(revocations.map(\.sourceTabID), [sut.tabModel.uid])
    }

    func testWhenLocationPromptIsNeverAllowedThenOtherTabsAreRevokedAndRequestCompletes() async throws {
        var revocations = [(site: SitePermissionKey, permissionTypes: Set<SitePermissionType>, sourceTabID: String)]()
        let sut = makeSUT(featureEnabled: true, revokePermissionsInOtherTabs: { site, permissionTypes, sourceTabID in
            revocations.append((site, permissionTypes, sourceTabID))
        })
        sut.sitePermissionsPromptHandlerOverride = { _, completion in completion(.neverAllow) }
        let url = URL(string: "https://top-level.example")!
        let site = try XCTUnwrap(SitePermissionKey(committedURL: url))
        let userScript = GeolocationUserScript()
        sut.configureSitePermissionsGeolocation(with: userScript)
        let delegate = try XCTUnwrap(userScript.delegate)
        let frame = geolocationFrame(on: sut.webView, originURL: url)
        let constraints = GeolocationRequestConstraints(isSecureContext: true, isSandboxed: false, isPolicyAllowed: true)

        let result = await delegate.geolocationUserScript(userScript,
                                                          getCurrentPositionWith: .init(),
                                                          constraints: constraints,
                                                          in: frame)

        guard case .failure(let error) = result else {
            XCTFail("Expected a denied location request")
            return
        }
        XCTAssertEqual(error.code, .permissionDenied)
        XCTAssertEqual(revocations.map(\.site), [site])
        XCTAssertEqual(revocations.map(\.permissionTypes), [[.location]])
        XCTAssertEqual(revocations.map(\.sourceTabID), [sut.tabModel.uid])
    }

    func testMainFramePreapprovalCannotBeConsumedBySameOriginSubframe() async {
        let sut = makeSUT()
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            completion(.allowOnce)
        }

        let bridgeDecision = await makeBridgeRequestTask(on: sut,
                                                         originHost: "top-level.example",
                                                         captureType: .camera,
                                                         isMainFrame: true).value
        XCTAssertEqual(bridgeDecision, .allow)

        var decisions = [WKPermissionDecision]()
        requestPermission(on: sut,
                          originHost: "top-level.example",
                          captureType: .camera,
                          isMainFrame: false,
                          decisionHandler: { decisions.append($0) })
        requestPermission(on: sut,
                          originHost: "top-level.example",
                          captureType: .camera,
                          isMainFrame: true,
                          decisionHandler: { decisions.append($0) })

        XCTAssertEqual(decisions, [.deny, .grant])
    }

    func testUnusedPreapprovalExpiresBeforeNativeDelegateCanConsumeIt() async {
        var uptime: TimeInterval = 100
        let sut = makeSUT()
        sut.sitePermissionsUptimeProvider = { uptime }
        sut.sitePermissionsPromptHandlerOverride = { _, completion in
            completion(.allowOnce)
        }

        let bridgeDecision = await requestPermissionThroughBridge(on: sut,
                                                                  originHost: "top-level.example",
                                                                  captureType: .camera)
        XCTAssertEqual(bridgeDecision, .allow)
        uptime += 6

        var decisions = [WKPermissionDecision]()
        requestPermission(on: sut,
                          originHost: "top-level.example",
                          captureType: .camera,
                          decisionHandler: { decisions.append($0) })

        XCTAssertEqual(decisions, [.deny])
    }

    // MARK: - WebKit geolocation permission

    func testWhenTheTabIsNotReducedThenWebKitGeolocationKeepsItsPromptInEveryFrame() {
        let sut = makeSUT()
        defer { sut.closeSitePermissions() }

        XCTAssertEqual(geolocationDecisions(on: sut), [.prompt, .prompt])
    }

    func testWhenAReducedTerminationReloadRunsThenWebKitGeolocationIsDeniedInSubframesOnly() {
        let sut = makeSUT()
        defer { sut.closeSitePermissions() }

        sut.beginTerminationReload(.init(recovery: .immediate, mode: .reduced, termination: .second))
        XCTAssertEqual(geolocationDecisions(on: sut), [.prompt, .prompt], "Not before the reload is allowed")
        let scope = sut.userScriptScope
        scope.navigationAllowed(decision: scope.beginDecision(), type: .backForward, isSameDocument: false,
                                targetItem: sut.webView.backForwardList.currentItem, url: sut.url)

        XCTAssertEqual(geolocationDecisions(on: sut), [.prompt, .deny])
        scope.navigationCommitted(item: sut.webView.backForwardList.currentItem)
        scope.navigationAllowed(decision: scope.beginDecision(), type: .linkActivated, isSameDocument: false,
                                targetItem: sut.webView.backForwardList.currentItem, url: URL(string: "https://other.example/"))
        XCTAssertEqual(geolocationDecisions(on: sut), [.prompt, .deny], "Frames of the displayed limited page stay denied")
    }

    func testWhenSitePermissionsAreOffThenAReducedTerminationReloadKeepsWebKitGeolocationPromptInEveryFrame() {
        let sut = makeSUT(featureEnabled: false)
        defer { sut.closeSitePermissions() }

        sut.beginTerminationReload(.init(recovery: .immediate, mode: .reduced, termination: .second))
        let scope = sut.userScriptScope
        scope.navigationAllowed(decision: scope.beginDecision(), type: .backForward, isSameDocument: false,
                                targetItem: sut.webView.backForwardList.currentItem, url: sut.url)

        XCTAssertTrue(scope.limitsSubframes)
        XCTAssertEqual(geolocationDecisions(on: sut), [.prompt, .prompt])
    }

    func testTheGeolocationMethodsExistOnlyWhileTheTabLimitsSubframes() {
        let sut = makeSUT()
        defer { sut.closeSitePermissions() }
        XCTAssertFalse(geolocationSelectors.contains(where: sut.responds(to:)), "WebKit keeps its own flow")

        limitSubframes(of: sut)
        XCTAssertTrue(geolocationSelectors.allSatisfy(sut.responds(to:)))

        let scope = sut.userScriptScope
        scope.navigationCommitted(item: sut.webView.backForwardList.currentItem)
        scope.navigationAllowed(decision: scope.beginDecision(), type: .reload, isSameDocument: false,
                                targetItem: sut.webView.backForwardList.currentItem, url: sut.url)
        scope.navigationCommitted(item: sut.webView.backForwardList.currentItem)
        XCTAssertFalse(geolocationSelectors.contains(where: sut.responds(to:)), "A reload brings all scripts back")
    }

    func testWhenSitePermissionsOrTheReducedReloadAreOffThenTheGeolocationMethodsDontExistOnALimitedPage() {
        let disabled = makeSUT(featureEnabled: false)
        let withoutReducedReload = makeSUT(reducedReloadEnabled: false)
        defer {
            disabled.closeSitePermissions()
            withoutReducedReload.closeSitePermissions()
        }

        limitSubframes(of: disabled)
        limitSubframes(of: withoutReducedReload)

        XCTAssertFalse(geolocationSelectors.contains(where: disabled.responds(to:)))
        XCTAssertFalse(geolocationSelectors.contains(where: withoutReducedReload.responds(to:)))
        XCTAssertTrue(disabled.responds(to: #selector(WKUIDelegate.webView(_:requestMediaCapturePermissionFor:initiatedByFrame:type:decisionHandler:))))
    }

    private var geolocationSelectors: [Selector] {
        var selectors = [NSSelectorFromString("_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:")]
        if #available(iOS 27.0, *) {
            selectors.append(NSSelectorFromString("webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:"))
        }
        return selectors
    }

    /// Allows a reduced termination reload, so the page loading runs without some of our scripts in subframes.
    private func limitSubframes(of sut: TabViewController) {
        sut.beginTerminationReload(.init(recovery: .immediate, mode: .reduced, termination: .second))
        let scope = sut.userScriptScope
        scope.navigationAllowed(decision: scope.beginDecision(), type: .backForward, isSameDocument: false,
                                targetItem: sut.webView.backForwardList.currentItem, url: sut.url)
    }

    /// Decisions for a main frame and a subframe asking through the SPI `TabViewController` implements on iOS 16–26.
    private func geolocationDecisions(on sut: TabViewController) -> [WKPermissionDecision?] {
        [true, false].map { isMainFrame in
            let frame = WKFrameInfo.mock(isMainFrame: isMainFrame, securityOriginHost: "example.com")
            var decision: WKPermissionDecision?
            sut.webView(sut.webView, requestGeolocationPermissionForOriginSPI: frame.securityOrigin, initiatedByFrame: frame) {
                decision = $0
            }
            return decision
        }
    }

    func testMainFrameMediaAtSVGURLStillRequiresCustomPreapproval() {
        for captureType in [WKMediaCaptureType.camera, .microphone, .cameraAndMicrophone] {
            let sut = makeSUT(committedURL: URL(string: "https://top-level.example/permissions.svg")!)
            defer { sut.closeSitePermissions() }
            var decisions = [WKPermissionDecision]()

            requestPermission(on: sut,
                              originHost: "top-level.example",
                              captureType: captureType,
                              isMainFrame: true,
                              decisionHandler: { decisions.append($0) })

            XCTAssertEqual(decisions, [.deny])
        }
    }

    private func makeSUT(featureEnabled: Bool = true,
                         reducedReloadEnabled: Bool = true,
                         fireTab: Bool = false,
                         hasCommittedMainFrame: Bool = true,
                         systemAuthorizationStatus: AVAuthorizationStatus = .authorized,
                         systemPermissionClient: SystemPermissionClient? = nil,
                         store: SitePermissionsStore? = nil,
                         committedURL: URL = URL(string: "https://top-level.example/path")!,
                         avAuthorizationStatus: ((AVMediaType) -> AVAuthorizationStatus)? = nil,
                         avRequestAccess: ((AVMediaType, @escaping @Sendable (Bool) -> Void) -> Void)? = nil,
                         eventHandler: @escaping (SitePermissionsEvent) -> Void = { _ in },
                         revokePermissionsInOtherTabs: @escaping (SitePermissionKey, Set<SitePermissionType>, String) -> Void = { _, _, _ in }
    ) -> TabViewController {
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: reducedReloadEnabled ? [.tabTerminationReducedReload] : [])
        let locationManager = MockLocationManager()
        locationManager.authorizationStatusValue = .denied
        let sut = TabViewController.fake(
            customWebView: { SitePermissionURLWebView(url: committedURL, configuration: $0) },
            featureFlagger: featureFlagger,
            sitePermissionsEnabled: featureEnabled,
            fireTab: fireTab
        )
        let dependencies = SitePermissionsDependencies(
            store: store ?? SitePermissionsStore(storage: InMemoryKeyValueStore().keyedStoring()),
            systemPermissionClient: systemPermissionClient ?? SystemPermissionClient(
                locationManager: locationManager,
                avAuthorizationStatus: avAuthorizationStatus ?? { _ in systemAuthorizationStatus },
                avRequestAccess: avRequestAccess ?? { _, completion in completion(true) },
                notificationCenter: NotificationCenter()
            ),
            eventHandler: eventHandler,
            revokePermissionsInOtherTabs: revokePermissionsInOtherTabs
        )
        sut.sitePermissionsDependenciesProvider = { dependencies }
        // The test tab has no window; treat its dialogs as visible unless a test says otherwise.
        sut.sitePermissionsDialogVisibilityOverride = { true }
        sut.setSitePermissionsGeolocationActive(true)
        if hasCommittedMainFrame {
            sut.webView(sut.webView, didCommit: nil)
        }
        return sut
    }

    private func requestPermissionThroughBridge(on sut: TabViewController,
                                                originHost: String,
                                                captureType: WKMediaCaptureType) async -> MediaCaptureBridgeDecision {
        await makeBridgeRequestTask(on: sut,
                                    originHost: originHost,
                                    captureType: captureType).value
    }

    private func requestPermissionThroughBridge(on sut: TabViewController,
                                                originURL: URL,
                                                topLevelURL: URL? = nil,
                                                captureType: WKMediaCaptureType,
                                                isMainFrame: Bool = false) async -> MediaCaptureBridgeDecision {
        await makeBridgeRequestTask(on: sut,
                                    originURL: originURL,
                                    topLevelURL: topLevelURL,
                                    captureType: captureType,
                                    isMainFrame: isMainFrame).value
    }

    private func makeBridgeRequestTask(on sut: TabViewController,
                                       webView: WKWebView? = nil,
                                       originHost: String,
                                       captureType: WKMediaCaptureType,
                                       requestID: String? = nil,
                                       isMainFrame: Bool = false) -> Task<MediaCaptureBridgeDecision, Never> {
        makeBridgeRequestTask(on: sut,
                              webView: webView,
                              originURL: URL(string: "https://\(originHost)/frame")!,
                              captureType: captureType,
                              requestID: requestID,
                              isMainFrame: isMainFrame)
    }

    private func makeBridgeRequestTask(on sut: TabViewController,
                                       webView: WKWebView? = nil,
                                       originURL: URL,
                                       topLevelURL: URL? = nil,
                                       captureType: WKMediaCaptureType,
                                       requestID: String? = nil,
                                       isMainFrame: Bool = false) -> Task<MediaCaptureBridgeDecision, Never> {
        let targetWebView = webView ?? sut.webView!
        // By default the frame belongs to the page committed in the web view.
        let topLevelOrigin = SitePermissionSecurityOrigin(topLevelURL ?? targetWebView.url ?? originURL)!
        let origin = MockWKSecurityOrigin.new(url: originURL)
        let frame = WKFrameInfo.mock(isMainFrame: isMainFrame,
                                     securityOrigin: origin,
                                     webView: targetWebView,
                                     request: URLRequest(url: originURL))
        let permissionTypes: Set<SitePermissionType>
        switch captureType {
        case .camera:
            permissionTypes = [.camera]
        case .microphone:
            permissionTypes = [.microphone]
        case .cameraAndMicrophone:
            permissionTypes = [.camera, .microphone]
        @unknown default:
            permissionTypes = []
        }
        let requestID = requestID ?? UUID().uuidString.replacingOccurrences(of: "-", with: "") + ":1"
        return Task { @MainActor in
            await sut.mediaCaptureUserScript(MediaCaptureUserScript(),
                                             requestPermissionFor: permissionTypes,
                                             requestID: requestID,
                                             topLevelOrigin: topLevelOrigin,
                                             in: frame,
                                             webView: targetWebView)
        }
    }

    private func geolocationFrame(on webView: WKWebView,
                                  originURL: URL,
                                  isMainFrame: Bool = false) -> GeolocationFrame {
        let origin = MockWKSecurityOrigin.new(url: originURL)
        let frame = WKFrameInfo.mock(isMainFrame: isMainFrame,
                                     securityOrigin: origin,
                                     webView: webView,
                                     request: URLRequest(url: originURL))
        return GeolocationFrame(frame)
    }

    private func requestPermission(on sut: TabViewController,
                                   webView: WKWebView? = nil,
                                   originHost: String,
                                   captureType: WKMediaCaptureType,
                                   isMainFrame: Bool = false,
                                   decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let targetWebView = webView ?? sut.webView!
        let origin = MockWKSecurityOrigin.new(host: originHost)
        let frame = WKFrameInfo.mock(isMainFrame: isMainFrame,
                                     securityOrigin: origin,
                                     webView: targetWebView,
                                     request: URLRequest(url: URL(string: "https://\(originHost)/frame")!))
        sut.webView(targetWebView,
                    requestMediaCapturePermissionFor: origin,
                    initiatedByFrame: frame,
                    type: captureType,
                    decisionHandler: decisionHandler)
    }
}

private enum Phase3AVCaptureAuthorizationStatusStub {
    nonisolated(unsafe) private static var audioStatus = AVAuthorizationStatus.notDetermined
    nonisolated(unsafe) private(set) static var requestedMediaTypes = [AVMediaType]()

    static func withAudioStatus(_ status: AVAuthorizationStatus, perform: () -> Void) throws {
        audioStatus = status
        requestedMediaTypes = []

        let originalMethod = try XCTUnwrap(class_getClassMethod(
            AVCaptureDevice.self,
            #selector(AVCaptureDevice.authorizationStatus(for:))
        ))
        let stubMethod = try XCTUnwrap(class_getClassMethod(
            AVCaptureDevice.self,
            #selector(AVCaptureDevice.osp_phase3AuthorizationStatus(for:))
        ))

        method_exchangeImplementations(originalMethod, stubMethod)
        defer {
            method_exchangeImplementations(stubMethod, originalMethod)
            audioStatus = .notDetermined
            requestedMediaTypes = []
        }

        perform()
    }

    static func status(for mediaType: AVMediaType) -> AVAuthorizationStatus {
        requestedMediaTypes.append(mediaType)
        return mediaType == .audio ? audioStatus : .denied
    }
}

private final class AVAuthorizationStateBox: @unchecked Sendable {
    var status: AVAuthorizationStatus

    init(status: AVAuthorizationStatus) {
        self.status = status
    }
}

private extension AVCaptureDevice {
    @objc class func osp_phase3AuthorizationStatus(for mediaType: AVMediaType) -> AVAuthorizationStatus {
        Phase3AVCaptureAuthorizationStatusStub.status(for: mediaType)
    }
}

private final class SitePermissionURLWebView: WKWebView {
    var fixedURL: URL
    private var cameraCaptureStateValue = WKMediaCaptureState.none
    private(set) var requestedCameraCaptureStates = [WKMediaCaptureState]()

    init(url: URL, configuration: WKWebViewConfiguration) {
        fixedURL = url
        super.init(frame: .zero, configuration: configuration)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var url: URL? {
        fixedURL
    }

    override var cameraCaptureState: WKMediaCaptureState {
        cameraCaptureStateValue
    }

    func setCameraCaptureStateForTesting(_ state: WKMediaCaptureState) {
        willChangeValue(for: \.cameraCaptureState)
        cameraCaptureStateValue = state
        didChangeValue(for: \.cameraCaptureState)
    }

    override func setCameraCaptureState(_ state: WKMediaCaptureState, completionHandler: (@MainActor @Sendable () -> Void)?) {
        requestedCameraCaptureStates.append(state)
        setCameraCaptureStateForTesting(state)
        completionHandler?()
    }
}

private final class MockLocationManager: CLLocationManager {

    var authorizationStatusValue = CLAuthorizationStatus.authorizedWhenInUse
    private(set) var startUpdatingCallCount = 0
    private(set) var stopUpdatingCallCount = 0

    override var authorizationStatus: CLAuthorizationStatus { authorizationStatusValue }

    // Core Location reports the current authorization once a delegate is set.
    override var delegate: (any CLLocationManagerDelegate)? {
        didSet { delegate?.locationManagerDidChangeAuthorization?(self) }
    }

    override func startUpdatingLocation() {
        startUpdatingCallCount += 1
    }

    override func stopUpdatingLocation() {
        stopUpdatingCallCount += 1
    }

    func send(_ location: CLLocation) {
        delegate?.locationManager?(self, didUpdateLocations: [location])
    }
}

//
//  NetworkProtectionStatusViewModelTests.swift
//  DuckDuckGo
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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
import Combine
import AppEnvironment
import VPN
import NetworkExtension
import VPNTestUtils
@_spi(Testing) import PixelKit
@_spi(Testing) import Subscription
@testable import DuckDuckGo

 final class NetworkProtectionStatusViewModelTests: XCTestCase {
    private var tunnelController: MockTunnelController!
    private var statusObserver: MockConnectionStatusObserver!
    private var serverInfoObserver: MockConnectionServerInfoObserver!
    private var viewModel: NetworkProtectionStatusViewModel!

    private var testError: Error {
        let nsError = NSError(domain: "", code: 0)
        return NEVPNError(_nsError: nsError)
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        tunnelController = MockTunnelController()
        statusObserver = MockConnectionStatusObserver()
        serverInfoObserver = MockConnectionServerInfoObserver()
        viewModel = NetworkProtectionStatusViewModel(tunnelController: tunnelController,
                                                     screenSource: .toolbar,
                                                     settings: VPNSettings(defaults: .networkProtectionGroupDefaults),
                                                     statusObserver: statusObserver,
                                                     serverInfoObserver: serverInfoObserver,
                                                     locationListRepository: MockNetworkProtectionLocationListRepository(),
                                                     enablesUnifiedFeedbackForm: false)
    }

    override func tearDown() {
        serverInfoObserver = nil
        statusObserver = nil
        tunnelController = nil
        viewModel = nil
        super.tearDown()
    }

    func testStatusUpdate_connected_setsIsNetPEnabledToTrue() async throws {
        await whenStatusUpdate_connected()
    }

    func testReconnectBlockedErrorMapsToConnectionFailure() {
        let error = PacketTunnelProvider.TunnelError.reconnectBlocked as NSError

        XCTAssertEqual(VPNConnectionError(nsError: error), .connectionFailed)
    }

    func testControllerBannerAppendsUnderlyingStartupErrorToConnectionFailureMessage() {
        let cause = NSError(domain: "com.duckduckgo.networking.OAuthClientError", code: 11003)
        let provider = PacketTunnelProvider.TunnelError.otherTunnelStartError(internalError: cause)
        let startupError = VPNStartupMonitor.StartupError.startTunnelDisconnectedSilently(underlyingError: provider)
        let failure = NetworkProtectionTunnelController.StartError.startVPNFailed(startupError)

        XCTAssertEqual(NetworkProtectionTunnelController.userFacingControllerErrorMessage(for: failure),
                       "\(UserText.vpnErrorConnectionFailed) (com.duckduckgo.networking.OAuthClientError: 11003)")
    }

    func testControllerBannerAppendsSystemDisconnectReasonToUnknownErrorMessage() {
        let cause = NSError(domain: "NEVPNConnectionErrorDomain", code: 14)
        let startupError = VPNStartupMonitor.StartupError.startTunnelDisconnectedSilently(underlyingError: cause)
        let failure = NetworkProtectionTunnelController.StartError.startVPNFailed(startupError)

        XCTAssertEqual(NetworkProtectionTunnelController.userFacingControllerErrorMessage(for: failure),
                       "\(UserText.vpnErrorUnknown) (NEVPNConnectionErrorDomain: 14)")
    }

    func testControllerDefersToSessionForSubscriptionExpiryCancellationAndMissingReason() {
        let causes: [Error?] = [PacketTunnelProvider.TunnelError.vpnAccessRevokedDetectedByMonitorCheck,
                                PacketTunnelProvider.TunnelError.appRequestedCancellation, nil]
        for cause in causes {
            let startupError = VPNStartupMonitor.StartupError.startTunnelDisconnectedSilently(underlyingError: cause)
            let failure = NetworkProtectionTunnelController.StartError.startVPNFailed(startupError)

            XCTAssertNil(NetworkProtectionTunnelController.userFacingControllerErrorMessage(for: failure))
        }
    }

    func testStatusUpdate_notConnected_setsIsNetPEnabledToFalse() async throws {
        await whenStatusUpdate_notConnected()
    }

    func testDidToggleNetPToTrue_setsTunnelControllerStateToTrue() async {
        await viewModel.didToggleNetP(to: true)
        XCTAssertEqual(self.tunnelController.didCallStart, true)
    }

    func testWhenNetPIsEnabledThenPassesScreenSourceToTunnelController() async {
        let viewModel = makeViewModel(screenSource: .addressBar)

        await viewModel.didToggleNetP(to: true)

        XCTAssertEqual(tunnelController.startSources, [.addressBar])
    }

    func testDidToggleNetPToFalse_setsTunnelControllerStateToFalse() async {
        await viewModel.didToggleNetP(to: false)
        XCTAssertEqual(self.tunnelController.didCallStart, false)
    }

    func testStatusUpdate_connected_setsHeaderTitleToOn() async {
        viewModel.headerTitle = ""
        await whenStatusUpdate_connected()
        XCTAssertEqual(self.viewModel.headerTitle, UserText.netPStatusHeaderTitleOn)
    }

    func testStatusUpdate_notconnected_setsHeaderTitleToOff() async {
        let offTitleStates: [ConnectionStatus] = [.disconnected, .disconnecting, .notConfigured, .connecting, .reasserting]
        for status in offTitleStates {
            viewModel.headerTitle = ""
            await waitFor(viewModel.$headerTitle, matching: { $0 == UserText.netPStatusHeaderTitleOff }) {
                statusObserver.subject.send(status)
            }
        }
    }

    func testStatusUpdate_connected_setsStatusImageIDToVPN() async {
        viewModel.statusImageID = ""
        await whenStatusUpdate_connected()
        XCTAssertEqual(self.viewModel.statusImageID, "VPN")
    }

    func testStatusUpdate_disconnected_setsStatusImageIDToVPNDisabled() async {
        viewModel.statusImageID = ""
        await whenStatusUpdate_notConnected()
        XCTAssertEqual(self.viewModel.statusImageID, "VPNDisabled")
    }

    func testStatusUpdate_connected_updatesStatusMessageEverySecond_withTimeLapsed() throws {
        statusObserver.subject.send(.connected(connectedDate: Date()))

        // This test looks at whether the publisher emits an updated "Connected" message over time.
        // In rare cases, CI can start emitting them at the 1s mark, which broke the previous test that was expecting
        // the first instance to read "0s". To make the test more resilient, it now gets the first two "Connected"
        // messages that are emitted and confirms that they're different.
        let messages = try waitForPublisher(
            viewModel.$statusMessage
                .removeDuplicates()
                .filter { $0.hasPrefix("Connected") }
                .prefix(2)
                .collect()
        )

        XCTAssertEqual(messages.count, 2)
        XCTAssertNotEqual(messages[0], messages[1], "Status message should update over time")
    }

    func testStatusUpdate_disconnecting_updateStatusToDisconnecting() throws {
        viewModel.isNetPEnabled = true
        statusObserver.subject.send(.disconnecting)
        try waitForPublisher(viewModel.$statusMessage, toEmit: UserText.netPStatusDisconnecting)
    }

    func testStatusUpdate_connectingOrReasserting_updateStatusToConnecting() throws {
        let connectingStates: [ConnectionStatus] = [.connecting, .reasserting]
        for current in connectingStates {
            statusObserver.subject.send(current)
            try waitForPublisher(viewModel.$statusMessage, toEmit: UserText.netPStatusConnecting)
        }
    }

    func testStatusUpdate_disconnectedOrNotConfigured_updateStatusToDisconnected() throws {
        let disconnectedStates: [ConnectionStatus] = [.disconnected, .notConfigured]
        // Wait for the initial value first
        try waitForPublisher(viewModel.$statusMessage, toEmit: UserText.netPStatusDisconnected)
        for current in disconnectedStates {
            viewModel.statusMessage = ""
            statusObserver.subject.send(current)
            try waitForPublisher(viewModel.$statusMessage, toEmit: UserText.netPStatusDisconnected)
        }
    }

    func testStatusUpdate_notLoadingStates_enablesToggle() throws {
        let notLoadingStates: [ConnectionStatus] = [.connected(connectedDate: Date()), .disconnected, .notConfigured]
        for current in notLoadingStates {
            viewModel.shouldDisableToggle = true
            statusObserver.subject.send(current)
            try waitForPublisher(viewModel.$shouldDisableToggle, toEmit: false)
        }
    }

    func testStatusUpdate_loadingStates_disablesToggle() throws {
        let toggleEnabledStates: [ConnectionStatus] = [.disconnecting, .connecting, .reasserting]
        for current in toggleEnabledStates {
            viewModel.shouldDisableToggle = false
            statusObserver.subject.send(current)
            try waitForPublisher(viewModel.$shouldDisableToggle, toEmit: true)
        }
    }

    func testStatusUpdate_publishesLocation() throws {
        let attributes = serverAttributes()
        let serverInfo = NetworkProtectionStatusServerInfo(serverLocation: attributes, serverAddress: nil)
        serverInfoObserver.subject.send(serverInfo)
        try waitForPublisher(viewModel.$location, toEmit: "🇺🇸 El Segundo, United States")
    }

    func testStatusUpdate_publishesIPAddress() throws {
        let ipAddress = "123.456.789.147"
        let serverInfo = NetworkProtectionStatusServerInfo(serverLocation: nil, serverAddress: ipAddress)
        serverInfoObserver.subject.send(serverInfo)
        try waitForPublisher(viewModel.$ipAddress, toEmit: ipAddress)
    }

    func testStatusUpdate_nilServerLocationAndServerAddress_hidesConnectionDetails() throws {
        let serverInfo = NetworkProtectionStatusServerInfo(serverLocation: nil, serverAddress: nil)
        // Wait for initial value first
        try waitForPublisher(viewModel.$hasServerInfo, toEmit: false)
        serverInfoObserver.subject.send(serverInfo)
        try waitForPublisher(viewModel.$hasServerInfo, toEmit: false)
    }

    func testStatusUpdate_anyServerInfoPropertiesNonNil_showsConnectionDetails() throws {
        for serverInfo in [
            NetworkProtectionStatusServerInfo(serverLocation: nil, serverAddress: "123.123.123.123"),
            NetworkProtectionStatusServerInfo(serverLocation: serverAttributes(), serverAddress: nil),
            NetworkProtectionStatusServerInfo(serverLocation: serverAttributes(), serverAddress: "111.222.333.444")
        ] {
            serverInfoObserver.subject.send(serverInfo)
            try waitForPublisher(viewModel.$hasServerInfo, toEmit: true)
        }
    }

    // MARK: - Controller (pre-session) errors

    func testControllerError_message_setsErrorBannerWithExistingCopy() async {
        let subject = CurrentValueSubject<String?, Never>(nil)
        let viewModel = makeViewModel(controllerErrorPublisher: subject.eraseToAnyPublisher())

        await waitFor(viewModel.$error, matching: { $0 != nil }) {
            subject.send(UserText.vpnErrorAuthenticationFailed)
        }
        XCTAssertEqual(viewModel.error?.title, UserText.netPStatusViewErrorConnectionFailedTitle)
        XCTAssertEqual(viewModel.error?.message, UserText.vpnErrorAuthenticationFailed)
    }

    func testControllerError_nil_clearsErrorBanner() async {
        let subject = CurrentValueSubject<String?, Never>(nil)
        let viewModel = makeViewModel(controllerErrorPublisher: subject.eraseToAnyPublisher())

        await waitFor(viewModel.$error, matching: { $0 != nil }) {
            subject.send(UserText.vpnErrorAuthenticationFailed)
        }

        await waitFor(viewModel.$error, matching: { $0 == nil }) {
            subject.send(nil)
        }
        XCTAssertNil(viewModel.error)
    }

    @MainActor
    func testControllerError_isNotClearedBySessionErrorObserverEmittingNil() async {
        let controllerErrorSubject = CurrentValueSubject<String?, Never>(nil)
        let errorObserver = MockConnectionErrorObserver()
        let viewModel = makeViewModel(controllerErrorPublisher: controllerErrorSubject.eraseToAnyPublisher(),
                                      errorObserver: errorObserver)

        await waitFor(viewModel.$error, matching: { $0 != nil }) {
            controllerErrorSubject.send(UserText.vpnErrorAuthenticationFailed)
        }

        errorObserver.subject.send(nil)

        // The observer receives on the main queue. Check the banner after it handles nil.
        let sessionUpdateProcessed = expectation(description: "Session error update processed")
        DispatchQueue.main.async {
            sessionUpdateProcessed.fulfill()
        }
        await fulfillment(of: [sessionUpdateProcessed], timeout: 20)

        XCTAssertEqual(viewModel.error?.title, UserText.netPStatusViewErrorConnectionFailedTitle)
        XCTAssertEqual(viewModel.error?.message, UserText.vpnErrorAuthenticationFailed)
    }

    func testControllerError_takesPrecedenceOverLiveSessionError() async {
        let controllerErrorSubject = CurrentValueSubject<String?, Never>(nil)
        let errorObserver = MockConnectionErrorObserver()
        let viewModel = makeViewModel(controllerErrorPublisher: controllerErrorSubject.eraseToAnyPublisher(),
                                      errorObserver: errorObserver)

        // A real (non-nil) session error is showing in the banner first.
        await waitFor(viewModel.$error, matching: { $0?.message == UserText.vpnErrorSubscriptionExpired }) {
            errorObserver.subject.send("VPN disconnected due to expired subscription")
        }

        // With a controller (pre-session) start failure also present, the controller message wins.
        await waitFor(viewModel.$error, matching: { $0?.message == UserText.vpnErrorAuthenticationFailed }) {
            controllerErrorSubject.send(UserText.vpnErrorAuthenticationFailed)
        }
        XCTAssertEqual(viewModel.error?.title, UserText.netPStatusViewErrorConnectionFailedTitle)
        XCTAssertEqual(viewModel.error?.message, UserText.vpnErrorAuthenticationFailed)
    }

    func testWhenCreatingVPNEntryPointsThenScreenAndSubscriptionSourcesArePaired() {
        let expectations: [(VPNEntryPoint, SubscriptionFunnelOrigin, VPNConnectionWideEventData.ScreenSource)] = [
            (.toolbar, .toolbarVPN, .toolbar),
            (.addressBar, .addressBarVPN, .addressBar),
            (.widget, .widgetVPN, .widget),
            (.shortcut, .shortcutVPN, .shortcut),
            (.notification, .notificationVPN, .notification),
        ]

        for (entryPoint, expectedSubscriptionOrigin, expectedScreenSource) in expectations {
            XCTAssertEqual(entryPoint.subscriptionFunnelOrigin, expectedSubscriptionOrigin)
            XCTAssertEqual(entryPoint.screenSource, expectedScreenSource)
        }
    }

    @MainActor
    func testVPNSubscriptionClicksIncludeSubscriptionStatusOnlyWhereRequired() async {
        let pixels = PixelKitMock()
        let manager = SubscriptionManagerMock()
        manager.resultSubscription = .success(SubscriptionMockFactory.expiredSubscription)
        await VPNEntryPoint.toolbar.fireSubscriptionFunnelClick(using: pixels, subscriptionManager: manager)
        manager.resultSubscription = .success(SubscriptionMockFactory.appleSubscription)
        await VPNEntryPoint.addressBar.fireSubscriptionFunnelClick(using: pixels, subscriptionManager: manager)
        manager.resultSubscription = nil
        await VPNEntryPoint.toolbar.fireSubscriptionFunnelClick(using: pixels, subscriptionManager: manager)
        await VPNEntryPoint.widget.fireSubscriptionFunnelClick(using: pixels, subscriptionManager: manager)
        await VPNEntryPoint.shortcut.fireSubscriptionFunnelClick(using: pixels, subscriptionManager: manager)
        await VPNEntryPoint.notification.fireSubscriptionFunnelClick(using: pixels, subscriptionManager: manager)
        await VPNEntryPoint.browsingMenu(origin: .newTabMenu).fireSubscriptionFunnelClick(using: pixels, subscriptionManager: manager)

        XCTAssertEqual(pixels.actualFireCalls, [
            ExpectedFireCall(pixel: SubscriptionPixel.subscriptionVPNToolbarClick(isSubscriptionActive: false), frequency: .dailyAndCount),
            ExpectedFireCall(pixel: SubscriptionPixel.subscriptionVPNAddressBarClick(isSubscriptionActive: true), frequency: .dailyAndCount),
            ExpectedFireCall(pixel: SubscriptionPixel.subscriptionVPNToolbarClick(isSubscriptionActive: nil), frequency: .dailyAndCount),
            ExpectedFireCall(pixel: SubscriptionPixel.subscriptionVPNWidgetClick, frequency: .dailyAndCount),
            ExpectedFireCall(pixel: SubscriptionPixel.subscriptionVPNShortcutClick, frequency: .dailyAndCount),
            ExpectedFireCall(pixel: SubscriptionPixel.subscriptionVPNNotificationClick, frequency: .dailyAndCount)
        ])
    }

    // MARK: - Helpers

    private func makeViewModel(controllerErrorPublisher: AnyPublisher<String?, Never> = Empty(completeImmediately: false).eraseToAnyPublisher(),
                               screenSource: VPNConnectionWideEventData.ScreenSource = .toolbar,
                               errorObserver: ConnectionErrorObserver = MockConnectionErrorObserver()) -> NetworkProtectionStatusViewModel {
        NetworkProtectionStatusViewModel(tunnelController: tunnelController,
                                         screenSource: screenSource,
                                         settings: VPNSettings(defaults: .networkProtectionGroupDefaults),
                                         statusObserver: statusObserver,
                                         serverInfoObserver: serverInfoObserver,
                                         errorObserver: errorObserver,
                                         controllerErrorPublisher: controllerErrorPublisher,
                                         locationListRepository: MockNetworkProtectionLocationListRepository(),
                                         enablesUnifiedFeedbackForm: false)
    }

    private func whenStatusUpdate_connected() async {
        await waitFor(viewModel.$isNetPEnabled, matching: { $0 }) {
            statusObserver.subject.send(.connected(connectedDate: Date()))
        }
    }

    private func whenStatusUpdate_notConnected() async {
        let nonConnectedCases: [ConnectionStatus] = [.disconnected, .disconnecting, .notConfigured, .reasserting]
        for current in nonConnectedCases {
            await waitFor(viewModel.$isNetPEnabled, matching: { !$0 }) {
                statusObserver.subject.send(current)
            }
        }
    }

    @MainActor
    private func waitFor<Value>(_ publisher: @autoclosure () -> Published<Value>.Publisher,
                                matching predicate: @escaping (Value) -> Bool,
                                after action: () -> Void) async {
        let expectation = expectation(description: "Published value matches the expected state")
        let cancellable = publisher()
            .dropFirst()
            .first(where: predicate)
            .sink { _ in
                // Keep subscription synchronous, then let the @Published setter finish before resuming.
                DispatchQueue.main.async {
                    expectation.fulfill()
                }
            }

        action()
        await fulfillment(of: [expectation], timeout: 20)
        cancellable.cancel()
    }

    // MARK: - Strict routing pill

    func testShowsStrictRoutingPillWhenEnabledAndAvailable() {
        let model = makeStrictRoutingViewModel(isStrictRoutingAvailable: true)
        model.isNetPEnabled = true
        XCTAssertTrue(model.showStrictRoutingPill)
    }

    func testHidesStrictRoutingPillWhenUnavailable() {
        let model = makeStrictRoutingViewModel(isStrictRoutingAvailable: false)
        model.isNetPEnabled = true
        XCTAssertFalse(model.showStrictRoutingPill)
    }

    func testHidesStrictRoutingPillWhenVPNOff() {
        let model = makeStrictRoutingViewModel(isStrictRoutingAvailable: true)
        model.isNetPEnabled = false
        XCTAssertFalse(model.showStrictRoutingPill)
    }

    func testHidesStrictRoutingPillWhileReasserting() async {
        let statusObserver = MockConnectionStatusObserver()
        let model = makeStrictRoutingViewModel(isStrictRoutingAvailable: true, statusObserver: statusObserver)

        await waitFor(model.$isNetPEnabled, matching: { $0 }) {
            statusObserver.subject.send(.connected(connectedDate: Date()))
        }
        XCTAssertTrue(model.showStrictRoutingPill)

        // Reasserting is presented as an off/connecting state, matching the rest of the status UI,
        // so the pill and its on-state message are hidden while the tunnel reasserts.
        await waitFor(model.$isNetPEnabled, matching: { !$0 }) {
            statusObserver.subject.send(.reasserting)
        }
        XCTAssertFalse(model.showStrictRoutingPill)
        XCTAssertEqual(model.headerMessage, UserText.netPStatusHeaderMessageOff)
    }

    func testHeaderMessageWarnsWhenStrictRoutingOff() {
        let model = makeStrictRoutingViewModel(isStrictRoutingAvailable: true)
        model.isNetPEnabled = true
        model.enforceRoutes = false
        XCTAssertEqual(model.headerMessage, UserText.netPStatusHeaderMessageStrictRoutingOff)
    }

    func testHeaderMessageReflectsOnStateWhenStrictRoutingOn() {
        let model = makeStrictRoutingViewModel(isStrictRoutingAvailable: true)
        model.isNetPEnabled = true
        model.enforceRoutes = true
        XCTAssertEqual(model.headerMessage, UserText.netPStatusHeaderMessageOn)
    }

    func testHeaderMessageReflectsOffStateWhenVPNOff() {
        let model = makeStrictRoutingViewModel(isStrictRoutingAvailable: true)
        model.isNetPEnabled = false
        model.enforceRoutes = true
        XCTAssertEqual(model.headerMessage, UserText.netPStatusHeaderMessageOff)
    }

    func testHeaderMessageReflectsOnStateWhenStrictRoutingUnavailable() {
        let model = makeStrictRoutingViewModel(isStrictRoutingAvailable: false)
        model.isNetPEnabled = true
        model.enforceRoutes = false
        XCTAssertEqual(model.headerMessage, UserText.netPStatusHeaderMessageOn)
    }

    func testStrictRoutingAvailabilityRefreshesWhenFeatureFlagChanges() throws {
        let featureFlagger = MockFeatureFlagger()
        let model = makeStrictRoutingViewModel(featureFlagger: featureFlagger)
        XCTAssertFalse(model.isStrictRoutingAvailable)

        featureFlagger.enabledFeatureFlags = [.vpnStrictRoutingToggle]
        featureFlagger.triggerUpdate()

        try waitForPublisher(model.$isStrictRoutingAvailable, toEmit: true)
    }

    private func makeStrictRoutingViewModel(isStrictRoutingAvailable: Bool,
                                            statusObserver: ConnectionStatusObserver = MockConnectionStatusObserver()) -> NetworkProtectionStatusViewModel {
        makeStrictRoutingViewModel(
            featureFlagger: MockFeatureFlagger(enabledFeatureFlags: isStrictRoutingAvailable ? [.vpnStrictRoutingToggle] : []),
            statusObserver: statusObserver
        )
    }

    private func makeStrictRoutingViewModel(featureFlagger: MockFeatureFlagger,
                                            statusObserver: ConnectionStatusObserver = MockConnectionStatusObserver()) -> NetworkProtectionStatusViewModel {
        // Use an isolated defaults suite so setting `enforceRoutes` doesn't leak into the shared
        // app-group defaults and pollute other tests.
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }

        return NetworkProtectionStatusViewModel(tunnelController: MockTunnelController(),
                                                screenSource: .toolbar,
                                                settings: VPNSettings(defaults: defaults),
                                                statusObserver: statusObserver,
                                                serverInfoObserver: MockConnectionServerInfoObserver(),
                                                locationListRepository: MockNetworkProtectionLocationListRepository(),
                                                enablesUnifiedFeedbackForm: false,
                                                featureFlagger: featureFlagger)
    }

    private func serverAttributes() -> NetworkProtectionServerInfo.ServerAttributes {
        let json = """
        {
            "city": "El Segundo",
            "country": "us",
            "latitude": 33.9192,
            "longitude": -118.4165,
            "region": "North America",
            "state": "ca",
            "tzOffset": -28800
        }
        """

        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(NetworkProtectionServerInfo.ServerAttributes.self, from: json.data(using: .utf8)!)
    }

 }

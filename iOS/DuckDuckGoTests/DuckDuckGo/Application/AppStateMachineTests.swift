//
//  AppStateMachineTests.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

import UIKit
import Testing
import BrowserServicesKit
import PrivacyConfig
@testable import DuckDuckGo
@_spi(Testing) import PixelKit

private final class TestStartupFailureInstrumentation: StartupFailureInstrumentation {
    var events = [String]()

    func configure(featureFlagger: any FeatureFlagger, feature: any FeatureFlagDescribing) {}
    func recordFailure() { events.append("failure") }
    func recordUserReturnedToApp() { events.append("returned") }
    func recordSuccessfulStartup() { events.append("recovered") }
}

@MainActor
final class MockInitializing: InitializingHandling {

    var shouldThrowOnLaunching = false
    var errorToThrow: Error?
    var receivedStartupFailureInstrumentation: (any StartupFailureInstrumentation)?

    init() {}

    func makeLaunchingState(startupFailureInstrumentation: any StartupFailureInstrumentation) throws -> any LaunchingHandling {
        receivedStartupFailureInstrumentation = startupFailureInstrumentation
        if let errorToThrow {
            throw errorToThrow
        }
        if shouldThrowOnLaunching {
            let underlying = NSError(domain: "com.example", code: 13, userInfo: nil)

            let diskFullError = NSError(
                domain: "com.example.wrapper",
                code: 1,
                userInfo: [NSUnderlyingErrorKey: underlying]
            )
            throw TerminationError.database(.other(diskFullError))
        } else {
            return MockLaunching()
        }
    }

}

@MainActor
final class MockLaunching: LaunchingHandling {

    init() { }

    func makeBackgroundState() -> any BackgroundHandling {
        MockBackground()
    }

    func makeForegroundState(actionToHandle: AppAction?) -> any ForegroundHandling {
        MockForeground(actionToHandle: actionToHandle)
    }

    func makeConnectedState(window: UIWindow, actionToHandle: AppAction?) -> any ConnectedHandling {
        MockConnected(actionToHandle: actionToHandle, window: window)
    }

}

struct TestDependencies { }

@MainActor
final class MockConnected: ConnectedHandling {
    typealias Dependencies = TestDependencies

    var actionToHandle: AppAction?
    var window: UIWindow
    /// The launch actions passed to each `loadInitialViewIfPending(actionToHandle:)` call.
    private(set) var foregroundLaunchActions: [AppAction?] = []
    /// Returned by `loadInitialViewIfPending(actionToHandle:)` in place of this instance when set.
    var stateAfterForeground: MockConnected?

    init(actionToHandle: AppAction?, window: UIWindow) {
        self.actionToHandle = actionToHandle
        self.window = window
    }

    func loadInitialViewIfPending(actionToHandle: AppAction?) -> any ConnectedHandling {
        foregroundLaunchActions.append(actionToHandle)
        return stateAfterForeground ?? self
    }

    func makeBackgroundState() -> any BackgroundHandling {
        MockBackground()
    }

    func makeForegroundState(actionToHandle: AppAction?) -> any ForegroundHandling {
        MockForeground(actionToHandle: actionToHandle)
    }

}

@MainActor
final class MockForeground: ForegroundHandling {

    private(set) var eventLog: [String] = []
    var actionToHandle: AppAction?

    var onTransitionCalled: Bool { eventLog.contains("onTransition") }
    var willLeaveCalled: Bool { eventLog.contains("willLeave") }
    var didReturnCalled: Bool { eventLog.contains("didReturn") }
    var handleActionCalled: Bool { eventLog.contains("handleAction") }

    func onTransition() { eventLog.append("onTransition") }
    func willLeave() { eventLog.append("willLeave") }
    func didReturn() { eventLog.append("didReturn") }
    func handle(_ action: AppAction) { eventLog.append("handleAction") }

    init(actionToHandle: AppAction?) {
        self.actionToHandle = actionToHandle
    }

    func makeBackgroundState() -> any BackgroundHandling {
        MockBackground()
    }

    func makeConnectedState(window: UIWindow, actionToHandle: AppAction?) -> any ConnectedHandling {
        MockConnected(actionToHandle: actionToHandle, window: window)
    }

}

@MainActor
final class MockBackground: BackgroundHandling {

    private(set) var eventLog: [String] = []

    var onTransitionCalled: Bool { eventLog.contains("onTransition") }
    var willLeaveCalled: Bool { eventLog.contains("willLeave") }
    var didReturnCalled: Bool { eventLog.contains("didReturn") }
    private(set) var willLeaveAction: AppAction?
    var stateAfterWillLeave: (any BackgroundHandling)?

    func onTransition() { eventLog.append("onTransition") }
    func willLeave(actionToHandle: AppAction?) -> any BackgroundHandling {
        eventLog.append("willLeave")
        willLeaveAction = actionToHandle
        return stateAfterWillLeave ?? self
    }
    func didReturn() { eventLog.append("didReturn") }

    func makeForegroundState(actionToHandle: AppAction?) -> any ForegroundHandling {
        MockForeground(actionToHandle: actionToHandle)
    }

    func makeConnectedState(window: UIWindow, actionToHandle: AppAction?) -> any ConnectedHandling {
        MockConnected(actionToHandle: actionToHandle, window: window)
    }

}

@MainActor
final class MockTerminating: TerminatingHandling {

    let error: Error
    var alertAndTerminateCalled: Bool = false

    init(error: Error) {
        self.error = error
    }
    
    func alertAndTerminate(window: UIWindow) {
        alertAndTerminateCalled = true
    }

}

@MainActor
final class MockTerminatingStateFactory: TerminatingStateFactory {

    var onMakeTerminatingState: (() -> Void)?

    func makeTerminatingState(error: Error, onFailure: (_ requiresAlert: Bool) -> Void) -> any TerminatingHandling {
        onFailure(false)
        onMakeTerminatingState?()
        return MockTerminating(error: error)
    }

}

@MainActor
@Suite("Startup failure instrumentation injection tests")
struct StartupFailureInstrumentationInjectionTests {

    @available(iOS 16, macOS 13, *)
    @Test("The state machine passes its tracker to startup", .timeLimit(.minutes(1)))
    func forwardsOwnedTracker() {
        let initializing = MockInitializing()
        let instrumentation = TestStartupFailureInstrumentation()
        let stateMachine = AppStateMachine(initialState: .initializing(initializing), launchBreadcrumb: .testing,
                                          startupFailureInstrumentation: instrumentation)

        stateMachine.handle(.didFinishLaunching(isTesting: false))

        #expect((initializing.receivedStartupFailureInstrumentation as? TestStartupFailureInstrumentation) === instrumentation)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A foreground startup error records return before failure and termination", .timeLimit(.minutes(1)),
          arguments: [UIApplication.State.active, .inactive])
    func recordsReturnBeforeForegroundStartupFailure(applicationState: UIApplication.State) {
        let initializing = MockInitializing()
        initializing.shouldThrowOnLaunching = true
        let instrumentation = TestStartupFailureInstrumentation()
        let terminatingStateFactory = MockTerminatingStateFactory()
        terminatingStateFactory.onMakeTerminatingState = {
            #expect(instrumentation.events == ["returned", "failure"])
        }
        let stateMachine = AppStateMachine(initialState: .initializing(initializing),
                                          terminatingStateFactory: terminatingStateFactory, launchBreadcrumb: .testing,
                                          startupFailureInstrumentation: instrumentation,
                                          applicationStateProvider: { applicationState })

        stateMachine.handle(.didFinishLaunching(isTesting: false))

        #expect(instrumentation.events == ["returned", "failure"])
        #expect(stateMachine.currentState.name == "terminating")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A background startup error without an alert records neither return nor failure", .timeLimit(.minutes(1)))
    func skipsBackgroundStartupFailure() {
        let initializing = MockInitializing()
        initializing.shouldThrowOnLaunching = true
        let instrumentation = TestStartupFailureInstrumentation()
        let terminatingStateFactory = MockTerminatingStateFactory()
        terminatingStateFactory.onMakeTerminatingState = {
            #expect(instrumentation.events.isEmpty)
        }
        let stateMachine = AppStateMachine(initialState: .initializing(initializing),
                                          terminatingStateFactory: terminatingStateFactory, launchBreadcrumb: .testing,
                                          startupFailureInstrumentation: instrumentation,
                                          applicationStateProvider: { .background })

        stateMachine.handle(.didFinishLaunching(isTesting: false))

        #expect(instrumentation.events.isEmpty)
        #expect(stateMachine.currentState.name == "terminating")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A startup failure requiring an alert is measured before window connection", .timeLimit(.minutes(1)),
          arguments: [UIApplication.State.active, .inactive, .background])
    func recordsStartupFailureThatRequiresAnAlert(applicationState: UIApplication.State) {
        let initializing = MockInitializing()
        initializing.errorToThrow = TerminationError.historyDatabase(NSError(domain: "StartupFailureTest", code: 1))
        let instrumentation = TestStartupFailureInstrumentation()
        let stateMachine = AppStateMachine(initialState: .initializing(initializing), launchBreadcrumb: .testing,
                                          startupFailureInstrumentation: instrumentation,
                                          applicationStateProvider: { applicationState })

        stateMachine.handle(.didFinishLaunching(isTesting: false))

        #expect(instrumentation.events == ["returned", "failure"])
        #expect(stateMachine.currentState.name == "terminating")
    }
}

extension LaunchBreadcrumb {

    /// Keeps state machine tests out of the test host's `UserDefaults.standard` and away from real pixels.
    static var testing: LaunchBreadcrumb {
        LaunchBreadcrumb(store: UserDefaults(suiteName: "AppStateMachineTests")!, pixelFiring: { nil })
    }

}

@MainActor
@Suite("AppStateMachine launching origin transition tests", .serialized)
final class LaunchingTests {

    let stateMachine = AppStateMachine(initialState: .initializing(MockInitializing()),
                                       terminatingStateFactory: MockTerminatingStateFactory(),
                                       launchBreadcrumb: .testing, startupFailureInstrumentation: TestStartupFailureInstrumentation())

    @Test("didFinishLaunching should transition from Initializing to Launching")
    func transitionFromInitializingToLaunching() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        #expect(stateMachine.currentState.name == "launching")
    }

    @Test("willConnectTo should transition from Launching to Connected")
    func transitionFromLaunchingToConnected() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        stateMachine.handle(.willConnectToWindow(window: UIWindow()))
        #expect(stateMachine.currentState.name == "connected")
    }

    @Test("handle(_:) if current state is Launching should pass that action to Foreground and actionToHandle should be consumed afterwards")
    func handleAppAction() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        stateMachine.handle(.openURL(URL("www.duckduckgo.com")!))
        #expect(stateMachine.actionToHandle != nil)
        stateMachine.handle(.willConnectToWindow(window: UIWindow()))
        stateMachine.handle(.didBecomeActive)
        #expect(stateMachine.actionToHandle == nil)

        #expect(stateMachine.currentState.name == "foreground")
        if case .foreground(let foreground) = stateMachine.currentState,
           let mockForeground = foreground as? MockForeground {
            #expect(mockForeground.actionToHandle != nil)
        } else {
            Issue.record("Incorrect state")
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("An action handled before willConnectTo should be passed to Connected", .timeLimit(.minutes(1)))
    func actionBeforeConnectReachesConnected() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        stateMachine.handle(.openURL(URL("www.duckduckgo.com")!))
        stateMachine.handle(.willConnectToWindow(window: UIWindow()))

        if case .connected(let connected) = stateMachine.currentState,
           let mockConnected = connected as? MockConnected {
            #expect(mockConnected.actionToHandle != nil)
        } else {
            Issue.record("Incorrect state")
        }
    }

    @Test("willTerminate(with:) should transition from Launching to Terminating")
    func transitionFromLaunchingToTerminating() {
        if case .initializing(let initializing) = stateMachine.currentState,
           let mockInitializing = initializing as? MockInitializing {
            mockInitializing.shouldThrowOnLaunching = true
        }
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        #expect(stateMachine.currentState.name == "terminating")

        if case .terminating(let terminating) = stateMachine.currentState,
           let mockTerminating = terminating as? MockTerminating {
            #expect(mockTerminating.error is TerminationError)
            #expect(mockTerminating.alertAndTerminateCalled == false)
            stateMachine.handle(.willConnectToWindow(window: UIWindow()))
            #expect(mockTerminating.alertAndTerminateCalled == true)
        } else {
            Issue.record("Expected to transition to .terminating state")
        }
    }

    @Test("Incorrect transitions from Launching should not trigger state change")
    func incorrectTransitionsFromLaunching() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        #expect(stateMachine.currentState.name == "launching")

        stateMachine.handle(.willEnterForeground)
        #expect(stateMachine.currentState.name == "launching")

        stateMachine.handle(.willResignActive)
        #expect(stateMachine.currentState.name == "launching")

        stateMachine.handle(.didBecomeActive)
        #expect(stateMachine.currentState.name == "launching")

        stateMachine.handle(.didEnterBackground)
        #expect(stateMachine.currentState.name == "launching")
    }

}

@MainActor
@Suite("AppStateMachine connected origin transition tests", .serialized)
final class ConnectedTests {

    let stateMachine = AppStateMachine(initialState: .connected(MockConnected(actionToHandle: nil, window: UIWindow())), launchBreadcrumb: .testing, startupFailureInstrumentation: TestStartupFailureInstrumentation())

    @available(iOS 16, macOS 13, *)
    @Test("willEnterForeground passes the buffered launch action to Connected and keeps the state it returns", .timeLimit(.minutes(1)))
    func willEnterForegroundKeepsReturnedConnectedState() throws {
        let connected = MockConnected(actionToHandle: nil, window: UIWindow())
        let connectedAfterForeground = MockConnected(actionToHandle: nil, window: UIWindow())
        connected.stateAfterForeground = connectedAfterForeground
        let machine = AppStateMachine(initialState: .connected(connected), launchBreadcrumb: .testing)
        let url = try #require(URL(string: "https://duckduckgo.com"))
        machine.handle(.openURL(url))

        machine.handle(.willEnterForeground)

        #expect(machine.currentState.name == "connected")
        let launchAction = try #require(connected.foregroundLaunchActions.first.flatMap { $0 })
        guard case .openURL(let foregroundURL) = launchAction else {
            Issue.record("Expected the buffered URL")
            return
        }
        #expect(foregroundURL == url)

        machine.handle(.didBecomeActive)

        #expect(connected.foregroundLaunchActions.count == 1)
        #expect(connectedAfterForeground.foregroundLaunchActions.count == 1)
        guard case .foreground(let state) = machine.currentState else {
            Issue.record("Missing foreground state")
            return
        }
        let foreground = try #require(state as? MockForeground)
        guard case .openURL(let handledURL) = foreground.actionToHandle else {
            Issue.record("Missing launch URL")
            return
        }
        #expect(handledURL == url)
    }

    @available(iOS 16, macOS 13, *)
    @Test("didBecomeActive without willEnterForeground still gives Connected the chance to draw the first screen", .timeLimit(.minutes(1)))
    func didBecomeActiveAloneCallsWillEnterForeground() {
        let connected = MockConnected(actionToHandle: nil, window: UIWindow())
        let machine = AppStateMachine(initialState: .connected(connected), launchBreadcrumb: .testing)

        machine.handle(.didBecomeActive)

        #expect(connected.foregroundLaunchActions.count == 1)
        #expect(machine.currentState.name == "foreground")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A scene that goes to the background from Connected doesn't draw the first screen", .timeLimit(.minutes(1)))
    func backgroundFromConnectedDoesNotDrawFirstScreen() {
        let connected = MockConnected(actionToHandle: nil, window: UIWindow())
        let machine = AppStateMachine(initialState: .connected(connected), launchBreadcrumb: .testing)

        machine.handle(.didEnterBackground)

        #expect(connected.foregroundLaunchActions.isEmpty)
        #expect(machine.currentState.name == "background")
    }

    @Test("didBecomeActive should transition from Connected to Foreground and call onTransition and didReturn")
    func transitionFromConnectedToForeground() {
        stateMachine.handle(.didBecomeActive)
        #expect(stateMachine.currentState.name == "foreground")

        if case .foreground(let foreground) = stateMachine.currentState,
           let mockForeground = foreground as? MockForeground {
            #expect(mockForeground.eventLog == ["onTransition", "didReturn"])
            #expect(mockForeground.actionToHandle == nil)
        } else {
            Issue.record("Incorrect state")
        }
    }

    @Test("didEnterBackground should transition from Launching to Background and call onTransition and didReturn")
    func transitionFromLaunchingToBackground() {
        stateMachine.handle(.didEnterBackground)
        #expect(stateMachine.currentState.name == "background")

        if case .background(let background) = stateMachine.currentState,
           let mockBackground = background as? MockBackground {
            #expect(mockBackground.eventLog == ["onTransition", "didReturn"])
        } else {
            Issue.record("Incorrect state")
        }
    }

    @Test("handle(_:) if we transition to Background then actionToHandle should be consumed afterwards")
    func handleAppActionWhenTransitionsFromLaunchingToBackground() {
        stateMachine.handle(.openURL(URL("www.duckduckgo.com")!))
        #expect(stateMachine.actionToHandle != nil)
        stateMachine.handle(.didEnterBackground)
        #expect(stateMachine.actionToHandle == nil)
    }

    @Test("Incorrect transitions from Connected should not trigger state change")
    func incorrectTransitionsFromConnected() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        #expect(stateMachine.currentState.name == "connected")

        stateMachine.handle(.willEnterForeground)
        #expect(stateMachine.currentState.name == "connected")

        stateMachine.handle(.willConnectToWindow(window: UIWindow()))
        #expect(stateMachine.currentState.name == "connected")

        stateMachine.handle(.willResignActive)
        #expect(stateMachine.currentState.name == "connected")
    }

}

@MainActor
@Suite("AppStateMachine foreground origin transition tests", .serialized)
final class ForegroundTests {

    let stateMachine = AppStateMachine(initialState: .foreground(MockForeground(actionToHandle: nil)), launchBreadcrumb: .testing, startupFailureInstrumentation: TestStartupFailureInstrumentation())

    @Test("didEnterBackground should transition from Foreground to Background and call onTransition and didReturn")
    func transitionFromForegroundToBackground() {
        stateMachine.handle(.willResignActive)
        #expect(stateMachine.currentState.name == "foreground")

        if case .foreground(let foreground) = stateMachine.currentState,
           let mockForeground = foreground as? MockForeground {
            #expect(mockForeground.eventLog == ["willLeave"])
        } else {
            Issue.record("Incorrect state")
        }

        stateMachine.handle(.didEnterBackground)
        #expect(stateMachine.currentState.name == "background")

        if case .background(let background) = stateMachine.currentState,
           let mockBackground = background as? MockBackground {
            #expect(mockBackground.eventLog == ["onTransition", "didReturn"])
        } else {
            Issue.record("Incorrect state")
        }
    }

    @Test("willResignActive and didBecomeActive should call willLeave and didReturn on Foreground")
    func transitionFromForegroundToForeground() {
        stateMachine.handle(.willResignActive)
        #expect(stateMachine.currentState.name == "foreground")
        stateMachine.handle(.didBecomeActive)
        #expect(stateMachine.currentState.name == "foreground")

        if case .foreground(let foreground) = stateMachine.currentState,
           let mockForeground = foreground as? MockForeground {
            #expect(mockForeground.eventLog == ["willLeave", "didReturn"])
        } else {
            Issue.record("Incorrect state")
        }
    }

    @Test("handle(_:) if current state is Foreground should call handle(_:) on that state")
    func handleAppAction() {
        stateMachine.handle(.openURL(URL("www.duckduckgo.com")!))
        if case .foreground(let foreground) = stateMachine.currentState,
           let mockForeground = foreground as? MockForeground {
            #expect(mockForeground.handleActionCalled)
        } else {
            Issue.record("Incorrect state")
        }
    }

    @Test("Incorrect transitions from Foreground should not trigger state change")
    func incorrectTransitionsFromForeground() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        #expect(stateMachine.currentState.name == "foreground")

        stateMachine.handle(.willEnterForeground)
        #expect(stateMachine.currentState.name == "foreground")
    }

}

@MainActor
@Suite("AppStateMachine background origin transition tests", .serialized)
final class BackgroundTests {

    let stateMachine = AppStateMachine(initialState: .background(MockBackground()), launchBreadcrumb: .testing, startupFailureInstrumentation: TestStartupFailureInstrumentation())

    @Test("didBecomeActive should transition from Background to Foreground and call onTransition and didReturn")
    func transitionFromBackgroundToForeground() {
        stateMachine.handle(.willEnterForeground)
        #expect(stateMachine.currentState.name == "background")

        if case .background(let background) = stateMachine.currentState,
           let mockBackground = background as? MockBackground {
            #expect(mockBackground.eventLog == ["willLeave"])
        } else {
            Issue.record("Incorrect state")
        }

        stateMachine.handle(.didBecomeActive)
        #expect(stateMachine.currentState.name == "foreground")

        if case .foreground(let foreground) = stateMachine.currentState,
           let mockForeground = foreground as? MockForeground {
            #expect(mockForeground.eventLog == ["onTransition", "didReturn"])
        } else {
            Issue.record("Incorrect state")
        }
    }

    @Test("willEnterForeground and didEnterBackground should call willLeave and didReturn on Foreground")
    func transitionFromBackgroundToBackground() {
        stateMachine.handle(.willEnterForeground)
        #expect(stateMachine.currentState.name == "background")
        stateMachine.handle(.didEnterBackground)
        #expect(stateMachine.currentState.name == "background")

        if case .background(let background) = stateMachine.currentState,
           let mockBackground = background as? MockBackground {
            #expect(mockBackground.eventLog == ["willLeave", "didReturn"])
        } else {
            Issue.record("Incorrect state")
        }
    }

    @Test("handle(_:) if current state is Background should pass that action to Foreground and be consumed afterwards")
    func handleAppAction() {
        stateMachine.handle(.openURL(URL("www.duckduckgo.com")!))
        #expect(stateMachine.actionToHandle != nil)
        stateMachine.handle(.didBecomeActive)
        #expect(stateMachine.actionToHandle == nil)

        #expect(stateMachine.currentState.name == "foreground")
        if case .foreground(let foreground) = stateMachine.currentState,
           let mockForeground = foreground as? MockForeground {
            #expect(mockForeground.actionToHandle != nil)
        } else {
            Issue.record("Incorrect state")
        }
    }

    @Test("Incorrect transitions from Background should not trigger state change")
    func incorrectTransitionsFromBackground() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        #expect(stateMachine.currentState.name == "background")

        stateMachine.handle(.willResignActive)
        #expect(stateMachine.currentState.name == "background")
    }

    @available(iOS 16, macOS 13, *)
    @Test("willEnterForeground keeps the Background that willLeave returns", .timeLimit(.minutes(1)))
    func willLeaveReturnedStateIsKept() {
        let returned = MockBackground()
        let background = MockBackground()
        background.stateAfterWillLeave = returned
        let stateMachine = AppStateMachine(initialState: .background(background), launchBreadcrumb: .testing)

        stateMachine.handle(.willEnterForeground)

        guard case .background(let stored) = stateMachine.currentState else {
            Issue.record("Incorrect state")
            return
        }
        #expect(stored as? MockBackground === returned)
    }

    @available(iOS 16, macOS 13, *)
    @Test("willLeave receives an action buffered while in Background", .timeLimit(.minutes(1)))
    func willLeaveReceivesBufferedAction() {
        stateMachine.handle(.openURL(URL(string: "https://duckduckgo.com")!))
        stateMachine.handle(.willEnterForeground)

        guard case .background(let background) = stateMachine.currentState,
              let mockBackground = background as? MockBackground else {
            Issue.record("Incorrect state")
            return
        }
        #expect(mockBackground.willLeaveAction != nil)
    }

}

@MainActor
@Suite("Scene lifecycle pixels")
final class SceneLifecycleInstrumentationTests {

    private final class StubAppUIViewController: UIViewController {}

    let pixelKit = PixelKitMock()
    lazy var instrumentation = SceneLifecycleInstrumentation(pixelFiring: pixelKit, isAppUI: { $0 is StubAppUIViewController })
    let foregroundState = AppState.foreground(MockForeground(actionToHandle: nil))

    @available(iOS 16, macOS 13, *)
    @Test("Becoming active with no app UI in any window fires the pixel", .timeLimit(.minutes(1)))
    func activeWithoutAppUIFires() {
        // A reconnected scene only has the new window that nothing has attached the UI to.
        instrumentation.sceneDidBecomeActive(windows: [UIWindow()], in: foregroundState)

        #expect(pixelKit.actualFireCalls == [ExpectedFireCall(pixel: SceneLifecyclePixel.activeWithoutMainUI, frequency: .daily)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Becoming active with app UI only in a hidden window fires the pixel", .timeLimit(.minutes(1)))
    func activeWithAppUIOnlyInHiddenWindowFires() {
        let hiddenWindow = UIWindow()
        hiddenWindow.rootViewController = StubAppUIViewController()
        hiddenWindow.isHidden = true

        instrumentation.sceneDidBecomeActive(windows: [hiddenWindow, UIWindow()], in: foregroundState)

        #expect(pixelKit.actualFireCalls.count == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Becoming active with app UI in a visible window does not fire the pixel", .timeLimit(.minutes(1)))
    func activeWithAppUIDoesNotFire() {
        // e.g. the authentication overlay is visible while it hides the main window.
        let hiddenMainWindow = UIWindow()
        hiddenMainWindow.rootViewController = UIViewController()
        hiddenMainWindow.isHidden = true
        let overlayWindow = UIWindow()
        overlayWindow.rootViewController = StubAppUIViewController()
        overlayWindow.isHidden = false

        instrumentation.sceneDidBecomeActive(windows: [hiddenMainWindow, overlayWindow, UIWindow()], in: foregroundState)

        #expect(pixelKit.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Main UI and its overlays count as app UI by default", .timeLimit(.minutes(1)))
    func defaultAppUIIncludesOverlays() {
        let pixelKit = PixelKitMock()
        let instrumentation = SceneLifecycleInstrumentation(pixelFiring: pixelKit)
        let window = UIWindow()
        window.rootViewController = AuthenticationViewController()
        window.isHidden = false

        instrumentation.sceneDidBecomeActive(windows: [window], in: foregroundState)

        #expect(pixelKit.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Becoming active while showing the critical alert does not fire the pixel", .timeLimit(.minutes(1)))
    func activeWhileTerminatingDoesNotFire() {
        let window = UIWindow()
        window.rootViewController = UIViewController()
        window.isHidden = false

        instrumentation.sceneDidBecomeActive(windows: [window], in: .terminating(MockTerminating(error: TerminationError.historyDatabase(NSError(domain: "test", code: 1)))))

        #expect(pixelKit.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Becoming active before launch attached the UI fires the pixel", .timeLimit(.minutes(1)))
    func activeWhileLaunchingFires() {
        instrumentation.sceneDidBecomeActive(windows: [UIWindow()], in: .launching(MockLaunching()))

        #expect(pixelKit.actualFireCalls.count == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Scene disconnect fires with the current app state", .timeLimit(.minutes(1)))
    func sceneDidDisconnectFiresWithState() {
        let stateMachine = AppStateMachine(initialState: .connected(MockConnected(actionToHandle: nil, window: UIWindow())), launchBreadcrumb: .testing, startupFailureInstrumentation: TestStartupFailureInstrumentation())
        instrumentation.sceneDidDisconnect(in: stateMachine.currentState)
        stateMachine.handle(.didBecomeActive)
        instrumentation.sceneDidDisconnect(in: stateMachine.currentState)
        stateMachine.handle(.didEnterBackground)
        instrumentation.sceneDidDisconnect(in: stateMachine.currentState)

        #expect(pixelKit.actualFireCalls == ["connected", "foreground", "background"].map {
            ExpectedFireCall(pixel: SceneLifecyclePixel.sceneDidDisconnect(appState: $0), frequency: .dailyAndCount)
        })
    }

}

@MainActor
@Suite("Launch breadcrumb", .serialized)
final class LaunchBreadcrumbTests {

    let suiteName = "LaunchBreadcrumbTests-\(UUID().uuidString)"
    let pixelKit = PixelKitMock()
    let initializing = MockInitializing()
    lazy var store = UserDefaults(suiteName: suiteName)!
    lazy var launchBreadcrumb = LaunchBreadcrumb(store: store, pixelFiring: { [pixelKit] in pixelKit })
    lazy var stateMachine = AppStateMachine(initialState: .initializing(initializing),
                                            terminatingStateFactory: MockTerminatingStateFactory(),
                                            launchBreadcrumb: launchBreadcrumb)

    deinit {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A launch that reaches Foreground leaves no breadcrumb and fires nothing", .timeLimit(.minutes(1)))
    func completedLaunchClearsBreadcrumb() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        #expect(launchBreadcrumb.current == ["step": "launched"])
        stateMachine.handle(.willConnectToWindow(window: UIWindow()))
        #expect(launchBreadcrumb.current == ["step": "ui-attached"])
        stateMachine.handle(.didBecomeActive)

        #expect(launchBreadcrumb.current == nil)
        #expect(pixelKit.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Entering the foreground is recorded until the app becomes active", .timeLimit(.minutes(1)))
    func enteringForegroundIsRecorded() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        stateMachine.handle(.willConnectToWindow(window: UIWindow()))
        stateMachine.handle(.willEnterForeground)

        #expect(launchBreadcrumb.current == ["step": "entering-foreground"])
        #expect(stateMachine.currentState.name == "connected")

        stateMachine.handle(.didBecomeActive)

        #expect(launchBreadcrumb.current == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A launch that reaches Background leaves no breadcrumb", .timeLimit(.minutes(1)))
    func backgroundLaunchClearsBreadcrumb() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        stateMachine.handle(.willConnectToWindow(window: UIWindow()))
        stateMachine.handle(.didEnterBackground)

        #expect(launchBreadcrumb.current == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Starting a launch keeps the previous launch's breadcrumb for reporting", .timeLimit(.minutes(1)))
    func startingLaunchKeepsPreviousBreadcrumb() {
        let previous = ["step": "persistent-stores"]
        store.set(previous, forKey: LaunchBreadcrumb.key)

        stateMachine.handle(.didFinishLaunching(isTesting: false))

        #expect(launchBreadcrumb.pendingReport == previous)
        #expect(launchBreadcrumb.current?["step"] == "launched")
    }

    @available(iOS 16, macOS 13, *)
    @Test("A launch that terminates is marked as terminating and keeps the previous breadcrumb", .timeLimit(.minutes(1)))
    func terminatingLaunch() {
        let previous = ["step": "main-coordinator"]
        store.set(previous, forKey: LaunchBreadcrumb.key)
        initializing.shouldThrowOnLaunching = true

        stateMachine.handle(.didFinishLaunching(isTesting: false))

        #expect(launchBreadcrumb.pendingReport == previous)
        #expect(launchBreadcrumb.current?["step"] == "terminating")
    }

    @available(iOS 16, macOS 13, *)
    @Test("Every launch in a crash loop reports the launch before it", .timeLimit(.minutes(1)))
    func crashLoopReportsEachLaunch() {
        // Each iteration is a launch that reports, then crashes while loading the persistent stores.
        for _ in 0..<3 {
            launchBreadcrumb.startLaunch()
            launchBreadcrumb.reportIncompleteLaunch()
            launchBreadcrumb.mark(.persistentStores)
        }

        let crashed = ["step": "persistent-stores"]
        #expect(pixelKit.actualFireCalls.map(\.pixel.parameters) == [crashed, crashed])
        #expect(pixelKit.actualFireCalls.allSatisfy { $0.frequency == .dailyAndCount })
        #expect(launchBreadcrumb.pendingReport == nil)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A background launch that never connects a scene is not reported", .timeLimit(.minutes(1)))
    func backgroundLaunchWithoutSceneIsNotReported() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        #expect(launchBreadcrumb.current?["step"] == "launched")

        // iOS kills the suspended app; the next launch starts.
        launchBreadcrumb.startLaunch()
        launchBreadcrumb.reportIncompleteLaunch()

        #expect(launchBreadcrumb.pendingReport == nil)
        #expect(pixelKit.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A launch whose window was never attached is reported", .timeLimit(.minutes(1)))
    func launchWithSceneButNoUIIsReported() {
        // The window arrives while Launching is still being made, is dropped, and launch ends at `launched`.
        launchBreadcrumb.startLaunch()
        launchBreadcrumb.markSceneConnected()
        launchBreadcrumb.mark(.launched)

        launchBreadcrumb.startLaunch()
        launchBreadcrumb.reportIncompleteLaunch()

        #expect(pixelKit.actualFireCalls.map(\.pixel.parameters) == [["step": "launched"]])
        #expect(launchBreadcrumb.sceneConnected == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A window dropped before launch finishes still counts as a connected scene", .timeLimit(.minutes(1)))
    func droppedWindowMarksSceneConnected() {
        stateMachine.handle(.willConnectToWindow(window: UIWindow()))

        #expect(stateMachine.currentState.name == "initializing")
        #expect(launchBreadcrumb.sceneConnected)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A window dropped while initializing is reported with the launch step reached", .timeLimit(.minutes(1)))
    func windowDroppedWhileInitializingIsReported() {
        // As if Launching.init spun the run loop after marking content-blocking.
        store.set(["step": "content-blocking"], forKey: LaunchBreadcrumb.key)

        stateMachine.handle(.willConnectToWindow(window: UIWindow()))

        #expect(pixelKit.actualFireCalls == [ExpectedFireCall(
            pixel: LaunchBreadcrumbPixel.eventDroppedDuringLaunch(event: "willConnectToWindow", state: "initializing", step: "content-blocking"),
            frequency: .dailyAndCount)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("An event dropped while launching is reported", .timeLimit(.minutes(1)))
    func eventDroppedWhileLaunchingIsReported() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        stateMachine.handle(.didBecomeActive)

        #expect(pixelKit.actualFireCalls.map(\.pixel.parameters) == [["event": "didBecomeActive", "state": "launching", "step": "launched"]])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Only the first event dropped during launch is reported", .timeLimit(.minutes(1)))
    func onlyFirstDroppedEventIsReported() {
        stateMachine.handle(.willConnectToWindow(window: UIWindow()))
        stateMachine.handle(.didBecomeActive)
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        stateMachine.handle(.willResignActive)

        #expect(pixelKit.actualFireCalls.map(\.pixel.parameters) == [["event": "willConnectToWindow", "state": "initializing", "step": "none"]])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Events dropped after launch are not reported as dropped during launch", .timeLimit(.minutes(1)))
    func eventDroppedAfterLaunchIsNotReported() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        stateMachine.handle(.willConnectToWindow(window: UIWindow()))
        stateMachine.handle(.willResignActive)

        #expect(stateMachine.currentState.name == "connected")
        #expect(pixelKit.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Nothing is reported after a launch that finished", .timeLimit(.minutes(1)))
    func nothingReportedAfterCompletedLaunch() {
        stateMachine.handle(.didFinishLaunching(isTesting: false))
        stateMachine.handle(.willConnectToWindow(window: UIWindow()))
        stateMachine.handle(.didBecomeActive)

        launchBreadcrumb.startLaunch()
        launchBreadcrumb.reportIncompleteLaunch()

        #expect(pixelKit.actualFireCalls.isEmpty)
    }

}

@MainActor
@Suite("App event names")
final class AppEventNameTests {

    @available(iOS 16, macOS 13, *)
    @Test("Event names leave out associated values", .timeLimit(.minutes(1)))
    func namesLeaveOutAssociatedValues() {
        #expect(AppEvent.willConnectToWindow(window: UIWindow()).name == "willConnectToWindow")
        #expect(AppEvent.didFinishLaunching(isTesting: false).name == "didFinishLaunching")
        #expect(AppEvent.didBecomeActive.name == "didBecomeActive")
        #expect(AppEvent.didEnterBackground.name == "didEnterBackground")
        #expect(AppEvent.willResignActive.name == "willResignActive")
        #expect(AppEvent.willEnterForeground.name == "willEnterForeground")
    }

}

@MainActor
@Suite("Critical alert pixel")
final class CriticalAlertPixelTests {

    let pixelKit = PixelKitMock()

    @available(iOS 16, macOS 13, *)
    @Test("Showing the alert for a full disk fires the pixel with the disk space reason", .timeLimit(.minutes(1)))
    func diskFullAlertFiresPixel() {
        let diskFull = NSError(domain: NSCocoaErrorDomain, code: 1,
                               userInfo: [NSUnderlyingErrorKey: NSError(domain: "NSSQLiteErrorDomain", code: 13)])

        Terminating(error: TerminationError.historyDatabase(diskFull), pixelFiring: pixelKit).alertAndTerminate(window: UIWindow())

        #expect(pixelKit.actualFireCalls == [ExpectedFireCall(pixel: CriticalAlertPixel.shown(reason: .insufficientDiskSpace),
                                                              frequency: .dailyAndCount)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Showing the alert for other errors fires the pixel with the unrecoverable state reason", .timeLimit(.minutes(1)))
    func unrecoverableStateAlertFiresPixel() {
        let error = NSError(domain: NSCocoaErrorDomain, code: 1)

        Terminating(error: TerminationError.historyDatabase(error), pixelFiring: pixelKit).alertAndTerminate(window: UIWindow())

        #expect(pixelKit.actualFireCalls.map(\.pixel.parameters) == [["reason": "unrecoverable-state"]])
    }

}

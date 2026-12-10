//
//  IPadHomeButtonTests.swift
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


import FeatureFlags_iOS
@_spi(Testing) import PixelKit
import Testing
import UIKit

@testable import DuckDuckGo

@MainActor
@Suite("iPad Home button")
struct IPadHomeButtonTests {

    private let appSettings = AppSettingsMock()

    private func makeSUT(enabledFlags: [FeatureFlag] = [.iPadHomeButton]) -> DefaultOmniBarViewController {
        let dependencies = MockOmnibarDependency(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: enabledFlags),
                                                 appSettings: appSettings)
        return DefaultOmniBarViewController(dependencies: dependencies, isFloatingUIEnabled: false)
    }

    private func largeState(for sut: DefaultOmniBarViewController) -> any OmniBarState {
        LargeOmniBarState.BrowsingNonEditingState(dependencies: sut.dependencies, isLoading: false)
    }

    private func homeButtonView(of sut: DefaultOmniBarViewController) -> BrowserChromeButton? {
        (sut.barView as? DefaultOmniBarView)?.homeButtonView
    }

    // MARK: - Visibility

    @available(iOS 16, macOS 13, *)
    @Test("Preference on in the full width iPad layout shows Home", .timeLimit(.minutes(1)))
    func preferenceOnInExpandedPadShowsHome() {
        appSettings.showHomeButtonOnIPad = true
        let sut = makeSUT()

        #expect(sut.shouldShowHomeButton(in: .expandedPad, for: largeState(for: sut)))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Preference off hides Home", .timeLimit(.minutes(1)))
    func preferenceOffHidesHome() {
        appSettings.showHomeButtonOnIPad = false
        let sut = makeSUT()

        #expect(!sut.shouldShowHomeButton(in: .expandedPad, for: largeState(for: sut)))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Compact and iPhone layouts hide Home", .timeLimit(.minutes(1)), arguments: [OmniBarLayoutMode.compact, .expandedPhone])
    func nonPadLayoutsHideHome(layoutMode: OmniBarLayoutMode) {
        appSettings.showHomeButtonOnIPad = true
        let sut = makeSUT()

        #expect(!sut.shouldShowHomeButton(in: layoutMode, for: largeState(for: sut)))
    }

    @available(iOS 16, macOS 13, *)
    @Test("States without a back button hide Home", .timeLimit(.minutes(1)))
    func smallStateHidesHome() {
        appSettings.showHomeButtonOnIPad = true
        let sut = makeSUT()
        let smallState = SmallOmniBarState.BrowsingNonEditingState(dependencies: sut.dependencies, isLoading: false)

        #expect(!sut.shouldShowHomeButton(in: .expandedPad, for: smallState))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Feature flag off hides Home", .timeLimit(.minutes(1)))
    func featureFlagOffHidesHome() {
        appSettings.showHomeButtonOnIPad = true
        let sut = makeSUT(enabledFlags: [])

        #expect(!sut.shouldShowHomeButton(in: .expandedPad, for: largeState(for: sut)))
    }

    @available(iOS 16, macOS 13, *)
    @Test("Changing the preference updates the address bar on the next refresh", .timeLimit(.minutes(1)))
    func preferenceChangeRefreshesVisibility() {
        let sut = makeSUT()
        sut.loadViewIfNeeded()
        let state = largeState(for: sut)

        sut.refreshState(state)
        #expect(homeButtonView(of: sut)?.isHidden == true)

        appSettings.showHomeButtonOnIPad = true
        sut.refreshState(state)
        #expect(homeButtonView(of: sut)?.isHidden == false)

        appSettings.showHomeButtonOnIPad = false
        sut.refreshState(state)
        #expect(homeButtonView(of: sut)?.isHidden == true)
    }

    // MARK: - Tap

    @available(iOS 16, macOS 13, *)
    @Test("Tapping Home notifies the delegate and fires the daily and count pixel", .timeLimit(.minutes(1)))
    func tappingHomeNotifiesDelegateAndFiresPixel() {
        let pixelFiring = PixelKitMock()
        let delegate = MockOmniBarDelegate()
        let sut = makeSUT()
        sut.pixelFiring = pixelFiring
        sut.omniDelegate = delegate
        sut.loadViewIfNeeded()

        homeButtonView(of: sut)?.sendActions(for: .touchUpInside)

        #expect(delegate.homePressedCount == 1)
        #expect(pixelFiring.actualFireCalls == [ExpectedFireCall(pixel: AddressBarHomeButtonPixel.pressed, frequency: .dailyAndCount)])
    }
}

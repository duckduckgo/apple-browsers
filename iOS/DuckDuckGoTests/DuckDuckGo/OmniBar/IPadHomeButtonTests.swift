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

    // MARK: - Refresh placement

    private func barView(of sut: DefaultOmniBarViewController) -> DefaultOmniBarView? {
        sut.barView as? DefaultOmniBarView
    }

    private func refreshedFullWidthBarView(of sut: DefaultOmniBarViewController) -> DefaultOmniBarView? {
        sut.loadViewIfNeeded()
        sut.view.frame = CGRect(x: 0, y: 0, width: 1376, height: 60)
        sut.refreshState(largeState(for: sut))
        return barView(of: sut)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Showing Home moves refresh into the address field", .timeLimit(.minutes(1)))
    func homeMovesRefreshIntoAddressField() {
        appSettings.showHomeButtonOnIPad = true
        let view = refreshedFullWidthBarView(of: makeSUT())

        #expect(view?.isExternalRefreshButtonHidden == true)
        #expect(view?.isRefreshButtonHidden == false)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Refresh stays beside the address field when Home is off", .timeLimit(.minutes(1)))
    func homeOffKeepsRefreshBesideAddressField() {
        appSettings.showHomeButtonOnIPad = false
        let view = refreshedFullWidthBarView(of: makeSUT())

        #expect(view?.isExternalRefreshButtonHidden == false)
        #expect(view?.isRefreshButtonHidden == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Refresh stays beside the address field when the flag is off", .timeLimit(.minutes(1)))
    func flagOffKeepsRefreshBesideAddressField() {
        appSettings.showHomeButtonOnIPad = true
        let view = refreshedFullWidthBarView(of: makeSUT(enabledFlags: []))

        #expect(view?.isExternalRefreshButtonHidden == false)
        #expect(view?.isRefreshButtonHidden == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Nothing moves when refresh is in the menu", .timeLimit(.minutes(1)))
    func refreshInMenuDoesNotMove() {
        appSettings.showHomeButtonOnIPad = true
        appSettings.currentRefreshButtonPosition = .menu
        let view = refreshedFullWidthBarView(of: makeSUT())

        #expect(view?.isExternalRefreshButtonHidden == true)
        #expect(view?.isRefreshButtonHidden == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning Home on and off moves refresh", .timeLimit(.minutes(1)))
    func togglingHomeMovesRefresh() {
        let sut = makeSUT()
        sut.loadViewIfNeeded()
        sut.view.frame = CGRect(x: 0, y: 0, width: 1376, height: 60)
        let state = largeState(for: sut)
        let view = barView(of: sut)

        sut.refreshState(state)
        #expect(view?.isExternalRefreshButtonHidden == false)
        #expect(view?.isRefreshButtonHidden == true)

        appSettings.showHomeButtonOnIPad = true
        sut.refreshState(state)
        #expect(view?.isHomeButtonHidden == false)
        #expect(view?.isExternalRefreshButtonHidden == true)
        #expect(view?.isRefreshButtonHidden == false)

        appSettings.showHomeButtonOnIPad = false
        sut.refreshState(state)
        #expect(view?.isHomeButtonHidden == true)
        #expect(view?.isExternalRefreshButtonHidden == false)
        #expect(view?.isRefreshButtonHidden == true)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning reload off and on keeps the Home separator visible", .timeLimit(.minutes(1)))
    func togglingReloadKeepsHomeSeparator() {
        appSettings.showHomeButtonOnIPad = true
        let sut = makeSUT()
        sut.loadViewIfNeeded()
        sut.view.frame = CGRect(x: 0, y: 0, width: 1376, height: 60)
        let separator = barView(of: sut)?.homeButtonSeparatorView

        sut.refreshState(largeState(for: sut))
        #expect(separator?.isHidden == false)

        appSettings.currentRefreshButtonPosition = .menu
        sut.refreshState(largeState(for: sut))
        #expect(separator?.isHidden == false)

        appSettings.currentRefreshButtonPosition = .addressBar
        sut.refreshState(largeState(for: sut))
        #expect(separator?.isHidden == false)
    }

    // MARK: - Tap

    @available(iOS 16, macOS 13, *)
    @Test("Tapping Home notifies the delegate, which decides whether the press counts", .timeLimit(.minutes(1)))
    func tappingHomeNotifiesDelegateWithoutFiringPixel() {
        let pixelFiring = PixelKitMock()
        let delegate = MockOmniBarDelegate()
        let sut = makeSUT()
        sut.pixelFiring = pixelFiring
        sut.omniDelegate = delegate
        sut.loadViewIfNeeded()

        homeButtonView(of: sut)?.sendActions(for: .touchUpInside)

        #expect(delegate.homePressedCount == 1)
        #expect(pixelFiring.actualFireCalls.isEmpty)
    }

    // MARK: - Settings toggle

    @available(iOS 16, macOS 13, *)
    @Test("Turning the Settings toggle on saves the preference and fires the daily on pixel", .timeLimit(.minutes(1)))
    func settingsToggleOnSavesAndFiresOnPixel() {
        let pixelFiring = PixelKitMock()

        SettingsViewModel.setShowHomeButtonOnIPad(true, appSettings: appSettings, pixelFiring: pixelFiring)

        #expect(appSettings.showHomeButtonOnIPad)
        #expect(pixelFiring.actualFireCalls == [ExpectedFireCall(pixel: AddressBarHomeButtonPixel.settingOn, frequency: .daily)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Turning the Settings toggle off saves the preference and fires the daily off pixel", .timeLimit(.minutes(1)))
    func settingsToggleOffSavesAndFiresOffPixel() {
        let pixelFiring = PixelKitMock()
        appSettings.showHomeButtonOnIPad = true

        SettingsViewModel.setShowHomeButtonOnIPad(false, appSettings: appSettings, pixelFiring: pixelFiring)

        #expect(!appSettings.showHomeButtonOnIPad)
        #expect(pixelFiring.actualFireCalls == [ExpectedFireCall(pixel: AddressBarHomeButtonPixel.settingOff, frequency: .daily)])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Settings toggle pixels use their defined names", .timeLimit(.minutes(1)))
    func settingsTogglePixelNames() {
        #expect(AddressBarHomeButtonPixel.settingOn.name == "address-bar_home-button_setting_on")
        #expect(AddressBarHomeButtonPixel.settingOff.name == "address-bar_home-button_setting_off")
    }
}

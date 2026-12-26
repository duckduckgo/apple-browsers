//
//  OnboardingPersonalizationCookiePopupProtectionTests.swift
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
import WebExtensions
@testable import DuckDuckGo_Privacy_Browser

@MainActor
@Suite("Onboarding personalization – cookie pop-up protection")
struct OnboardingPersonalizationCookiePopupProtectionTests {

    private func makeSUT(_ preference: CookiePopupPreference) -> CookiePopupProtectionPreferences {
        let persistor = MockCookiePopupProtectionPreferencesPersistor()
        persistor.didMigrateCookiePopupPreference = true
        persistor.cookiePopupPreferenceRawValue = preference.rawValue
        return CookiePopupProtectionPreferences(persistor: persistor, windowControllersManager: WindowControllersManagerMock())
    }

    @available(macOS 13, *)
    @Test("Turning protection on keeps pop-ups without opt-outs off", .timeLimit(.minutes(1)))
    func turningProtectionOn() {
        let sut = makeSUT(.off)

        sut.isCookiePopUpProtectionEnabled = true

        #expect(sut.cookiePopupPreference == .default)
        #expect(!sut.isPopUpsWithoutOptOutsEnabled)
    }

    @available(macOS 13, *)
    @Test("Turning protection off also turns off pop-ups without opt-outs", .timeLimit(.minutes(1)))
    func turningProtectionOffClearsPopUpsWithoutOptOuts() {
        let sut = makeSUT(.max)

        sut.isCookiePopUpProtectionEnabled = false

        #expect(sut.cookiePopupPreference == .off)
        #expect(!sut.isPopUpsWithoutOptOutsEnabled)
    }

    @available(macOS 13, *)
    @Test("Turning pop-ups without opt-outs on also turns protection on", .timeLimit(.minutes(1)))
    func turningPopUpsWithoutOptOutsOn() {
        let sut = makeSUT(.off)

        sut.isPopUpsWithoutOptOutsEnabled = true

        #expect(sut.cookiePopupPreference == .max)
        #expect(sut.isCookiePopUpProtectionEnabled)
    }

    @available(macOS 13, *)
    @Test("Turning pop-ups without opt-outs off keeps protection on", .timeLimit(.minutes(1)))
    func turningPopUpsWithoutOptOutsOff() {
        let sut = makeSUT(.max)

        sut.isPopUpsWithoutOptOutsEnabled = false

        #expect(sut.cookiePopupPreference == .default)
        #expect(sut.isCookiePopUpProtectionEnabled)
    }
}

//
//  OnboardingPersonalization+CookiePopupProtection.swift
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

import Onboarding

extension CookiePopupProtectionPreferences: OnboardingAppSettingsPersonalizationStore {

    /// Turning it off also turns off pop-ups without opt-outs, as in Settings.
    var isCookiePopUpProtectionEnabled: Bool {
        get { cookiePopupPreference.isAutoManageCookiePopupsEnabled }
        set {
            cookiePopupPreference = .preference(
                autoManageEnabled: newValue,
                popUpsWithoutOptOutsEnabled: newValue && cookiePopupPreference.isPopUpsWithoutOptOutsEnabled
            )
        }
    }

    /// Turning it on also turns on cookie pop-up protection, as in Settings.
    var isPopUpsWithoutOptOutsEnabled: Bool {
        get { cookiePopupPreference.isPopUpsWithoutOptOutsEnabled }
        set { cookiePopupPreference = .preference(autoManageEnabled: true, popUpsWithoutOptOutsEnabled: newValue) }
    }
}

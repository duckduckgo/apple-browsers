//
//  PromoServiceFactory+ExtensionsPromos.swift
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

import Foundation

extension PromoServiceFactory {

    static let extensionsPasswordSettingsPromoID = "extensions-password-settings"
    static let extensionsImportFlowPromoID = "extensions-import-flow"
    static let extensionsPasswordsEmptyStatePromoID = "extensions-passwords-empty-state"
    static let extensionsAddressBarPromoID = "extensions-address-bar"
    static let extensionsAutofillDropdownPromoID = "extensions-autofill-dropdown"

    /// Extensions promo at the top of Passwords & Autofill settings. The sync setup promo goes first there; this one shows when it doesn't.
    @MainActor
    static func extensionsPasswordSettings(dependencies: PromoDependencies) -> Promo {
        InternalPromo(
            id: extensionsPasswordSettingsPromoID,
            triggers: [.autofillSettingsOpened],
            initiated: .app,
            promoType: PromoType(.inlineTip),
            context: .global,
            conflictingPromoIDs: [syncSetupAutofillPromoID],
            delegate: dependencies.extensionsPasswordSettingsPromoDelegate
        )
    }

    /// Extensions promo in the Import Summary. Only offers a password manager detected in an imported browser.
    @MainActor
    static func extensionsImportFlow(dependencies: PromoDependencies) -> Promo {
        InternalPromo(
            id: extensionsImportFlowPromoID,
            triggers: [.dataImportStarted, .extensionsPromoBecameEligible],
            initiated: .user,
            promoType: PromoType(.inlineMessage),
            context: .global,
            delegate: dependencies.extensionsImportFlowPromoDelegate
        )
    }

    /// Extensions promo under the Passwords panel empty state.
    @MainActor
    static func extensionsPasswordsEmptyState(dependencies: PromoDependencies) -> Promo {
        InternalPromo(
            id: extensionsPasswordsEmptyStatePromoID,
            triggers: [.passwordsPanelOpened, .passwordsPanelEmptyStateShown, .extensionsPromoBecameEligible],
            initiated: .app,
            promoType: PromoType(.emptyStateMessage),
            context: .global,
            delegate: dependencies.extensionsPasswordsEmptyStatePromoDelegate
        )
    }

    /// Extensions promo above the address bar suggestions. Shows a row once the user types a password manager the suggestions name.
    @MainActor
    static func extensionsAddressBar(dependencies: PromoDependencies) -> Promo {
        InternalPromo(
            id: extensionsAddressBarPromoID,
            triggers: [.appLaunched, .windowBecameKey, .extensionsPromoBecameEligible],
            initiated: .app,
            promoType: PromoType(.inlineTip),
            context: .global,
            delegate: dependencies.extensionsAddressBarPromoDelegate
        )
    }

    /// Extensions promo in the autofill dropdown. Shows a row under the import row, or under the saved logins.
    @MainActor
    static func extensionsAutofillDropdown(dependencies: PromoDependencies) -> Promo {
        InternalPromo(
            id: extensionsAutofillDropdownPromoID,
            triggers: [.appLaunched, .windowBecameKey, .extensionsPromoBecameEligible],
            initiated: .app,
            promoType: PromoType(.inlineTip),
            context: .global,
            delegate: dependencies.extensionsAutofillDropdownPromoDelegate
        )
    }
}

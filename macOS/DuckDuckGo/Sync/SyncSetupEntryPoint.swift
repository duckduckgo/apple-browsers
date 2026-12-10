//
//  SyncSetupEntryPoint.swift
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

enum SyncSetupEntryPoint: String, CaseIterable {
    case unknown
    case settingsPage = "settings_page"
    case bookmarkNew = "bookmark_new"
    case bookmarks
    case bookmarksBar = "bookmarks_bar"
    case bookmarkPopupEmpty = "bookmark_popup_empty"
    case bookmarkManagerEmpty = "bookmark_manager_empty"
    case passwords
    case autofill
    case autofillSettings = "autofill_settings"
    case creditCards = "credit_cards"
    case identities
    case passwordManagerEmptyAllItems = "password_manager_empty_all_items"
    case passwordManagerEmptyPasswords = "password_manager_empty_passwords"
    case passwordManagerEmptyCreditCards = "password_manager_empty_credit_cards"
    case passwordManagerEmptyIdentities = "password_manager_empty_identities"
    case importStart = "import_start"
    case importEnd = "import_end"
    case aiChat = "ai_chat"
    case nextSteps = "next_steps"
    case moreMenu = "more_menu"
    case typedURLDuckCom = "typed_url_duck_com"
    case typedURLDuckAI = "typed_url_duck_ai"

    init(_ touchpoint: SyncDeviceButtonTouchpoint) {
        switch touchpoint {
        case .moreMenu: self = .moreMenu
        case .bookmarkAdded: self = .bookmarkNew
        case .bookmarksListEmpty: self = .bookmarkPopupEmpty
        case .bookmarksManagementEmpty: self = .bookmarkManagerEmpty
        case .bookmarksBar: self = .bookmarksBar
        case .passwordsEmpty: self = .passwordManagerEmptyAllItems
        case .dataImportStart: self = .importStart
        case .dataImportFinish: self = .importEnd
        case .aiChat: self = .aiChat
        case .nextStepsCard: self = .nextSteps
        case .typedURLDuckCom: self = .typedURLDuckCom
        case .typedURLDuckAI: self = .typedURLDuckAI
        }
    }

    init(passwordManagerEmptyState category: SecureVaultSorting.Category) {
        switch category {
        case .allItems: self = .passwordManagerEmptyAllItems
        case .logins: self = .passwordManagerEmptyPasswords
        case .cards: self = .passwordManagerEmptyCreditCards
        case .identities: self = .passwordManagerEmptyIdentities
        }
    }

    init(syncPromoSource: String) {
        switch syncPromoSource {
        case SyncPromoManager.Constants.syncPromoBookmarksSource: self = .bookmarks
        case SyncPromoManager.Constants.syncPromoPasswordsSource: self = .passwords
        case SyncPromoManager.Constants.syncPromoAutofillSource: self = .autofill
        case SyncPromoManager.Constants.syncPromoAutofillSettingsSource: self = .autofillSettings
        case SyncPromoManager.Constants.syncPromoCreditCardsSource: self = .creditCards
        case SyncPromoManager.Constants.syncPromoIdentitiesSource: self = .identities
        default: self = .unknown
        }
    }
}

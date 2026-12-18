//
//  MockOnboardingPersonalizationManager.swift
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

final class MockOnboardingPersonalizationManager: OnboardingPersonalizationManaging {
    var selectedAIChatModelID: String?
    var doesNewTabOpenWithAIChat = false
    var isSearchAssistEnabled = true
    var areAIGeneratedImagesHidden = false
    var isDuckAIEnabled = true
    var isYouTubeAdBlockingEnabled = false
    var isCookiePopUpProtectionEnabled = true
    var isPopUpsWithoutOptOutsEnabled = false
    private(set) var appliedDefaults: [OnboardingDownloadReason] = []

    func setAIChatModel(_ model: OnboardingAIModel) { selectedAIChatModelID = model.id }
    func clearAIChatModel() { selectedAIChatModelID = nil }
    func setNewTabOpensWithAIChat(_ opensWithAIChat: Bool) { doesNewTabOpenWithAIChat = opensWithAIChat }
    func setSearchAssist(_ enabled: Bool) { isSearchAssistEnabled = enabled }
    func setAIGeneratedImagesHidden(_ hidden: Bool) { areAIGeneratedImagesHidden = hidden }
    func setDuckAIEnabled(_ enabled: Bool) { isDuckAIEnabled = enabled }
    func setYouTubeAdBlocking(_ enabled: Bool) { isYouTubeAdBlockingEnabled = enabled }
    func setCookiePopUpProtection(_ enabled: Bool) { isCookiePopUpProtectionEnabled = enabled }
    func setPopUpsWithoutOptOuts(_ enabled: Bool) { isPopUpsWithoutOptOutsEnabled = enabled }
    func applyDefaults(for reason: OnboardingDownloadReason) { appliedDefaults.append(reason) }
}

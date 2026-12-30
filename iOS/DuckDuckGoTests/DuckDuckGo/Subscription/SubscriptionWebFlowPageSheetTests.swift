//
//  SubscriptionWebFlowPageSheetTests.swift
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

import Testing
import UIKit
@testable import DuckDuckGo

@MainActor
@Suite("Subscription web flow page sheet")
struct SubscriptionWebFlowPageSheetTests {

    @available(iOS 16, macOS 13, *)
    @Test("flag on presents a page sheet", .timeLimit(.minutes(1)))
    func flagOn() {
        let navigationController = UINavigationController()

        navigationController.applySubscriptionWebFlowPageSheet(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: [.subscriptionWebFlowPageSheet]))

        #expect(navigationController.modalPresentationStyle == .pageSheet)
    }

    @available(iOS 16, macOS 13, *)
    @Test("flag off keeps the default presentation", .timeLimit(.minutes(1)))
    func flagOff() {
        let navigationController = UINavigationController()
        let defaultStyle = navigationController.modalPresentationStyle

        navigationController.applySubscriptionWebFlowPageSheet(featureFlagger: MockFeatureFlagger())

        #expect(navigationController.modalPresentationStyle == defaultStyle)
    }

    @available(iOS 16, macOS 13, *)
    @Test("external link sheet keeps the flag value it was created with", .timeLimit(.minutes(1)), arguments: [true, false])
    func externalLinkSheet(isFlagOn: Bool) {
        let featureFlagger = MockFeatureFlagger(enabledFeatureFlags: isFlagOn ? [.subscriptionWebFlowPageSheet] : [])
        let viewModel = SubscriptionExternalLinkViewModel(url: URL(string: "https://duckduckgo.com")!,
                                                          userScriptsDependencies: .makeMock(privacyConfig: MockPrivacyConfigurationManager()),
                                                          featureFlagger: featureFlagger)

        #expect(viewModel.usesPageSheet == isFlagOn)

        featureFlagger.enabledFeatureFlags = isFlagOn ? [] : [.subscriptionWebFlowPageSheet]

        #expect(viewModel.usesPageSheet == isFlagOn)
    }
}

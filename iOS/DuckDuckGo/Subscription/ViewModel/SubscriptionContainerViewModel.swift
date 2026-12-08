//
//  SubscriptionContainerViewModel.swift
//  DuckDuckGo
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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
import Subscription
import Combine
import DataBrokerProtection_iOS
import Persistence

final class SubscriptionContainerViewModel: ObservableObject {

    let userScript: SubscriptionPagesUserScript
    let subFeature: any SubscriptionPagesUseSubscriptionFeature

    let flow: SubscriptionFlowViewModel
    let restore: SubscriptionRestoreViewModel
    let email: SubscriptionEmailViewModel

    init(subscriptionManager: any SubscriptionStatusProviding & SubscriptionURLProviding & SubscriptionPurchasing,
         initialURL: URL? = nil,
         flowType: SubscriptionFlowType = .firstPurchase,
         isInternalUser: Bool = false,
         userScript: SubscriptionPagesUserScript,
         userScriptsDependencies: DefaultScriptSourceProvider.Dependencies,
         subFeature: any SubscriptionPagesUseSubscriptionFeature,
         dataBrokerProtectionViewControllerProvider: DBPIOSInterface.DataBrokerProtectionViewControllerProvider?,
         onboardingKeyValueStore: ThrowingKeyValueStoring?,
         meetsPIRLocaleRequirement: @escaping () -> Bool,
         onFlowEvent: ((SubscriptionFlowEvent) -> Void)?,
         onRequestDuckAIChat: ((String?) -> Bool)? = nil) {

        self.userScript = userScript

        subFeature.cleanup()
        self.subFeature = subFeature

        self.flow = SubscriptionFlowViewModel(initialURL: initialURL ?? subscriptionManager.url(for: .purchase),
                                              flowType: flowType,
                                              isInternalUser: isInternalUser,
                                              userScript: userScript,
                                              userScriptsDependencies: userScriptsDependencies,
                                              subFeature: subFeature,
                                              subscriptionManager: subscriptionManager,
                                              dataBrokerProtectionViewControllerProvider: dataBrokerProtectionViewControllerProvider,
                                              onboardingKeyValueStore: onboardingKeyValueStore,
                                              meetsPIRLocaleRequirement: meetsPIRLocaleRequirement,
                                              onFlowEvent: onFlowEvent,
                                              onRequestDuckAIChat: onRequestDuckAIChat)
        self.restore = SubscriptionRestoreViewModel(userScript: userScript,
                                                    subFeature: subFeature)
        self.email = SubscriptionEmailViewModel(isInternalUser: isInternalUser,
                                                userScript: userScript,
                                                userScriptsDependencies: userScriptsDependencies,
                                                subFeature: subFeature,
                                                subscriptionManager: subscriptionManager,
                                                dataBrokerProtectionViewControllerProvider: dataBrokerProtectionViewControllerProvider)
    }

}

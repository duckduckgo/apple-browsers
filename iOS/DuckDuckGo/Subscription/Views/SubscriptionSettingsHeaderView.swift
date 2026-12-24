//
//  SubscriptionSettingsHeaderView.swift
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

import SwiftUI
import DesignResourcesKit
import DuckUI

struct SubscriptionSettingsHeaderView: View {

    enum HeaderState: Equatable {
        case subscribed
        case expiring(_ details: String?)
        case expired(_ details: String)
        case activating
        case trial
        case withdrawn
    }

    let state: HeaderState
    let tierBadge: TierBadgeView.Variant?
    let keepSubscription: (() -> Void)?
    let isKeepingSubscription: Bool

    init(state: HeaderState,
         tierBadge: TierBadgeView.Variant? = nil,
         keepSubscription: (() -> Void)? = nil,
         isKeepingSubscription: Bool = false) {
        self.state = state
        self.tierBadge = tierBadge
        self.keepSubscription = keepSubscription
        self.isKeepingSubscription = isKeepingSubscription
    }

    var body: some View {
        VStack(alignment: .center, spacing: 8) {
            switch state {
            case .expired:
                Image(.privacyProHeaderAlert)
            default:
                Image(.privacyProHeader)
            }
            Text(UserText.subscriptionTitle)
                .daxTitle2()
                .foregroundColor(Color(designSystemColor: .textPrimary))

            switch state {
            case .subscribed, .trial, .expiring:
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    HStack(alignment: .center, spacing: 4) {
                        Circle()
                            .fill(Color(designSystemColor: statusColor))
                            .frame(width: 8, height: 8)
                        Text(statusText)
                            .daxBodyRegular()
                            .foregroundColor(Color(designSystemColor: .textSecondary))
                    }
                    if let variant = tierBadge {
                        Rectangle()
                            .fill(Color(designSystemColor: .lines))
                            .frame(width: 1, height: 12)
                        TierBadgeView(variant: variant)
                    }
                }
                if case .expiring(let details?) = state {
                    Text(details)
                        .daxBodyRegular()
                        .foregroundColor(Color(designSystemColor: .textSecondary))
                        .multilineTextAlignment(.center)
                }
                if let keepSubscription {
                    Button(action: keepSubscription) {
                        Text(UserText.subscriptionKeepSubscription)
                            .opacity(isKeepingSubscription ? 0 : 1)
                            .accessibilityHidden(isKeepingSubscription)
                            .overlay {
                                if isKeepingSubscription {
                                    SwiftUI.ProgressView()
                                        .accessibilityLabel(UserText.subscriptionKeepSubscriptionLoading)
                                }
                            }
                    }
                    .buttonStyle(SecondaryFillButtonStyle(compact: true, fullWidth: false))
                    .disabled(isKeepingSubscription)
                    .padding(.top, 16)
                }
            case .expired(let details):
                Text(details)
                    .daxBodyRegular()
                    .foregroundColor(Color(designSystemColor: .textSecondary))
                    .multilineTextAlignment(.center)
            case .activating:
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color(designSystemColor: .alertYellow))
                        .frame(width: 8, height: 8)
                    Text(UserText.settingsPProActivating)
                        .daxBodyRegular()
                        .foregroundColor(Color(designSystemColor: .textSecondary))
                }
                Text(UserText.settingsPProActivationPendingDescription)
                    .daxBodyRegular()
                    .foregroundColor(Color(designSystemColor: .textSecondary))
                    .padding(.top, 9)
                    .multilineTextAlignment(.center)
            case .withdrawn:
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color(designSystemColor: .iconsTertiary))
                        .frame(width: 8, height: 8)
                    Text(UserText.subscriptionNotSubscribed)
                        .daxBodyRegular()
                        .foregroundColor(Color(designSystemColor: .textSecondary))
                }
            }
        }
    }

    private var statusColor: DesignSystemColor {
        switch state {
        case .expiring:
            return .alertYellow
        default:
            return .alertGreen
        }
    }

    private var statusText: String {
        switch state {
        case .expiring:
            return UserText.subscriptionExpiring
        case .trial:
            return UserText.trialSubscription
        default:
            return UserText.subscriptionSubscribed
        }
    }
}

#Preview {
    VStack(spacing: 8) {
        SubscriptionSettingsHeaderView(state: .subscribed, tierBadge: .plus)
        SubscriptionSettingsHeaderView(state: .subscribed, tierBadge: .pro)
        SubscriptionSettingsHeaderView(state: .expiring("Your subscription will expire on\nOctober 22, 2026."), tierBadge: .plus)
        SubscriptionSettingsHeaderView(state: .expiring("Your subscription will expire on\nOctober 22, 2026."), tierBadge: .plus, keepSubscription: {})
        SubscriptionSettingsHeaderView(state: .expiring("Your subscription will expire on\nOctober 22, 2026."), tierBadge: .plus, keepSubscription: {}, isKeepingSubscription: true)
        SubscriptionSettingsHeaderView(state: .expired("Your subscription expired on\nApril 20, 2027"))
        SubscriptionSettingsHeaderView(state: .activating)
    }
}

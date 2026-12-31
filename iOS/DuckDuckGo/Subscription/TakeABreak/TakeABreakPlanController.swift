//
//  TakeABreakPlanController.swift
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

import DesignResourcesKit
import DesignResourcesKitIcons
import DuckUI
import SwiftUI

struct TakeABreakPlan {
    let productID: String
    let name: String
    let price: String
    let features: [SubscriptionOnboardingChecklistItem]
}

final class TakeABreakPlanController: UIHostingController<TakeABreakPlanView> {

    init(plan: TakeABreakPlan, onResubscribe: @escaping () -> Void, onSeeOtherPlans: @escaping () -> Void) {
        super.init(rootView: TakeABreakPlanView(plan: plan, onResubscribe: onResubscribe, onSeeOtherPlans: onSeeOtherPlans))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

struct TakeABreakPlanView: View {

    let plan: TakeABreakPlan
    let onResubscribe: () -> Void
    let onSeeOtherPlans: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 24) {
                    Text(verbatim: "Here's everything that will come back")
                        .daxTitle1()
                        .foregroundColor(Color(designSystemColor: .textPrimary))
                        .multilineTextAlignment(.center)
                        .padding(.top, 24)
                    planCard
                }
                .padding(24)
            }
            VStack(spacing: 8) {
                Button(action: onResubscribe) { Text(verbatim: "Resubscribe") }
                    .buttonStyle(PrimaryButtonStyle())
                Button(action: onSeeOtherPlans) { Text(verbatim: "See other plans") }
                    .buttonStyle(GhostButtonStyle())
            }
            .padding(24)
        }
        .background(Color(designSystemColor: .background).ignoresSafeArea())
    }

    private var planCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: plan.name)
                    .daxTitle3()
                    .foregroundColor(Color(designSystemColor: .textPrimary))
                Text(verbatim: plan.price)
                    .daxBodyRegular()
                    .foregroundColor(Color(designSystemColor: .textSecondary))
            }
            ForEach(plan.features) { feature in
                featureRow(feature)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(designSystemColor: .surface))
        .cornerRadius(16)
    }

    private func featureRow(_ feature: SubscriptionOnboardingChecklistItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            icon(for: feature)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name(for: feature))
                    .daxBodyRegular()
                    .foregroundColor(Color(designSystemColor: .textPrimary))
                Text(description(for: feature))
                    .daxFootnoteRegular()
                    .foregroundColor(Color(designSystemColor: .textSecondary))
            }
        }
    }

    private func icon(for feature: SubscriptionOnboardingChecklistItem) -> Image {
        switch feature {
        case .vpn: Image(uiImage: DesignSystemImages.Color.Size24.vpn)
        case .idtr: Image(uiImage: DesignSystemImages.Color.Size24.identityTheftRestoration)
        case .duckAI: Image(uiImage: DesignSystemImages.Color.Size24.aiGeneral)
        case .pir: Image(.onboardingPIRBlocked24)
        }
    }

    private func name(for feature: SubscriptionOnboardingChecklistItem) -> String {
        switch feature {
        case .vpn: UserText.subscriptionOnboardingWelcomeVPNTitle
        case .idtr: UserText.subscriptionOnboardingWelcomeIDTRTitle
        case .duckAI: UserText.subscriptionOnboardingWelcomeDuckAITitle
        case .pir: UserText.subscriptionOnboardingWelcomePIRTitle
        }
    }

    private func description(for feature: SubscriptionOnboardingChecklistItem) -> String {
        switch feature {
        case .vpn: UserText.subscriptionOnboardingWelcomeVPNBody
        case .idtr: UserText.subscriptionOnboardingWelcomeIDTRBody
        case .duckAI: UserText.subscriptionOnboardingWelcomeDuckAIBody
        case .pir: UserText.subscriptionOnboardingWelcomePIRBody
        }
    }
}

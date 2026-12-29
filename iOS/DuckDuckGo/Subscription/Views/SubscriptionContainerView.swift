//
//  SubscriptionContainerView.swift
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
import SwiftUI
import PrivacyConfig

struct SubscriptionContainerView: View {
    
    enum CurrentViewType {
        case subscriptionFlowView, restoreView, emailView
    }
    
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var subscriptionNavigationCoordinator: SubscriptionNavigationCoordinator
    @State private var currentViewType: CurrentViewType
    private let viewModel: SubscriptionContainerViewModel
    private let flowViewModel: SubscriptionFlowViewModel
    private let restoreViewModel: SubscriptionRestoreViewModel
    private let emailViewModel: SubscriptionEmailViewModel
    private let featureFlagger: FeatureFlagger
    private let baseButtonStyle: SubscriptionNavigationButton.Style

    init(currentView: CurrentViewType,
         viewModel: SubscriptionContainerViewModel,
         featureFlagger: FeatureFlagger,
         baseButtonStyle: SubscriptionNavigationButton.Style = .back) {
        _currentViewType = State(initialValue: currentView)
        self.viewModel = viewModel
        self.featureFlagger = featureFlagger
        self.baseButtonStyle = baseButtonStyle
        flowViewModel = viewModel.flow
        restoreViewModel = viewModel.restore
        emailViewModel = viewModel.email
    }

    var body: some View {
        VStack(spacing: 0) {
            switch currentViewType {
            case .subscriptionFlowView:
                SubscriptionFlowView(viewModel: flowViewModel,
                                     currentView: $currentViewType,
                                     baseButtonStyle: baseButtonStyle,
                                     featureFlagger: featureFlagger)
                .environmentObject(subscriptionNavigationCoordinator)
            case .restoreView:
                SubscriptionRestoreView(viewModel: restoreViewModel,
                                        emailViewModel: emailViewModel,
                                        currentView: $currentViewType,
                                        featureFlagger: featureFlagger,
                                        baseButtonStyle: baseButtonStyle)
                .environmentObject(subscriptionNavigationCoordinator)
            case .emailView:
                SubscriptionEmailView(viewModel: emailViewModel,
                                      featureFlagger: featureFlagger,
                                      baseButtonStyle: baseButtonStyle)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationBarTitleDisplayMode(.inline)
    }
}

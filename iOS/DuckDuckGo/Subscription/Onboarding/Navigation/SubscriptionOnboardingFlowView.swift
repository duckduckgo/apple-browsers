//
//  SubscriptionOnboardingFlowView.swift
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

import SwiftUI

struct SubscriptionOnboardingFlowView: View {

    @ObservedObject var flow: SubscriptionOnboardingFlowViewModel
    let factory: SubscriptionOnboardingViewFactory

    /// Built once and held. `factory.screen(for:)` returns a fresh `AnyView` per call, and this one is the
    /// stack's root
    private let rootScreen: AnyView

    init(flow: SubscriptionOnboardingFlowViewModel,
         factory: SubscriptionOnboardingViewFactory) {
        _flow = ObservedObject(wrappedValue: flow)
        self.factory = factory
        rootScreen = flow.sequence.first.map { factory.screen(for: $0) } ?? AnyView(EmptyView())
    }

    var body: some View {
        NavigationStack(path: $flow.path) {
            rootScreen
                .navigationDestination(for: SubscriptionOnboardingSection.self) { section in
                    factory.screen(for: section)
                }
                .subscriptionOnboardingInteractivePopEnabled()
        }
        .sheet(isPresented: $flow.isPresentingPIR) { factory.pirLaunchScreen() }
        .onFirstAppear { flow.flowDidStart() }
    }
}

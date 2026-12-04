//
//  SettingsSubscriptionView.swift
//  DuckDuckGo
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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

import Core
import Subscription
import DataBrokerProtection_iOS
import SwiftUI
import UIComponents
import UIKit
import VPN
import DesignResourcesKit
import DesignResourcesKitIcons
import PixelKit

struct SettingsSubscriptionView: View {

    enum ViewConstants {
        static let purchaseDescriptionPadding = 5.0
        static let topCellPadding = 3.0
        static let noEntitlementsIconWidth = 20.0
        static let navigationDelay = 0.3
        static let privacyPolicyURL = URL(string: "https://duckduckgo.com/pro/privacy-terms")!
    }

    @EnvironmentObject var settingsViewModel: SettingsViewModel
    @EnvironmentObject var subscriptionNavigationCoordinator: SubscriptionNavigationCoordinator

    @State var isShowingDBP = false
    @State var isShowingITP = false
    @State var isShowingVPN = false
    @State var isShowingPaidAIChat = false
    @State var isShowingRestoreFlow = false
    @State var isShowingGoogleView = false
    @State var isShowingStripeView = false
    @State var isShowingSubscription = false
    
    var subscriptionRestoreViewV2: some View {
        SubscriptionContainerViewFactory.makeRestoreFlowV2(navigationCoordinator: subscriptionNavigationCoordinator,
                                                           subscriptionManager: AppDependencyProvider.shared.subscriptionManager,
                                                           subscriptionFeatureAvailability: settingsViewModel.subscriptionFeatureAvailability,
                                                           userScriptsDependencies: settingsViewModel.userScriptsDependencies,
                                                           internalUserDecider: AppDependencyProvider.shared.internalUserDecider,
                                                           wideEvent: AppDependencyProvider.shared.wideEvent,
                                                           dataBrokerProtectionViewControllerProvider: settingsViewModel.dataBrokerProtectionViewControllerProvider,
                                                           featureFlagger: settingsViewModel.featureFlagger)
    }

    private var manageSubscriptionView: some View {
        SettingsCellView(
            label: UserText.settingsPProManageSubscription,
            image: Image(uiImage: DesignSystemImages.Color.Size24.subscription)
        )
    }

    @ViewBuilder
    private var dataBrokerProtectionDestination: some View {
        if let vcProvider = settingsViewModel.dataBrokerProtectionViewControllerProvider {
            DataBrokerProtectionViewControllerRepresentation(dbpViewControllerProvider: vcProvider,
                                                             freeScanEntryPoint: settingsViewModel.hasCompletedFreemiumScan ? .appSettingsPostScan : .appSettingsPreScan)
                .edgesIgnoringSafeArea(.bottom)
                // Prevent an accidental downward swipe on the web view from dismissing the
                // whole Settings modal and losing the user's place in the free-scan flow.
                .interactiveDismissDisabled(true)
        }
    }

    var currentStorefrontRegion: SubscriptionRegion {
        return AppDependencyProvider.shared.subscriptionManager.currentStorefrontRegion
    }

    private var shouldShowFreemiumPIRSettingsEntryPoint: Bool {
        settingsViewModel.canShowFreemiumPIRSettingsEntryPoint
    }
    
    private var winBackURLComponents: URLComponents? {
        SubscriptionURL.purchaseURLComponentsWithOriginAndFeaturePage(
            origin: SubscriptionFunnelOrigin.winBackSettings.rawValue,
            featurePage: SubscriptionURL.FeaturePage.winback
        )
    }
    
    @ViewBuilder
    private var resubscribeWithWinbackOfferView: some View {
        Group {
            let titleText: String = UserText.winBackCampaignSubscriptionSettingsMenuTitle
            let subtitleText = UserText.winBackCampaignSubscriptionSettingsMenuSubtitle

            SettingsCellView(label: titleText,
                             subtitle: subtitleText,
                             image: Image(uiImage: DesignSystemImages.Color.Size24.subscription))
            .disabled(true)

            // See Offer
            SettingsCustomCell(content: {
                Text(UserText.winBackCampaignSubscriptionSettingsMenuCTA)
                    .daxBodyRegular()
                    .foregroundColor(Color.init(designSystemColor: .accentPrimary))
                    .padding(.leading, 32.0)
            }, action: {
                PixelKit.fire(Pixel.Event.subscriptionWinBackOfferSettingsLoggedOutOfferCTAClicked)
                subscriptionNavigationCoordinator.redirectURLComponents = winBackURLComponents
                subscriptionNavigationCoordinator.shouldPushSubscriptionWebView = true
            }, isButton: true, shouldShowWinBackOffer: true)

            // Restore subscription
            let restoreView = subscriptionRestoreViewV2
                .navigationViewStyle(.stack)
                .onFirstAppear {
                    PixelKit.fire(Pixel.Event.subscriptionRestorePurchaseClick)
                }
            NavigationLink(destination: restoreView,
                           isActive: $isShowingRestoreFlow) {
                SettingsCellView(label: UserText.settingsPProIHaveASubscription).padding(.leading, 32.0)
            }
        }
        .onFirstAppear {
            PixelKit.fire(Pixel.Event.subscriptionWinBackOfferSettingsLoggedOutOfferShown)
        }
    }

    @ViewBuilder
    private var purchaseSubscriptionView: some View {
        Group {
            let titleText: String = UserText.settingsSubscription()
            let subtitleText: String = {
                switch currentStorefrontRegion {
                case .usa:
                    return UserText.settingsSubscriptionDescription(isUS: true)
                case .restOfWorld:
                    return UserText.settingsSubscriptionDescription(isUS: false)
                }
            }()

            SettingsCellView(label: titleText,
                             subtitle: subtitleText,
                             image: Image(uiImage: DesignSystemImages.Color.Size24.subscription))
            .disabled(true)

            // Get Subscription
            SettingsCustomCell(content: {
                Text(settingsViewModel.purchaseButtonText)
                    .daxBodyRegular()
                    .foregroundColor(Color.init(designSystemColor: .accentPrimary))
                    .padding(.leading, 32.0)
            }, action: {
                PixelKit.fire(Pixel.Event.subscriptionEntrySettingsSubscriptionClick)
                subscriptionNavigationCoordinator.shouldPushSubscriptionWebView = true
            }, isButton: true)

            // Restore subscription
            let restoreView = subscriptionRestoreViewV2
                .navigationViewStyle(.stack)
                .onFirstAppear {
                    PixelKit.fire(Pixel.Event.subscriptionRestorePurchaseClick)
                }
            NavigationLink(destination: restoreView,
                           isActive: $isShowingRestoreFlow) {
                SettingsCellView(label: UserText.settingsPProIHaveASubscription).padding(.leading, 32.0)
            }
        }
        .onFirstAppear {
            PixelKit.fire(Pixel.Event.subscriptionEntrySettingsImpression)
        }
    }

    @ViewBuilder
    private var freemiumPIRSettingsEntryPointRows: some View {
        SettingsCellView(
            label: UserText.settingsPProDBPTitle,
            subtitle: UserText.settingsPProFreemiumDBPSubtitle,
            image: Image(uiImage: DesignSystemImages.Color.Size24.identityBlockedPIR)
        )
        .disabled(true)

        SettingsCustomCell(content: {
            Text(settingsViewModel.hasStartedFreemiumScan
                 ? UserText.settingsPProFreemiumDBPShowResultsCTA
                 : UserText.settingsPProFreemiumDBPFreeScanCTA)
                .daxBodyRegular()
                .foregroundColor(Color(designSystemColor: .accentPrimary))
                .padding(.leading, 32.0)
        }, action: {
            PixelKit.fire(Pixel.Event.freemiumPIRSettingsEntryPointClicked)
            isShowingDBP = true
        }, isButton: true)
        .background(
            NavigationLink(destination: LazyView(dataBrokerProtectionDestination),
                           isActive: $isShowingDBP) {
                EmptyView()
            }
            .hidden()
        )
    }

    @ViewBuilder
    private var disabledFeaturesView: some View {
        let subscriptionFeatures = settingsViewModel.state.subscription.subscriptionFeatures

        if subscriptionFeatures.contains(.networkProtection) {
            SettingsCellView(label: UserText.settingsPProVPNTitle,
                             image: Image(uiImage: DesignSystemImages.Color.Size24.vpn),
                             statusIndicator: StatusIndicatorView(status: .off),
                             isGreyedOut: true
            )
        }

        if subscriptionFeatures.contains(.dataBrokerProtection) {
            let shouldShowPIRNewBadge = settingsViewModel.shouldShowNewBadge(for: .personalInformationRemoval)
            SettingsCellView(
                label: UserText.settingsPProDBPTitle,
                image: Image(uiImage: DesignSystemImages.Color.Size24.identityBlockedPIR),
                statusIndicator: StatusIndicatorView(status: .off),
                isGreyedOut: true,
                optionalBadgeText: shouldShowPIRNewBadge ? UserText.settingsItemNewBadge : nil
            )
            .onAppear {
                settingsViewModel.storeNewBadgeFirstImpressionDateIfNeeded(for: .personalInformationRemoval)
            }
        }

        if subscriptionFeatures.contains(.paidAIChat) {
            SettingsCellView(
                label: UserText.settingsSubscriptionAiChatTitle,
                image: Image(uiImage: DesignSystemImages.Color.Size24.paidAiChat),
                statusIndicator: StatusIndicatorView(status: .off),
                isGreyedOut: true
            )
        }

        if subscriptionFeatures.contains(.identityTheftRestoration) || subscriptionFeatures.contains(.identityTheftRestorationGlobal) {
            SettingsCellView(
                label: UserText.settingsPProITRTitle,
                image: Image(uiImage: DesignSystemImages.Color.Size24.identityTheftRestoration),
                statusIndicator: StatusIndicatorView(status: .off),
                isGreyedOut: true
            )
        }
    }

    @ViewBuilder
    private var subscriptionExpiredView: some View {
        disabledFeaturesView

        // Renew Subscription (Expired)
        let settingsView = SubscriptionSettingsViewV2(configuration: SubscriptionSettingsViewConfiguration.expired,
                                                      viewModel: SubscriptionSettingsViewModel(onboardingKeyValueStore: settingsViewModel.keyValueStore, userScriptsDependencies: settingsViewModel.userScriptsDependencies),
                                                      settingsViewModel: settingsViewModel,
                                                      viewPlans: {
            subscriptionNavigationCoordinator.shouldPushSubscriptionWebView = true
        })
            .environmentObject(subscriptionNavigationCoordinator)
        NavigationLink(destination: settingsView) {
            SettingsCellView(
                label: UserText.settingsPProManageSubscription,
                subtitle: UserText.settingsPProSubscriptionExpiredTitle,
                image: Image(uiImage: DesignSystemImages.Color.Size24.subscription),
                accessory: .image(Image(uiImage: DesignSystemImages.Glyphs.Size16.exclamationRecolorable))
            )
        }
    }

    @ViewBuilder
    private var subscribeWithWinBackOfferView: some View {
        Group {
        disabledFeaturesView
            // Subscribe with Win-back offer
            let settingsView = SubscriptionSettingsViewV2(configuration: SubscriptionSettingsViewConfiguration.expired,
                                                          viewModel: SubscriptionSettingsViewModel(onboardingKeyValueStore: settingsViewModel.keyValueStore, userScriptsDependencies: settingsViewModel.userScriptsDependencies),
                                                          settingsViewModel: settingsViewModel,
                                                          takeWinBackOffer: {
                PixelKit.fire(Pixel.Event.subscriptionWinBackOfferSubscriptionSettingsCTAClicked)
                subscriptionNavigationCoordinator.redirectURLComponents = winBackURLComponents
                subscriptionNavigationCoordinator.shouldPushSubscriptionWebView = true
            }).onFirstAppear {
                PixelKit.fire(Pixel.Event.subscriptionWinBackOfferSubscriptionSettingsShown)
            }
                .environmentObject(subscriptionNavigationCoordinator)
            NavigationLink(destination: settingsView) {
                SettingsCellView(
                    label: UserText.settingsPProManageSubscription,
                    subtitle: UserText.winBackCampaignSubscriptionSettingsMenuLoggedOutSubtitle,
                    image: Image(uiImage: DesignSystemImages.Color.Size24.subscription),
                    shouldShowWinBackOffer: true
                )
            }
        }
        .onFirstAppear {
            PixelKit.fire(Pixel.Event.subscriptionWinBackOfferSettingsLoggedInOfferShown)
        }
    }

    @ViewBuilder
    private var missingSubscriptionOrEntitlementsView: some View {
        disabledFeaturesView

        // Renew Subscription (Expired)
        let settingsView = SubscriptionSettingsViewV2(configuration: SubscriptionSettingsViewConfiguration.activating,
                                                      viewModel: SubscriptionSettingsViewModel(onboardingKeyValueStore: settingsViewModel.keyValueStore, userScriptsDependencies: settingsViewModel.userScriptsDependencies),
                                                      settingsViewModel: settingsViewModel,
                                                      viewPlans: {
            subscriptionNavigationCoordinator.shouldPushSubscriptionWebView = true
        })
            .environmentObject(subscriptionNavigationCoordinator)
        NavigationLink(destination: settingsView) {
            SettingsCellView(
                label: UserText.settingsPProManageSubscription,
                subtitle: UserText.settingsPProActivating,
                image: Image(uiImage: DesignSystemImages.Color.Size24.subscription)
            )
        }
    }

    @ViewBuilder
    private var subscriptionDetailsView: some View {
        let subscriptionFeatures = settingsViewModel.state.subscription.subscriptionFeatures
        let userEntitlements = settingsViewModel.state.subscription.entitlements

        if subscriptionFeatures.contains(.networkProtection) {
            let hasVPNEntitlement = userEntitlements.contains(.networkProtection)
            let isVPNConnected = settingsViewModel.state.networkProtectionConnected

            NavigationLink(
                destination: LazyView(NetworkProtectionRootView(source: .subscriptionSettings)),
                isActive: $isShowingVPN) {
                SettingsCellView(
                    label: UserText.settingsPProVPNTitle,
                    image: Image(uiImage: DesignSystemImages.Color.Size24.vpn),
                    statusIndicator: StatusIndicatorView(status: isVPNConnected ? .on : .off),
                    isGreyedOut: !hasVPNEntitlement
                )
            }
            .disabled(!hasVPNEntitlement)
        }

        if subscriptionFeatures.contains(.dataBrokerProtection) {
            let hasDBPEntitlement = userEntitlements.contains(.dataBrokerProtection)
            let shouldShowPIRNewBadge = settingsViewModel.shouldShowNewBadge(for: .personalInformationRemoval)
            var statusIndicator: StatusIndicator? = hasDBPEntitlement ? settingsViewModel.dbpProfileStatusIndicator : .off

            let destination: LazyView<AnyView> = {
                if settingsViewModel.isPIREnabled, let vcProvider = settingsViewModel.dataBrokerProtectionViewControllerProvider {
                    return LazyView(AnyView(DataBrokerProtectionViewControllerRepresentation(dbpViewControllerProvider: vcProvider)
                        .edgesIgnoringSafeArea(.bottom)))
                } else {
                    statusIndicator = .on
                    return LazyView(AnyView(SubscriptionPIRMoveToDesktopView()))
                }
            }()

            NavigationLink(destination: destination, isActive: $isShowingDBP) {
                SettingsCellView(
                    label: UserText.settingsPProDBPTitle,
                    image: Image(uiImage: DesignSystemImages.Color.Size24.identityBlockedPIR),
                    statusIndicator: statusIndicator.map { StatusIndicatorView(status: $0) },
                    isGreyedOut: !hasDBPEntitlement,
                    optionalBadgeText: shouldShowPIRNewBadge ? UserText.settingsItemNewBadge : nil
                )
            }
            .disabled(!hasDBPEntitlement)
            .onAppear {
                settingsViewModel.storeNewBadgeFirstImpressionDateIfNeeded(for: .personalInformationRemoval)
            }
        }

        if subscriptionFeatures.contains(.paidAIChat) {
            let hasAIChatEntitlement = userEntitlements.contains(.paidAIChat)

            NavigationLink(destination: LazyView(SubscriptionAIChatView(viewModel: settingsViewModel)), isActive: $isShowingPaidAIChat) {
                SettingsCellView(
                    label: UserText.settingsSubscriptionAiChatTitle,
                    image: Image(uiImage: DesignSystemImages.Color.Size24.paidAiChat),
                    statusIndicator: StatusIndicatorView(status: (hasAIChatEntitlement && settingsViewModel.isAIChatEnabled) ? .on : .off),
                    isGreyedOut: !hasAIChatEntitlement
                )
            }
            .disabled(!hasAIChatEntitlement)
        }

        if subscriptionFeatures.contains(.identityTheftRestoration) || subscriptionFeatures.contains(.identityTheftRestorationGlobal) {
            let hasITREntitlement = userEntitlements.contains(.identityTheftRestoration) || userEntitlements.contains(.identityTheftRestorationGlobal)

            let model = SubscriptionITPViewModel(subscriptionManager: AppDependencyProvider.shared.subscriptionManager,
                                                 userScriptsDependencies: settingsViewModel.userScriptsDependencies,
                                                 isInternalUser: AppDependencyProvider.shared.internalUserDecider.isInternalUser,
                                                 featureFlagger: settingsViewModel.featureFlagger)
            NavigationLink(destination: LazyView(SubscriptionITPView(viewModel: model)), isActive: $isShowingITP) {
                SettingsCellView(
                    label: UserText.settingsPProITRTitle,
                    image: Image(uiImage: DesignSystemImages.Color.Size24.identityTheftRestoration),
                    statusIndicator: StatusIndicatorView(status: hasITREntitlement ? .on : .off),
                    isGreyedOut: !hasITREntitlement
                )
            }
            .disabled(!hasITREntitlement)
        }

        // Subscriber Offers. Reached from here rather than from the Subscription Settings page so the
        // acquisition entry point is not a click deeper, matching the other platforms. Free trials are
        // active subscriptions, so this branch already covers "subscribers, full and trial".
        if settingsViewModel.isSubscriberOffersEnabled {
            SettingsCellView(label: UserText.settingsPProSubscriberOffersTitle,
                             image: Image(.subscriptionGift),
                             action: { settingsViewModel.openSubscriberOffers() },
                             webLinkIndicator: true,
                             isButton: true,
                             optionalBadgeText: settingsViewModel.shouldShowSubscriberOffersNewBadge ? UserText.settingsItemNewBadge : nil)
        }

        let isActiveTrialOffer = settingsViewModel.state.subscription.isActiveTrialOffer
        let configuration: SubscriptionSettingsViewConfiguration = isActiveTrialOffer ? .trial : .subscribed
        NavigationLink(destination: LazyView(SubscriptionSettingsViewV2(configuration: configuration,
                                                                        viewModel: SubscriptionSettingsViewModel(onboardingKeyValueStore: settingsViewModel.keyValueStore, userScriptsDependencies: settingsViewModel.userScriptsDependencies),
                                                                        settingsViewModel: settingsViewModel))
            .environmentObject(subscriptionNavigationCoordinator)
        ) {
            SettingsCustomCell(content: { manageSubscriptionView })
        }
    }
        
    /// Debug-only notice, shown to internal users while the debug menu replaces the real subscription state.
    private func simulatedStateNotice(_ simulatedState: SimulatedSubscriptionState) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "⚠️ Simulated subscription state")
                .daxBodyBold()
            Text(verbatim: "\(simulatedState.title). This is not the real subscription. Remove it in Debug > Subscription.")
                .daxFootnoteRegular()
        }
        .foregroundColor(Color(designSystemColor: .textPrimary))
        .padding(.vertical, 4)
        .listRowBackground(Color(designSystemColor: .alertYellow).opacity(0.3))
    }

    var body: some View {
        Group {
            if isShowingSubscription {
                let isSignedIn = settingsViewModel.state.subscription.isSignedIn
                let hasSubscription = settingsViewModel.state.subscription.hasSubscription
                let hasActiveSubscription = settingsViewModel.state.subscription.hasActiveSubscription
                let hasAnyEntitlements = !settingsViewModel.state.subscription.entitlements.isEmpty
                let isWinBackEligible = settingsViewModel.state.subscription.isWinBackEligible

                let footerLink = Link(UserText.settingsPProSectionFooter,
                                      destination: ViewConstants.privacyPolicyURL)
                    .daxFootnoteRegular().accentColor(Color.init(designSystemColor: .accentPrimary))

                Section(header: Text(UserText.settingsSubscriptionSection),
                        footer: !isSignedIn ? footerLink : nil
                ) {
                    if let simulatedState = settingsViewModel.state.subscription.simulatedState {
                        simulatedStateNotice(simulatedState)
                    }


                    switch (isSignedIn, hasSubscription, hasActiveSubscription, hasAnyEntitlements) {

                    // Signed out, Eligible for Win-back offer
                    case (false, _, _, _) where isWinBackEligible:
                        resubscribeWithWinbackOfferView

                    // Signed out
                    case (false, _, _, _):
                        purchaseSubscriptionView

                    // Signed In, Subscription Missing
                    case (true, false, _, _):
                        missingSubscriptionOrEntitlementsView

                    // Subscription Expired, Eligible for Win-back offer
                    case (true, true, false, _) where isWinBackEligible:
                        subscribeWithWinBackOfferView

                    // Signed In, Subscription Present & Not Active
                    case (true, true, false, _):
                        subscriptionExpiredView

                    // Signed in, Subscription Present & Active, Missing Entitlements
                    case (true, true, true, false):
                        missingSubscriptionOrEntitlementsView

                    // Signed in, Subscription Present & Active, Valid entitlements
                    case (true, true, true, true):
                        subscriptionDetailsView
                    }
                }
            }

            if shouldShowFreemiumPIRSettingsEntryPoint {
                Section {
                    freemiumPIRSettingsEntryPointRows
                }
                .onFirstAppear {
                    PixelKit.fire(Pixel.Event.freemiumPIRSettingsEntryPointImpression)
                }
            }
        }
        .onReceive(subscriptionNavigationCoordinator.$shouldPopToAppSettings) { shouldDismiss in
            if shouldDismiss {
                isShowingRestoreFlow = false
                isShowingDBP = false
                subscriptionNavigationCoordinator.shouldPushSubscriptionWebView = false
            }
        }
        .onReceive(settingsViewModel.$state) { state in
            isShowingSubscription = (state.subscription.isSignedIn || state.subscription.hasAppStoreProductsAvailable)
        }
    }
}

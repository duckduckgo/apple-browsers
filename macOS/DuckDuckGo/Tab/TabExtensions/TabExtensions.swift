//
//  TabExtensions.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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

import AppKit
import AppUpdaterShared
import AutoconsentStats
import BrowserServicesKit
import Combine
import Common
import FoundationExtensions
import ContentBlocking
import EventHub
import Foundation
import History
import MaliciousSiteProtection
import PrivacyConfig
import PrivacyDashboard
import SpecialErrorPages
import WebExtensions
import WebKit

/**
 Tab Extensions should conform to TabExtension protocol
 To access an extension from other places you need to define its Public Protocol and extend `TabExtensions` using `resolve(ExtensionClass.self)` to get the extension:
```
    class MyTabExtension {
      fileprivate var featureModel: FeatureModel
    }

    protocol MyExtensionPublicProtocol {
      var publicVar { get }
    }

    extension MyTabExtension: TabExtension, MyExtensionPublicProtocol {
      func getPublicProtocol() -> MyExtensionPublicProtocol { self }
    }

    extension TabExtensions {
      var myFeature: MyExtensionPublicProtocol? {
        extensions.resolve(MyTabExtension.self)
      }
    }
 ```
 **/
protocol TabExtension {
    associatedtype PublicProtocol
    func getPublicProtocol() -> PublicProtocol
}
extension TabExtension {
    static var publicProtocolType: Any.Type {
        PublicProtocol.self
    }
}

// Implement these methods for Extension State Restoration
protocol NSCodingExtension: TabExtension {
    func encode(using coder: NSCoder)
    func awakeAfter(using decoder: NSCoder)
}

// Define dependencies used to instantiate TabExtensions here:
protocol TabExtensionDependencies {
    var privacyFeatures: PrivacyFeaturesProtocol { get }
    var workspace: Workspace { get }
    var historyCoordinating: HistoryCoordinating { get }
    var downloadManager: FileDownloadManagerProtocol { get }
    var downloadsPreferences: DownloadsPreferences { get }
    var cbaTimeReporter: ContentBlockingAssetsCompilationTimeReporter? { get }
    var duckPlayer: DuckPlayer { get }
    var certificateTrustEvaluator: CertificateTrustEvaluating { get }
    var tunnelController: NetworkProtectionIPCTunnelController? { get }
    var maliciousSiteDetector: MaliciousSiteDetecting { get }
    var faviconManagement: FaviconManagement { get }
    var featureFlagger: FeatureFlagger { get }
    var contentScopeExperimentsManager: ContentScopeExperimentsManaging { get }
    var aiChatMenuConfiguration: AIChatMenuVisibilityConfigurable { get }
    var aiChatSessionStore: AIChatSessionStoring { get }
    var selectionToolsAvailability: AnyPublisher<SelectionToolsAvailability, Never> { get }
    var tabCrashAggregator: TabCrashAggregator { get }
    var tabsPreferences: TabsPreferences { get }
    var autoplayPreferences: AutoplayPreferences { get }
    var permissionManager: PermissionManagerProtocol { get }
    var webTrackingProtectionPreferences: WebTrackingProtectionPreferences { get }
    var eventHub: EventHubManaging { get }
    var webExtensionManagerProvider: @MainActor () -> WebExtensionManaging? { get }
    var webExtensionInitialLoadWaiterProvider: @MainActor () -> WebExtensionInitialLoadWaiter? { get }
    var extensionsAutofillDropdownPromoDelegate: ExtensionsPromoDelegate { get }
}

// swiftlint:disable:next large_tuple
typealias TabExtensionsBuilderArguments = (
    tabIdentifier: UInt64,
    tabID: String,
    isTabPinned: () -> Bool,
    isTabBurner: Bool,
    isTabLoadedInSidebar: Bool,
    isInPopUpWindow: () -> Bool,
    contentPublisher: AnyPublisher<Tab.TabContent, Never>,
    setContent: (Tab.TabContent) -> Void,
    closeTab: () -> Void,
    reportBrokenSite: (NSWindow?) -> Void,
    titlePublisher: AnyPublisher<String?, Never>,
    errorPublisher: AnyPublisher<WKError?, Never>,
    userScriptsPublisher: AnyPublisher<UserScripts?, Never>,
    updateController: (any UpdateController)?,
    inheritedAttribution: AdClickAttributionLogic.State?,
    userContentControllerFuture: Future<UserContentController, Never>,
    permissionModel: PermissionModel,
    webViewFuture: Future<WKWebView, Never>,
    interactionEventsPublisher: AnyPublisher<WebViewInteractionEvent, Never>,
    tabsPreferences: TabsPreferences,
    burnerMode: BurnerMode,
    urlProvider: () -> URL?,
    createChildTab: (WKWebViewConfiguration?, SecurityOrigin?, NewWindowPolicy) -> Tab?,
    presentTab: (Tab, NewWindowPolicy) -> Void,
    newWindowPolicyDecisionMakers: () -> [NewWindowPolicyDecisionMaking]?
)

extension TabExtensionsBuilder {

    /// Instantiate `TabExtension`-s for App builds here
    /// use add { return SomeTabExtensions() } to register Tab Extensions
    /// assign a result of add { .. } to a variable to use the registered Extensions for providing dependencies to other extensions
    /// ` add { MySimpleExtension() }
    /// ` let myPublishingExtension = add { MyPublishingExtension() }
    /// ` add { MyOtherExtension(with: myExtension.resultPublisher) }
    /// Note: Extensions with state restoration support should conform to `NSCodingExtension`
    @MainActor
    mutating func registerExtensions(with args: TabExtensionsBuilderArguments, dependencies: TabExtensionDependencies) {
        let userScripts = args.userScriptsPublisher
        let tabCrashSubject = PassthroughSubject<Void, Never>()

        let httpsUpgrade = add {
            HTTPSUpgradeTabExtension(httpsUpgrade: dependencies.privacyFeatures.httpsUpgrade)
        }

        let contentBlocking = add {
            ContentBlockingTabExtension(userContentControllerFuture: args.userContentControllerFuture,
                                        cbaTimeReporter: dependencies.cbaTimeReporter,
                                        privacyConfigurationManager: dependencies.privacyFeatures.contentBlocking.privacyConfigurationManager,
                                        trackerProtectionSubfeaturePublisher: userScripts.map(\.?.trackerProtectionSubfeature),
                                        tld: dependencies.privacyFeatures.contentBlocking.tld,
                                        contentBlockingManager: dependencies.privacyFeatures.contentBlocking.contentBlockingManager)
        }

        let specialErrorPageTabExtension = add {
            SpecialErrorPageTabExtension(webViewPublisher: args.webViewFuture,
                                         scriptsPublisher: userScripts.compactMap { $0 },
                                         closeTab: args.closeTab,
                                         maliciousSiteDetector: dependencies.maliciousSiteDetector,
                                         acceptsInsecureCertificates: LaunchOptionsHandler().acceptsInsecureCertificates)
        }

        add {
            PrivacyDashboardTabExtension(tabIdentifier: args.tabID,
                                         webExtensionManagerProvider: dependencies.webExtensionManagerProvider,
                                         webExtensionInitialLoadWaiterProvider: dependencies.webExtensionInitialLoadWaiterProvider,
                                         contentBlocking: dependencies.privacyFeatures.contentBlocking,
                                         certificateTrustEvaluator: dependencies.certificateTrustEvaluator,
                                         contentScopeExperimentsManager: dependencies.contentScopeExperimentsManager,
                                         autoconsentUserScriptPublisher: userScripts.map(\.?.autoconsentUserScript),
                                         contentScopeUserScriptPublisher: userScripts.map(\.?.contentScopeUserScript),
                                         didUpgradeToHttpsPublisher: httpsUpgrade.didUpgradeToHttpsPublisher,
                                         trackersPublisher: contentBlocking.trackersPublisher,
                                         webViewPublisher: args.webViewFuture,
                                         tabCrashPublisher: tabCrashSubject,
                                         maliciousSiteProtectionStateProvider: { specialErrorPageTabExtension.state })
        }

        add {
            BrokenSiteInfoTabExtension(contentPublisher: args.contentPublisher,
                                       webViewPublisher: args.webViewFuture,
                                       contentScopeUserScriptPublisher: userScripts.compactMap(\.?.contentScopeUserScriptIsolated))
        }

        add {
            FavoriteClickedTabExtension(contentPublisher: args.contentPublisher, metric: FavoriteClickedExperimentMetric())
        }

        add {
            PageSignalsTabExtension(webViewPublisher: args.webViewFuture,
                                    tld: dependencies.privacyFeatures.contentBlocking.tld)
        }

        if dependencies.featureFlagger.isFeatureOn(.webNotifications) {
            add {
                WebNotificationsTabExtension(
                    tabUUID: args.tabID,
                    contentScopeUserScriptPublisher: userScripts.compactMap(\.?.contentScopeUserScript),
                    webViewPublisher: args.webViewFuture,
                    permissionModel: args.permissionModel
                )
            }
        }

        add {
            AdClickAttributionTabExtension(inheritedAttribution: args.inheritedAttribution,
                                           userContentControllerFuture: args.userContentControllerFuture,
                                           trackerInfoPublisher: contentBlocking.trackersPublisher.map { $0.request },
                                           trackerProtectionSubfeaturePublisher: userScripts.map(\.?.trackerProtectionSubfeature).eraseToAnyPublisher(),
                                           dependencies: dependencies.privacyFeatures.contentBlocking)
        }

        add {
            NavigationProtectionTabExtension(
                contentBlocking: dependencies.privacyFeatures.contentBlocking,
                webTrackingProtectionPreferences: dependencies.webTrackingProtectionPreferences,
                featureFlagger: dependencies.featureFlagger
            )

        }

        add {
            AutoplayPolicyTabExtension(
                autoplayPreferences: dependencies.autoplayPreferences,
                permissionManager: dependencies.permissionManager,
                privacyConfigurationManager: dependencies.privacyFeatures.contentBlocking.privacyConfigurationManager,
                telemetryScriptPublisher: userScripts.compactMap { $0 }
            )
        }

        add {
            AutofillTabExtension(autofillUserScriptPublisher: userScripts.map(\.?.autofillScript),
                                 privacyConfigurationManager: dependencies.privacyFeatures.contentBlocking.privacyConfigurationManager,
                                 webTrackingProtectionPreferences: dependencies.webTrackingProtectionPreferences,
                                 isBurner: args.isTabBurner,
                                 extensionsPromo: dependencies.extensionsAutofillDropdownPromoDelegate,
                                 webExtensionManager: dependencies.webExtensionManagerProvider)
        }
        let selectionTools = add {
            SelectionToolsTabExtension(subfeaturePublisher: userScripts.map(\.?.selectionToolsSubfeature),
                                       availabilityPublisher: dependencies.selectionToolsAvailability,
                                       contentPublisher: args.contentPublisher,
                                       webViewPublisher: args.webViewFuture)
        }
        add {
            ContextMenuManager(contextMenuSubfeaturePublisher: userScripts.map(\.?.contextMenuSubfeature),
                               contentPublisher: args.contentPublisher,
                               tabsPreferences: dependencies.tabsPreferences,
                               isLoadedInSidebar: args.isTabLoadedInSidebar,
                               internalUserDecider: dependencies.featureFlagger.internalUserDecider,
                               aiChatMenuConfiguration: dependencies.aiChatMenuConfiguration,
                               tld: dependencies.privacyFeatures.contentBlocking.tld,
                               selectionToolsAvailabilityPublisher: dependencies.selectionToolsAvailability,
                               selectionToolsEventPublisher: selectionTools.eventPublisher)
        }
        add {
            PopupHandlingTabExtension(tabsPreferences: args.tabsPreferences,
                                      burnerMode: args.burnerMode,
                                      permissionModel: args.permissionModel,
                                      createChildTab: args.createChildTab,
                                      presentTab: args.presentTab,
                                      newWindowPolicyDecisionMakers: args.newWindowPolicyDecisionMakers,
                                      featureFlagger: dependencies.featureFlagger,
                                      popupBlockingConfig: DefaultPopupBlockingConfiguration(privacyConfigurationManager: dependencies.privacyFeatures.contentBlocking.privacyConfigurationManager),
                                      tld: dependencies.privacyFeatures.contentBlocking.tld,
                                      interactionEventsPublisher: args.interactionEventsPublisher,
                                      isTabPinned: args.isTabPinned,
                                      isBurner: args.isTabBurner,
                                      isInPopUpWindow: args.isInPopUpWindow)
        }
        add {
            HoveredLinkTabExtension(hoverUserScriptPublisher: userScripts.map(\.?.hoverUserScript))
        }
        add {
            FindInPageTabExtension()
        }
        if args.isTabBurner {
            add {
                SubscriptionPromoTabExtension()
            }
        }
        add {
            DownloadsTabExtension(downloadManager: dependencies.downloadManager,
                                  downloadsPreferences: dependencies.downloadsPreferences,
                                  isBurner: args.isTabBurner)
        }
        add {
            TabSnapshotExtension(webViewPublisher: args.webViewFuture,
                                 contentPublisher: args.contentPublisher,
                                 interactionEventsPublisher: args.interactionEventsPublisher,
                                 isBurner: args.isTabBurner)
        }
        add {
            SearchNonexistentDomainNavigationResponder(tld: dependencies.privacyFeatures.contentBlocking.tld, contentPublisher: args.contentPublisher, setContent: args.setContent)
        }

        add {
            AutoconsentTabExtension(scriptsPublisher: userScripts.compactMap { $0 })
        }

        let isCapturingHistory = !args.isTabBurner && !args.isTabLoadedInSidebar
        add {
            HistoryTabExtension(isCapturingHistory: isCapturingHistory,
                                historyCoordinating: dependencies.historyCoordinating,
                                trackersPublisher: contentBlocking.trackersPublisher,
                                urlPublisher: args.contentPublisher.map { content in content.displaysContentInWebView ? content.urlForWebView : nil },
                                titlePublisher: args.titlePublisher,
                                scriptsPublisher: userScripts.compactMap { $0 },
                                webViewPublisher: args.webViewFuture)
        }
        add {
            PrivacyStatsTabExtension(
                trackersPublisher: contentBlocking.trackersPublisher,
                trackerDataProvider: PrivacyStatsTrackerDataProvider(contentBlocking: dependencies.privacyFeatures.contentBlocking)
            )
        }
        add {
            ExternalAppSchemeHandler(workspace: dependencies.workspace, permissionModel: args.permissionModel, contentPublisher: args.contentPublisher)
        }

        let duckPlayerOnboardingDecider = DefaultDuckPlayerOnboardingDecider(preferences: dependencies.duckPlayer.preferences)
        add {
            DuckPlayerTabExtension(duckPlayer: dependencies.duckPlayer,
                                   isBurner: args.isTabBurner,
                                   scriptsPublisher: userScripts.compactMap { $0 },
                                   webViewPublisher: args.webViewFuture,
                                   tabsPreferences: dependencies.tabsPreferences,
                                   onboardingDecider: duckPlayerOnboardingDecider)
        }

        add {
            AIChatTabExtension(scriptsPublisher: userScripts.compactMap { $0 },
                               webViewPublisher: args.webViewFuture,
                               contentPublisher: args.contentPublisher,
                               isLoadedInSidebar: args.isTabLoadedInSidebar,
                               isTabBurner: args.isTabBurner,
                               burnerMode: args.burnerMode,
                               tabsPreferences: dependencies.tabsPreferences)
        }

        add {
            PageContextTabExtension(scriptsPublisher: userScripts.compactMap { $0 },
                                    webViewPublisher: args.webViewFuture,
                                    contentPublisher: args.contentPublisher,
                                    tabID: args.tabID,
                                    featureFlagger: dependencies.featureFlagger,
                                    privacyConfigurationManager: dependencies.privacyFeatures.contentBlocking.privacyConfigurationManager,
                                    extractionPixelHandler: PageContextExtractionPixelHandler(),
                                    aiChatSessionStore: dependencies.aiChatSessionStore,
                                    aiChatMenuConfiguration: dependencies.aiChatMenuConfiguration,
                                    isLoadedInSidebar: args.isTabLoadedInSidebar,
                                    faviconManagement: dependencies.faviconManagement,
                                    linkedPageLoader: LinkedPageContextLoader(burnerMode: args.burnerMode,
                                                                              contentBlocking: dependencies.privacyFeatures.contentBlocking,
                                                                              httpsUpgrade: dependencies.privacyFeatures.httpsUpgrade,
                                                                              maliciousSiteDetector: dependencies.maliciousSiteDetector,
                                                                              isGPCEnabled: { [webTrackingProtectionPreferences = dependencies.webTrackingProtectionPreferences] in
                                                                                  webTrackingProtectionPreferences.isGPCEnabled
                                                                              },
                                                                              featureFlagger: dependencies.featureFlagger))
        }

        add {
            FaviconsTabExtension(scriptsPublisher: userScripts.compactMap { $0 },
                                 contentPublisher: args.contentPublisher,
                                 faviconManagement: dependencies.faviconManagement)
        }

        add {
            TabCrashRecoveryExtension(
                featureFlagger: dependencies.featureFlagger,
                contentPublisher: args.contentPublisher,
                webViewPublisher: args.webViewFuture,
                webViewErrorPublisher: args.errorPublisher,
                onTabCrash: { tabCrashSubject.send() },
                reportBrokenSite: args.reportBrokenSite,
                tabCrashAggregator: dependencies.tabCrashAggregator
            )
        }

        add {
            SubscriptionTabExtension(scriptsPublisher: userScripts.compactMap { $0 }, webViewPublisher: args.webViewFuture)
        }

        if #available(macOS 15.4, *) {
            add {
                ChromeWebStoreTabExtension(
                    isFeatureEnabled: { [featureFlagger = dependencies.featureFlagger] in featureFlagger.isFeatureOn(.webExtensions) || featureFlagger.isFeatureOn(.webExtensionsInternal) },
                    scriptsPublisher: userScripts.compactMap { $0 },
                    webViewPublisher: args.webViewFuture
                )
            }
        }

        if let tunnelController = dependencies.tunnelController {
            add {
                NetworkProtectionControllerTabExtension(tunnelController: tunnelController)
            }
        }

        add {
            TabSuspensionExtension(
                tabID: args.tabID,
                webViewPublisher: args.webViewFuture.map { $0 as TabSuspensionWebViewChecking },
                contentPublisher: args.contentPublisher,
                scriptsPublisher: userScripts.compactMap { $0 },
                featureFlagger: dependencies.featureFlagger,
                aiChatSessionStore: dependencies.aiChatSessionStore,
                privacyConfigurationManager: dependencies.privacyFeatures.contentBlocking.privacyConfigurationManager,
                tld: dependencies.privacyFeatures.contentBlocking.tld,
                isTabPinned: args.isTabPinned
            )
        }

        add {
            EventHubTabExtension(
                tabID: args.tabID,
                eventHub: dependencies.eventHub,
                contentScopeUserScriptPublisher: userScripts.compactMap(\.?.contentScopeUserScriptIsolated)
            )
        }
    }

}

#if DEBUG
extension TestTabExtensionsBuilder {

    /// Used by default for Tab instantiation if not provided in Tab(... extensionsBuilder: TestTabExtensionsBuilder([HistoryTabExtension.self])
    static var shared: TestTabExtensionsBuilder = .default

    static let `default` = TestTabExtensionsBuilder(overrideExtensions: TestTabExtensionsBuilder.overrideExtensions, [
        // FindInPageTabExtension.self, HistoryTabExtension.self, ... - add TabExtensions here to be loaded by default for ALL Unit Tests
    ])

    // override Tab Extensions initialisation registered in TabExtensionsBuilder.registerExtensions for Unit Tests
    func overrideExtensions(with args: TabExtensionsBuilderArguments, dependencies: TabExtensionDependencies) {
        /** ```
         let contentBlocking = override {
         ContentBlockingTabExtension(cbaTimeReporter: nil)
         }
         override {
         HistoryTabExtension(trackersPublisher: contentBlocking.trackersPublisher)
         }
         ...
         */

    }

}
#endif

//
//  AppDependencies.swift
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

import HangMetrics
import BrowserServicesKit
import PrivacyConfig

struct AppDependencies {

    let startupFailureInstrumentation: any StartupFailureInstrumentation
    let mainCoordinator: MainCoordinator
    let services: AppServices
    let launchTaskManager: LaunchTaskManager
    let launchSourceManager: LaunchSourceManaging
    let aiChatSettings: AIChatSettings
    let featureFlagger: FeatureFlagger
    let voiceSearchHelper: VoiceSearchHelperProtocol
    let appSettings: AppSettings
    let backgroundTaskManager: BackgroundTaskManager
    let idleReturnEligibilityManager: IdleReturnEligibilityManaging
    let idleReturnEvaluator: IdleReturnEvaluating

}

struct AppServices {

#if DEBUG
    let debugOptionsServer = DebugOptionsServer()
#endif

    let mainMenuService: MainMenuService
    let contentBlockingService: ContentBlockingService
    let syncService: SyncService
    let vpnService: VPNService
    let dbpService: DBPService
    let autofillService: AutofillService
    let remoteMessagingService: RemoteMessagingService
    let configurationService: RemoteConfigurationService
    let reportingService: ReportingService
    let subscriptionService: SubscriptionService
    let crashCollectionService: CrashCollectionService
    let launchTimeMetricsService: LaunchTimeMetricsService
    let hangMetricsService: HangMetricsService
    let maliciousSiteProtectionService: MaliciousSiteProtectionService
    let segmentSkipPrefixListService: SegmentSkipPrefixListService
    let statisticsService: StatisticsService
    let keyValueFileStoreService: AppKeyValueFileStoreService
    let defaultBrowserPromptService: DefaultBrowserPromptService
    let winBackOfferService: WinBackOfferService
    let systemSettingsPiPTutorialService: SystemSettingsPiPTutorialService
    let inactivityNotificationSchedulerService: InactivityNotificationSchedulerService
    let wideEventService: WideEventService
    let aiChatService: AIChatService
    let applicationShortcutItemsService: ApplicationShortcutItemsService
    let eventHubService: EventHubService
    let searchCountMonitor: SearchCountMonitor
    let atRiskSegmentMonitor: AtRiskSegmentMonitor

}

struct SceneDependencies {

    let screenshotService: ScreenshotService
    let authenticationService: AuthenticationService
    let autoClearService: AutoClearService

}

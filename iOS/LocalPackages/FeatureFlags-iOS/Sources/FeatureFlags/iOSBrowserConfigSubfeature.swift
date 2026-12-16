//
//  iOSBrowserConfigSubfeature.swift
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

import PrivacyConfig

public enum iOSBrowserConfigSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature {
        .iOSBrowserConfig
    }

    // Demonstrative case for default value. Remove once a real-world feature is added
    case intentionallyLocalOnlySubfeatureForTests

    case widgetReporting

    /// Remotely control daily Duo usage reporting with delayed sending and randomized timestamps.
    /// https://app.asana.com/1/137249556945/project/392891325557410/task/1218733091540132?focus=true
    case iPhoneDuoLaunchReporting

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221029901228880
    case atRiskSearchCount

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221162912801432
    case atRiskSegments

    // Local inactivity provisional notifications delivered to Notification Center.
    // https://app.asana.com/1/137249556945/project/72649045549333/task/1211003501974970?focus=true
    case inactivityNotification

    /// https://app.asana.com/1/137249556945/project/715106103902962/task/1210997282929955?focus=true
    case unifiedURLPredictor

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220345796572420
    case debounceLogic2026

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1211660503405838?focus=true
    case forgetAllInSettings

    /// https://app.asana.com/1/137249556945/project/481882893211075/task/1212057154681076?focus=true
    case productTelemetrySurfaceUsage

    ///  https://app.asana.com/1/137249556945/project/414709148257752/task/1212395110448661?focus=true
    case appRatingPrompt

    /// https://app.asana.com/1/137249556945/project/1206329551987282/task/1212238464901412?focus=true
    case showWhatsNewPromptOnDemand

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212875994217788?focus=true
    case genericBackgroundTask

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217125840097313?focus=true
    case tabTerminationErrorPage

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217244101759199?focus=true
    case tabEvictionOnMemoryWarning

    /// Kill switch for the web content freeze pixels.
    /// https://app.asana.com/1/137249556945/project/414709148257752/task/1219446662051332
    case webContentFreezeTelemetry

    /// When a tab's terminations reach the error page's `terminationCount`, reload it once with only essential user scripts
    /// in subframes before showing the error page.
    /// https://app.asana.com/1/137249556945/task/1220371387171552
    case tabTerminationReducedReload

    /// https://app.asana.com/1/137249556945/project/1203108348835387/task/1220868242347249?focus=true
    case startupFailureMetrics

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217244101759205?focus=true
    case tabLRUEviction

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212835969125260
    case browsingMenuSheetEnabledByDefault

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213336304802675
    case showNTPAfterIdleReturn

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218112848073763?focus=true
    case appRatingPromptCoordination

    /// Skips launch modals when the user comes back soon after leaving. Setting: `minTimeAwaySeconds`.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221393140624580
    case skipPromosOnQuickReturn

    case crashReportOptInStatusResetting

    case screenTimeCleaning

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215448831345663?focus=true
    case bottomBarViewportFixedElementsWorkaround

    /// https://app.asana.com/1/137249556945/project/414709148257752/task/1217605270508341
    case elementFullscreen

    /// https://app.asana.com/1/137249556945/task/1213314048601761
    case fireMode

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213965646075290
    case fireButtonRefinements

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220050958443794?focus=true
    case slideToDelete

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220715153853051
    case fireSheetSettingsButton

    /// https://app.asana.com/1/137249556945/project/392891325557410/task/1212828713075939?focus=true
    case omniBarLongPressMenu

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1214797978179697?focus=true
    case customProductPageDuckAiChat

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215151176422651?focus=true
    case customProductPageDuckAiOnboardingFlow

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221423154484928
    case onboardingReinstallerQuickSetup

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220296514602367
    case contextualOnboardingTimeLimit

    /// Gate the default-to-NTP-after-idle behavior for existing iPhone users behind a remote flag.
    /// https://app.asana.com/1/137249556945/project/1204186595873227/task/1214830562427843
    case defaultExistingIPhoneUsersToNewTabAfterIdle

    case customizeNTPIcons

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215169783702336
    case walletPassDownload

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215359554019438?focus=true
    case floatingUIiOS26

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219073007936638?focus=true
    case floatingUIiOS27

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220969131024441
    case floatingUIWebViewportInset

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221330647188229?focus=true
    case hideToolbarsMenuItem

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221330647188208?focus=true
    case toolbarRevealTelemetry

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220300732211487
    case duckAIAndInputLiquidGlass

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219784549064543?focus=true
    case legacyFindInPage

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220385578839193?focus=true
    case legacyFindInPageUIWithSystemFindEngine

    /// Container transform when a new tab opens.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220324835587117
    case newTabTransition

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217276406422603?focus=true
    case newTabPageSessionInstrumentation

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1218145365492985
    case duckAISessionWideEvent

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217645779581965
    case newTabPageRedesign

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217645779581965
    case newTabPageRedesignNewUsers

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219073365875860
    case pageSignals

    /// Declared Age Range: age signal request
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220879781552636
    case declaredAgeRange

    /// https://app.asana.com/1/137249556945/project/481882893211075/task/1219652686297425
    case deferredMemoryCacheDelete

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220203462696863
    case idleReturnNewTabPageAtLaunch

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220301490819843
    case idleReturnNewTabPageOnForeground

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221007409265996
    case deferInitialViewUntilForeground

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220873927852212
    case idleReturnLaunchWaitProtection

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220262683074513
    case launchBackgroundTask

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220874250279358
    case hardwareKeyboardMonitoring

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221121092766271
    case downloadsCountBadge

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220953480589673
    case blankFrameOptimizations

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221098910334200
    case compactBottomAddressBarSpacing

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221089270250297
    case backgroundTabPreviews

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221330688003504
    case iPadHomeButton

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221483860721465
    case offlineGames
}

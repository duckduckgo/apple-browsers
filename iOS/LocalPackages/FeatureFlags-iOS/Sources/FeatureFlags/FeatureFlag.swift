//
//  FeatureFlag.swift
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

import Foundation
import PrivacyConfig

public enum FeatureFlag: String {
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866605041091
    case sync

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866709124077
    case autofillCredentialInjecting

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866466776981
    case autofillCredentialsSaving

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866465652865
    case autofillInlineIconCredentials

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866709604162
    case autofillAccessCredentialManagement

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866608422170
    case autofillPasswordGeneration

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866465600921
    case autofillOnByDefault

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866709799446
    case autofillFailureReporting

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866466892257
    case autofillOnForExistingUsers

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866464342535
    case autofillUnknownUsernameCategorization

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866467356751
    case autofillPartialFormSaves

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866603305287
    case autofillCreditCards

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866609047656
    case autofillCreditCardsOnByDefault

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866710362491
    case autocompleteAttributeSupport

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866467693551
    case inputFocusApi

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866467140007
    case incontextSignup

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866710317371
    case autoconsentOnByDefault

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1214554020534806
    case heuristicAction

    /// Autoconsent heuristic hit-testing: probe the viewport with elementFromPoint before the DOM walk
    /// to find cookie popups that aren't fixed, sticky or dialog-like.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220464829991571
    case heuristicHitTest

    /// Autoconsent popup mutation observer: while checking whether a popup is open, also wait for DOM changes
    /// so that popups that render late are found.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220498404318813
    case popupMutationObserver

    /// Cookie Pop-up Protection opt-in dialog
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1216209826654865?focus=true
    case cookiePopupOptInDialog

    // Duckplayer 'Web based' UI
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866609457246
    case duckPlayer

    // Open Duckplayer in a new tab for 'Web based' UI
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866710727484
    case duckPlayerOpenInNewTab

    /// Duckplayer 'Native' UI
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866710146121
    case duckPlayerNativeUI


    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866468307995
    case syncPromotionBookmarks

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866468401462
    case syncPromotionPasswords

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866711364768
    case autofillSurveys

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866711151217
    case adAttributionReporting

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212258549430653
    case dbpForegroundRunningOnAppActive

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1213433655862033?focus=true
    case dbpContinuedProcessing

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1214085808544002
    case dbpFreemiumPIR

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219955912780435
    case dbpCustomWebViewUserAgent

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212843034975366
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221377067904128
    case dbpOptOutRetryError96Hours

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217396600005661
    case dbpExtractedProfileRefresh

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220132297723303
    case dbpEmailOptOut

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866706505415
    case syncSeamlessAccountSwitching

    /// Feature flag to enable / disable phishing and malware protection
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866465175262
    case maliciousSiteProtection

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866711861627
    case scamSiteProtection

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866712841283
    case privacyProOnboardingPromotion

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218354517064977
    case performanceOptimizedPaywalls

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218699650746472
    case partnershipsHub

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219771272198496
    case authBackupToken

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220932925742163
    case authBackgroundTokenRefresh

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213569392605475
    case subscriptionPromoForReinstallers

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215316109166260?focus=true
    case subscriptionExpirationReminderNotification

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1214798984829406
    case subscriptionPromoForExistingUsers

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218770045835674
    case subscriptionConcurrentExperiments

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218291758637477
    case subscriptionOnboardingFreeTrialsOct2026

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218291758637484
    case subscriptionOnboardingPaidSubsOct2026

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220431399917248
    case subscriptionOnboardingFreeTrialsNov2026

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220431399917256
    case subscriptionOnboardingPaidSubsNov2026

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219907744895168
    case subscriptionCancellationFlow

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221291923595743
    case subscriptionUndoCancellation

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221390971820150
    case subscriptionUndoCancellationRetry

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220034712448602
    case stripeInternationalSubscriptionWithdrawal

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866464085187
    case syncSetupBarcodeIsUrlBased

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220874982186940
    case syncPairingUrl

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866611816519
    case canScanUrlBasedSyncSetupBarcodes

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866470360367
    case autofillPasswordVariantCategorization

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866609800953
    case canInterceptSyncSetupUrls

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866470664073
    case exchangeKeysToSyncWithAnotherDevice

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866612283363
    case aiChatKeepSession

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866607644644
    case canPromoteImportPasswordsInPasswordManagement

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866611615737
    case canPromoteImportPasswordsInBrowser

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866463389460
    /// Note: 'Failsafe' feature flag. See https://app.asana.com/1/137249556945/project/1202500774821704/task/1210572145398078?focus=true
    case supportsAlternateStripePaymentFlow

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220432678359933
    case stripeProductsByPlanCountry

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866611730044
    case personalInformationRemoval

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866712516861
    /// This is off by default.  We can turn it on to get daily pixels of users's widget usage for a short time.
    case widgetReporting

    /// Control daily Duo counts for app improvements, with randomized timestamps for privacy.
    /// https://app.asana.com/1/137249556945/project/392891325557410/task/1218733091540132?focus=true
    case iPhoneDuoLaunchReporting

    /// Enables storing daily DDG search counts for the at-risk user segments. Turning it off deletes them.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221029901228880
    case atRiskSearchCount

    /// At-risk user segments for the re-engagement prompt experiment; settings hold the segment thresholds.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221162912801432
    case atRiskSegments

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866469585479
    case daxEasterEggLogos

    /// Allows users to set an Easter egg logo as their permanent search icon
    case daxEasterEggPermanentLogo

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866471806081
    case showAIChatAddressBarChoiceScreen

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866714634010
    case newDeviceSyncPrompt

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212887107244162?focus=true
    case syncAutoRestore

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866468857577
    case winBackOffer

    /// https://app.asana.com/1/137249556945/project/1210594645229050/task/1211969445818393?focus=true
    case blackFridayCampaign

    ///  https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866712760360
    case syncCreditCards

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220345796572420
    case debounceLogic2026

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866713701189
    case vpnMenuItem

    /// Gates the "Strict routing" VPN toggle.
    case vpnStrictRoutingToggle

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866614199859
    case forgetAllInSettings

    /// macOS: https://app.asana.com/1/137249556945/project/1211834678943996/task/1212015252281641
    /// iOS: https://app.asana.com/1/137249556945/project/1211834678943996/task/1212015250423471
    case attributedMetrics

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1214336846806516?focus=true
    case onboardingDuckAIFlow

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221423154484928
    case onboardingReinstallerQuickSetup

    /// https://app.asana.com/1/137249556945/project/1142021229838617/task/1214846580751519
    case onboardingDuckAIQueryTrackersDemoExperiment

    /// https://app.asana.com/1/137249556945/project/1201141132935289/task/1210497696306780?focus=true
    case standaloneMigration

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1208824174611454?focus=true
    case autofillExtensionSettings
    case canPromoteAutofillExtensionInBrowser
    case canPromoteAutofillExtensionInPasswordManagement

    /// https://app.asana.com/1/137249556945/project/1201462886803403/task/1211326076710245?focus=true
    case migrateKeychainAccessibility

    /// https://app.asana.com/1/137249556945/project/481882893211075/task/1212057154681076?focus=true
    case productTelemeterySurfaceUsage

    /// Sort domain matches higher than other matches when searching saved passwords
    /// https://app.asana.com/1/137249556945/project/1203822806345703/task/1212324661709006?focus=true
    case autofillPasswordSearchPrioritizeDomain

    /// Feature flag for new sync promotion footer in data import summary
    /// https://app.asana.com/1/137249556945/project/1203822806345703/task/1209629138021290?focus=true
    case dataImportSummarySyncPromotion

    /// Feature flag to gate the iOS 26.4+ data import hub routing.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213998785377466?focus=true
    case dataImportNewUI

    /// https://app.asana.com/1/137249556945/project/414709148257752/task/1212395110448661?focus=true
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212360510346630
    case appRatingPrompt

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1211652685709102?focus=true
    case contextualDuckAIMode

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1211652685709102?focus=true
    case pageContextFeature

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1211652685709102?focus=true
    case aiChatAutoAttachContextByDefault

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212980785692847?focus=true
    case aiChatSync

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212745919983886?focus=true
    case aiChatSuggestions

    /// https://app.asana.com/1/137249556945/project/1204186595873227/task/1213651297612976?focus=true
    case aiChatNativeChatHistory

    /// Kill switch for Recent Chats in the address-bar Duck.ai menu; enabled by default.
    /// https://app.asana.com/1/137249556945/project/1206488453854252/task/1218242514345528
    case aiChatAddressBarRecentChats

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1216562593480288
    case aiChatHistoryMultiselect

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1216562593153043
    case aiChatNativeSidebar

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212388316840466?focus=true
    case showWhatsNewPromptOnDemand

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217271232291839
    case updatedModelPicker

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217899627532631
    case updatedCreateImage

    /// Failsafe kill switch for hiding the Search↔Duck.ai toggle on Duck.ai tabs. On by
    /// default; ship a privacy-config entry to roll back. See
    /// `UnifiedToggleInputFeatureProviding.isToggleHiddenOnDuckAITab`.
    /// https://app.asana.com/1/137249556945/project/1206488453854252/task/1214995978971487?focus=true
    case aiChatTabHideToggle

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1216049537026986
    case aiChatContextualUnifiedToggleInput

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219948022392209?focus=true
    case aiChatBrowserTools

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219948022392209?focus=true
    /// Gates `requestAccess`: one prompt for the browser tools a Duck.ai chat expects to use.
    case aiChatBrowserToolRequestAccess

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219948022392209?focus=true
    case aiChatBrowserToolListOpenTabs

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219948022392209?focus=true
    case aiChatBrowserToolSwitchToTab

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219948022392209?focus=true
    case aiChatBrowserToolReadTabContent

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219948022392209?focus=true
    case aiChatBrowserToolSearchHistory

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219948022392209?focus=true
    case aiChatBrowserToolSearchBookmarks

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219948022392209?focus=true
    case aiChatBrowserToolSearchDownloads

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219948022392209?focus=true
    case aiChatBrowserToolOpenTab

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219948022392209?focus=true
    case aiChatBrowserToolCloseTabs

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219948022392209?focus=true
    case aiChatBrowserToolBookmarkTab

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219948022392209?focus=true
    case aiChatBrowserToolFindInPage

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218312902503176
    case aiChatContextualAttachMoreTabs

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221407333186679?focus=true
    case aiChatTabSwitcherMenus

    /// Address-bar Duck.ai menu plus the floating contextual input. iPhone only.
    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1215757651854873
    case aiChatContextualFloatingInput

    /// https://app.asana.com/1/137249556945/project/1206488453854252/task/1216575765851990
    case unifiedToggleInputAttachmentPaste

    /// Kill switch for the on-device resubmit check behind `resubmit_of_prompt` / `resubmit_of_search`.
    /// https://app.asana.com/1/137249556945/project/1201392122292466/task/1220262429487643
    case unifiedToggleInputResubmitDetection

    /// https://app.asana.com/1/137249556945/task/1218397803938552
    case unifiedToggleInputAttachmentPrivacy

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220139278590013
    case unifiedToggleInputKeyboardEdgeSweep

    /// Shows chips for what Duck.ai can do above the native input on a blank new chat (iPhone only).
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220895031092233
    case newChatHints
    /// Simplifies the Duck.ai prompt box on iPhone: one ⊕ menu holds the attachments and tools, the tools button
    /// and Customize Responses leave the input, and Chats gets a Duck.ai Settings button.
    /// https://app.asana.com/0/0/1220262271015348/f
    case unifiedToggleInputSimplifiedPromptBox

    /// With the address bar at the top, moves the focused input card above the keyboard in Duck.ai mode (iPhone only).
    /// https://app.asana.com/1/137249556945/project/1214463053803990/task/1221104391033810
    case unifiedToggleInputDuckAIAtBottomForTopBar

    /// With the Duck.ai card above the keyboard under a top address bar, Return adds a new line instead of a floating key (iPhone only).
    /// https://app.asana.com/1/137249556945/project/1214463053803990/task/1221104391033810
    case unifiedToggleInputDuckAIAtBottomEnterInsertsNewline

    /// Controls the attachment privacy disclosure in Duck.ai on iPad.
    /// https://app.asana.com/1/137249556945/task/1218992416130371
    case aiChatAttachmentPrivacyIPad

    /// Failsafe flag for whether the free trial conversion wide event is enabled
    case freeTrialConversionWideEvent

    /// Shows tracker count banner in Tab Switcher and related settings item
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212632627091091?focus=true
    case tabSwitcherTrackerCount

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1213076120133808?focus=true
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213336304802675
    case showNTPAfterIdleReturn

    /// Routes the App Store rating prompt through the Promo Queue.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218112848073763?focus=true
    case appRatingPromptCoordination

    /// Skips launch modals when the user comes back soon after leaving, for example after copying a password.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221393140624580
    case skipPromosOnQuickReturn

    /// Test-only feature flag for verifying UI test override mechanism.
    /// Used in Debug > UI Test Overrides screen.
    case uiTestFeatureFlag

    /// Test-only experiment for verifying UI test experiment override mechanism.
    /// Used in Debug > UI Test Overrides screen.
    case uiTestExperiment

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212875994217788?focus=true
    case genericBackgroundTask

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

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213001736131250?focus=true
    case webExtensions

    /// Failsafe kill switch for the lightweight web-extension reload on data clear (fire). On by
    /// default; disable remotely to fall back to the full reload (`loadInstalledExtensions()`).
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215451186617265
    case webExtensionLightweightReload

    /// Failsafe kill switch for restarting the embedded context when a failed background load leaves its view alive.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219970564251181
    case cpmBackgroundLoadRestart

    /// Restarts the embedded background after a confirmed Network process replacement.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219701603183695
    case cpmNetworkProcessRecovery
    /// Failsafe for keeping the embedded CPM origin stable across context reloads.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219728649844711
    case cpmStableBaseURL

    /// Failsafe for upgrading only CPM before launch load; evaluated when the manager is created.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220009029295774
    case cpmUpgradeBeforeLoad

    /// Failsafe kill switch for deferring web-extension load/install until protected data is
    /// available. On by default; disable remotely to load/install immediately (previous flow).
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215451186617267
    case webExtensionProtectedDataLoadGate

    /// Failsafe for waiting on embedded background content before restoring web pages.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218932196689863
    case webExtensionStateRestorationGate

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213380159275565?focus=true
    case embeddedExtension

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220738096505020
    /// Serve surrogates from the embedded web extension. Read it via `WebExtensionAvailability.isAppleSurrogateRedirectionEnabled`.
    case appleSurrogateRedirection

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213278892205657?focus=true
    case forceDarkModeOnWebsites

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213725495563625
    case adBlockingExtension

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1214534686173934
    case adBlockingExtensionEnabledByDefault

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220206657688026
    case segmentSkip

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212980785692854?focus=true
    case supportsSyncChatsDeletion

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215655022971962?focus=true
    case supportsSyncChatsUpdate

    /// https://app.asana.com/1/137249556945/task/1213314048601761
    case fireMode

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213965646075290
    case fireButtonRefinements

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220050958443794?focus=true
    case slideToDelete

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220715153853051
    case fireSheetSettingsButton

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213728968355833?focus=true
    case aiChatOmnibarDefaultPosition

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213813585476250?focus=true
    case screenTimeCleaning

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215448831345663?focus=true
    case bottomBarViewportFixedElementsWorkaround

    /// https://app.asana.com/1/137249556945/project/414709148257752/task/1217605270508341
    case elementFullscreen

    case aiChatNativeStorage

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215106459483563?focus=true
    case duckAINativeStoragePathMigration

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1214025222413375
    case aiChatNativeDataAccess

    /// Lets the duckduckgo.com homepage list the user's Duck.ai chats under its chat box.
    case aiChatHomepageChatSuggestions

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1214777651593367?focus=true
    case omniBarLongPressMenu

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1214797978179697?focus=true
    case customProductPageDuckAiChat

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1216945875759265
    case aiChatTextActions

    /// Gate the default-to-NTP-after-idle behavior for existing iPhone users behind a remote flag.
    /// https://app.asana.com/1/137249556945/project/1204186595873227/task/1214830562427843
    case defaultExistingIPhoneUsersToNewTabAfterIdle

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217024926605808
    case customizeNTPIcons

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217276406422603
    case newTabPageSessionInstrumentation

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1218145365492985
    case duckAISessionWideEvent

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217645779581965
    case newTabPageRedesign

    /// Rolls out the redesigned New Tab Page to brand-new installs, separately from existing users. On by default, so it can only be turned off remotely.
    /// Not locally overridable: a `newTabPageRedesign` override chooses the New Tab Page for new installs too.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221637719725638
    case newTabPageRedesignNewUsers

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215169783702336
    case walletPassDownload

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218316798217456?focus=true
    case aiChatChromeMenuButtonIPad

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219711238433101?focus=true
    case ipadAIChatContextSidebar

    /// Full-tab Duck.ai chat on iPad uses the native chat input shared with iPhone.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220491676775829?focus=true
    case aiChatNativeInputIPad

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218934499511214?focus=true
    case utiDuckAIWarnings

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218934499511209?focus=true
    case duckAINativeTermsOfService

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220469546567099
    case duckAITermsOfServiceRecordRestore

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

    /// Container transform when a new tab opens: the new page grows from a card over the receding old one.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220324835587117
    case newTabTransition

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215556988889960?focus=true
    case aiChatTabSwitcherRichCard

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219970758953673?focus=true
    case aiChatTabHandoffImprovements

    /// iPhone: a home button in the Duck.ai tab header, where the close button was, that opens a new Search tab.
    /// Takes effect only with `aiChatTabHandoffImprovements` on.
    /// https://app.asana.com/1/137249556945/task/1220945602610504
    case aiChatTabHomeButton

    /// Pulling up past the bottom of a Duck.ai chat opens a new chat in a new tab.
    /// https://app.asana.com/1/137249556945/project/1206488453854252/task/1220098815607998
    case aiChatSwipeUpNewChat

    /// The voice button in a Duck.ai chat with messages continues that chat by voice in the same tab.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220965132955273
    case aiChatVoiceInExistingChat

    /// "Ask Duck.ai" in the share sheet opens shared content in a new Duck.ai chat.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221192058256201
    case aiChatShareSheet

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220115595487712
    case aiChatSwipeChromeRefinements

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215597855114749?focus=true
    case syncScopedAccessCredentials

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215597855114760?focus=true
    case syncCanUseV2ConnectFlow

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215597855114767?focus=true
    case syncCanShowV2ConnectCode

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218374779115676?focus=true
    case syncCanUseExchangeV2Point1

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218374779115688?focus=true
    case syncCanSendExchangeChannelSecret

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217191536064244?focus=true
    case syncCanWriteUnifiedDeviceList

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217191536064256?focus=true
    case syncCanReadUnifiedDeviceList

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220815578039512
    case sendSyncSetupWideEvent

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219707519182258?focus=true
    case syncLoginAuditLog

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219707245498818?focus=true
    case syncLoginNotification

    /// Background refresh for Sync audit-log polling.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221064841943089?focus=true
    case syncAuditLogBackgroundPolling

    /// NA Experiment: add VPN as a download reason, with its own onboarding branch that offers the subscription.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220388646436579
    case onboardingVPNDownloadReasonExperiment

    /// Experiment for removing monthly free trials — second run, enrolling only free-trial eligible users.
    /// https://app.asana.com/1/137249556945/task/1217334233390728
    case monthlyFreeTrialExperiment2

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1216352541195038?focus=true
    case nativeAIPromptEditing

    /// Declared Age Range: age signal request
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220879781552636
    case declaredAgeRange

    /// Duck.ai limit extension promo (Boost bonus)
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219240727858123?focus=true
    case aiChatLimitExtensionPromo

    /// New Duck.ai chats start on the default model and effort instead of the last one picked.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220871979577378
    case aiChatNewChatDefaultModel

    /// After a second pick of a non-default model, points Duck.ai users to the default model setting.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221092243597287
    case aiChatDefaultModelNudge

    /// Duck.ai input footer explains attachments and page reads that can't be used instead of dropping them.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221633564205484
    case aiChatPageContextErrors

    /// Single-tab burn removes the memory cache in the background instead of waiting on every web view.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219780456623039?focus=true
    case deferredMemoryCacheDelete

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220203462696863
    case idleReturnNewTabPageAtLaunch

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220301490819843
    case idleReturnNewTabPageOnForeground

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221007409265996
    case deferInitialViewUntilForeground

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220873927852212
    /// Kill switch: keeps what the user opened while launch waits for App Lock or Automatically Delete Data.
    case idleReturnLaunchWaitProtection

    /// Holds a background task assertion during `didFinishLaunching`, so iOS doesn't suspend the app mid-launch
    /// while it holds a lock on a shared App Group database (0xdead10cc).
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220262683074513
    case launchBackgroundTask

    /// Enables hardware keyboard monitoring for telemetry at startup.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220874250279358
    case hardwareKeyboardMonitoring

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221483860721465
    case offlineGames

    /// Killswitch for the tighter spacing of the bottom floating address bar.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221098910334200
    case compactBottomAddressBarSpacing

    /// Shows the number of new downloads on the Downloads row of the browsing menu sheet.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221121092766271
    case downloadsCountBadge

    /// Kill switch for tab switcher previews of tabs opened in the background.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221089270250297
    case backgroundTabPreviews

    /// Home button in the iPad address bar, shown when the user turns it on.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221330688003504
    case iPadHomeButton

    /// On-device web page translation. Gated by the top-level `pageTranslation` feature, which also gates
    /// the C-S-S `pageTranslation` script, so one config entry controls both.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220370569025326?focus=true
    case pageTranslation

    /// Offers on-device page summaries with Apple Intelligence (Foundation Models) and lets Duck.ai run them locally.
    /// Internal-only for the first version.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220647281509936
    case aiChatLocalModels

    /// Runs lighter AutoConsent, Autofill and Content Scope Scripts builds in blank frames to reduce memory use.
    /// Read through `BlankFrameOptimizationsExperiment`: `isFeatureOn` is true for both cohorts.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220953480589673
    case blankFrameOptimizations

    /// Shows the Ask Duck.ai row in address bar suggestions as an action: "Ask Duck.ai" over the typed query,
    /// with the Duck.ai logo, which turns full colour when few suggestions are left.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220934712322633
    case askDuckAIRowRedesign
}

extension FeatureFlag: FeatureFlagDescribing {
    /// Test-only cohort for verifying UI test experiment override mechanism.
    public enum UITestExperimentCohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    /// Cohorts for the `onboardingVPNDownloadReasonExperiment` ABN test.
    public enum OnboardingVPNDownloadReasonExperimentCohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    public enum MonthlyFreeTrialExperimentCohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    public enum PerformanceOptimizedPaywallsCohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    /// Cohorts for the `subscriptionOnboardingFreeTrialsOct2026` ABN test.
    public enum SubscriptionOnboardingFreeTrialsOct2026Cohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    /// Cohorts for the `subscriptionOnboardingPaidSubsOct2026` ABN test.
    public enum SubscriptionOnboardingPaidSubsOct2026Cohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    /// Cohorts for the `subscriptionOnboardingFreeTrialsNov2026` ABN test.
    public enum SubscriptionOnboardingFreeTrialsNov2026Cohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    /// Cohorts for the `subscriptionOnboardingPaidSubsNov2026` ABN test.
    public enum SubscriptionOnboardingPaidSubsNov2026Cohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    /// Cohorts for the `unifiedToggleInputDuckAIAtBottomForTopBar` ABN test.
    public enum UnifiedToggleInputDuckAIAtBottomForTopBarCohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    /// Cohorts for the `blankFrameOptimizations` ABN test.
    public enum BlankFrameOptimizationsCohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    public static var localOverrideStoreName: String = "com.duckduckgo.app.featureFlag.localOverrides"

    private struct Config {
        let defaultValue: FeatureFlagDefaultValue
        let source: FeatureFlagSource
        let supportsLocalOverriding: Bool
        let cohortType: (any FeatureFlagCohortDescribing.Type)?

        init(
            defaultValue: FeatureFlagDefaultValue = .disabled,
            source: FeatureFlagSource,
            supportsLocalOverriding: Bool = true,
            cohortType: (any FeatureFlagCohortDescribing.Type)? = nil
        ) {
            self.defaultValue = defaultValue
            self.source = source
            self.supportsLocalOverriding = supportsLocalOverriding
            self.cohortType = cohortType
        }
    }

    private var config: Config {
        switch self {
        case .sync:
            Config(source: .remoteReleasable(SyncSubfeature.level0ShowSync), supportsLocalOverriding: false)
        case .autofillCredentialInjecting:
            Config(source: .remoteReleasable(AutofillSubfeature.credentialsAutofill), supportsLocalOverriding: false)
        case .autofillCredentialsSaving:
            Config(source: .remoteReleasable(AutofillSubfeature.credentialsSaving), supportsLocalOverriding: false)
        case .autofillInlineIconCredentials:
            Config(source: .remoteReleasable(AutofillSubfeature.inlineIconCredentials), supportsLocalOverriding: false)
        case .autofillAccessCredentialManagement:
            Config(source: .remoteReleasable(AutofillSubfeature.accessCredentialManagement), supportsLocalOverriding: false)
        case .autofillPasswordGeneration:
            Config(source: .remoteReleasable(AutofillSubfeature.autofillPasswordGeneration), supportsLocalOverriding: false)
        case .autofillOnByDefault:
            Config(source: .remoteReleasable(AutofillSubfeature.onByDefault), supportsLocalOverriding: false)
        case .autofillFailureReporting:
            Config(defaultValue: .enabled, source: .remoteReleasable(AutofillBreakageReporterSubfeature.featureEnabled), supportsLocalOverriding: false)
        case .autofillOnForExistingUsers:
            Config(source: .remoteReleasable(AutofillSubfeature.onForExistingUsers), supportsLocalOverriding: false)
        case .autofillUnknownUsernameCategorization:
            Config(source: .remoteReleasable(AutofillSubfeature.unknownUsernameCategorization), supportsLocalOverriding: false)
        case .autofillPartialFormSaves:
            Config(source: .remoteReleasable(AutofillSubfeature.partialFormSaves), supportsLocalOverriding: false)
        case .autofillCreditCards:
            Config(source: .remoteReleasable(AutofillSubfeature.autofillCreditCards), supportsLocalOverriding: false)
        case .autofillCreditCardsOnByDefault:
            Config(source: .remoteReleasable(AutofillSubfeature.autofillCreditCardsOnByDefault), supportsLocalOverriding: false)
        case .autocompleteAttributeSupport:
            Config(source: .remoteReleasable(AutofillSubfeature.autocompleteAttributeSupport))
        case .inputFocusApi:
            Config(source: .remoteReleasable(AutofillSubfeature.inputFocusApi), supportsLocalOverriding: false)
        case .incontextSignup:
            Config(defaultValue: .enabled, source: .remoteReleasable(IncontextSignupSubfeature.featureEnabled), supportsLocalOverriding: false)
        case .autoconsentOnByDefault:
            Config(source: .remoteReleasable(AutoconsentSubfeature.onByDefault), supportsLocalOverriding: false)
        case .heuristicAction:
            Config(source: .remoteReleasable(AutoconsentSubfeature.heuristicAction))
        case .heuristicHitTest:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AutoconsentSubfeature.heuristicHitTest))
        case .popupMutationObserver:
            Config(source: .remoteReleasable(AutoconsentSubfeature.popupMutationObserver))
        case .cookiePopupOptInDialog:
            Config(source: .remoteReleasable(AutoconsentSubfeature.cookiePopupOptInDialog))
        case .duckPlayer:
            Config(source: .remoteReleasable(DuckPlayerSubfeature.enableDuckPlayer), supportsLocalOverriding: false)
        case .duckPlayerOpenInNewTab:
            Config(source: .remoteReleasable(DuckPlayerSubfeature.openInNewTab), supportsLocalOverriding: false)
        case .duckPlayerNativeUI:
            Config(source: .remoteReleasable(DuckPlayerSubfeature.nativeUI))
        case .syncPromotionBookmarks:
            Config(source: .remoteReleasable(SyncPromotionSubfeature.bookmarks), supportsLocalOverriding: false)
        case .syncPromotionPasswords:
            Config(source: .remoteReleasable(SyncPromotionSubfeature.passwords), supportsLocalOverriding: false)
        case .autofillSurveys:
            Config(defaultValue: .enabled, source: .remoteReleasable(AutofillSurveysSubfeature.featureEnabled), supportsLocalOverriding: false)
        case .adAttributionReporting:
            Config(defaultValue: .enabled, source: .remoteReleasable(AdAttributionReportingSubfeature.featureEnabled), supportsLocalOverriding: false)
        case .dbpForegroundRunningOnAppActive:
            Config(defaultValue: .enabled, source: .remoteReleasable(DBPSubfeature.foregroundRunningOnAppActive))
        case .dbpContinuedProcessing:
            Config(source: .remoteReleasable(DBPSubfeature.continuedProcessing))
        case .dbpFreemiumPIR:
            Config(source: .remoteReleasable(DBPSubfeature.freemiumPIR))
        case .dbpCustomWebViewUserAgent:
            Config(source: .remoteReleasable(DBPSubfeature.customWebViewUserAgent), supportsLocalOverriding: true)
        case .dbpOptOutRetryError96Hours:
            Config(source: .remoteReleasable(DBPSubfeature.optOutRetryError96Hours))
        case .dbpExtractedProfileRefresh:
            Config(defaultValue: .enabled, source: .remoteReleasable(DBPSubfeature.extractedProfileRefresh), supportsLocalOverriding: true)
        case .dbpEmailOptOut:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(DBPSubfeature.emailOptOut))
        case .syncSeamlessAccountSwitching:
            Config(source: .remoteReleasable(SyncSubfeature.seamlessAccountSwitching), supportsLocalOverriding: false)
        case .maliciousSiteProtection:
            Config(source: .remoteReleasable(MaliciousSiteProtectionSubfeature.onByDefault))
        case .scamSiteProtection:
            Config(source: .remoteReleasable(MaliciousSiteProtectionSubfeature.scamProtection))
        case .privacyProOnboardingPromotion:
            Config(source: .remoteReleasable(PrivacyProSubfeature.privacyProOnboardingPromotion))
        case .performanceOptimizedPaywalls:
            Config(source: .remoteReleasable(PrivacyProSubfeature.performanceOptimizedPaywalls), cohortType: PerformanceOptimizedPaywallsCohort.self)
        case .partnershipsHub:
            Config(source: .remoteReleasable(PrivacyProSubfeature.partnershipsHub))
        case .authBackupToken:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(PrivacyProSubfeature.authBackupToken))
        case .authBackgroundTokenRefresh:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(PrivacyProSubfeature.authBackgroundTokenRefresh))
        case .subscriptionPromoForReinstallers:
            Config(defaultValue: .enabled, source: .remoteReleasable(PrivacyProSubfeature.subscriptionPromoForReinstallers))
        case .subscriptionExpirationReminderNotification:
            Config(source: .remoteReleasable(PrivacyProSubfeature.subscriptionExpirationReminderNotification))
        case .subscriptionPromoForExistingUsers:
            Config(defaultValue: .enabled, source: .remoteReleasable(PrivacyProSubfeature.subscriptionPromoForExistingUsers))
        case .subscriptionConcurrentExperiments:
            Config(source: .remoteReleasable(PrivacyProSubfeature.subscriptionConcurrentExperiments))
        case .subscriptionOnboardingFreeTrialsOct2026:
            Config(source: .remoteReleasable(PrivacyProSubfeature.subscriptionOnboardingFreeTrialsOct2026), cohortType: SubscriptionOnboardingFreeTrialsOct2026Cohort.self)
        case .subscriptionOnboardingPaidSubsOct2026:
            Config(source: .remoteReleasable(PrivacyProSubfeature.subscriptionOnboardingPaidSubsOct2026), cohortType: SubscriptionOnboardingPaidSubsOct2026Cohort.self)
        case .subscriptionOnboardingFreeTrialsNov2026:
            Config(source: .remoteReleasable(PrivacyProSubfeature.subscriptionOnboardingFreeTrialsNov2026), cohortType: SubscriptionOnboardingFreeTrialsNov2026Cohort.self)
        case .subscriptionOnboardingPaidSubsNov2026:
            Config(source: .remoteReleasable(PrivacyProSubfeature.subscriptionOnboardingPaidSubsNov2026), cohortType: SubscriptionOnboardingPaidSubsNov2026Cohort.self)
        case .subscriptionCancellationFlow:
            Config(source: .remoteReleasable(PrivacyProSubfeature.subscriptionCancellationFlow))
        case .subscriptionUndoCancellation:
            Config(source: .remoteReleasable(PrivacyProSubfeature.subscriptionUndoCancellation))
        case .subscriptionUndoCancellationRetry:
            Config(defaultValue: .enabled, source: .remoteReleasable(PrivacyProSubfeature.subscriptionUndoCancellationRetry))
        case .stripeInternationalSubscriptionWithdrawal:
            Config(source: .remoteReleasable(PrivacyProSubfeature.stripeInternationalSubscriptionWithdrawal))
        case .syncSetupBarcodeIsUrlBased:
            Config(source: .remoteReleasable(SyncSubfeature.syncSetupBarcodeIsUrlBased))
        case .syncPairingUrl:
            Config(defaultValue: .enabled, source: .remoteReleasable(SyncSubfeature.syncPairingUrl))
        case .canScanUrlBasedSyncSetupBarcodes:
            Config(defaultValue: .enabled, source: .remoteReleasable(SyncSubfeature.canScanUrlBasedSyncSetupBarcodes))
        case .autofillPasswordVariantCategorization:
            Config(source: .remoteReleasable(AutofillSubfeature.passwordVariantCategorization))
        case .canInterceptSyncSetupUrls:
            Config(defaultValue: .enabled, source: .remoteReleasable(SyncSubfeature.canInterceptSyncSetupUrls))
        case .exchangeKeysToSyncWithAnotherDevice:
            Config(source: .remoteReleasable(SyncSubfeature.exchangeKeysToSyncWithAnotherDevice))
        case .aiChatKeepSession:
            Config(source: .remoteReleasable(AIChatSubfeature.keepSession), supportsLocalOverriding: false)
        case .canPromoteImportPasswordsInPasswordManagement:
            Config(source: .remoteReleasable(AutofillSubfeature.canPromoteImportPasswordsInPasswordManagement), supportsLocalOverriding: false)
        case .canPromoteImportPasswordsInBrowser:
            Config(source: .remoteReleasable(AutofillSubfeature.canPromoteImportPasswordsInBrowser), supportsLocalOverriding: false)
        case .supportsAlternateStripePaymentFlow:
            Config(defaultValue: .enabled, source: .remoteReleasable(PrivacyProSubfeature.supportsAlternateStripePaymentFlow))
        case .stripeProductsByPlanCountry:
            Config(defaultValue: .enabled, source: .remoteReleasable(PrivacyProSubfeature.stripeProductsByPlanCountry))
        case .personalInformationRemoval:
            Config(source: .remoteReleasable(DBPSubfeature.pirRollout))
        case .widgetReporting:
            Config(source: .remoteReleasable(iOSBrowserConfigSubfeature.widgetReporting), supportsLocalOverriding: false)
        case .iPhoneDuoLaunchReporting:
            Config(source: .remoteReleasable(iOSBrowserConfigSubfeature.iPhoneDuoLaunchReporting))
        case .atRiskSearchCount:
            Config(source: .remoteReleasable(iOSBrowserConfigSubfeature.atRiskSearchCount))
        case .atRiskSegments:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(iOSBrowserConfigSubfeature.atRiskSegments))
        case .daxEasterEggLogos:
            Config(defaultValue: .enabled, source: .remoteReleasable(DaxEasterEggLogosSubfeature.featureEnabled))
        case .daxEasterEggPermanentLogo:
            Config(defaultValue: .enabled, source: .remoteReleasable(DaxEasterEggPermanentLogoSubfeature.featureEnabled))
        case .showAIChatAddressBarChoiceScreen:
            Config(source: .remoteReleasable(AIChatSubfeature.showAIChatAddressBarChoiceScreen))
        case .newDeviceSyncPrompt:
            Config(defaultValue: .enabled, source: .remoteReleasable(SyncSubfeature.newDeviceSyncPrompt), supportsLocalOverriding: false)
        case .syncAutoRestore:
            Config(defaultValue: .enabled, source: .remoteReleasable(SyncSubfeature.syncAutoRestore))
        case .winBackOffer:
            Config(source: .remoteReleasable(PrivacyProSubfeature.winBackOffer))
        case .blackFridayCampaign:
            Config(source: .remoteReleasable(PrivacyProSubfeature.blackFridayCampaign))
        case .syncCreditCards:
            Config(defaultValue: .enabled, source: .remoteReleasable(SyncSubfeature.syncCreditCards))
        case .debounceLogic2026:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.debounceLogic2026))
        case .vpnMenuItem:
            Config(source: .remoteReleasable(PrivacyProSubfeature.vpnMenuItem))
        case .vpnStrictRoutingToggle:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(NetworkProtectionSubfeature.strictRoutingToggle))
        case .forgetAllInSettings:
            Config(source: .remoteReleasable(iOSBrowserConfigSubfeature.forgetAllInSettings))
        case .utiDuckAIWarnings:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.usageWarnings))
        case .duckAINativeTermsOfService:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.nativeTermsOfService))
        case .duckAITermsOfServiceRecordRestore:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.termsOfServiceRecordRestore))
        case .attributedMetrics:
            Config(defaultValue: .enabled, source: .remoteReleasable(AttributedMetricsSubfeature.featureEnabled))
        case .onboardingDuckAIFlow:
            // To be removed in https://app.asana.com/1/137249556945/task/1220838451285071
            Config(defaultValue: .disabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.customProductPageDuckAiOnboardingFlow))
        case .onboardingReinstallerQuickSetup:
            Config(source: .remoteReleasable(iOSBrowserConfigSubfeature.onboardingReinstallerQuickSetup))
        case .onboardingDuckAIQueryTrackersDemoExperiment:
            Config(source: .remoteReleasable(AIChatSubfeature.onboardingDuckAIQueryTrackersDemoExperiment))
        case .standaloneMigration:
            Config(source: .remoteReleasable(AIChatSubfeature.standaloneMigration))
        case .autofillExtensionSettings:
            Config(source: .remoteReleasable(AutofillSubfeature.autofillExtensionSettings))
        case .canPromoteAutofillExtensionInBrowser:
            Config(source: .remoteReleasable(AutofillSubfeature.canPromoteAutofillExtensionInBrowser))
        case .canPromoteAutofillExtensionInPasswordManagement:
            Config(source: .remoteReleasable(AutofillSubfeature.canPromoteAutofillExtensionInPasswordManagement))
        case .migrateKeychainAccessibility:
            Config(defaultValue: .enabled, source: .remoteReleasable(AutofillSubfeature.migrateKeychainAccessibility), supportsLocalOverriding: false)
        case .productTelemeterySurfaceUsage:
            Config(source: .remoteReleasable(iOSBrowserConfigSubfeature.productTelemetrySurfaceUsage), supportsLocalOverriding: false)
        case .autofillPasswordSearchPrioritizeDomain:
            Config(defaultValue: .enabled, source: .remoteReleasable(AutofillSubfeature.autofillPasswordSearchPrioritizeDomain))
        case .dataImportSummarySyncPromotion:
            Config(defaultValue: .enabled, source: .remoteReleasable(DataImportSubfeature.dataImportSummarySyncPromotion))
        case .dataImportNewUI:
            Config(defaultValue: .enabled, source: .remoteReleasable(DataImportSubfeature.newDataImportExperience))
        case .appRatingPrompt:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.appRatingPrompt))
        case .contextualDuckAIMode:
            Config(source: .remoteReleasable(AIChatSubfeature.contextualDuckAIMode))
        case .pageContextFeature:
            Config(defaultValue: .enabled, source: .remoteReleasable(PageContextSubfeature.featureEnabled))
        case .aiChatAutoAttachContextByDefault:
            Config(source: .remoteReleasable(AIChatSubfeature.autoAttachContextByDefault))
        case .aiChatSync:
            Config(source: .remoteReleasable(SyncSubfeature.aiChatSync))
        case .aiChatSuggestions:
            Config(defaultValue: .enabled, source: .remoteReleasable(DuckAiChatHistorySubfeature.featureEnabled))
        case .aiChatNativeChatHistory:
            Config(defaultValue: .enabled, source: .remoteReleasable(DuckAiChatHistorySubfeature.nativeChatHistory))
        case .aiChatAddressBarRecentChats:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.addressBarRecentChats))
        case .aiChatHistoryMultiselect:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.historyMultiselect))
        case .aiChatNativeSidebar:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.nativeSidebar))
        case .showWhatsNewPromptOnDemand:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.showWhatsNewPromptOnDemand))
        case .updatedModelPicker:
            Config(source: .remoteReleasable(AIChatSubfeature.updatedModelPicker))
        case .updatedCreateImage:
            Config(source: .remoteReleasable(AIChatSubfeature.updatedCreateImage))
        case .aiChatTabHideToggle:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.aiChatTabHideToggle))
        case .aiChatContextualUnifiedToggleInput:
            Config(source: .remoteReleasable(AIChatSubfeature.contextualUnifiedToggleInput))
        case .aiChatBrowserToolRequestAccess:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.requestAccess))
        case .aiChatBrowserTools:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.featureEnabled))
        case .aiChatBrowserToolListOpenTabs:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.listOpenTabs))
        case .aiChatBrowserToolReadTabContent:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.readTabContent))
        case .aiChatBrowserToolSearchHistory:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.searchHistory))
        case .aiChatBrowserToolSearchBookmarks:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.searchBookmarks))
        case .aiChatBrowserToolSearchDownloads:
            Config(defaultValue: .disabled, source: .remoteReleasable(AIChatBrowserToolsSubfeature.searchDownloads))
        case .aiChatBrowserToolOpenTab:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.openTab))
        case .aiChatBrowserToolCloseTabs:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.closeTabs))
        case .aiChatBrowserToolBookmarkTab:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.bookmarkTab))
        case .aiChatBrowserToolFindInPage:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.findInPage))
        case .aiChatBrowserToolSwitchToTab:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.switchToTab))
        case .aiChatContextualAttachMoreTabs:
            Config(source: .remoteReleasable(AIChatSubfeature.contextualAttachMoreTabs))
        case .aiChatTabSwitcherMenus:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.tabSwitcherMenus))
        case .aiChatContextualFloatingInput:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.contextualFloatingInput))
        case .unifiedToggleInputAttachmentPaste:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.unifiedToggleInputAttachmentPaste))
        case .unifiedToggleInputResubmitDetection:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.unifiedToggleInputResubmitDetection))
        case .unifiedToggleInputAttachmentPrivacy:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.unifiedToggleInputAttachmentPrivacy))
        case .unifiedToggleInputKeyboardEdgeSweep:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.unifiedToggleInputKeyboardEdgeSweep))
        case .newChatHints:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.newChatHints))
        case .unifiedToggleInputSimplifiedPromptBox:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.unifiedToggleInputSimplifiedPromptBox))
        case .unifiedToggleInputDuckAIAtBottomForTopBar:
            Config(defaultValue: .internalOnlyWithCohort(UnifiedToggleInputDuckAIAtBottomForTopBarCohort.treatment),
                   source: .remoteReleasable(AIChatSubfeature.unifiedToggleInputDuckAIAtBottomForTopBar),
                   cohortType: UnifiedToggleInputDuckAIAtBottomForTopBarCohort.self)
        case .unifiedToggleInputDuckAIAtBottomEnterInsertsNewline:
            Config(defaultValue: .disabled, source: .remoteReleasable(AIChatSubfeature.unifiedToggleInputDuckAIAtBottomEnterInsertsNewline))
        case .aiChatAttachmentPrivacyIPad:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.iPadAttachmentPrivacy))
        case .freeTrialConversionWideEvent:
            Config(defaultValue: .enabled, source: .remoteReleasable(PrivacyProSubfeature.freeTrialConversionWideEvent))
        case .tabSwitcherTrackerCount:
            Config(defaultValue: .enabled, source: .remoteReleasable(TabSwitcherTrackerCountSubfeature.featureEnabled))
        case .showNTPAfterIdleReturn:
            Config(source: .remoteReleasable(iOSBrowserConfigSubfeature.showNTPAfterIdleReturn))
        case .appRatingPromptCoordination:
            Config(defaultValue: .disabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.appRatingPromptCoordination))
        case .skipPromosOnQuickReturn:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.skipPromosOnQuickReturn))
        case .uiTestFeatureFlag:
            Config(source: .disabled)
        case .uiTestExperiment:
            Config(source: .disabled, cohortType: UITestExperimentCohort.self)
        case .onboardingVPNDownloadReasonExperiment:
            Config(source: .remoteReleasable(PrivacyProSubfeature.onboardingVPNDownloadReasonExperiment), cohortType: OnboardingVPNDownloadReasonExperimentCohort.self)
        case .monthlyFreeTrialExperiment2:
            Config(source: .remoteReleasable(PrivacyProSubfeature.monthlyFreeTrialExperiment2), cohortType: MonthlyFreeTrialExperimentCohort.self)
        case .genericBackgroundTask:
            Config(source: .remoteReleasable(iOSBrowserConfigSubfeature.genericBackgroundTask))
        case .tabEvictionOnMemoryWarning:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.tabEvictionOnMemoryWarning), supportsLocalOverriding: true)
        case .webContentFreezeTelemetry:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.webContentFreezeTelemetry), supportsLocalOverriding: true)
        case .tabTerminationReducedReload:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(iOSBrowserConfigSubfeature.tabTerminationReducedReload), supportsLocalOverriding: true)
        case .startupFailureMetrics:
            Config(defaultValue: .disabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.startupFailureMetrics))
        case .tabLRUEviction:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.tabLRUEviction), supportsLocalOverriding: true)
        case .webExtensions:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.featureEnabled))
        case .webExtensionLightweightReload:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.lightweightReloadOnDataClear))
        case .cpmBackgroundLoadRestart:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.cpmBackgroundLoadRestart))
        case .cpmNetworkProcessRecovery:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.cpmNetworkProcessRecovery))
        case .cpmStableBaseURL:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.cpmStableBaseURL))
        case .cpmUpgradeBeforeLoad:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.cpmUpgradeBeforeLoad))
        case .webExtensionProtectedDataLoadGate:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.protectedDataLoadGate))
        case .webExtensionStateRestorationGate:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.stateRestorationGate))
        case .embeddedExtension:
            Config(source: .remoteReleasable(WebExtensionsSubfeature.embeddedExtension))
        case .appleSurrogateRedirection:
            Config(source: .remoteReleasable(TrackerProtectionConfigSubfeature.appleSurrogateRedirection))
        case .forceDarkModeOnWebsites:
            Config(source: .remoteReleasable(ForceDarkModeOnWebsitesSubfeature.featureRollout))
        case .adBlockingExtension:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AdBlockingExtensionSubfeature.featureEnabled))
        case .adBlockingExtensionEnabledByDefault:
            Config(source: .remoteReleasable(AdBlockingExtensionSubfeature.featureEnabledByDefault))
        case .segmentSkip:
            Config(defaultValue: .disabled, source: .remoteReleasable(SegmentSkipPrivacySubfeature.softLaunchEnabled), supportsLocalOverriding: true)
        case .supportsSyncChatsDeletion:
            Config(source: .remoteReleasable(AIChatSubfeature.supportsSyncChatsDeletion))
        case .supportsSyncChatsUpdate:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.supportsSyncChatsUpdate))
        case .fireMode:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.fireMode))
        case .slideToDelete:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(iOSBrowserConfigSubfeature.slideToDelete))
        case .fireSheetSettingsButton:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.fireSheetSettingsButton))
        case .fireButtonRefinements:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.fireButtonRefinements))
        case .aiChatOmnibarDefaultPosition:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.omnibarDefaultPosition))
        case .screenTimeCleaning:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.screenTimeCleaning))
        case .bottomBarViewportFixedElementsWorkaround:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.bottomBarViewportFixedElementsWorkaround))
        case .elementFullscreen:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.elementFullscreen))
        case .aiChatNativeStorage:
            Config(source: .remoteReleasable(AIChatSubfeature.nativeStorage))
        case .duckAINativeStoragePathMigration:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.nativeStoragePathMigration))
        case .aiChatNativeDataAccess:
            Config(source: .remoteReleasable(AIChatSubfeature.nativeDataAccess))
        case .aiChatHomepageChatSuggestions:
            Config(source: .remoteReleasable(AIChatSubfeature.homepageChatSuggestions))
        case .omniBarLongPressMenu:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.omniBarLongPressMenu))
        case .customProductPageDuckAiChat:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.customProductPageDuckAiChat), supportsLocalOverriding: true)
        case .aiChatTextActions:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.textActions), supportsLocalOverriding: true)
        case .defaultExistingIPhoneUsersToNewTabAfterIdle:
            Config(source: .remoteReleasable(iOSBrowserConfigSubfeature.defaultExistingIPhoneUsersToNewTabAfterIdle))
        case .customizeNTPIcons:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.customizeNTPIcons))
        case .newTabPageSessionInstrumentation:
            Config(source: .remoteReleasable(iOSBrowserConfigSubfeature.newTabPageSessionInstrumentation))
        case .duckAISessionWideEvent:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.duckAISessionWideEvent))
        case .newTabPageRedesign:
            Config(source: .remoteReleasable(iOSBrowserConfigSubfeature.newTabPageRedesign))
        case .newTabPageRedesignNewUsers:
            Config(defaultValue: .enabled,
                   source: .remoteReleasable(iOSBrowserConfigSubfeature.newTabPageRedesignNewUsers),
                   supportsLocalOverriding: false)
        case .walletPassDownload:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.walletPassDownload))
        case .aiChatChromeMenuButtonIPad:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.iPadChromeMenuButton))
        case .ipadAIChatContextSidebar:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.iPadContextualSidebar))
        case .aiChatNativeInputIPad:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.iPadNativeChatInput))
        case .floatingUIiOS26:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(iOSBrowserConfigSubfeature.floatingUIiOS26))
        case .floatingUIiOS27:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(iOSBrowserConfigSubfeature.floatingUIiOS27))
        case .floatingUIWebViewportInset:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.floatingUIWebViewportInset))
        case .hideToolbarsMenuItem:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.hideToolbarsMenuItem))
        case .toolbarRevealTelemetry:
            Config(source: .remoteReleasable(iOSBrowserConfigSubfeature.toolbarRevealTelemetry))
        case .duckAIAndInputLiquidGlass:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.duckAIAndInputLiquidGlass))
        case .legacyFindInPage:
            Config(defaultValue: .disabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.legacyFindInPage))
        case .legacyFindInPageUIWithSystemFindEngine:
            Config(defaultValue: .disabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.legacyFindInPageUIWithSystemFindEngine))
        case .newTabTransition:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(iOSBrowserConfigSubfeature.newTabTransition))
        case .aiChatTabSwitcherRichCard:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.tabSwitcherRichCard))
        case .aiChatTabHandoffImprovements:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.tabHandoffImprovements))
        case .aiChatTabHomeButton:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.tabHomeButton))
        case .aiChatSwipeUpNewChat:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.swipeUpNewChat))
        case .aiChatVoiceInExistingChat:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.voiceInExistingChat))
        case .aiChatShareSheet:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.shareSheet))
        case .aiChatSwipeChromeRefinements:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.swipeChromeRefinements))
        case .syncScopedAccessCredentials:
            Config(source: .remoteReleasable(SyncSubfeature.scopedAccessCredentials))
        case .syncCanUseV2ConnectFlow:
            Config(source: .remoteReleasable(SyncSubfeature.canUseV2ConnectFlow))
        case .syncCanShowV2ConnectCode:
            Config(source: .remoteReleasable(SyncSubfeature.canShowV2ConnectCode))
        case .syncCanUseExchangeV2Point1:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(SyncSubfeature.canUseExchangeV2Point1))
        case .syncCanSendExchangeChannelSecret:
            Config(defaultValue: .enabled, source: .remoteReleasable(SyncSubfeature.canSendExchangeChannelSecret))
        case .syncCanWriteUnifiedDeviceList:
            Config(source: .remoteReleasable(SyncSubfeature.canWriteUnifiedDeviceList))
        case .syncCanReadUnifiedDeviceList:
            Config(source: .remoteReleasable(SyncSubfeature.canReadUnifiedDeviceList))
        case .sendSyncSetupWideEvent:
            Config(defaultValue: .enabled, source: .remoteReleasable(SyncSubfeature.sendSyncSetupWideEvent))
        case .syncLoginAuditLog:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(SyncSubfeature.loginAuditLog))
        case .syncLoginNotification:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(SyncSubfeature.loginNotification))
        case .syncAuditLogBackgroundPolling:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(SyncSubfeature.auditLogBackgroundPolling))
        case .nativeAIPromptEditing:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.nativePromptEditing))
        case .declaredAgeRange:
            Config(defaultValue: .disabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.declaredAgeRange))
        case .aiChatLimitExtensionPromo:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.chatLimitExtensionPromo), supportsLocalOverriding: true)
        case .aiChatNewChatDefaultModel:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.newChatDefaultModel))
        case .aiChatDefaultModelNudge:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.defaultModelNudge))
        case .aiChatPageContextErrors:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.pageContextErrors), supportsLocalOverriding: true)
        case .deferredMemoryCacheDelete:
            Config(defaultValue: .disabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.deferredMemoryCacheDelete))
        case .idleReturnNewTabPageAtLaunch:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(iOSBrowserConfigSubfeature.idleReturnNewTabPageAtLaunch))
        case .idleReturnNewTabPageOnForeground:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(iOSBrowserConfigSubfeature.idleReturnNewTabPageOnForeground))
        case .deferInitialViewUntilForeground:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.deferInitialViewUntilForeground))
        case .idleReturnLaunchWaitProtection:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.idleReturnLaunchWaitProtection))
        case .launchBackgroundTask:
            Config(defaultValue: .disabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.launchBackgroundTask))
        case .hardwareKeyboardMonitoring:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.hardwareKeyboardMonitoring))
        case .offlineGames:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.offlineGames))
        case .compactBottomAddressBarSpacing:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.compactBottomAddressBarSpacing))
        case .downloadsCountBadge:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.downloadsCountBadge))
        case .backgroundTabPreviews:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.backgroundTabPreviews))
        case .iPadHomeButton:
            Config(defaultValue: .enabled, source: .remoteReleasable(iOSBrowserConfigSubfeature.iPadHomeButton))
        case .pageTranslation:
            Config(defaultValue: .disabled, source: .remoteReleasable(PageTranslationSubfeature.featureEnabled))
        case .aiChatLocalModels:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.localModels))
        case .blankFrameOptimizations:
            Config(defaultValue: .internalOnlyWithCohort(BlankFrameOptimizationsCohort.treatment),
                   source: .remoteReleasable(iOSBrowserConfigSubfeature.blankFrameOptimizations),
                   cohortType: BlankFrameOptimizationsCohort.self)
        case .askDuckAIRowRedesign:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(iOSBrowserConfigSubfeature.askDuckAIRowRedesign))
        }
    }

    public var defaultValue: FeatureFlagDefaultValue { config.defaultValue }
    public var source: FeatureFlagSource { config.source }
    public var cohortType: (any FeatureFlagCohortDescribing.Type)? { config.cohortType }

    public var supportsLocalOverriding: Bool {
        config.supportsLocalOverriding
    }
}

extension FeatureFlagger {
    public func isFloatingUIFeatureEnabled() -> Bool {
        if #available(iOS 27, *) {
            return isFloatingUIFeatureEnabled(osMajorVersion: 27)
        } else if #available(iOS 26, *) {
            return isFloatingUIFeatureEnabled(osMajorVersion: 26)
        } else {
            return false
        }
    }

    public func isFloatingUIFeatureEnabled(osMajorVersion: Int) -> Bool {
        switch osMajorVersion {
        case 26:
            return isFeatureOn(.floatingUIiOS26)
        case 27...:
            return isFeatureOn(.floatingUIiOS27)
        default:
            return false
        }
    }

    /// Swipe chrome refinements build on the Duck.ai tab handoff, so they need both flags.
    public var isAIChatSwipeChromeRefinementsEnabled: Bool {
        isFeatureOn(.aiChatTabHandoffImprovements) && isFeatureOn(.aiChatSwipeChromeRefinements)
    }

    public func isFeatureOn(_ featureFlag: FeatureFlag) -> Bool {
        isFeatureOn(for: featureFlag)
    }
}

//
//  FeatureFlag.swift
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

public enum FeatureFlag: String, CaseIterable {
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866715841970
    case maliciousSiteProtection

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866473245911
    case scamSiteProtection

    // https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866614987519
    case freemiumDBP

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866470686549
    case contextualOnboarding

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1216394295428096?focus=true
    case newTabPageRebranding

    /// Option to install Chrome extension during onboarding (DMG only)
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1216010708822357
    case onboardingChromeExtension

    /// Shows the browser colour picker in the onboarding customization step.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221479245492043?focus=true
    case onboardingThemeVariantExperiment

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220508765107909
    case onboardingSearchOrChat

    /// Onboarding step that adds popular sites to favorites, as an A/B experiment for users with fewer than 5 favorites
    /// https://app.asana.com/1/137249556945/task/1219830175419009
    case onboardingFavoritesStepExperiment

    /// Temporary: one pixel per site picked on the onboarding top sites picker, pending privacy approval
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221170381632708
    case onboardingFavoritesStepSitePixels

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221128319329886
    case onboardingSegmentedExperiment

    /// Simplified Fire dialog
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1216512684334175
    case fireDialogSimplified

    // https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866715698981
    case unknownUsernameCategorization

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866614369626
    case credentialsImportPromotionForExistingUsers

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866473461472
    case networkProtectionAppStoreSysex

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866473771128
    case networkProtectionAppStoreSysexMessage

    /// Gates the "Strict routing" VPN toggle.
    case vpnStrictRoutingToggle

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866615719736
    case autoUpdateInDEBUG

    /// Controls automatic update downloads in REVIEW builds (off by default)
    case autoUpdateInREVIEW

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866715515023
    case autofillPartialFormSaves

    /// Kill switch for the riskier parts of the hardened Bitwarden integration. On by default;
    /// disable remotely to restore the fixed 1s reconnect interval and EOF-tolerant pipe
    /// monitoring. Teardown/lifecycle bug fixes stay active.
    /// https://app.asana.com/1/137249556945/project/1204912272578138/task/1216409281175249
    case bitwardenConnectionHardening

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866474376005
    case webExtensions

    /// Enables web extensions for internal users, independently of `webExtensions`.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220783984054653
    case webExtensionsInternal

    /// Controls Chrome Web Store update discovery when the extension manager is created.
    /// https://app.asana.com/1/137249556945/project/1203108348835387/task/1220303318554449
    case webExtensionUpdateDiscovery

    /// Failsafe kill switch for the lightweight web-extension reload on data clear (fire). On by
    /// default; disable remotely to fall back to the full reload (`loadInstalledExtensions()`).
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215451266423288
    case webExtensionLightweightReload

    /// Failsafe for waiting on embedded background content before restoring web pages.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218931841045393
    case webExtensionStateRestorationGate

    /// Shows the toolbar prompt for accepting the permissions an update added to an extension it turned off.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221134881731920
    case webExtensionUpdatePermissionsPrompt

    /// Turns Bitwarden on or off. While off, an installed Bitwarden is disabled but kept with its data, and the
    /// Debug menu hides Install Bitwarden. Turning the flag back on doesn't re-enable Bitwarden; the user does.
    /// Follows Bitwarden's extensions catalog entry, which also controls installing Bitwarden.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219519018819111
    case webExtensionBitwarden

    /// Turns 1Password on or off. While off, an installed 1Password is disabled but kept with its data.
    /// Turning the flag back on doesn't re-enable 1Password; the user does.
    /// Follows 1Password's extensions catalog entry, which also controls installing 1Password.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219743179155238
    case webExtensionOnePassword

    /// Turns iCloud Passwords on or off. While off, an installed iCloud Passwords is disabled but kept with its data.
    /// Turning the flag back on doesn't re-enable iCloud Passwords; the user does.
    /// Follows iCloud Passwords' extensions catalog entry, which also controls installing iCloud Passwords.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219792476428276?focus=true
    case webExtensionICloudPasswords

    /// Allows promoting third-party password manager extensions from the extensions catalog.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221311793918739
    case passwordManagerExtensionPromos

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

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213380159275576
    case embeddedExtension

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220738096505020
    /// Serve surrogates from the embedded web extension. Read it via `WebExtensionAvailability.isAppleSurrogateRedirectionEnabled`.
    case appleSurrogateRedirection

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213725495563625
    case adBlockingExtension

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1214534686173932
    case adBlockingExtensionEnabledByDefault

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220206657688032
    case segmentSkip

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213538183403577
    case forceDarkModeOnWebsites

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866616130440
    case syncSeamlessAccountSwitching

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866614764239
    case tabCrashDebugging

    /// Gates the `debug://` custom URL scheme handler and Debug menu entries for UI test / debug pages.
    case debugURLScheme

    /// Keeps the hovered-link tooltip window in the accessibility tree for UI tests that explicitly opt in.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220477819387307
    case hoveredLinkTooltipAccessibility

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866717382544
    case delayedWebviewPresentation

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219955912780435
    case dbpCustomWebViewUserAgent

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212843034975366
    case dbpOptOutRetryError96Hours

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217396600005661
    case dbpExtractedProfileRefresh

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218160728553684
    case dbpSchedulerDeferralHandling

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219522935831328
    case dbpChallengeSolver

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220484289854550
    case dbpUserAssistance

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866717382557
    case syncSetupBarcodeIsUrlBased

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220874982186945
    case syncPairingUrl

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866615684438
    case exchangeKeysToSyncWithAnotherDevice

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866613117546
    case canScanUrlBasedSyncSetupBarcodes

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866615582950
    case aiChatPageContext

    /// Enables the "Attach to Duck.ai" context-menu item that attaches selected text as the sidebar's page context
    case aiChatSelectionContext

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866617328244
    case aiChatKeepSession

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212745919983886?focus=true
    case aiChatSuggestions

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1211654922002904
    case aiChatOmnibarTools

    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1215385527516382?focus=true
    case aiChatOnboardingToggleAffectsNtpAndDdg

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866476152134
    case osSupportForceUnsupportedMessage

    /// Remote kill switch for native unsupported-OS messaging. Enabled by default; disable via
    /// privacy config (`macOSBrowserConfig.osSupportWarning`) to suppress the messaging.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215330116840129?focus=true
    case osSupportWarning

    /// Remote kill switch for cancelling WebKit's pending passkey request before WebKit starts the next one.
    /// WebKit replaces a pending request without cancelling it, and the system passkey agent then rejects every
    /// later passkey request from the app. Disable via privacy config (`macOSBrowserConfig.passkeyRequestCancellation`).
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219508943990182
    case passkeyRequestCancellation

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866475316806
    case hangReporting

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866476860577
    case newTabPageOmnibar

    /// Managing state of New Tab Page using tab IDs in frontend
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866719908836
    case newTabPageTabIDs

    /// Enables deleting history-based search suggestions from the New Tab Page omnibar
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1216469223737804
    case ntpSearchSuggestionsDeletion

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866618846917
    /// Note: 'Failsafe' feature flag. See https://app.asana.com/1/137249556945/project/1202500774821704/task/1210572145398078?focus=true
    case supportsAlternateStripePaymentFlow

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220432678359940
    case stripeProductsByPlanCountry

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866619299477
    case newSyncEntryPoints

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866720018164
    case syncFeatureLevel3

    /// Hide manual update option — always use automatic updates
    case automaticUpdatesOnly

    /// Skip the automatic update check triggered when the release notes page loads
    /// https://app.asana.com/1/137249556945/project/1203108348835387/task/1213741383383740
    case skipReleaseNotesUpdateCheck

    /// Makes updates more prominent, such as in the address bar and browser menu
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219579052808597?focus=true
    case moreProminentUpdates

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866720696560
    case unifiedURLPredictor

    /// Address-bar render-performance instrumentation kill switch.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1214767817210667?focus=true
    case addressBarPerformanceInstrumentation

    /// https://app.asana.com/1/137249556945/project/1203108348835387/task/1220868242347249?focus=true
    case startupFailureMetrics

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866720972159
    case winBackOffer

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211969496845106?focus=true
    case blackFridayCampaign

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218699650746481
    case partnershipsHub

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219810901971905
    case authBackupToken

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866477844148
    case syncCreditCards

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866620280912
    case syncIdentities

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866721266209
    case dataImportNewSafariFilePicker

    /// Imports browsing history from third-party browsers.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219685718776840
    case dataImportHistory

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1211866620524141
    case blurryAddressBarTahoeFix

    /// Prevents IME composition-confirm Return from submitting the address bar.
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1214960575971803?focus=true
    case addressBarIMEConfirmFix

    /// https://app.asana.com/1/137249556945/project/1205842942115003/task/1210884473312053
    case attributedMetrics

    /// https://app.asana.com/1/137249556945/project/1201141132935289/task/1210497696306780?focus=true
    case standaloneMigration

    /// Withdraw from contract in Subscription Settings for international Stripe subscribers
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220034712739320?focus=true
    case stripeInternationalSubscriptionWithdrawal

    /// New popup blocking heuristics based on user interaction timing (internal only)
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212017698257925?focus=true
    case popupBlocking

    /// Web Notifications API polyfill - allows websites to show notifications via native macOS Notification Center
    /// https://app.asana.com/1/137249556945/project/414235014887631/task/1211395954816928?focus=true
    case webNotifications

    /// Enables the Website Permissions entry point in Settings.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218235979978094?focus=true
    case websitePermissionsSettings

    /// Enables the new website permission prompts (Allow this visit / Always allow / Never allow).
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218983616151303?focus=true
    case websitePermissionsPrompts

    /// Shows a survey when quitting the app for the first time in a determined period
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1212242893241885?focus=true
    case firstTimeQuitSurvey

    /// Suppresses the first-time quit survey when termination wasn't initiated by the user
    /// (Sparkle update relaunch, or system logout/restart/shutdown).
    case firstTimeQuitSurveySkipNonUserQuit

    /// Prioritize results where the domain matches the search query when searching passwords & autofill
    case autofillPasswordSearchPrioritizeDomain

    /// Controls visibility of the Passwords menu bar feature
    case autofillPasswordsStatusBar

    /// Warn before quit confirmation overlay
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212444166689969
    case warnBeforeQuit

    /// https://app.asana.com/1/137249556945/project/1201899738287924/task/1212437820560561?focus=true
    case memoryUsageMonitor

    /// Memory Usage Reporting
    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1212762049862432?focus=true
    case memoryUsageReporting

    /// Lazy favicon image loading (default-ON kill switch; off reverts to the legacy eager full-image cache).
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215720761295352
    case faviconLazyImageLoading

    /// Favicon storing improvements: store only the favicons the browser displays — drop favicons larger than the
    /// max display size (64 px), downscaling the single kept larger one — instead of storing every fetched favicon.
    /// Off follows the pre-existing path: every fetched favicon is stored at its original resolution.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215720760576164
    case faviconStoringImprovements

    /// TEMPORARY (remove after rollout): render SVG and PDF favicons with WebKit instead of CoreSVG, which can crash
    /// the app on some filtered SVGs (default-ON kill switch; off reverts to the legacy `NSImage(data:)` decoding).
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220892327254001
    case faviconWebKitSVGRendering

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212901927858518?focus=true
    case aiChatSync

    /// Autoconsent heuristic action
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1214554020534812?focus=true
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
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1216209826654872?focus=true
    case cookiePopupOptInDialog

    /// Failsafe flag for whether the free trial conversion wide event is enabled
    case freeTrialConversionWideEvent

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212901927858518?focus=true
    case supportsSyncChatsDeletion

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213433942918287?focus=true
    case aiChatMultiplePageContexts

    /// Hands a PDF tab to Duck.ai as page context — the document's bytes instead of page markdown.
    /// https://app.asana.com/1/137249556945/project/481882893211075/task/1217621296618559
    case aiChatPdfPageContext

    /// "Ask about page" in the context menu of links on DuckDuckGo search results.
    /// https://app.asana.com/1/137249556945/project/1203972458584429/task/1220825665863928
    case aiChatAskAboutSerpPage

    /// "Ask about page" in the context menu of links on any page other than DuckDuckGo search results.
    /// https://app.asana.com/1/137249556945/project/1203972458584429/task/1220825665863928
    case aiChatAskAboutLinkedPage

    /// Attaches page context to the sidebar by default, replacing the auto-send setting. A manual
    /// remove lasts across navigation until the user attaches again or reopens the sidebar.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219574855267767?focus=true
    case aiChatPageContextAutoAttach

    /// Enables the image generation mode toggle in the Duck.ai omnibar
    case aiChatOmnibarImageGeneration

    /// Enables updated Create Image behavior, including switching unsupported models.
    case updatedCreateImage

    /// Enables the web search tool in the Duck.ai omnibar
    case aiChatOmnibarWebSearch

    /// Enables the reasoning effort picker in the Duck.ai omnibar
    case aiChatOmnibarReasoningEffort

    /// Gates the "Try for free"/"Upgrade" subscription-upsell tags and confirmation dialog on
    /// gated models/reasoning efforts in the Duck.ai omnibar — a kill switch independent of the
    /// underlying tier gating, which stays in effect (gated rows just become inert) if disabled.
    /// https://app.asana.com/1/137249556945/project/1208671677432066/task/1215275657171787
    case aiChatOmnibarSubscriptionUpsell

    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1214283076614743?focus=true
    case aiChatOmnibarVoiceChatAccess

    /// Enables attaching content from multiple open tabs to the Duck.ai sidebar chat.
    /// https://app.asana.com/1/137249556945/task/1214804748957572?focus=true
    case aiChatSidebarAttachMoreTabs

    /// Enables attaching content from multiple open tabs to the Duck.ai omnibar (address bar) chat.
    /// https://app.asana.com/1/137249556945/task/1214804748957575?focus=true
    case aiChatOmnibarAttachMoreTabs

    /// Kill switch for the tab-attachment limit (native omnibar and NTP). Default on.
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1216831900874433?focus=true
    case aiChatTabAttachmentLimit

    /// https://app.asana.com/1/137249556945/task/1213316822018797
    case aiChatSidebarResizable

    /// https://app.asana.com/1/137249556945/project/1148564399326804/task/1213356927349370?focus=true
    case aiChatNtpRecentChats

    /// https://app.asana.com/1/137249556945/task/1213833143996469
    case aiChatNtpViewAllChats

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213622362394873
    case aiChatNtpChatTools

    /// https://app.asana.com/1/137249556945/project/1213083312441631/task/1213493651880757?focus=true
    case aiChatNtpImageGeneration

    /// https://app.asana.com/1/137249556945/project/1213083312441631/task/1213493672373295?focus=true
    case aiChatNtpWebSearch

    /// Enables attaching content from multiple open tabs (and files) to the New Tab Page omnibar Duck.ai chat.
    case aiChatNtpAttachMoreTabs

    /// Duck.ai "Add Screenshot" in the address bar and prompt bar attach menus.
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1215994572643392
    case aiChatOmnibarScreenshot

    /// Duck.ai "Add Screenshot" in the New Tab Page omnibar.
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1215994572643392
    case aiChatNtpScreenshot

    /// Duck.ai "Add Screenshot" in the Duck.ai web app's attach menu (sidebar and full tab).
    case aiChatDuckAiScreenshot

    /// Duck.ai: pasting images and copied files into the address bar and prompt bar prompt.
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1215994572643392
    case aiChatPasteImages

    /// Duck.ai: pasting images and copied files into the New Tab Page omnibar.
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1215994572643392
    case aiChatNtpPasteImages

    /// Duck.ai: turning long pastes in the New Tab Page omnibar into pasted-text attachments.
    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1219223530508187
    case aiChatNtpPastedText

    /// Duck.ai: turning long pastes in the address bar and prompt bar prompt into pasted-text attachments.
    /// https://app.asana.com/1/137249556945/project/1203972458584429/task/1221032379049902
    case aiChatPasteText

    /// Duck.ai: redesigned attachment chips (one rounded pill for image, file, tab and pasted-text chips).
    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1221073716715221
    case aiChatChipRedesign

    /// Enables deleting recent AI chats from the New Tab Page omnibar
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1216469223760067
    case aiChatNtpSuggestionsDeletion

    /// Enables the Duck.ai suggested-prompt chips below the New Tab Page omnibar's Duck.ai input
    case aiChatNtpSuggestedPrompts

    /// Duck.ai: suggestion chips under the omnibar input when an image or file is attached or Create Image is on.
    case aiChatPromptSuggestions

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213279513677422
    case aiChatSidebarFloating

    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1213651763438251
    case sidebarSuggestedPrompts

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213610208091978?focus=true
    case aiChatChromeSidebar

    /// https://app.asana.com/1/137249556945/project/1148564399326804/task/1215556915315562?focus=true
    case aiChatChromeMenuButton

    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1218269247464414?focus=true
    case aiChatChromeMenuChats

    /// Enable Look Up (three-finger click) while keeping link preview disabled
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213489080183740
    case webViewLookUpAction

    /// Keeps a tab's web view transparent until its first page is on screen, so dark mode doesn't flash white
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221412521003581
    case transparentWebViewUntilFirstPaint

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220012766503746?focus=true
    case defaultBrowserWinBackPromo

    /// Enables showing browsing history domains in the first-time quit survey
    case websitesHistoryFirstTimeQuitSurvey

    /// Defers menu population to NSMenuDelegate.menuNeedsUpdate(_:) to avoid expensive eager rebuilds
    case lazyMenuRebuild

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213813585476250?focus=true
    case screenTimeCleaning

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213876665476278?focus=true
    case tabSuspension

    /// Gates the Suspend Tab / Resume Tab context menu actions for debugging purposes
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213883766662888?focus=true
    case tabSuspensionDebugging

    /// Enables the Duck.ai top-level main menu shortcut (macOS only, disabled by default)
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1213833143996470
    case aiChatMainMenuShortcut

    /// Enables the Duck.ai submenu in the more options (hamburger) menu (macOS only, disabled by default)
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1213833143996470
    case aiChatMoreOptionsMenuShortcut

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213973058005627?focus=true
    case aiChatSidebarAboutSchemeNavigationFix

    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1213833143996468?focus=true
    case aiChatViewAllChatsNativeOmnibar

    case aiChatNativeStorage

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1214025222413375
    case aiChatNativeDataAccess

    /// Lets the duckduckgo.com homepage list the user's Duck.ai chats under its chat box.
    case aiChatHomepageChatSuggestions

    /// Surfaces page read failures to the user instead of attaching nothing silently.
    /// https://app.asana.com/1/137249556945/project/1203972458584429/task/1221413723017415
    case aiChatPageContextErrors

    /// Gates the macOS "Customize Responses" native UI (omnibar + New Tab Page entry points).
    /// Internal-only while in development.
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1216299435808476
    case aiChatCustomizeResponses

    /// macOS only. Gates the native-driven Duck.ai voice-chat microphone permission flow
    /// (auto-grant at launch, locked Permission Center row, system-disabled warning UI,
    /// FE→native failure handler that surfaces the popover).
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1214713654448759
    case aiChatNativeVoicePermissionFlow

    /// Routes reload-after-error through `_evaluateJavaScriptWithoutUserGesture` instead of the
    /// legacy `javascript:` URL trampoline. Kill switch — disable remotely to fall back to the
    /// trampoline if the SPI ever misbehaves.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215026874168279
    case newErrorPageReload

    /// Shows a link in Settings → AI Features that opens the Duck.ai Settings modal.
    /// https://app.asana.com/1/137249556945/task/1214533186882448
    case aiChatSettingsLinkInAiFeatures

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215597855114757?focus=true
    case syncScopedAccessCredentials

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215597855114763?focus=true
    case syncCanUseV2ConnectFlow

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215597855114765?focus=true
    case syncCanShowV2ConnectCode

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218374779115683?focus=true
    case syncCanUseExchangeV2Point1

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218374779115690?focus=true
    case syncCanSendExchangeChannelSecret

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217191536064249?focus=true
    case syncCanWriteUnifiedDeviceList

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217191536064261?focus=true
    case syncCanReadUnifiedDeviceList

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220822581493341
    case sendSyncSetupWideEvent

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219707519182266?focus=true
    case syncLoginAuditLog

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219707245498821?focus=true
    case syncLoginNotification

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221064841943089?focus=true
    case syncAuditLogBackgroundPolling

    /// Kill switch for the privacy disclosure shown while a file or image attachment is staged in
    /// a Duck.ai input.
    case aiChatAttachmentPrivacyDisclosure

    /// Gates the bookmarks "Sort by name permanently" action, which permanently reorders the target
    /// folder's direct children alphabetically and persists the new order.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217076881156357?focus=true
    case bookmarksReorderByName

    /// Gates reading the Duck.ai usage-limit snapshot from native storage on Duck.ai input activation,
    /// and the warnings that will be built on top of it. Internal-only while the UI is in development.
    case aiChatUsageWarnings

    /// Promotes the Duck.ai launcher in the New Tab Page AI-mode drawer, then hints at its shortcut.
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1219171139940839
    case aiChatLauncherPromo

    /// Shows the Duck.ai Terms of Service disclaimer under the native Duck.ai input, where clicking Ask accepts them.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218934499511209?focus=true
    case aiChatNativeTermsOfService

    /// Lets the user drag the prompt bar and remembers where it was left.
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1219360966399299?focus=true
    case aiChatDragPromptBar

    /// Offers on-device page summaries and lets Duck.ai run them locally: Apple Intelligence where it's available,
    /// otherwise a downloadable model run by llama.cpp. Internal-only for the first version.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220647281509936
    case aiChatLocalModels

    /// Parent kill switch for the Duck.ai browser tools bridge — with it off there are no tools.
    /// Internal-only while the front end is in development.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218321368831117
    case aiChatBrowserTools

    /// Gates the `listOpenTabs` browser tool.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218321368831117
    case aiChatBrowserToolListOpenTabs

    /// Gates the `searchHistory` browser tool.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218321368831117
    case aiChatBrowserToolSearchHistory

    /// Gates the `switchToTab` browser tool.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218321368831117
    case aiChatBrowserToolSwitchToTab

    /// Gates the `readTabContent` browser tool.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218321368831117
    case aiChatBrowserToolReadTabContent

    /// Gates the `findInPage` browser tool.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218321368831117
    case aiChatBrowserToolFindInPage

    /// Gates the `highlightInPage` browser tool.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218321368831117
    case aiChatBrowserToolHighlightInPage

    /// Gates the `pinTab` browser tool.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217165044799340
    case aiChatBrowserToolPinTab

    /// Gates the `openTab` browser tool.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217165044799340
    case aiChatBrowserToolOpenTab

    /// Gates the `closeTabs` browser tool.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217165044799340
    case aiChatBrowserToolCloseTabs

    /// Gates the `bookmarkTab` browser tool.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217165044799340
    case aiChatBrowserToolBookmarkTab

    /// Gates the `searchDownloads` browser tool.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217165044799340
    case aiChatBrowserToolSearchDownloads

    /// Gates the `searchBookmarks` browser tool.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217165044799340
    case aiChatBrowserToolSearchBookmarks

    /// Gates `requestAccess`: one prompt for the browser tools a Duck.ai chat expects to use.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218321368831117
    case aiChatBrowserToolRequestAccess

    /// Declared Age Range: age signal request
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220879781552636
    case declaredAgeRange

    /// Declared Age Range: age signal request in Sparkle builds
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220932696755654
    case declaredAgeRangeSparkle

    /// Shows the Add to Dock instructions video in the App Store build from calls to action that only offer Add to Dock: the menu items, the New Tab Page card, and Default Browser and Dock prompts that only offer Add to Dock.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220563610417806
    case appStoreAddToDockOnlyCTA

    /// Shows the Add to Dock instructions video before Set as Default in the App Store build, from Default Browser and Dock prompts that offer both actions.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220622522685112
    case appStoreBothDefaultBrowserAndDockCTA

    /// Duck.ai limit extension promo (Boost bonus)
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220338615600254?focus=true
    case aiChatLimitExtensionPromo

    /// New Duck.ai chats start on the default model and effort instead of the last one picked.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220871979531854
    case aiChatNewChatDefaultModel

    /// After a second pick of a non-default model, points Duck.ai users to the default model setting.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221092381002716
    case aiChatDefaultModelNudge

    /// Offers to translate and summarize pages in another language from the Duck.ai tab-bar button.
    /// https://app.asana.com/1/137249556945/project/1203972458584429/task/1220953171633449
    case aiChatOfferTranslationAndSummarize

    /// Duck.ai actions for selected text: a toolbar over the selection and a Duck.ai submenu in the context menu.
    /// https://app.asana.com/1/137249556945/project/1148564399326804/task/1217794811303080
    case aiChatSelectionTools

    /// Removes tracking parameters without `URLComponents`, which is slow and memory-hungry on very large URLs.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220580902953934
    case fastTrackingParameterFilter

    /// Keeps the traffic lights visible in full screen on macOS 27 by observing the frame view's `buttonRevealAmount`
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221025105254367
    case trafficLightObserver

    /// Offers the bundled games on the no-connection error page, and at duck://games.
    /// https://app.asana.com/1/137249556945/task/1221253538627320
    case offlineGames

    /// Exposes the tab hover state and the tab preview window to accessibility. Both are hidden otherwise, UI tests that observe them pass this flag.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1213733523353564
    case tabHoverAccessibilityForUITests
}

extension FeatureFlag: FeatureFlagDescribing {

    /// Cohorts for the onboarding browser colour experiment: only treatment sees the colour picker.
    public enum OnboardingThemeVariantCohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    /// Cohorts for the onboarding favorites step experiment: only treatment sees the step
    public enum OnboardingFavoritesStepCohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    /// Cohorts for the segmented onboarding experiment: only treatment gets the download reason screen
    public enum OnboardingSegmentedCohort: String, FeatureFlagCohortDescribing {
        case control
        case treatment
    }

    private struct Config {
        let defaultValue: FeatureFlagDefaultValue
        let source: FeatureFlagSource
        let supportsLocalOverriding: Bool
        let cohortType: (any FeatureFlagCohortDescribing.Type)?
        let category: FeatureFlagCategory

        init(
            defaultValue: FeatureFlagDefaultValue = .disabled,
            source: FeatureFlagSource,
            supportsLocalOverriding: Bool = true,
            cohortType: (any FeatureFlagCohortDescribing.Type)? = nil,
            category: FeatureFlagCategory = .other
        ) {
            self.defaultValue = defaultValue
            self.source = source
            self.supportsLocalOverriding = supportsLocalOverriding
            self.cohortType = cohortType
            self.category = category
        }
    }

    private var config: Config {
        switch self {
        case .maliciousSiteProtection:
            Config(source: .remoteReleasable(MaliciousSiteProtectionSubfeature.onByDefault))
        case .scamSiteProtection:
            Config(source: .remoteReleasable(MaliciousSiteProtectionSubfeature.scamProtection))
        case .freemiumDBP:
            Config(source: .remoteReleasable(DBPSubfeature.freemium), supportsLocalOverriding: false)
        case .contextualOnboarding:
            Config(defaultValue: .enabled, source: .remoteReleasable(ContextualOnboardingSubfeature.featureEnabled), supportsLocalOverriding: false)
        case .newTabPageRebranding:
            Config(defaultValue: .disabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.appRebranding))
        case .onboardingChromeExtension:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.onboardingChromeExtension))
        case .onboardingThemeVariantExperiment:
            Config(
                defaultValue: .disabled,
                source: .remoteReleasable(MacOSBrowserConfigSubfeature.onboardingThemeVariantExperiment),
                cohortType: OnboardingThemeVariantCohort.self,
                category: .other
            )
        case .onboardingSearchOrChat:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.onboardingSearchOrChat))
        case .onboardingFavoritesStepExperiment:
            Config(
                defaultValue: .disabled,
                source: .remoteReleasable(MacOSBrowserConfigSubfeature.onboardingFavoritesStepExperiment),
                cohortType: OnboardingFavoritesStepCohort.self
            )
        case .onboardingFavoritesStepSitePixels:
            Config(defaultValue: .disabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.onboardingFavoritesStepSitePixels))
        case .onboardingSegmentedExperiment:
            Config(
                defaultValue: .internalOnlyWithCohort(OnboardingSegmentedCohort.control),
                source: .remoteReleasable(MacOSBrowserConfigSubfeature.onboardingSegmentedExperiment),
                cohortType: OnboardingSegmentedCohort.self
            )
        case .fireDialogSimplified:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.fireDialogSimplified))
        case .unknownUsernameCategorization:
            Config(source: .remoteReleasable(AutofillSubfeature.unknownUsernameCategorization), supportsLocalOverriding: false)
        case .credentialsImportPromotionForExistingUsers:
            Config(source: .remoteReleasable(AutofillSubfeature.credentialsImportPromotionForExistingUsers), supportsLocalOverriding: false)
        case .networkProtectionAppStoreSysex:
            Config(source: .remoteReleasable(NetworkProtectionSubfeature.appStoreSystemExtension), category: .vpn)
        case .networkProtectionAppStoreSysexMessage:
            Config(source: .remoteReleasable(NetworkProtectionSubfeature.appStoreSystemExtensionMessage), category: .vpn)
        case .vpnStrictRoutingToggle:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(NetworkProtectionSubfeature.strictRoutingToggle), category: .vpn)
        case .autoUpdateInDEBUG:
            Config(source: .disabled, category: .updates)
        case .autoUpdateInREVIEW:
            Config(source: .disabled, category: .updates)
        case .autofillPartialFormSaves:
            Config(source: .remoteReleasable(AutofillSubfeature.partialFormSaves))
        case .bitwardenConnectionHardening:
            Config(defaultValue: .enabled, source: .remoteReleasable(AutofillSubfeature.bitwardenConnectionHardening))
        case .webExtensions:
            Config(defaultValue: .enabled, source: .remoteReleasable(ExtensionManagementSubfeature.isLaunchedExtensions), category: .webExtensions)
        case .webExtensionsInternal:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(ExtensionManagementSubfeature.isLaunchedExtensionsInternal), category: .webExtensions)
        case .webExtensionUpdateDiscovery:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.updateDiscovery), category: .webExtensions)
        case .webExtensionLightweightReload:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.lightweightReloadOnDataClear), category: .webExtensions)
        case .webExtensionStateRestorationGate:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.stateRestorationGate), category: .webExtensions)
        case .webExtensionUpdatePermissionsPrompt:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.updatePermissionsPrompt), category: .webExtensions)
        case .cpmBackgroundLoadRestart:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.cpmBackgroundLoadRestart), category: .webExtensions)
        case .cpmNetworkProcessRecovery:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.cpmNetworkProcessRecovery), category: .webExtensions)
        case .cpmStableBaseURL:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.cpmStableBaseURL), category: .webExtensions)
        case .cpmUpgradeBeforeLoad:
            Config(defaultValue: .enabled, source: .remoteReleasable(WebExtensionsSubfeature.cpmUpgradeBeforeLoad), category: .webExtensions)
        case .webExtensionBitwarden:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(ExtensionsCatalogSubfeature.bitwarden), category: .webExtensions)
        case .webExtensionOnePassword:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(ExtensionsCatalogSubfeature.onePassword), category: .webExtensions)
        case .webExtensionICloudPasswords:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(ExtensionsCatalogSubfeature.iCloudPasswords), category: .webExtensions)
        case .passwordManagerExtensionPromos:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(ExtensionManagementSubfeature.passwordManagerPromos), category: .webExtensions)
        case .embeddedExtension:
            Config(source: .remoteReleasable(WebExtensionsSubfeature.embeddedExtension), category: .webExtensions)
        case .appleSurrogateRedirection:
            Config(source: .remoteReleasable(TrackerProtectionConfigSubfeature.appleSurrogateRedirection), category: .webExtensions)
        case .adBlockingExtension:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AdBlockingExtensionSubfeature.featureEnabled), category: .adBlocking)
        case .adBlockingExtensionEnabledByDefault:
            Config(source: .remoteReleasable(AdBlockingExtensionSubfeature.featureEnabledByDefault), category: .adBlocking)
        case .segmentSkip:
            Config(defaultValue: .disabled, source: .remoteReleasable(SegmentSkipPrivacySubfeature.softLaunchEnabled), supportsLocalOverriding: true, category: .adBlocking)
        case .forceDarkModeOnWebsites:
            Config(source: .remoteReleasable(ForceDarkModeOnWebsitesSubfeature.featureRollout), category: .webExtensions)
        case .syncSeamlessAccountSwitching:
            Config(source: .remoteReleasable(SyncSubfeature.seamlessAccountSwitching), category: .sync)
        case .tabCrashDebugging:
            Config(source: .disabled)
        case .debugURLScheme:
            Config(source: .disabled)
        case .hoveredLinkTooltipAccessibility:
            Config(source: .disabled)
        case .delayedWebviewPresentation:
            Config(defaultValue: .enabled, source: .remoteReleasable(DelayedWebviewPresentationSubfeature.featureEnabled))
        case .dbpCustomWebViewUserAgent:
            Config(source: .remoteReleasable(DBPSubfeature.customWebViewUserAgent), supportsLocalOverriding: true, category: .dbp)
        case .dbpOptOutRetryError96Hours:
            Config(source: .remoteReleasable(DBPSubfeature.optOutRetryError96Hours), category: .dbp)
        case .dbpExtractedProfileRefresh:
            Config(defaultValue: .enabled, source: .remoteReleasable(DBPSubfeature.extractedProfileRefresh), supportsLocalOverriding: true, category: .dbp)
        case .dbpSchedulerDeferralHandling:
            Config(defaultValue: .enabled, source: .remoteReleasable(DBPSubfeature.schedulerDeferralHandling), supportsLocalOverriding: true, category: .dbp)
        case .dbpUserAssistance:
            Config(defaultValue: .disabled, source: .remoteReleasable(DBPSubfeature.userAssistance), supportsLocalOverriding: true, category: .dbp)
        case .dbpChallengeSolver:
            Config(source: .remoteReleasable(DBPSubfeature.challengeSolver), category: .dbp)
        case .syncSetupBarcodeIsUrlBased:
            Config(source: .remoteReleasable(SyncSubfeature.syncSetupBarcodeIsUrlBased), category: .sync)
        case .syncPairingUrl:
            Config(defaultValue: .enabled, source: .remoteReleasable(SyncSubfeature.syncPairingUrl), category: .sync)
        case .exchangeKeysToSyncWithAnotherDevice:
            Config(source: .remoteReleasable(SyncSubfeature.exchangeKeysToSyncWithAnotherDevice), category: .sync)
        case .canScanUrlBasedSyncSetupBarcodes:
            Config(source: .remoteReleasable(SyncSubfeature.canScanUrlBasedSyncSetupBarcodes), category: .sync)
        case .aiChatPageContext:
            Config(source: .remoteReleasable(AIChatSubfeature.pageContext), category: .duckAI)
        case .aiChatSelectionContext:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.selectionContext), category: .duckAI)
        case .aiChatKeepSession:
            Config(source: .remoteReleasable(AIChatSubfeature.keepSession), category: .duckAI)
        case .aiChatSuggestions:
            Config(defaultValue: .enabled, source: .remoteReleasable(DuckAiChatHistorySubfeature.featureEnabled), category: .duckAI)
        case .aiChatOmnibarTools:
            Config(source: .remoteReleasable(AIChatSubfeature.omnibarTools), category: .duckAI)
        case .aiChatOnboardingToggleAffectsNtpAndDdg:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.onboardingToggleAffectsNtpAndDdg), category: .duckAI)
        case .osSupportForceUnsupportedMessage:
            Config(source: .disabled, category: .osSupportWarnings)
        case .osSupportWarning:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.osSupportWarning), category: .osSupportWarnings)
        case .passkeyRequestCancellation:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.passkeyRequestCancellation))
        case .hangReporting:
            Config(source: .remoteReleasable(MacOSBrowserConfigSubfeature.hangReporting))
        case .newTabPageOmnibar:
            Config(source: .remoteReleasable(HtmlNewTabPageSubfeature.omnibar))
        case .newTabPageTabIDs:
            Config(source: .remoteReleasable(HtmlNewTabPageSubfeature.newTabPageTabIDs))
        case .ntpSearchSuggestionsDeletion:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(HtmlNewTabPageSubfeature.searchSuggestionsDeletion))
        case .supportsAlternateStripePaymentFlow:
            Config(defaultValue: .enabled, source: .remoteReleasable(PrivacyProSubfeature.supportsAlternateStripePaymentFlow), category: .subscription)
        case .stripeProductsByPlanCountry:
            Config(defaultValue: .enabled, source: .remoteReleasable(PrivacyProSubfeature.stripeProductsByPlanCountry), category: .subscription)
        case .newSyncEntryPoints:
            Config(source: .remoteReleasable(SyncSubfeature.newSyncEntryPoints))
        case .syncFeatureLevel3:
            Config(source: .remoteReleasable(SyncSubfeature.level3AllowCreateAccount))
        case .automaticUpdatesOnly:
            Config(source: .remoteReleasable(MacOSBrowserConfigSubfeature.automaticUpdatesOnly), category: .updates)
        case .skipReleaseNotesUpdateCheck:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(MacOSBrowserConfigSubfeature.skipReleaseNotesUpdateCheck), category: .updates)
        case .moreProminentUpdates:
            Config(source: .remoteReleasable(MacOSBrowserConfigSubfeature.moreProminentUpdates), category: .updates)
        case .unifiedURLPredictor:
            Config(source: .remoteReleasable(MacOSBrowserConfigSubfeature.unifiedURLPredictor))
        case .addressBarPerformanceInstrumentation:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.addressBarPerformanceInstrumentation))
        case .startupFailureMetrics:
            Config(defaultValue: .disabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.startupFailureMetrics), category: .other)
        case .winBackOffer:
            Config(source: .remoteReleasable(PrivacyProSubfeature.winBackOffer), category: .vpn)
        case .blackFridayCampaign:
            Config(source: .remoteReleasable(PrivacyProSubfeature.blackFridayCampaign), category: .subscription)
        case .partnershipsHub:
            Config(source: .remoteReleasable(PrivacyProSubfeature.partnershipsHub), category: .subscription)
        case .authBackupToken:
            Config(source: .disabled, category: .subscription)
        case .syncCreditCards:
            Config(defaultValue: .enabled, source: .remoteReleasable(SyncSubfeature.syncCreditCards))
        case .syncIdentities:
            Config(defaultValue: .enabled, source: .remoteReleasable(SyncSubfeature.syncIdentities))
        case .dataImportNewSafariFilePicker:
            Config(defaultValue: .enabled, source: .remoteReleasable(DataImportSubfeature.newSafariFilePicker))
        case .dataImportHistory:
            Config(defaultValue: .enabled, source: .remoteReleasable(DataImportSubfeature.historyImport))
        case .blurryAddressBarTahoeFix:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.blurryAddressBarTahoeFix))
        case .addressBarIMEConfirmFix:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.addressBarIMEConfirmFix))
        case .attributedMetrics:
            Config(defaultValue: .enabled, source: .remoteReleasable(AttributedMetricsSubfeature.featureEnabled))
        case .standaloneMigration:
            Config(source: .remoteReleasable(AIChatSubfeature.standaloneMigration), category: .duckAI)
        case .stripeInternationalSubscriptionWithdrawal:
            Config(source: .remoteReleasable(PrivacyProSubfeature.stripeInternationalSubscriptionWithdrawal), category: .subscription)
        case .popupBlocking:
            Config(defaultValue: .enabled, source: .remoteReleasable(PopupBlockingSubfeature.featureEnabled), category: .popupBlocking)
        case .webNotifications:
            Config(source: .remoteReleasable(MacOSBrowserConfigSubfeature.webNotifications), category: .webNotifications)
        case .websitePermissionsSettings:
            Config(defaultValue: .enabled,
                   source: .remoteReleasable(MacOSBrowserConfigSubfeature.websitePermissionsSettings),
                   supportsLocalOverriding: true)
        case .websitePermissionsPrompts:
            Config(defaultValue: .enabled,
                   source: .remoteReleasable(MacOSBrowserConfigSubfeature.websitePermissionsPrompts),
                   supportsLocalOverriding: true)
        case .firstTimeQuitSurvey:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.firstTimeQuitSurvey))
        case .firstTimeQuitSurveySkipNonUserQuit:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.firstTimeQuitSurveySkipNonUserQuit))
        case .autofillPasswordSearchPrioritizeDomain:
            Config(defaultValue: .enabled, source: .remoteReleasable(AutofillSubfeature.autofillPasswordSearchPrioritizeDomain))
        case .autofillPasswordsStatusBar:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AutofillSubfeature.autofillPasswordsStatusBar))
        case .warnBeforeQuit:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.warnBeforeQuit))
        case .memoryUsageMonitor:
            Config(source: .disabled)
        case .memoryUsageReporting:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.memoryUsageReporting))
        case .faviconLazyImageLoading:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.faviconLazyImageLoading))
        case .faviconStoringImprovements:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.faviconStoringImprovements))
        case .faviconWebKitSVGRendering:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.faviconWebKitSVGRendering))
        case .aiChatSync:
            Config(source: .remoteReleasable(SyncSubfeature.aiChatSync))
        case .heuristicAction:
            Config(source: .remoteReleasable(AutoconsentSubfeature.heuristicAction))
        case .heuristicHitTest:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AutoconsentSubfeature.heuristicHitTest), category: .popupBlocking)
        case .popupMutationObserver:
            Config(source: .remoteReleasable(AutoconsentSubfeature.popupMutationObserver), category: .popupBlocking)
        case .cookiePopupOptInDialog:
            Config(source: .remoteReleasable(AutoconsentSubfeature.cookiePopupOptInDialog), category: .popupBlocking)
        case .freeTrialConversionWideEvent:
            Config(defaultValue: .enabled, source: .remoteReleasable(PrivacyProSubfeature.freeTrialConversionWideEvent))
        case .supportsSyncChatsDeletion:
            Config(source: .remoteReleasable(AIChatSubfeature.supportsSyncChatsDeletion))
        case .aiChatMultiplePageContexts:
            Config(source: .remoteReleasable(AIChatSubfeature.multiplePageContexts), category: .duckAI)
        case .aiChatPdfPageContext:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.pdfPageContext), category: .duckAI)
        case .aiChatAskAboutSerpPage:
            Config(defaultValue: .disabled, source: .remoteReleasable(AIChatSubfeature.askAboutSerpPage), category: .duckAI)
        case .aiChatAskAboutLinkedPage:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.askAboutLinkedPage), category: .duckAI)
        case .aiChatPageContextAutoAttach:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.pageContextAutoAttach), category: .duckAI)
        case .aiChatOmnibarImageGeneration:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.omnibarImageGeneration), category: .duckAI)
        case .updatedCreateImage:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.updatedCreateImage), category: .duckAI)
        case .aiChatOmnibarWebSearch:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.omnibarWebSearch), category: .duckAI)
        case .aiChatOmnibarReasoningEffort:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.omnibarReasoningEffort), category: .duckAI)
        case .aiChatOmnibarSubscriptionUpsell:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.omnibarSubscriptionUpsell), category: .duckAI)
        case .aiChatOmnibarVoiceChatAccess:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.omnibarVoiceChatAccess), category: .duckAI)
        case .aiChatSidebarAttachMoreTabs:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.sidebarAttachMoreTabs), category: .duckAI)
        case .aiChatOmnibarAttachMoreTabs:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.omnibarAttachMoreTabs), category: .duckAI)
        case .aiChatTabAttachmentLimit:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.tabAttachmentLimit), category: .duckAI)
        case .aiChatSidebarResizable:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.sidebarResizable), category: .duckAI)
        case .aiChatNtpRecentChats:
            Config(source: .remoteReleasable(AIChatSubfeature.ntpRecentChats), category: .duckAI)
        case .aiChatNtpViewAllChats:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.ntpViewAllChats), category: .duckAI)
        case .aiChatNtpChatTools:
            Config(source: .remoteReleasable(AIChatSubfeature.ntpChatTools), category: .duckAI)
        case .aiChatNtpImageGeneration:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.ntpImageGeneration), category: .duckAI)
        case .aiChatNtpWebSearch:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.ntpWebSearch), category: .duckAI)
        case .aiChatNtpAttachMoreTabs:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.ntpAttachMoreTabs), category: .duckAI)
        case .aiChatOmnibarScreenshot:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.omnibarScreenshot), category: .duckAI)
        case .aiChatNtpScreenshot:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.ntpScreenshot), category: .duckAI)
        case .aiChatDuckAiScreenshot:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.duckAiScreenshot), category: .duckAI)
        case .aiChatPasteImages:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.pasteImages), category: .duckAI)
        case .aiChatNtpPasteImages:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.ntpPasteImages), category: .duckAI)
        case .aiChatNtpPastedText:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.ntpPastedText), category: .duckAI)
        case .aiChatPasteText:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.pasteText), category: .duckAI)
        case .aiChatChipRedesign:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.chipRedesign), category: .duckAI)
        case .aiChatNtpSuggestionsDeletion:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.ntpSuggestionsDeletion), category: .duckAI)
        case .aiChatNtpSuggestedPrompts:
            Config(defaultValue: .disabled, source: .remoteReleasable(AIChatSubfeature.ntpSuggestedPrompts), category: .duckAI)
        case .aiChatPromptSuggestions:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.promptSuggestions), category: .duckAI)
        case .aiChatSidebarFloating:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.sidebarFloating), category: .duckAI)
        case .sidebarSuggestedPrompts:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.sidebarSuggestedPrompts), category: .duckAI)
        case .aiChatChromeSidebar:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.sidebar), category: .duckAI)
        case .aiChatChromeMenuButton:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.chromeMenuButton), category: .duckAI)
        case .aiChatChromeMenuChats:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.addressBarRecentChats), category: .duckAI)
        case .webViewLookUpAction:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.webViewLookUpAction))
        case .transparentWebViewUntilFirstPaint:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.transparentWebViewUntilFirstPaint))
        case .defaultBrowserWinBackPromo:
            Config(defaultValue: .enabled, source: .remoteReleasable(PromoQueueSubfeature.defaultBrowserWinBackPromo))
        case .websitesHistoryFirstTimeQuitSurvey:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.websitesHistoryFirstTimeQuitSurvey))
        case .lazyMenuRebuild:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.lazyMenuRebuild))
        case .screenTimeCleaning:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.screenTimeCleaning))
        case .tabSuspension:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(TabSuspensionSubfeature.memoryPressureTrigger))
        case .tabSuspensionDebugging:
            Config(source: .disabled)
        case .aiChatMoreOptionsMenuShortcut:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.moreOptionsMenuShortcut), category: .duckAI)
        case .aiChatMainMenuShortcut:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.mainMenuShortcut), category: .duckAI)
        case .aiChatSidebarAboutSchemeNavigationFix:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.sidebarAboutSchemeNavigationFix), category: .duckAI)
        case .aiChatViewAllChatsNativeOmnibar:
            Config(defaultValue: .enabled,
                   source: .remoteReleasable(AIChatSubfeature.viewAllChatsNativeOmnibar),
                   category: .duckAI)
        case .aiChatNativeStorage:
            Config(source: .remoteReleasable(AIChatSubfeature.nativeStorage), category: .duckAI)
        case .aiChatNativeDataAccess:
            Config(source: .remoteReleasable(AIChatSubfeature.nativeDataAccess), category: .duckAI)
        case .aiChatHomepageChatSuggestions:
            Config(source: .remoteReleasable(AIChatSubfeature.homepageChatSuggestions), category: .duckAI)
        case .aiChatPageContextErrors:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.pageContextErrors), category: .duckAI)
        case .aiChatCustomizeResponses:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.customizeResponses), category: .duckAI)
        case .aiChatNativeVoicePermissionFlow:
            Config(defaultValue: .enabled,
                   source: .remoteReleasable(AIChatSubfeature.nativeVoicePermissionFlow),
                   supportsLocalOverriding: true,
                   category: .duckAI)
        case .newErrorPageReload:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.newErrorPageReload))
        case .aiChatSettingsLinkInAiFeatures:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.settingsLinkInAiFeatures), category: .duckAI)
        case .syncScopedAccessCredentials:
            Config(source: .remoteReleasable(SyncSubfeature.scopedAccessCredentials), category: .sync)
        case .syncCanUseV2ConnectFlow:
            Config(source: .remoteReleasable(SyncSubfeature.canUseV2ConnectFlow), category: .sync)
        case .syncCanShowV2ConnectCode:
            Config(source: .remoteReleasable(SyncSubfeature.canShowV2ConnectCode), category: .sync)
        case .syncCanUseExchangeV2Point1:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(SyncSubfeature.canUseExchangeV2Point1), category: .sync)
        case .syncCanSendExchangeChannelSecret:
            Config(defaultValue: .enabled, source: .remoteReleasable(SyncSubfeature.canSendExchangeChannelSecret), category: .sync)
        case .syncCanWriteUnifiedDeviceList:
            Config(source: .remoteReleasable(SyncSubfeature.canWriteUnifiedDeviceList), category: .sync)
        case .syncCanReadUnifiedDeviceList:
            Config(source: .remoteReleasable(SyncSubfeature.canReadUnifiedDeviceList), category: .sync)
        case .sendSyncSetupWideEvent:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(SyncSubfeature.sendSyncSetupWideEvent), category: .sync)
        case .syncLoginAuditLog:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(SyncSubfeature.loginAuditLog), category: .sync)
        case .syncLoginNotification:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(SyncSubfeature.loginNotification), category: .sync)
        case .syncAuditLogBackgroundPolling:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(SyncSubfeature.auditLogBackgroundPolling), category: .sync)
        case .bookmarksReorderByName:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.bookmarksReorderByName))
        case .aiChatUsageWarnings:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.usageWarnings), category: .duckAI)
        case .aiChatLauncherPromo:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.launcherPromo), category: .duckAI)
        case .aiChatNativeTermsOfService:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.nativeTermsOfService), category: .duckAI)
        case .aiChatDragPromptBar:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.dragPromptBar), category: .duckAI)
        case .aiChatLocalModels:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.localModels), category: .duckAI)
        case .aiChatAttachmentPrivacyDisclosure:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.attachmentPrivacyDisclosure), category: .duckAI)
        case .aiChatBrowserTools:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.featureEnabled), category: .duckAI)
        case .aiChatBrowserToolListOpenTabs:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.listOpenTabs), category: .duckAI)
        case .aiChatBrowserToolSearchHistory:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.searchHistory), category: .duckAI)
        case .aiChatBrowserToolSwitchToTab:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.switchToTab), category: .duckAI)
        case .aiChatBrowserToolReadTabContent:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.readTabContent), category: .duckAI)
        case .aiChatBrowserToolFindInPage:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.findInPage), category: .duckAI)
        case .aiChatBrowserToolHighlightInPage:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.highlightInPage), category: .duckAI)
        case .aiChatBrowserToolPinTab:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.pinTab), category: .duckAI)
        case .aiChatBrowserToolOpenTab:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.openTab), category: .duckAI)
        case .aiChatBrowserToolCloseTabs:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.closeTabs), category: .duckAI)
        case .aiChatBrowserToolBookmarkTab:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.bookmarkTab), category: .duckAI)
        case .aiChatBrowserToolSearchDownloads:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.searchDownloads), category: .duckAI)
        case .aiChatBrowserToolSearchBookmarks:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.searchBookmarks), category: .duckAI)

        case .aiChatBrowserToolRequestAccess:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatBrowserToolsSubfeature.requestAccess), category: .duckAI)

        case .declaredAgeRange:
            Config(defaultValue: .disabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.declaredAgeRange))
        case .declaredAgeRangeSparkle:
            Config(defaultValue: .disabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.declaredAgeRangeSparkle))
        case .appStoreAddToDockOnlyCTA:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.appStoreAddToDockOnlyCTA))
        case .appStoreBothDefaultBrowserAndDockCTA:
            Config(defaultValue: .disabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.appStoreBothDefaultBrowserAndDockCTA))
        case .aiChatLimitExtensionPromo:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.chatLimitExtensionPromo), category: .duckAI)
        case .aiChatNewChatDefaultModel:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.newChatDefaultModel), category: .duckAI)
        case .aiChatDefaultModelNudge:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(AIChatSubfeature.defaultModelNudge), category: .duckAI)
        case .aiChatOfferTranslationAndSummarize:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.offerTranslationAndSummarize), category: .duckAI)
        case .aiChatSelectionTools:
            Config(defaultValue: .enabled, source: .remoteReleasable(AIChatSubfeature.selectionTools), category: .duckAI)
        case .fastTrackingParameterFilter:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(MacOSBrowserConfigSubfeature.fastTrackingParameterFilter))
        case .trafficLightObserver:
            Config(defaultValue: .enabled, source: .remoteReleasable(MacOSBrowserConfigSubfeature.trafficLightObserver))
        case .offlineGames:
            Config(defaultValue: .internalOnly, source: .remoteReleasable(MacOSBrowserConfigSubfeature.offlineGames))
        case .tabHoverAccessibilityForUITests:
            Config(source: .disabled)
        }
    }

    public var defaultValue: FeatureFlagDefaultValue { config.defaultValue }
    public var source: FeatureFlagSource { config.source }
    public var supportsLocalOverriding: Bool { config.supportsLocalOverriding }
    public var cohortType: (any FeatureFlagCohortDescribing.Type)? { config.cohortType }
}

extension FeatureFlag: FeatureFlagCategorization {
    public var category: FeatureFlagCategory { config.category }
}

public extension FeatureFlagger {

    func isFeatureOn(_ featureFlag: FeatureFlag) -> Bool {
        isFeatureOn(for: featureFlag)
    }
}

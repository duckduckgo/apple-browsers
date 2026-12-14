//
//  PrivacyFeature.swift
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

/// Features whose `rawValue` should be the key to access their corresponding `PrivacyConfigurationData.PrivacyFeature` object
public enum PrivacyFeature: String {
    case contentBlocking
    case trackerProtection
    case duckPlayer
    case fingerprintingTemporaryStorage
    case fingerprintingBattery
    case fingerprintingScreenSize
    case fingerprintingCanvas
    case gpc
    case httpsUpgrade = "https"
    case autoconsent
    case autofill
    case autofillBreakageReporter
    case ampLinks
    case trackingParameters
    case customUserAgent
    case referrer
    case adClickAttribution
    case windowsWaitlist
    case windowsDownloadLink
    case incontextSignup
    case newTabSearchField
    case dbp
    case sync
    case privacyDashboard
    case updates
    case privacyPro
    case sslCertificates
    case toggleReports
    case maliciousSiteProtection
    case brokenSitePrompt
    case remoteMessaging
    case additionalCampaignPixelParams
    case syncPromotion
    case autofillSurveys
    case marketplaceAdPostback
    case networkProtection
    case aiChat
    case contextualOnboarding
    case textZoom
    case adAttributionReporting
    case forceOldAppDelegate
    case htmlHistoryPage
    case tabManager
    case tabSuspension
    case tabSwitcherTrackerCount
    case webViewStateRestoration
    case experimentalTheming
    case setAsDefaultAndAddToDock
    case contentScopeExperiments
    case macOSBrowserConfig
    case iOSBrowserConfig
    case segmentSkip
    // Demonstrative case for default value. Remove once a real-world feature is added
    case intentionallyLocalOnlyFeatureForTests
    case delayedWebviewPresentation
    case disableFireAnimation
    case htmlNewTabPage
    case daxEasterEggLogos
    case daxEasterEggPermanentLogo
    case openFireWindowByDefault
    case attributedMetrics
    case dataImport
    case duckAiChatHistory
    case popupBlocking
    case pageContext
    case webExtensions
    case chromeWebstorePatching
    case extensionManagement
    case extensionsCatalog
    case forceDarkModeOnWebsites
    case promoQueue
    case adBlockingExtension
    case eventHub
    case aiChatBrowserTools
    case pageTranslation
    case browserUiLock
    /// The content-scope-scripts feature that reports text selections. Native reads its settings and writes its
    /// state into the injected config; the `aiChat` sub-feature of the same name gates it.
    case selectionTools
}

/// An abstraction to be implemented by any "subfeature" of a given `PrivacyConfiguration` feature.
/// The `rawValue` should be the key to access their corresponding `PrivacyConfigurationData.PrivacyFeature.Feature` object
/// `parent` corresponds to the top level feature under which these subfeatures can be accessed
public protocol PrivacySubfeature: RawRepresentable where RawValue == String {
    var parent: PrivacyFeature { get }
}

// MARK: Subfeature definitions

public enum MacOSBrowserConfigSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature {
        .macOSBrowserConfig
    }

    // Demonstrative case for default value. Remove once a real-world feature is added
    case intentionallyLocalOnlySubfeatureForTests

    /// Address-bar render-performance instrumentation kill switch.
    case addressBarPerformanceInstrumentation

    /// https://app.asana.com/1/137249556945/project/1203108348835387/task/1220868242347249?focus=true
    case startupFailureMetrics

    /// Hang reporting feature flag
    case hangReporting

    /// Cancels WebKit's pending passkey request before WebKit starts the next one
    case passkeyRequestCancellation

    /// App rebranding feature flag
    case appRebranding

    /// New Tab Page rebranding feature flag
    case newTabPageRebranding

    /// Remote kill switch for native unsupported-OS messaging (launch alert, About/Feedback info box).
    /// Enabled by default; set to `disabled` in privacy config to suppress the messaging.
    case osSupportWarning

    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1211260578559159?focus=true
    case unifiedURLPredictor

    // Gradual rollout for new Fire dialog replacing the legacy popover
    // https://app.asana.com/1/137249556945/project/72649045549333/task/1210417832822045
    case fireDialog

    // Controls visibility of the "Manage individual sites" link in the Fire dialog
    case fireDialogIndividualSitesLink

    // Simplified Fire dialog
    // https://app.asana.com/1/137249556945/project/1208671677432066/task/1214715437711872?focus=true
    case fireDialogSimplified

    /// Use WKDownload for favicon fetching to bypass App Transport Security restrictions on HTTP URLs
    case faviconWKDownload

    /// Load favicon images from disk on demand and store them in an in-memory cache.
    case faviconLazyImageLoading

    /// Favicon storing improvements: store only the favicons the browser displays, dropping and downscaling larger ones.
    case faviconStoringImprovements

    /// Temporary: render SVG and PDF favicons with WebKit instead of CoreSVG (off reverts to the legacy decoding).
    case faviconWebKitSVGRendering

    /// Hide manual update option and always use automatic updates
    case automaticUpdatesOnly

    /// Skip the automatic update check triggered when the release notes page loads
    case skipReleaseNotesUpdateCheck

    /// Makes updates more prominent, such as in the address bar and browser menu
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219579052808597?focus=true
    case moreProminentUpdates

    /// Warn before quit confirmation overlay
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1212444166689969
    case warnBeforeQuit

    /// Feature flag for a macOS Tahoe fix only
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1211448334620171?focus=true
    case blurryAddressBarTahoeFix

    /// Prevents IME composition-confirm Return from submitting the address bar.
    case addressBarIMEConfirmFix

    /// Feature Flag for the First Time Quit Survey
    /// https://app.asana.com/1/137249556945/inbox/1203972458584425/item/1212200919350194/story/1212483080081687
    case firstTimeQuitSurvey

    /// Suppresses the first-time quit survey when termination wasn't initiated by the user
    /// (Sparkle update relaunch, or system logout/restart/shutdown).
    case firstTimeQuitSurveySkipNonUserQuit

    /// Web Notifications API polyfill - allows websites to show notifications via native macOS Notification Center
    /// https://app.asana.com/1/137249556945/project/414235014887631/task/1211395954816928?focus=true
    case webNotifications

    /// Enables the Website Permissions entry point in Settings.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218235979978094?focus=true
    case websitePermissionsSettings

    /// Enables the new website permission prompts (Allow this visit / Always allow / Never allow).
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1218983616151303?focus=true
    case websitePermissionsPrompts

    /// Memory Pressure Reporter
    /// https://app.asana.com/1/137249556945/project/1201048563534612/task/1212762049862427?focus=true
    case memoryPressureReporting

    /// Memory Usage Reporting
    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1212762049862432?focus=true
    case memoryUsageReporting

    /// Ctrl+click compatibility fix to preserve right click behavior
    case controlClickFix

    /// Enable Look Up (three-finger click) while keeping link preview disabled
    case webViewLookUpAction

    /// Keeps a tab's web view transparent until its first page is on screen, so dark mode doesn't flash white
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221412521003581
    case transparentWebViewUntilFirstPaint

    /// Enables showing browsing history domains in the first-time quit survey
    case websitesHistoryFirstTimeQuitSurvey

    /// Autoplay policy control via WKWebpagePreferences
    case autoplayPolicy

    /// Enables lazy reload for the more options menu
    case lazyMenuRebuild

    case screenTimeCleaning

    /// Option to install Chrome extension during onboarding (DMG only)
    case onboardingChromeExtension

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220508765107909
    case onboardingSearchOrChat

    /// https://app.asana.com/1/137249556945/task/1219830175419009
    case onboardingFavoritesStepExperiment

    case onboardingFavoritesStepSitePixels

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221128319329886
    case onboardingSegmentedExperiment

    /// Routes reload-after-error through `_evaluateJavaScriptWithoutUserGesture` instead of the
    /// legacy `javascript:` URL trampoline. Kill switch — disable remotely to revert to the
    /// trampoline if the SPI ever misbehaves.
    case newErrorPageReload

    /// "Sort by name permanently" — permanently reorders a bookmark folder's direct children alphabetically.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217076881156357?focus=true
    case bookmarksReorderByName

    /// Page Signals: Extended Site Breakage Diagostics
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219073365875860
    case pageSignals

    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220580902953934
    case fastTrackingParameterFilter

    /// Shows the Add to Dock instructions video in the App Store build from calls to action that only offer Add to Dock: the menu items, the New Tab Page card, and Default Browser and Dock prompts that only offer Add to Dock.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220563610417806
    case appStoreAddToDockOnlyCTA

    /// Shows the Add to Dock instructions video before Set as Default in the App Store build, from Default Browser and Dock prompts that offer both actions.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220622522685112
    case appStoreBothDefaultBrowserAndDockCTA

    /// Declared Age Range: age signal request
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220879781552636
    case declaredAgeRange

    /// Declared Age Range: age signal request in Sparkle builds
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220932696755654
    case declaredAgeRangeSparkle

    /// Keeps the traffic lights visible in full screen on macOS 27 by observing the frame view's `buttonRevealAmount`
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221025105254367
    case trafficLightObserver

    /// Offline games on the no-connection error page and at duck://games
    /// https://app.asana.com/1/137249556945/task/1221253538627320
    case offlineGames
}

public enum TabManagerSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature {
        .tabManager
    }

    case multiSelection
}

public enum AutofillSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature {
        .autofill
    }

    case credentialsAutofill
    case credentialsSaving
    case inlineIconCredentials
    case accessCredentialManagement
    case autofillPasswordGeneration
    case onByDefault
    case onForExistingUsers
    case unknownUsernameCategorization
    case credentialsImportPromotionForExistingUsers
    case partialFormSaves
    case autofillCreditCards
    case autofillCreditCardsOnByDefault
    case passwordVariantCategorization
    case autocompleteAttributeSupport
    case inputFocusApi
    case canPromoteImportPasswordsInPasswordManagement
    case canPromoteImportPasswordsInBrowser
    case autofillExtensionSettings
    case canPromoteAutofillExtensionInBrowser
    case canPromoteAutofillExtensionInPasswordManagement
    case migrateKeychainAccessibility
    case autofillPasswordSearchPrioritizeDomain
    case autofillPasswordsStatusBar
    case bitwardenConnectionHardening
}

public enum DBPSubfeature: String, Equatable, PrivacySubfeature {
    public var parent: PrivacyFeature {
        .dbp
    }

    case waitlist
    case waitlistBetaActive
    case freemium
    case foregroundRunningOnAppActive
    case continuedProcessing
    case pirRollout
    case goToMarket
    case customWebViewUserAgent
    case freemiumPIR
    case optOutRetryError96Hours
    case extractedProfileRefresh
    case schedulerDeferralHandling
    case challengeSolver
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220484289854550
    case userAssistance
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220132297723303
    case emailOptOut
}

public enum AIChatSubfeature: String, Equatable, PrivacySubfeature {
    public var parent: PrivacyFeature {
        .aiChat
    }

    /// Displays the AI Chat icon in the iOS browsing menu toolbar.
    case browsingToolbarShortcut

    /// Displays the AI Chat icon in the iOS address bar while on a SERP.
    case addressBarShortcut

    /// Web and native integration for opening AI Chat in a custom webview.
    case deepLink

    /// Keep AI Chat session after the user closes it
    case keepSession

    /// Adds capability to load AI Chat in a sidebar
    case sidebar

    /// Single "Ask Duck.ai" menu button (New Chat / Ask About Page) replacing the two-part split button.
    case chromeMenuButton

    /// Global switch to disable all AI Chat related functionality
    case globalToggle

    /// Kill switch for the privacy disclosure shown while a file or image attachment is staged.
    case attachmentPrivacyDisclosure

    /// Adds support for passing currently visible website context to the sidebar
    case pageContext

    /// Enables the "Attach to Duck.ai" context-menu item that attaches selected text as the sidebar's page context
    case selectionContext

    case sidebarSuggestedPrompts

    /// Enables updated AI features settings screen
    case aiFeaturesSettingsUpdate

    /// Show AI Chat address bar choice screen
    case showAIChatAddressBarChoiceScreen

    /// Adds toggle for controlling  'Ask Follow-Up Questions' setting.
    case serpSettingsFollowUpQuestions

    /// Rollout feature flag for entry point improvements
    case improvements

    /// Allows user to clear AI Chat history with the fire button or auto-clear
    case clearAIChatHistory

    /// Enables native-side support for standalone migration flows in AI Chat
    case standaloneMigration

    /// Enables Duck.ai query experiment during onboarding
    case onboardingDuckAIQueryExperiment

    /// Enables Duck.ai query experiment with tracker-blocking demo during onboarding
    case onboardingDuckAIQueryTrackersDemoExperiment

    /// Enables the omnibar tools (customize, search toggle, image upload) for AI Chat
    case omnibarTools

    /// Enables the default omnibar toggle position setting for AI Chat
    case omnibarDefaultPosition

    /// Enables updated model picker with BE-driven sorting and sublines for models.
    case updatedModelPicker

    /// Enables updated `Create image` tool behavior.
    case updatedCreateImage

    /// Hides the Search↔Duck.ai toggle in the unified input when the user is on a Duck.ai tab,
    /// regardless of the user's `Settings → Address Bar → Show Duck.ai Toggle` preference. Lets us
    /// roll out the new Duck.ai-tab nav UI (no toggle on chat) independently of the master flag.
    case aiChatTabHideToggle

    /// Enables Unified Toggle Input inside the iOS contextual AI chat sheet.
    case contextualUnifiedToggleInput

    /// Enables attaching content from multiple open tabs in the iOS contextual AI chat sheet.
    case contextualAttachMoreTabs

    /// Enables Ask Duck.ai actions for web tabs in the iOS tab switcher.
    case tabSwitcherMenus

    /// Enables the address-bar Duck.ai menu and the floating contextual input that replaces the
    /// pre-submit contextual sheet on iPhone.
    case contextualFloatingInput

    /// Enables Chats in the iOS address-bar and macOS tab-bar Duck.ai menus.
    case addressBarRecentChats

    /// Kill switch for routing native image/file paste into the unified input attachment strip.
    case unifiedToggleInputAttachmentPaste

    /// Kill switch for the on-device check that adds a delay bucket when input is resubmitted in the other mode.
    /// https://app.asana.com/1/137249556945/project/1201392122292466/task/1220262429487643
    case unifiedToggleInputResubmitDetection

    /// Kill switch for the native input attachment privacy disclosure.
    case unifiedToggleInputAttachmentPrivacy

    /// Sweeps a stroke along the keyboard's top edge when it comes up for the native Duck.ai input.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220139278590013
    case unifiedToggleInputKeyboardEdgeSweep

    /// Shows chips for what Duck.ai can do above the native input on a blank new chat (iPhone).
    /// https://app.asana.com/0/0/1218264470262324/f
    case newChatHints
    /// Simplifies the Duck.ai prompt box on iPhone: one ⊕ menu holds the attachments and tools, the tools button
    /// and Customize Responses leave the input, and Chats gets a Duck.ai Settings button.
    /// https://app.asana.com/0/0/1220262271015348/f
    case unifiedToggleInputSimplifiedPromptBox

    /// Controls the attachment privacy disclosure in Duck.ai on iPad.
    case iPadAttachmentPrivacy

    /// Signals that the iOS app should display duck.ai chats in "contextual mode" when opened from specific entry points
    case contextualDuckAIMode

    /// Controls whether automatic page context attachment defaults to enabled
    case autoAttachContextByDefault

    /// Signals that the iPad app should display the duck.ai toggle
    case iPadAIChatToggle

    /// Controls deletion of Synced chats
    case supportsSyncChatsDeletion

    /// Controls pin/unpin updates of Synced chats
    case supportsSyncChatsUpdate

    /// Duck.ai actions on selected text in the browser, offered from the selection edit menu.
    case textActions

    /// Shows a link in Settings → AI Features that opens the Duck.ai Settings modal.
    case settingsLinkInAiFeatures

    case sidebarResizable

    case sidebarFloating

    /// Enables recent AI chats on the New Tab Page omnibar
    case ntpRecentChats

    /// Enables the "View all chats" button on the New Tab Page omnibar
    case ntpViewAllChats

    /// Enables AI chat tools (model selector, image upload) on the New Tab Page omnibar
    case ntpChatTools

    /// Enables image generation mode on the New Tab Page omnibar
    case ntpImageGeneration

    /// Enables web search mode on the New Tab Page omnibar
    case ntpWebSearch

    /// Enables support for adding multiple page contexts to a single chat session
    case multiplePageContexts

    /// Enables handing a PDF tab to Duck.ai as page context (bytes instead of markdown)
    case pdfPageContext

    /// "Ask about page" in the context menu of links on DuckDuckGo search results.
    /// https://app.asana.com/1/137249556945/project/1203972458584429/task/1220825665863928
    case askAboutSerpPage

    /// "Ask about page" in the context menu of links on any page other than DuckDuckGo search results.
    /// https://app.asana.com/1/137249556945/project/1203972458584429/task/1220825665863928
    case askAboutLinkedPage

    /// Attaches page context to the sidebar by default; a manual remove lasts across navigation.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219574855267767?focus=true
    case pageContextAutoAttach

    /// Surfaces page read failures to the user instead of attaching nothing silently.
    /// https://app.asana.com/1/137249556945/project/1203972458584429/task/1221413723017415
    case pageContextErrors

    /// Enables attaching content from multiple open tabs to the Duck.ai sidebar chat.
    case sidebarAttachMoreTabs

    /// Enables attaching content from multiple open tabs to the Duck.ai omnibar (address bar) chat.
    case omnibarAttachMoreTabs

    /// Enables attaching content from multiple open tabs to the New Tab Page omnibar Duck.ai chat.
    case ntpAttachMoreTabs

    /// Enables "Add Screenshot" in the Duck.ai omnibar attach menu (address bar and prompt bar).
    /// https://app.asana.com/1/137249556945/task/1215994572643392
    case omnibarScreenshot

    /// Enables "Add Screenshot" in the New Tab Page omnibar (`screenshotModes` and `omnibar_captureScreenshot`).
    /// https://app.asana.com/1/137249556945/task/1215994572643392
    case ntpScreenshot

    /// Enables "Add Screenshot" in the Duck.ai web app (`screenshotModes` and `captureScreenshot`).
    case duckAiScreenshot

    /// Enables pasting images and copied image or PDF files into the Duck.ai omnibar prompt (address bar and prompt bar).
    /// https://app.asana.com/1/137249556945/task/1215994572643392
    case pasteImages

    /// Enables pasting images and copied files into the New Tab Page omnibar (`enablePastedAttachments`).
    /// https://app.asana.com/1/137249556945/task/1215994572643392
    case ntpPasteImages

    /// Turns long pastes in the New Tab Page omnibar into pasted-text attachments (`enablePastedText`).
    /// Settings: `pasteConversionThreshold` and `maxCharacters` override `AIChatPromptLimits.current`.
    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1219223530508187?focus=true
    case ntpPastedText

    /// Turns long pastes in the Duck.ai omnibar prompt (address bar and prompt bar) into pasted-text attachments.
    /// https://app.asana.com/1/137249556945/project/1203972458584429/task/1221032379049902
    case pasteText

    /// Redesigned attachment chips: one rounded pill for image, file, tab and pasted-text chips.
    /// https://app.asana.com/1/137249556945/project/72649045549333/task/1221073716715221
    case chipRedesign

    /// Enables the cap on how many open tabs can be attached (native omnibar and NTP). Kill switch.
    case tabAttachmentLimit

    /// Enables deleting recent AI chats from the New Tab Page omnibar
    case ntpSuggestionsDeletion

    /// Enables the Duck.ai suggested-prompt chips below the New Tab Page omnibar's Duck.ai input
    case ntpSuggestedPrompts

    /// Duck.ai: suggestion chips under the omnibar input when an image or file is attached or Create Image is on.
    case promptSuggestions

    /// Enables the Duck.ai top-level main menu shortcut (macOS only)
    case mainMenuShortcut

    /// Enables the Duck.ai submenu in the more options (hamburger) menu (macOS only)
    case moreOptionsMenuShortcut

    /// Enables native-side storage for AI Chat (settings, chats, files)
    case nativeStorage

    /// Prevents about: scheme navigations (e.g. about:srcdoc) from opening new tabs in the sidebar
    case sidebarAboutSchemeNavigationFix

    /// Enabled 'View all chats' for Duck.ai in the omnibar
    case viewAllChatsNativeOmnibar

    /// Enables image generation mode toggle in the Duck.ai omnibar
    case omnibarImageGeneration

    /// Enables web search tool in the Duck.ai omnibar
    case omnibarWebSearch

    /// Enables the reasoning effort picker in the Duck.ai omnibar
    case omnibarReasoningEffort

    /// Enables the subscription-upsell "Try for free"/"Upgrade" tags and confirmation dialog on
    /// gated models/reasoning efforts in the Duck.ai omnibar. A kill switch independent of the
    /// underlying tier gating, which stays in effect (gated rows just become inert) if disabled.
    case omnibarSubscriptionUpsell

    /// Enables 1-click voice-chat access from the Duck.ai omnibar (mic icon shown when input is empty)
    case omnibarVoiceChatAccess

    /// Enables querying AI Chat data directly from local storage instead of via webview
    case nativeDataAccess

    /// Lets the duckduckgo.com homepage list the user's Duck.ai chats under its chat box.
    case homepageChatSuggestions

    /// macOS only. Routes duck.ai voice-chat microphone permission entirely through native:
    /// auto-grants per-site mic permission at launch, locks the Permission Center row,
    /// surfaces a "System microphone disabled" warning when the OS has denied access, and
    /// presents the Permission Center popover when the FE reports `getUserMedia` failure.
    case nativeVoicePermissionFlow

    /// Displays the Duck.ai shortcut in the iPad browser chrome (tabs bar).
    case iPadChromeShortcut

    /// Single Duck.ai menu button in the iPad tabs bar.
    case iPadChromeMenuButton

    /// Contextual Duck.ai chat shown as a sidebar beside the page on iPad, instead of a sheet.
    case iPadContextualSidebar

    /// Full-tab Duck.ai chat on iPad uses the native chat input shared with iPhone instead of the web input.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220491676775829?focus=true
    case iPadNativeChatInput

    /// Enables moving the AI Chat native-storage container from the shared App
    /// Group into the app's Application Support directory on iOS. Off keeps the
    /// legacy App Group path.
    case nativeStoragePathMigration

    /// Enables the rich Duck.ai tab grid card in the iOS tab switcher (rendered from
    /// native-storage chat data). When off, Duck.ai tabs fall back to the standard
    /// screenshot preview.
    case tabSwitcherRichCard

    /// iPhone: Duck.ai tab ↔ browser handoff improvements (new-tab menus, tab switcher recent chats).
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219970758953673?focus=true
    case tabHandoffImprovements

    /// iPhone: a home button in the Duck.ai tab header that opens a new Search tab. Needs `tabHandoffImprovements`.
    /// https://app.asana.com/1/137249556945/task/1220945602610504
    case tabHomeButton

    /// iPhone: Duck.ai chrome refinements while swiping between tabs (bar position, placeholder, gestures).
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220115595487712
    case swipeChromeRefinements

    /// macOS only. When on, the onboarding Search/Duck.ai toggle choice also drives the New Tab Page
    /// search-mode toggle and seeds the duckduckgo.com homepage. Off keeps the choice address-bar only.
    case onboardingToggleAffectsNtpAndDdg

    /// Enables the macOS native "Customize Responses" UI (omnibar + New Tab Page entry points).
    case customizeResponses

    /// Native Chats screen redesign: search toggle, overflow menu, and multi-select actions.
    case historyMultiselect

    /// Replaces Duck.ai's web-based chat sidebar with native UI.
    case nativeSidebar

    /// Supports Duck.ai edit prompt from the native input field.
    case nativePromptEditing

    /// Warns users as they approach their daily/weekly Duck.ai limits, using the usage snapshot the
    /// web app writes into the reserved `usageLimits` native-storage entry.
    case usageWarnings

    /// Promotes the Duck.ai launcher (prompt bar) to users who chat often but haven't turned it on.
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1219171139940839
    case launcherPromo

    /// Shows the Duck.ai Terms of Service disclaimer in the native input, where sending accepts them.
    case nativeTermsOfService

    /// Restores the web app's Terms of Service record from the app's own acceptance when it's missing at page load.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220469546567099
    case termsOfServiceRecordRestore

    case dragPromptBar

    /// Enables the Duck.ai limit extension promo (Boost bonus)
    /// https://app.asana.com/1/137249556945/project/1206329551987282/task/1217224457965768?focus=true
    case chatLimitExtensionPromo

    /// Lets Duck.ai run tasks such as page summaries on a local model. Same name as on Windows.
    /// https://app.asana.com/1/137249556945/task/1219665121531469
    case localModels

    /// iOS only. Pulling up past the bottom of a Duck.ai chat opens a new chat in a new tab.
    /// https://app.asana.com/1/137249556945/project/1206488453854252/task/1220098815607998
    case swipeUpNewChat

    /// New Duck.ai chats start on the default model and effort instead of the last one picked.
    /// https://app.asana.com/1/137249556945/task/1220520342210072
    case newChatDefaultModel

    /// After a second pick of a non-default model, points Duck.ai users to the default model setting.
    /// https://app.asana.com/1/137249556945/task/1220909525716458
    case defaultModelNudge

    /// iOS only. The voice button in a Duck.ai chat with messages continues that chat by voice.
    /// https://app.asana.com/0/0/1217878433324673/f
    case voiceInExistingChat

    case shareSheet

    /// Offers to translate and summarize pages in another language from the Duck.ai tab-bar button (macOS).
    /// https://app.asana.com/1/137249556945/project/1203972458584429/task/1220953171633449
    case offerTranslationAndSummarize

    /// Duck.ai actions for selected text: a toolbar over the selection and a Duck.ai submenu in the context menu.
    /// Same name as on Windows.
    /// https://app.asana.com/1/137249556945/project/1148564399326804/task/1217794811303080
    case selectionTools
}

/// Native capabilities Duck.ai can discover and invoke. The parent is the kill switch; each tool
/// also has its own gate, so one can be withdrawn without touching the rest.
public enum AIChatBrowserToolsSubfeature: String, Equatable, PrivacySubfeature {
    public var parent: PrivacyFeature {
        .aiChatBrowserTools
    }

    /// Kill switch for the whole browser-tools bridge.
    case featureEnabled

    /// Lists the open tabs of the owner tab's window (title and URL only).
    case listOpenTabs

    /// Searches local browsing history.
    case searchHistory

    /// Switches to an open tab in the owner tab's window.
    case switchToTab

    /// Reads the text content of an open tab.
    case readTabContent

    /// Finds text on a page and reports match counts and snippets.
    case findInPage

    /// Paints previously-found matches on a page.
    case highlightInPage

    /// Pins open tabs in the owner tab's window.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217165044799340
    case pinTab

    /// Opens a URL in a new tab.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217165044799340
    case openTab

    /// Closes open tabs in the owner tab's window.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217165044799340
    case closeTabs

    /// Bookmarks an open tab, optionally into a folder path.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217165044799340
    case bookmarkTab

    /// Searches completed downloads by file name and source URL.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217165044799340
    case searchDownloads

    /// Searches bookmarks by title, URL and folder, optionally within a folder path.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1217165044799340
    case searchBookmarks

    /// One prompt for the browser tools a chat expects to use, granted for that chat.
    /// https://app.asana.com/1/137249556945/project/1204006570077678/task/1220527012152895
    case requestAccess
}

public enum HtmlNewTabPageSubfeature: String, Equatable, PrivacySubfeature {
    public var parent: PrivacyFeature {
        .htmlNewTabPage
    }

    /// Global switch to disable New Tab Page search box
    case omnibar

    /// Global switch to control managing state of NTP in frontend using tab IDs
    case newTabPageTabIDs

    /// Enables deleting history-based search suggestions from the New Tab Page omnibar
    case searchSuggestionsDeletion
}

public enum NetworkProtectionSubfeature: String, Equatable, PrivacySubfeature {
    public var parent: PrivacyFeature {
        .networkProtection
    }

    /// App Exclusions for the VPN
    /// https://app.asana.com/0/1206580121312550/1209150117333883/f
    case appExclusions

    /// App Store System Extension support
    ///  https://app.asana.com/0/0/1209402073283584
    case appStoreSystemExtension

    /// App Store System Extension Update Message support
    /// https://app.asana.com/0/1203108348835387/1209710972679271/f
    case appStoreSystemExtensionMessage

    /// Display user tips for Network Protection
    /// https://app.asana.com/0/72649045549333/1208231259093710/f
    case userTips

    /// Enforce routes for the VPN to fix TunnelVision
    /// https://app.asana.com/0/72649045549333/1208617860225199/f
    case enforceRoutes

    /// Risky Domain Protection for VPN
    /// https://app.asana.com/0/1204186595873227/1206489252288889
    case riskyDomainsProtection

    /// Surfaces the "Strict routing" VPN toggle so users can disable
    /// NETunnelProviderProtocol.enforceRoutes if they're having trouble
    /// reaching local devices or other networks.
    case strictRoutingToggle

    /// Exclude Carrier-Grade NAT (100.64.0.0/10) from the VPN tunnel.
    /// Keeps Wi-Fi calling, Visual Voicemail, and mesh VPNs (Tailscale/ZeroTier) working.
    case excludeCGNAT

    /// Toggle for the Copy VPN Diagnostics button in VPN settings/status.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1215794369750045
    case showCopyDiagnosticsButton
}

public enum SyncSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature {
        .sync
    }

    case level0ShowSync
    case level1AllowDataSyncing
    case level2AllowSetupFlows
    case level3AllowCreateAccount
    case seamlessAccountSwitching
    case exchangeKeysToSyncWithAnotherDevice
    case canScanUrlBasedSyncSetupBarcodes
    case canInterceptSyncSetupUrls
    case syncSetupBarcodeIsUrlBased
    case syncPairingUrl
    case newSyncEntryPoints
    case newDeviceSyncPrompt
    case syncAutoRestore
    case syncCreditCards
    case syncIdentities
    case aiChatSync
    case scopedAccessCredentials
    case canUseV2ConnectFlow
    case canShowV2ConnectCode
    case canUseExchangeV2Point1
    case canSendExchangeChannelSecret
    case canWriteUnifiedDeviceList
    case canReadUnifiedDeviceList
    case loginAuditLog
    case loginNotification
    case auditLogBackgroundPolling

    /// https://app.asana.com/1/137249556945/project/1214200115953388/task/1219096435922095?focus=true
    case improvedPairingFlow

    /// https://app.asana.com/1/137249556945/project/1214200115953388/task/1220380918806338
    case sendSyncSetupWideEvent

}

public enum AutoconsentSubfeature: String, CaseIterable, PrivacySubfeature {
    public var parent: PrivacyFeature {
        .autoconsent
    }

    case onByDefault
    case filterlist
    case heuristicAction
    case heuristicHitTest
    case popupMutationObserver
    case cookiePopupOptInDialog
}

public enum PrivacyProSubfeature: String, Equatable, PrivacySubfeature {
    public var parent: PrivacyFeature { .privacyPro }

    case allowPurchase
    case allowPurchaseStripe
    case useUnifiedFeedback
    case privacyProOnboardingPromotion
    case supportsAlternateStripePaymentFlow
    case stripeProductsByPlanCountry
    case winBackOffer
    case vpnMenuItem
    case blackFridayCampaign
    case freeTrialConversionWideEvent
    case subscriptionPromoForReinstallers
    case subscriptionExpirationReminderNotification
    case subscriptionPromoForExistingUsers
    case subscriptionConcurrentExperiments
    case monthlyFreeTrialExperiment2
    case subscriptionOnboardingFreeTrialsOct2026
    case subscriptionOnboardingPaidSubsOct2026
    case subscriptionOnboardingFreeTrialsNov2026
    case subscriptionOnboardingPaidSubsNov2026

    /// Gates the server-rendered first paywall.
    case performanceOptimizedPaywalls

    /// Gates the Subscriber Offers settings entry point; its settings carry the Partnerships Hub URL
    /// and the NEW badge toggle. Same subfeature key as Android and Windows, so one remote config
    /// change covers every platform.
    case partnershipsHub

    /// Gates the cancellation flow shown from "Cancel Subscription" in Subscription Settings.
    case subscriptionCancellationFlow

    /// Gates "Keep Subscription" in Subscription Settings, which turns renewal back on for an App Store subscription.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221291923595743
    case subscriptionUndoCancellation

    /// Kill switch for retrying "Keep Subscription" once when renewal is still off after a successful re-purchase.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221390971820150
    case subscriptionUndoCancellationRetry

    /// Gates "Withdraw from Contract" in Subscription Settings, letting international Stripe subscribers withdraw for a full refund.
    case stripeInternationalSubscriptionWithdrawal

    /// iOS onboarding experiment that adds VPN as a download reason.
    case onboardingVPNDownloadReasonExperiment

    /// Gates the AuthV2 backup token: when off, the main apps neither create, renew nor restore from it.
    /// iOS: https://app.asana.com/1/137249556945/project/1211834678943996/task/1219771272198496
    /// macOS: https://app.asana.com/1/137249556945/project/1211834678943996/task/1219810901971905
    case authBackupToken
    /// Gates the AuthV2 token keep-alive: when on, the iOS app refreshes the token once its refresh token is 15 days old,
    /// including from a background task, so a session isn't lost when the app isn't opened for a long time.
    /// iOS: https://app.asana.com/1/137249556945/project/1211834678943996/task/1220932925742163
    case authBackgroundTokenRefresh
}

public enum DuckPlayerSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .duckPlayer }
    case pip
    case autoplay
    case openInNewTab
    case customError
    case enableDuckPlayer // iOS DuckPlayer rollout feature
    case nativeUI // Use Duckplayer's native UI
}

public enum SegmentSkipPrivacySubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .segmentSkip }
    case softLaunchEnabled
}

public enum SyncPromotionSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .syncPromotion }
    case bookmarks
    case passwords
    case syncAnotherDevice
    case redesign
}

public enum HTMLHistoryPageSubfeature: String, Equatable, PrivacySubfeature {
    public var parent: PrivacyFeature { .htmlHistoryPage }
    case isLaunched
}

public enum TabSuspensionSubfeature: String, Equatable, PrivacySubfeature {
    public var parent: PrivacyFeature { .tabSuspension }
    case memoryPressureTrigger
}

public enum ContentBlockingSubfeature: String, Equatable, PrivacySubfeature {
    public var parent: PrivacyFeature { .contentBlocking }
    case tdsNextExperimentBaseline
    case tdsNextExperimentFeb25
    case tdsNextExperimentMar25
    case tdsNextExperimentApr25
    case tdsNextExperimentMay25
    case tdsNextExperimentJun25
    case tdsNextExperimentJul25
    case tdsNextExperimentAug25
    case tdsNextExperimentSep25
    case tdsNextExperimentOct25
    case tdsNextExperimentNov25
    case tdsNextExperimentDec25
    case tdsNextExperiment001
    case tdsNextExperiment002
    case tdsNextExperiment003
    case tdsNextExperiment004
    case tdsNextExperiment005
    case tdsNextExperiment006
    case tdsNextExperiment007
    case tdsNextExperiment008
    case tdsNextExperiment009
    case tdsNextExperiment010
    case tdsNextExperiment011
    case tdsNextExperiment012
    case tdsNextExperiment013
    case tdsNextExperiment014
    case tdsNextExperiment015
    case tdsNextExperiment016
    case tdsNextExperiment017
    case tdsNextExperiment018
    case tdsNextExperiment019
    case tdsNextExperiment020
    case tdsNextExperiment021
    case tdsNextExperiment022
    case tdsNextExperiment023
    case tdsNextExperiment024
    case tdsNextExperiment025
    case tdsNextExperiment026
    case tdsNextExperiment027
    case tdsNextExperiment028
    case tdsNextExperiment029
    case tdsNextExperiment030
}

/// Subfeatures of the `trackerProtection` feature, which configures the content-scope-scripts tracker protection (surrogates).
/// Named with `Config` to avoid clashing with `TrackerProtectionSubfeature`, the content-scope-scripts message handler.
public enum TrackerProtectionConfigSubfeature: String, Equatable, PrivacySubfeature {
    public var parent: PrivacyFeature { .trackerProtection }

    /// Serve surrogates from the embedded web extension instead of content-scope-scripts.
    case appleSurrogateRedirection
}

public enum MaliciousSiteProtectionSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .maliciousSiteProtection }
    case onByDefault // Rollout feature
    case scamProtection
}

public enum ExperimentalThemingSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .experimentalTheming }

    case visualUpdates // Rollout
}

public enum AttributedMetricsSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .attributedMetrics }

    case featureEnabled
    case emitAllMetrics
    case retention
    case canEmitRetention
    case searchDaysAvg
    case canEmitSearchDaysAvg
    case searchCountAvg
    case canEmitSearchCountAvg
    case adClickCountAvg
    case canEmitAdClickCountAvg
    case aiUsageAvg
    case canEmitAIUsageAvg
    case subscriptionRetention
    case canEmitSubscriptionRetention
    case syncDevices
    case canEmitSyncDevices
    case sendOriginParam
}

public enum DataImportSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .dataImport }

    case newSafariFilePicker
    case newDataImportExperience
    case dataImportSummarySyncPromotion
    case historyImport
}

public enum PopupBlockingSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature {
        .popupBlocking
    }

    case featureEnabled
    case createWebViewGatingFailsafe
}

public enum WebExtensionsSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .webExtensions }

    case featureEnabled
    case embeddedExtension = "embedded"
    case embeddedRollout
    /// Controls Chrome Web Store update discovery on macOS.
    /// https://app.asana.com/1/137249556945/project/1203108348835387/task/1220303318554449
    case updateDiscovery
    /// Failsafe for the lightweight reload on data clear (fire). Disable to fall back to the full reload.
    case lightweightReloadOnDataClear
    /// Failsafe for deferring web-extension load/install until protected data is available. Disable to load immediately.
    case protectedDataLoadGate
    /// Failsafe for waiting on embedded background content before restoring web pages.
    case stateRestorationGate
    /// Failsafe kill switch for restarting the embedded context when a failed background load leaves its view alive.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219970564251181
    case cpmBackgroundLoadRestart
    /// Restarts the embedded background after a confirmed Network process replacement.
    /// https://app.asana.com/1/137249556945/project/1202406491309510/task/1219531810004073
    case cpmNetworkProcessRecovery
    /// Failsafe for keeping the embedded CPM origin stable across context reloads.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1219728649844711
    case cpmStableBaseURL
    /// Failsafe for upgrading only CPM before launch load and carrying its origin to the replacement.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220009029295774
    case cpmUpgradeBeforeLoad
    /// Shows the toolbar prompt for accepting the permissions an update added to an extension it turned off, on macOS.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221134881731920
    case updatePermissionsPrompt
}

public enum AdBlockingExtensionSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .adBlockingExtension }

    case featureEnabled
    case featureEnabledByDefault
}

public enum ForceDarkModeOnWebsitesSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .forceDarkModeOnWebsites }

    case featureRollout
}

public enum ContextualOnboardingSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .contextualOnboarding }

    case featureEnabled
}

public enum DelayedWebviewPresentationSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .delayedWebviewPresentation }

    case featureEnabled
}

public enum DuckAiChatHistorySubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .duckAiChatHistory }

    case featureEnabled
    case nativeChatHistory
}

public enum PromoQueueSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .promoQueue }

    /// Kill switch for the default browser win-back modal.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1220012766503746?focus=true
    case defaultBrowserWinBackPromo
}

public enum AutofillBreakageReporterSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .autofillBreakageReporter }

    case featureEnabled
}

public enum IncontextSignupSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .incontextSignup }

    case featureEnabled
}

public enum AutofillSurveysSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .autofillSurveys }

    case featureEnabled
}

public enum AdAttributionReportingSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .adAttributionReporting }

    case featureEnabled
}

public enum DaxEasterEggLogosSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .daxEasterEggLogos }

    case featureEnabled
}

public enum DaxEasterEggPermanentLogoSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .daxEasterEggPermanentLogo }

    case featureEnabled
}

public enum PageContextSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .pageContext }

    case featureEnabled
}

public enum PageTranslationSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .pageTranslation }

    /// On-device web page translation (iOS).
    case featureEnabled
}

public enum TabSwitcherTrackerCountSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .tabSwitcherTrackerCount }

    case featureEnabled
}

public enum ExtensionManagementSubfeature: String, PrivacySubfeature {
    public var parent: PrivacyFeature { .extensionManagement }

    case isLaunchedExtensions
    /// Enables web extensions for internal users on macOS, independently of `isLaunchedExtensions`.
    /// https://app.asana.com/1/137249556945/project/1201899738287924/task/1220747893847476
    case isLaunchedExtensionsInternal
    /// Allows promoting third-party password manager extensions from the extensions catalog.
    /// https://app.asana.com/1/137249556945/project/1211834678943996/task/1221311793918739
    case passwordManagerPromos
}

public enum ExtensionsCatalogSubfeature: String, CaseIterable, PrivacySubfeature {
    public var parent: PrivacyFeature { .extensionsCatalog }

    case bitwarden
    case onePassword
    case lastPass
    case iCloudPasswords
    case darkReader
    case protonPass
    case dashlane
    case nordPass
}

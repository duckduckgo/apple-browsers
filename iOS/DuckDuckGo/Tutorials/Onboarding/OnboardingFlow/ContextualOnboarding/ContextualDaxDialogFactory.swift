//
//  ContextualDaxDialogFactory.swift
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
import Core
import Onboarding

// MARK: - ContextualOnboardingEventDelegate

/// A delegate to inform about specific events happening during the contextual onboarding.
protocol ContextualOnboardingEventDelegate: AnyObject {
    func didAcknowledgeContextualOnboardingSearch()
    /// Inform the delegate that a dialog for blocked trackers have been shown to the user.
    func didShowContextualOnboardingTrackersDialog()
    /// Inform the delegate that the user did acknowledge the dialog for blocked trackers.
    func didAcknowledgeContextualOnboardingTrackersDialog()
    /// Inform the delegate that the user dismissed the contextual dialog.
    func didTapDismissContextualOnboardingAction()
    /// Inform the delegate that the user advanced past the visit-site dialog by picking a
    /// suggestion. Unlike `didTapDismissContextualOnboardingAction`, this only collapses the
    /// dialog UI — it does **not** reset `lastShownDaxDialogType` / `lastVisitedOnboardingWebsiteURL`
    /// — so the natural next contextual spec (e.g. trackers) can still surface once the chosen
    /// page finishes loading.
    func didNavigateAwayFromContextualOnboardingDialog()
}

// Composed delegate for Contextual Onboarding to decorate events also needed in New Tab Page.
typealias ContextualOnboardingDelegate = OnboardingNavigationDelegate & ContextualOnboardingEventDelegate

// MARK: - Contextual Dialogs Factory

protocol ContextualDaxDialogsFactory {
    func makeView(for spec: DaxDialogs.BrowsingSpec, delegate: ContextualOnboardingDelegate, onSizeUpdate: @escaping () -> Void) -> UIHostingController<AnyView>
}

final class ContextualDaxDialogFactory: ContextualDaxDialogsFactory {
    private let contextualOnboardingLogic: ContextualOnboardingLogic
    private let contextualOnboardingSettings: ContextualOnboardingSettings
    private let contextualOnboardingPixelReporter: OnboardingPixelReporting
    private let contextualOnboardingSiteSuggestionsProvider: OnboardingSuggestionsItemsProviding
    private let onboardingManager: OnboardingManaging

    init(
        contextualOnboardingLogic: ContextualOnboardingLogic,
        contextualOnboardingSettings: ContextualOnboardingSettings = DefaultDaxDialogsSettings(),
        contextualOnboardingPixelReporter: OnboardingPixelReporting,
        contextualOnboardingSiteSuggestionsProvider: OnboardingSuggestionsItemsProviding = OnboardingSuggestedSitesProvider(surpriseItemTitle: UserText.Onboarding.ContextualOnboarding.tryASearchOptionSurpriseMeTitle),
        onboardingManager: OnboardingManaging = OnboardingManager()
    ) {
        self.contextualOnboardingSettings = contextualOnboardingSettings
        self.contextualOnboardingLogic = contextualOnboardingLogic
        self.contextualOnboardingPixelReporter = contextualOnboardingPixelReporter
        self.contextualOnboardingSiteSuggestionsProvider = contextualOnboardingSiteSuggestionsProvider
        self.onboardingManager = onboardingManager
    }

    func makeView(for spec: DaxDialogs.BrowsingSpec, delegate: ContextualOnboardingDelegate, onSizeUpdate: @escaping () -> Void) -> UIHostingController<AnyView> {
        let rootView: AnyView
        switch spec.type {
        case .afterSearch:
            rootView = AnyView(
                afterSearchDialog(
                    shouldFollowUpToWebsiteSearch: !contextualOnboardingSettings.userHasSeenTrackersDialog && !contextualOnboardingSettings.userHasSeenTryVisitSiteDialog,
                    delegate: delegate,
                    afterSearchPixelEvent: spec.pixelName,
                    onSizeUpdate: onSizeUpdate
                )
            )
        case .visitWebsite:
            rootView = AnyView(
                tryVisitingSiteDialog(
                    delegate: delegate
                )
            )
        case .siteIsMajorTracker, .siteOwnedByMajorTracker, .withMultipleTrackers, .withOneTracker, .withoutTrackers:
            rootView = AnyView(
                withTrackersDialog(
                    for: spec,
                    shouldFollowUpToFireDialog: !contextualOnboardingLogic.checkTimeLimit() && !contextualOnboardingSettings.userHasSeenFireDialog,
                    delegate: delegate,
                    onSizeUpdate: onSizeUpdate
                )
            )
        case .fire(let fireVariant):
            rootView = AnyView(
                fireDialog(
                    title: spec.title,
                    message: spec.message,
                    delegate: delegate,
                    fireVariant: fireVariant,
                    pixelName: spec.pixelName,
                    allowsManualDismiss: spec.allowsManualDismiss
                )
            )
        case .final:
            rootView = AnyView(
                endOfJourneyDialog(
                    delegate: delegate,
                    pixelName: spec.pixelName
                )
            )
        }

        let hostingController = ContextualDaxDialogHostingController(rootView: rootView)
        if #available(iOS 16.0, *) {
            hostingController.sizingOptions = [.intrinsicContentSize]
        }

        return hostingController
    }

}

// MARK: - Anonymous Search Completed

private extension ContextualDaxDialogFactory {

    func afterSearchDialog(
        shouldFollowUpToWebsiteSearch: Bool,
        delegate: ContextualOnboardingDelegate,
        afterSearchPixelEvent: Pixel.Event,
        onSizeUpdate: @escaping () -> Void
    ) -> some View {
        let viewModel = OnboardingSiteSuggestionsViewModel(
            title: UserText.Onboarding.ContextualOnboarding.onboardingTryASiteTitle,
            suggestedSitesProvider: contextualOnboardingSiteSuggestionsProvider,
            delegate: delegate,
            onSuggestionPressed: { [weak delegate, weak self] in
                self?.contextualOnboardingPixelReporter.measureTryVisitSiteDialogSuggestedSiteTapped()
                delegate?.didNavigateAwayFromContextualOnboardingDialog()
            }
        )

        // If should not show websites search after searching inform the delegate that the user dismissed the dialog, otherwise let the dialog handle it.
        let gotItAction: () -> Void = if shouldFollowUpToWebsiteSearch {
            { [weak delegate, weak self] in
                self?.contextualOnboardingPixelReporter.measureSearchResultsDialogGotItAction()
                guard self?.contextualOnboardingLogic.checkTimeLimit() != true else {
                    delegate?.didTapDismissContextualOnboardingAction()
                    return
                }
                onSizeUpdate()
                delegate?.didAcknowledgeContextualOnboardingSearch()
                self?.contextualOnboardingLogic.setTryVisitSiteMessageSeen()
                self?.contextualOnboardingPixelReporter.measureScreenImpression(event: .onboardingContextualTryVisitSiteUnique)
                self?.contextualOnboardingPixelReporter.measureScreenImpression(.visitSite(.shown))
            }
        } else {
            { [weak delegate, weak self] in
                self?.contextualOnboardingPixelReporter.measureSearchResultsDialogGotItAction()
                delegate?.didTapDismissContextualOnboardingAction()
            }
        }

        let onManualDismiss: (_ isShowingTryVisitSiteDialog: Bool) -> Void = { [weak delegate, weak self] isShowingTryVisitSiteDialog in
            if isShowingTryVisitSiteDialog {
                self?.contextualOnboardingPixelReporter.measureTryVisitSiteDialogDismissButtonTapped()
            } else {
                self?.contextualOnboardingPixelReporter.measureSearchResultDialogDismissButtonTapped()
            }
            delegate?.didTapDismissContextualOnboardingAction()
        }

        return OnboardingConditionalCenteredScrollableContainerView {
            OnboardingRebranding.OnboardingSearchDoneDialog(
                shouldFollowUp: shouldFollowUpToWebsiteSearch,
                viewModel: viewModel,
                gotItAction: gotItAction,
                onManualDismiss: onManualDismiss
            )
        }
        .verticalBarContentPadding()
        .applyAnimatedContextualOnboardingBackground(backgroundType: .tryASearchCompleted)
        .onFirstAppear { [weak self] in
            self?.contextualOnboardingPixelReporter.measureScreenImpression(event: afterSearchPixelEvent)
            self?.contextualOnboardingPixelReporter.measureScreenImpression(.searchResults(.shown))
        }
    }

}

// MARK: - Try Visiting Site

private extension ContextualDaxDialogFactory {

    func tryVisitingSiteDialog(delegate: ContextualOnboardingDelegate) -> some View {
        let viewModel = OnboardingSiteSuggestionsViewModel(
            title: UserText.Onboarding.ContextualOnboarding.onboardingTryASiteTitle,
            suggestedSitesProvider: contextualOnboardingSiteSuggestionsProvider,
            delegate: delegate,
            onSuggestionPressed: { [weak delegate, weak self] in
                self?.contextualOnboardingPixelReporter.measureTryVisitSiteDialogSuggestedSiteTapped()
                delegate?.didNavigateAwayFromContextualOnboardingDialog()
            }
        )

        let onManualDismiss: () -> Void = { [weak delegate, weak self] in
            self?.contextualOnboardingPixelReporter.measureTryVisitSiteDialogDismissButtonTapped()
            delegate?.didTapDismissContextualOnboardingAction()
        }

        return OnboardingRebranding.OnboardingTrySiteDialog(
            viewModel: viewModel,
            onManualDismiss: onManualDismiss
        )
        .verticalBarContentPadding()
        .applyAnimatedContextualOnboardingBackground(backgroundType: .tryVisitingASiteNTP)
        .onFirstAppear { [weak self] in
            self?.contextualOnboardingLogic.setTryVisitSiteMessageSeen()
            self?.contextualOnboardingPixelReporter.measureScreenImpression(event: .onboardingContextualTryVisitSiteUnique)
            self?.contextualOnboardingPixelReporter.measureScreenImpression(.visitSite(.shown))
        }
    }

}

// MARK: - Trackers Blocked

private extension ContextualDaxDialogFactory {

    func withTrackersDialog(
        for spec: DaxDialogs.BrowsingSpec,
        shouldFollowUpToFireDialog: Bool,
        delegate: ContextualOnboardingDelegate,
        onSizeUpdate: @escaping () -> Void
    ) -> some View {
        let attributedMessage = attributedStringFromLegacyMarkdown(spec.message)

        let isChatPath = contextualOnboardingSettings.chatPathPhase == .trackerToEOJ

        let onManualDismiss: ((_ isShowingFireDialog: Bool) -> Void)? = isChatPath ? nil : { [weak delegate, weak self] isShowingFireDialog in
            // Hide Pulsing animation for Privacy Shield or Fire Dialog
            ViewHighlighter.hideAll()

            if isShowingFireDialog {
                self?.contextualOnboardingPixelReporter.measureFireDialogDismissButtonTapped()
            } else {
                // Set Fire dialog seen. In this way when we open a new tab we show the final dialog.
                self?.contextualOnboardingLogic.setFireEducationMessageSeen()
                self?.contextualOnboardingPixelReporter.measureTrackersDialogDismissButtonTapped()
            }
            delegate?.didTapDismissContextualOnboardingAction()
        }

        return OnboardingRebranding.OnboardingTrackersBlockedDialogScreen(
            shouldFollowUp: shouldFollowUpToFireDialog,
            message: attributedMessage,
            blockedTrackersCTAAction: { [weak self, weak delegate] in
                self?.contextualOnboardingPixelReporter.measureTrackersDialogGotItAction()

                if self?.contextualOnboardingLogic.checkTimeLimit() == true || self?.contextualOnboardingSettings.userHasSeenFireDialog == true {
                    delegate?.didTapDismissContextualOnboardingAction()
                } else {
                    onSizeUpdate()
                    delegate?.didAcknowledgeContextualOnboardingTrackersDialog()
                    self?.contextualOnboardingPixelReporter.measureScreenImpression(event: .daxDialogsFireEducationShownUnique)
                    self?.contextualOnboardingPixelReporter.measureScreenImpression(.fireButton(.shown))
                }
            },
            onManualDismiss: onManualDismiss
        )
        .verticalBarContentPadding()
        .applyAnimatedContextualOnboardingBackground(backgroundType: .trackers)
        .onAppear { [weak delegate] in
            delegate?.didShowContextualOnboardingTrackersDialog()
        }
        .onFirstAppear { [weak self] in
            // Fire the general dialog impression pixel for all users, plus an additional
            // chat-path-specific pixel when the user is in the Duck.ai chat-first onboarding flow.
            self?.contextualOnboardingPixelReporter.measureScreenImpression(event: spec.pixelName)
            if self?.contextualOnboardingSettings.chatPathPhase == .trackerToEOJ {
                self?.contextualOnboardingPixelReporter.measureScreenImpression(event: .onboardingChatPathTrackersBlockedUnique)
            }
            self?.contextualOnboardingPixelReporter.measureScreenImpression(.trackersBlocked(.shown))
        }
    }

}

// MARK: - Fire

private extension ContextualDaxDialogFactory {

    func fireDialog(
        title: String?,
        message: String,
        delegate: ContextualOnboardingDelegate,
        fireVariant: DaxDialogs.BrowsingSpec.SpecType.FireVariant,
        pixelName: Pixel.Event,
        allowsManualDismiss: Bool
    ) -> some View {
        let isDuckAIOnboardingFireDialog = fireVariant == .duckAIOnboarding
        let backgroundType: ContextualOnboardingBackgroundType = isDuckAIOnboardingFireDialog ? .tryASearchCompleted : .fireDialog

        let onManualDismiss: (() -> Void)? = allowsManualDismiss ? { [weak delegate, weak self] in
            self?.contextualOnboardingPixelReporter.measureFireDialogDismissButtonTapped()
            delegate?.didTapDismissContextualOnboardingAction()
        } : nil

        return OnboardingConditionalCenteredScrollableContainerView {
            OnboardingRebranding.OnboardingFireDialog(title: title, message: message, onManualDismiss: onManualDismiss)
        }
        .verticalBarContentPadding()
        .applyAnimatedContextualOnboardingBackground(backgroundType: backgroundType)
        .onFirstAppear { [weak self] in
            guard let self else { return }
            switch fireVariant {
            case .standard:
                self.contextualOnboardingPixelReporter.measureScreenImpression(event: pixelName)
            case .duckAIOnboarding:
                if self.onboardingManager.currentOnboardingFlow == .default {
                    self.contextualOnboardingPixelReporter.measureDuckAIFireDialogImpression()
                }
            }
            self.contextualOnboardingPixelReporter.measureScreenImpression(.fireButton(.shown))
        }
    }

}

// MARK: - End Of Journey (You've got This!)

private extension ContextualDaxDialogFactory {

    func endOfJourneyDialog(
        delegate: ContextualOnboardingDelegate,
        pixelName: Pixel.Event
    ) -> some View {
        let dismissAction = { [weak delegate, weak self] in
            delegate?.didTapDismissContextualOnboardingAction()
            self?.contextualOnboardingPixelReporter.measureEndOfJourneyDialogCTAAction()
        }

        let onManualDismiss: () -> Void = { [weak delegate, weak self] in
            self?.contextualOnboardingPixelReporter.measureEndOfJourneyDialogDismissButtonTapped()
            delegate?.didTapDismissContextualOnboardingAction()
        }

        return OnboardingConditionalCenteredScrollableContainerView {
            OnboardingRebranding.OnboardingEndOfJourneyDialog( // Standard search end of journey
                message: UserText.Onboarding.ContextualOnboarding.onboardingFinalScreenMessage,
                cta: UserText.Onboarding.ContextualOnboarding.onboardingFinalScreenButton,
                dismissAction: dismissAction,
                onManualDismiss: onManualDismiss
            )
        }
        .verticalBarContentPadding()
        .applyAnimatedContextualOnboardingBackground(backgroundType: .endOfJourney)
        .onFirstAppear { [weak self] in
            self?.contextualOnboardingLogic.setFinalOnboardingDialogSeen()
            self?.contextualOnboardingPixelReporter.measureScreenImpression(event: pixelName)
            self?.contextualOnboardingPixelReporter.measureScreenImpression(.end(.shown))
        }
    }

}

// MARK: - Helpers

private extension ContextualDaxDialogFactory {

    // Converts a string with single asterisks for bold (*text*) to an AttributedString using native markdown parsing.
    // Native markdown requires double asterisks for bold (**text**), so this helper converts the format.
    func attributedStringFromLegacyMarkdown(_ string: String) -> AttributedString {
        // Convert *text* to **text** for native markdown parsing using regex
        // Matches *text* but not escaped \* or already doubled **
        // - (?<!\*) - Negative lookbehind: ensure no * before
        // - \* - Match a single *
        // - (?!\*) - Negative lookahead: ensure no * after
        // - ([^\*]+) - Capture group: one or more non-asterisk characters
        // - \*(?!\*) - Match closing single * (not followed by another *)
        let markdown = string.replacingOccurrences(
            of: #"(?<!\*)\*(?!\*)([^\*]+)\*(?!\*)"#,
            with: "**$1**",
            options: .regularExpression
        )

        // Parse with native AttributedString markdown support
        do {
            return try AttributedString(
                markdown: markdown,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            )
        } catch {
            // Fallback to plain text if parsing fails
            return AttributedString(string)
        }
    }

}

// MARK: - Contextual Onboarding Settings

protocol ContextualOnboardingSettings {
    var userHasSeenTrackersDialog: Bool { get }
    var userHasSeenFireDialog: Bool { get }
    var userHasSeenTryVisitSiteDialog: Bool { get }
    /// The current phase of the Duck.ai chat-first onboarding path.
    var chatPathPhase: DaxDialogs.ChatPathPhase { get }
}

extension DefaultDaxDialogsSettings: ContextualOnboardingSettings {

    var userHasSeenTrackersDialog: Bool {
        browsingWithTrackersShown ||
        browsingWithoutTrackersShown ||
        browsingMajorTrackingSiteShown
    }

    var userHasSeenFireDialog: Bool {
        fireMessageExperimentShown
    }

    var userHasSeenTryVisitSiteDialog: Bool {
        tryVisitASiteShown
    }

}

// MARK: - iPhone Duo vertical bar

/// The dialogs' background ignores the horizontal safe area so it can fill the tab, which on
/// iPhone Duo also puts the dialog under the vertical bar. This pads the content clear of the bar.
final class ContextualDaxDialogHostingController: UIHostingController<AnyView> {

    private let verticalBarInsets: VerticalBarContentInsets

    override init(rootView: AnyView) {
        let verticalBarInsets = VerticalBarContentInsets()
        self.verticalBarInsets = verticalBarInsets
        super.init(rootView: AnyView(VerticalBarContentInsetsProvider(insets: verticalBarInsets, content: rootView)))
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let insets = BrowserToolbarView.verticalBarInsets(in: view)
        if verticalBarInsets.left != insets.left || verticalBarInsets.right != insets.right {
            verticalBarInsets.left = insets.left
            verticalBarInsets.right = insets.right
        }
    }
}

private final class VerticalBarContentInsets: ObservableObject {
    @Published var left: CGFloat = 0
    @Published var right: CGFloat = 0
}

private struct VerticalBarContentInsetsProvider: View {
    @ObservedObject var insets: VerticalBarContentInsets
    let content: AnyView

    var body: some View {
        content.environment(\.verticalBarContentInsets, (insets.left, insets.right))
    }
}

private struct VerticalBarContentInsetsKey: EnvironmentKey {
    static let defaultValue: (left: CGFloat, right: CGFloat) = (0, 0)
}

private extension EnvironmentValues {
    var verticalBarContentInsets: (left: CGFloat, right: CGFloat) {
        get { self[VerticalBarContentInsetsKey.self] }
        set { self[VerticalBarContentInsetsKey.self] = newValue }
    }
}

private struct VerticalBarContentPadding: ViewModifier {
    @Environment(\.verticalBarContentInsets) private var insets
    @Environment(\.layoutDirection) private var layoutDirection

    func body(content: Content) -> some View {
        let isRightToLeft = layoutDirection == .rightToLeft
        content
            .padding(.leading, isRightToLeft ? insets.right : insets.left)
            .padding(.trailing, isRightToLeft ? insets.left : insets.right)
    }
}

private extension View {
    func verticalBarContentPadding() -> some View {
        modifier(VerticalBarContentPadding())
    }
}

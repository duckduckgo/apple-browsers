//
//  AIChatOmnibarContainerViewController.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

import Cocoa
import QuartzCore
import Combine
import AppKitExtensions
import DesignResourcesKit
import UniformTypeIdentifiers
import DesignResourcesKitIcons
import AIChat
import BrowserServicesKit
import FeatureFlags_macOS
import PixelKit
import PrivacyConfig

/// A container view that properly handles hit testing when used with MouseBlockingBackgroundView.
/// Since this view is at origin (0,0) in its superview, point coordinates are equivalent in both systems.
private final class HitTestableContainerView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, bounds.contains(point) else { return nil }

        // Iterate subviews in reverse order (front to back)
        for subview in subviews.reversed() where !subview.isHidden {
            if subview.frame.contains(point) {
                if let hitView = subview.hitTest(point) {
                    return hitView
                }
            }
        }

        return self
    }

    override func mouseDown(with event: NSEvent) {
        guard let window, window.isMovableByWindowBackground else {
            super.mouseDown(with: event)
            return
        }
        window.performDrag(with: event)
    }
}

/// Strokes the bottom edge and its two corner arcs, and nothing else.
///
/// A border would trace the whole outline, showing an edge along the top and sides where the design
/// wants none. Only the bottom edge tells the user the panel sits over the usage-limit card.
private final class BottomEdgeStrokeView: NSView {

    var cornerRadius: CGFloat = 0 {
        didSet { needsLayout = true }
    }

    var strokeColor: NSColor? {
        didSet { updateStrokeColor() }
    }

    private let shape: CAShapeLayer = {
        let shape = CAShapeLayer()
        shape.fillColor = nil
        shape.lineWidth = 1
        return shape
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // The stroke straddles the path, so half of it falls outside these bounds.
        layer?.masksToBounds = false
        layer?.addSublayer(shape)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Laid over the panel's controls, so it must never answer a hit test.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func layout() {
        super.layout()

        shape.frame = bounds
        let radius = min(cornerRadius, min(bounds.width, bounds.height) / 2)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: radius))
        path.addArc(tangent1End: CGPoint(x: 0, y: 0),
                    tangent2End: CGPoint(x: radius, y: 0),
                    radius: radius)
        path.addLine(to: CGPoint(x: bounds.maxX - radius, y: 0))
        path.addArc(tangent1End: CGPoint(x: bounds.maxX, y: 0),
                    tangent2End: CGPoint(x: bounds.maxX, y: radius),
                    radius: radius)
        shape.path = path
    }

    private func updateStrokeColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            shape.strokeColor = strokeColor?.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateStrokeColor()
    }
}

/// Root view of the omnibar panels. `MouseOverView` is a cell-less `NSControl`, which AppKit exposes to accessibility without its subviews.
final class AIChatOmnibarRootView: MouseOverView {
    override func accessibilityChildren() -> [Any]? {
        NSAccessibility.unignoredChildren(from: subviews.filter { !$0.isHidden })
    }
}

final class AIChatOmnibarContainerViewController: NSViewController {

    private enum Constants {
        static let clipMaskBottomOffset: CGFloat = 14
        static let shadowOverlapHeight: CGFloat = 21
        static let submitButtonSize: CGFloat = 28
        static let submitButtonTitleHorizontalPadding: CGFloat = 12
        static let submitButtonTitleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        static let submitButtonCornerRadius: CGFloat = 14
        static let submitButtonTrailingInset: CGFloat = 8
        static let submitButtonBottomInset: CGFloat = 8
        static let toolButtonSize: CGFloat = 28
        static let toolButtonLeadingInset: CGFloat = 11
        static let toolButtonSpacing: CGFloat = 3
        static let toolButtonBottomInset: CGFloat = 8
        static let modelPickerTrailingSpacing: CGFloat = 4
        static let modelPickerHeight: CGFloat = 28
        static let recentTabsInMenu = 5
        static let screenshotMenuFadeDelay: UInt64 = 100_000_000
        static let screenshotFocusSettleDelay: UInt64 = 500_000_000
        static let attachmentsLeadingInset: CGFloat = 13
        static let attachmentsBottomSpacing: CGFloat = 16
        static let attachmentsRowHeight: CGFloat = AIChatImageAttachmentThumbnailView.totalHeight
        static let attachmentsErrorHeight: CGFloat = 18
        /// Visible vertical spacing between the cards' bottom edge and the tools row.
        static let attachmentsCarouselBottomSpacing: CGFloat = 8
        /// Anchor offset for the carousel's bottom: the carousel's lower shadow-margin band
        /// already provides part of the visual spacing, so the actual constraint constant is the
        /// remaining gap = `bottomSpacing - shadowMargin`. Negated for the layout API.
        static let attachmentsCarouselBottomAnchorOffset: CGFloat = -(attachmentsCarouselBottomSpacing - AIChatAttachmentsCarouselView.shadowMargin)
        static let containerTopPadding: CGFloat = 5
        static let contentLeadingInset: CGFloat = 2
        /// Also the difference between the two borders' radii — see `innerBorderCornerRadius(for:)`.
        static let innerBorderInset: CGFloat = 1
        /// Slack past the corner radius, so the card's top edge doesn't land where the arc ends.
        static let usageWarningOverlapMargin: CGFloat = 6
        static let usageWarningSeamShadowOpacity: CGFloat = 0.5
    }

    private let backgroundView = MouseBlockingBackgroundView()
    private let shadowView = ShadowView()
    /// The card's own shadow. The panel's is trimmed so its bottom edge casts onto the card, which
    /// is what reads as the card being underneath.
    private let usageWarningShadowView = ShadowView()
    private let innerBorderView = ColorView(frame: .zero)
    private let containerView = HitTestableContainerView()
    private let submitButton = AIChatSubmitButton()
    private let imageUploadButton = AIChatOmnibarToolButton()
    private let toolsButton = AIChatOmnibarToolButton()
    private let imageGenActiveButton = AIChatOmnibarToolButton()
    private let webSearchActiveButton = AIChatOmnibarToolButton()
    private let reasoningPickerButton = AIChatOmnibarToolButton()
    private let modelPickerButton = AIChatModelPickerButton()
    // No image-attachments container view: image / file / tab attachment data all lives on
    // `AddressBarSharedTextState`, and the unified `AIChatAttachmentsCarouselView` is the
    // sole rendering surface.
    private let attachmentsCarouselView = AIChatAttachmentsCarouselView()

    private let attachmentsErrorLabel: NSTextField = {
        let label = NSTextField(labelWithString: UserText.aiChatAttachmentsLimitError)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 11)
        label.textColor = .systemRed
        label.isHidden = true
        return label
    }()

    /// Suggestions view - always in hierarchy, height is 0 when no suggestions
    private let suggestionsView = AIChatSuggestionsView()

    /// Shares the suggestions' slot: suggestions are suppressed whenever a chip set applies.
    private let promptSuggestionsRowView = AIChatPromptSuggestionsRowView(leadingInset: Constants.toolButtonLeadingInset + Constants.contentLeadingInset)
    private let promptSuggestionsProvider: AIChatPromptSuggestionsProvider?
    private var promptSuggestionsCancellable: AnyCancellable?
    /// The set the row is showing, so each appearance is reported once.
    private var shownPromptSuggestionSet: AIChatPromptSuggestionsProvider.ChipSet?
    /// Stays set while the trigger lasts, so clearing the text can't latch a set whose row comes back.
    private var heldPromptSuggestionSet: AIChatPromptSuggestionsProvider.ChipSet?

    /// Marks the panel's bottom edge. Only needed where the host paints the surface, since
    /// elsewhere the panel's own border already draws it.
    private let panelBottomEdgeStrokeView = BottomEdgeStrokeView()

    /// Sits behind the panel chrome and runs lower, so only a band shows and the card reads as
    /// sliding out from under the omnibar.
    private let usageWarningCardView = AIChatUsageWarningCardView()

    /// Holds ongoing resize tasks keyed by attachment ID, so we can await them before submission.
    private var resizeTasks: [UUID: Task<Void, Never>] = [:]

    /// How each staged image arrived, for the remove pixel. Missing entries read as `file`.
    private var imageAttachmentSources: [UUID: AIChatImageAttachmentSource] = [:]

    /// Constraint for suggestions view height
    private var suggestionsHeightConstraint: NSLayoutConstraint?

    /// The chrome's bottom edge, raised by the card's band when there is one. The card itself
    /// always reaches the view's bottom.
    private var backgroundViewBottomConstraint: NSLayoutConstraint?
    /// Re-set on theme changes, since the overlap is derived from the panel's corner radius.
    private var usageWarningTopConstraint: NSLayoutConstraint?
    private var usageWarningBottomConstraint: NSLayoutConstraint?
    /// Holds the card's height while it slides, when it no longer reaches the view's bottom.
    private lazy var usageWarningSlideHeightConstraint = usageWarningCardView.heightAnchor.constraint(equalToConstant: 0)
    /// Bumped per slide, so a slide that was overtaken leaves the constraints to the newer one.
    private var usageWarningSlideGeneration = 0

    /// Mirrors the card's constraint so the reservation and the layout can't disagree.
    private var isUsageWarningVisible = false
    /// Only the exposed band counts; the rest is behind the panel and costs nothing. Two rows while
    /// required messages stack.
    private var usageWarningReservation: CGFloat = 0
    private var createImageModelSwitchNotice: AIChatCreateImageModelSwitchNotice?
    /// The excess the notice and cards last showed, so typing re-resolves the notice only when it moves.
    private var renderedPromptOverLimitExcess: Int?

    /// Widens the send button while it reads "Ask" in place of its arrow.
    private lazy var submitButtonWidthConstraint = submitButton.widthAnchor.constraint(equalToConstant: Constants.submitButtonSize)

    /// The disclaimer on screen is what lets the next Ask click accept the terms, and what makes the button read "Ask".
    private var isTermsOfServiceDisclaimerShown: Bool {
        isUsageWarningVisible && usageWarningCardView.isShowingTermsOfService
    }

    private var termsOfServiceSendButton: DuckAiTermsOfServiceSendButton {
        DuckAiTermsOfServiceSendButton(isImageGenerationMode: omnibarController.isImageGenerationMode)
    }

    private lazy var attachmentPrivacyGate: AttachmentPrivacyDisclosureGate = {
        let gate = AttachmentPrivacyDisclosureGate(
            disclosure: AttachmentPrivacyDisclosure(
                store: NSApp.delegateTyped.attachmentPrivacyDisclosureStore,
                webKeySource: duckAiNativeStorageHandler
            )
        )
        gate.onDisplayStarted = { [weak self] kind in
            self?.attachmentPrivacyPixelFirer.fireShown(kind: kind)
        }
        return gate
    }()

    private lazy var attachmentPrivacyPixelFirer = AttachmentPrivacyDisclosurePixelFirer(
        surface: omnibarController.surface.attachmentPrivacyPixelSurface
    )

    /// The card's exposed band, for hosts that need to stop their own chrome above it.
    var usageWarningBandHeight: CGFloat { usageWarningReservation }

    /// Clears the panel's corner radius, since the arc leaves the panel transparent at the bottom
    /// and a shorter overlap lets the card's top edge show through. Zero over translucent chrome,
    /// where the card would paint across it instead of hiding behind it.
    private var usageWarningOverlap: CGFloat {
        guard !hostDrawsChrome else { return 0 }

        return themeManager.theme.addressBarStyleProvider.addressBarActiveBackgroundViewRadiusWithSuggestions
            + Constants.usageWarningOverlapMargin
    }

    /// Exposed so hosts budget for the row instead of restating these anchors.
    var controlsRowHeight: CGFloat {
        Constants.toolButtonSize + Constants.toolButtonBottomInset
    }

    /// Unified attachments carousel height constraint — 0 when both image and tab attachment
    /// lists are empty, the carousel's `expandedHeight` otherwise.
    /// (Named `attachmentsCarouselHeightConstraint` for the property's introduction history; it now
    /// drives the combined image + tab row.)
    private var attachmentsCarouselHeightConstraint: NSLayoutConstraint?

    /// True while the attach menu is open. We defer the carousel's panel-reflow (height
    /// constraint update + `onPassthroughHeightNeedsUpdate`) until the menu closes — otherwise
    /// each toggle would push the panel down by a card-row's worth, and the menu (popped at the
    /// button's pre-toggle position) would visually drift over the new card. The carousel's
    /// data still updates immediately so the menu's checkmarks stay in sync; only the panel
    /// growth is held back.
    private var isDeferringCarouselLayout = false

    private var didMutateDuringAttachMenuSession = false

    /// True from the menu pick until the capture ends; the prompt bar stays open while it is.
    private(set) var isCapturingScreenshot = false
    private let screenshotCaptureCancellation = PassthroughSubject<Void, Never>()

    /// Called once a screenshot has finished and focus has settled, for the prompt bar to take key back.
    var onScreenshotCaptureEnded: (() -> Void)?

    /// Sticky error from the most recent file pick that was rejected at pick-time (too large, too
    /// many pages, encrypted/unreadable, unsupported, or over the count limit). Shown in the
    /// attachments error label and cleared when the user next changes attachments or the model.
    private var lastAttachmentError: String? {
        didSet { scheduleAttachmentErrorExpiry() }
    }

    /// A picked PDF was over the size ceiling; clears after the temporary error lifetime, when a later pick reads fine, or when the panel closes.
    private var isPageTooLargeErrorShown = false {
        didSet { schedulePageTooLargeErrorExpiry() }
    }
    private var pageTooLargeErrorExpiryTask: Task<Void, Never>?

    /// Temporary like a pick-time rejection, to match Windows.
    private func schedulePageTooLargeErrorExpiry() {
        pageTooLargeErrorExpiryTask?.cancel()
        pageTooLargeErrorExpiryTask = nil
        // Like pick-time rejections, it clears itself only in the notice area, not in the label paste text off uses.
        guard omnibarController.isPasteTextEnabled, isPageTooLargeErrorShown else { return }
        pageTooLargeErrorExpiryTask = Task { [weak self, lifetime = temporaryAttachmentErrorLifetime] in
            try? await Task.sleep(nanoseconds: UInt64(lifetime * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.isPageTooLargeErrorShown = false
            self.updateAttachmentsLayout()
        }
    }
    /// Set when a file newly goes hidden; shows only while one is still hidden, and the panel closing ends it.
    private var isHiddenFileErrorShown = false
    /// What was hidden at the last render, so only a newly hidden file raises the error.
    private var hiddenAttachmentIds: Set<String> = []

    private var hiddenFileErrorText: String? {
        isHiddenFileErrorShown ? omnibarController.hiddenFileError : nil
    }
    /// Page errors waiting to be seen, by the text that shows them: a temporary and a persistent one can be staged at once.
    private var pendingPageErrorReports: [String: PageErrorReport] = [:]

    private struct PageErrorReport {
        let failure: AIChatTabReadFailure
        let error: AIChatPageErrorPixelValue
        let reason: String
        let tabCount: Int

        var text: String {
            switch failure {
            case .unreadable: UserText.aiChatAttachTabPageUnreadable
            case .invalidFile(let error): error.message
            case .tooLarge: UserText.aiChatAttachmentFileTooLarge(maxFileSizeMB: DocumentPageContextProvider.maxDocumentBytes / 1024 / 1024)
            }
        }
    }

    /// With paste-text on, a pick-time rejection shows in the notice area and clears itself.
    var temporaryAttachmentErrorLifetime: TimeInterval = 6
    private var attachmentErrorExpiryTask: Task<Void, Never>?
    private var renderedAttachmentNotice: String?

    private func scheduleAttachmentErrorExpiry() {
        attachmentErrorExpiryTask?.cancel()
        attachmentErrorExpiryTask = nil
        guard omnibarController.isPasteTextEnabled, lastAttachmentError != nil else { return }
        attachmentErrorExpiryTask = Task { [weak self, lifetime = temporaryAttachmentErrorLifetime] in
            try? await Task.sleep(nanoseconds: UInt64(lifetime * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.lastAttachmentError = nil
            self.updateAttachmentsLayout()
        }
    }

    private var customizeResponsesModal: CustomizeResponsesModalController?

    let themeManager: ThemeManaging
    let omnibarController: AIChatOmnibarController
    private let duckAiNativeStorageHandler: DuckAiNativeStorageHandling?
    private let burnerMode: BurnerMode
    private let launcherPromo: DuckAiLauncherPromo?
    private var launcherPromoCancellable: AnyCancellable?
    private var isShowingLauncherPromo = false
    private var isLauncherPromoDeferred = false
    private var didReportLauncherPromoShown = false
    private var launcherIntroductionShortcut: String?
    var themeUpdateCancellable: AnyCancellable?
    private var appearanceCancellable: AnyCancellable?
    private var textChangeCancellable: AnyCancellable?
    private var featureFlagsCancellable: AnyCancellable?
    private var toolsVisibilityCancellable: AnyCancellable?
    private var modelsCancellable: AnyCancellable?
    private var windowFrameObserver: AnyCancellable?
    private var viewBoundsObserver: AnyCancellable?
    private var imageGenModeCancellable: AnyCancellable?
    private var usageWarningCancellable: AnyCancellable?
    /// KVO on the submit button's hover/press state — drives the layer fill through the
    /// accent / accent-alt three-state palette. Direct-layer fill (rather than the
    /// `MouseOverButton.backgroundColor` sub-layer) keeps the icon visible.
    private var submitButtonMouseOverObservation: NSKeyValueObservation?
    private var submitButtonMouseDownObservation: NSKeyValueObservation?
    private var toolsLeadingToUploadButton: NSLayoutConstraint?
    private var toolsLeadingToContainer: NSLayoutConstraint?
    private lazy var aiChatDeleter: AIChatDeleting = AIChatDeleter(
        historyCleaner: HistoryCleaner(
            featureFlagger: NSApp.delegateTyped.featureFlagger,
            privacyConfig: NSApp.delegateTyped.privacyFeatures.contentBlocking.privacyConfigurationManager,
            nativeStorageHandler: duckAiNativeStorageHandler,
            featureFlagProvider: AIChatFeatureFlagProvider(featureFlagger: NSApp.delegateTyped.featureFlagger)
        ),
        recordsSyncDeletion: !burnerMode.isBurner
    )

    /// Current suggestions height - cached to avoid recalculation
    private(set) var suggestionsHeight: CGFloat = 0

    /// Callback when the suggestions height changes, used for layout updates
    var onSuggestionsHeightChanged: ((CGFloat) -> Void)?

    /// Callback when the passthrough height needs to be recalculated (e.g., when tools visibility changes)
    var onPassthroughHeightNeedsUpdate: (() -> Void)?

    /// Same as `onPassthroughHeightNeedsUpdate`, but the host animates the resize in the current
    /// animation context. Without it, the usage warning card doesn't slide.
    var onPassthroughHeightNeedsAnimatedUpdate: (() -> Void)?

    /// Matches the Duck.ai drawer's transition.
    static let usageWarningSlideDuration: TimeInterval = 0.28
    static let usageWarningSlideTimingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)

    /// While the card slides, the slide owns the panel's height: a resize that snaps mid-slide flickers.
    private var isSlidingUsageWarning = false

    private func notifyPassthroughHeightChanged() {
        guard !isSlidingUsageWarning else { return }
        onPassthroughHeightNeedsUpdate?()
    }

    private func notifySuggestionsHeightChanged(_ height: CGFloat) {
        guard !isSlidingUsageWarning else { return }
        onSuggestionsHeightChanged?(height)
    }

    // MARK: - Tab Navigation Callbacks

    /// Puts focus back in the text view, caret at the end: after Tab on the last control, or a control that hides once used.
    var onReturnFocusToText: (() -> Void)?

    /// Ordered list of focusable tool buttons. Tab cycles through visible/enabled buttons in this
    /// order, then proceeds to the model picker. Reasoning picker is last so focus flows
    /// left-to-right through the left-side tools, then the reasoning chip (which sits visually
    /// adjacent to the model picker), then the model picker itself.
    private var focusableToolButtons: [AIChatOmnibarToolButton] {
        [imageUploadButton, toolsButton, imageGenActiveButton, webSearchActiveButton, reasoningPickerButton]
    }

    var isImageUploadButtonAvailableForFocus: Bool {
        !imageUploadButton.isHidden && imageUploadButton.isEnabled
    }

    var isModelPickerButtonAvailableForFocus: Bool {
        !modelPickerButton.isHidden && modelPickerButton.isEnabled && !modelPickerButton.isReadOnly
    }

    /// Returns the first visible and enabled tool button available for focus.
    func firstAvailableToolButtonForFocus() -> AIChatOmnibarToolButton? {
        focusableToolButtons.first { !$0.isHidden && $0.isEnabled }
    }

    func makeFirstAvailableToolButtonFirstResponder() {
        firstAvailableToolButtonForFocus()?.takeKeyboardFocus()
    }

    func makeModelPickerButtonFirstResponder() {
        modelPickerButton.takeKeyboardFocus()
    }

    /// Returns whether a prompt suggestion chip took focus.
    func focusFirstPromptSuggestion() -> Bool {
        promptSuggestionsRowView.focusFirstChip()
    }

    /// Advances focus to the next tool button after the given one, or to model picker, then to the
    /// voice-mode submit button (when active), and finally back to the text view.
    private func advanceFocusAfter(_ button: AIChatOmnibarToolButton) {
        let buttons = focusableToolButtons
        guard let index = buttons.firstIndex(of: button) else {
            advanceFocusToVoiceSubmitOrText()
            return
        }
        // Find next visible button after current
        for nextButton in buttons[(index + 1)...] where !nextButton.isHidden && nextButton.isEnabled {
            nextButton.takeKeyboardFocus()
            return
        }
        // No more tool buttons — try model picker, then voice-mode submit button, then text view
        if isModelPickerButtonAvailableForFocus {
            makeModelPickerButtonFirstResponder()
        } else {
            advanceFocusToVoiceSubmitOrText()
        }
    }

    /// Used as the final hop in the tab cycle. The voice-mode submit button is the only state in
    /// which the submit button participates in keyboard navigation — submit mode skips it because
    /// Enter on the textarea already handles submission.
    private func advanceFocusToVoiceSubmitOrText() {
        if submitButtonMode == .voice && submitButton.isEnabled {
            view.window?.makeFirstResponder(submitButton)
        } else {
            advanceFocusToChipsOrText()
        }
    }

    /// The chips sit below every control, so they come last before focus returns to the text.
    private func advanceFocusToChipsOrText() {
        if !focusFirstPromptSuggestion() {
            onReturnFocusToText?()
        }
    }

    /// Combined "carousel + error label" reservation. Single source of truth so
    /// `additionalContentHeight` and `totalPassthroughHeight` can't drift apart on the
    /// gating rule (the carousel is populated only via tools UI today, but each method
    /// previously open-coded the same arithmetic with subtly different gates).
    private var attachmentRowReservation: CGFloat {
        var height: CGFloat = 0
        // The carousel filters out attachments the model can't accept, so its `attachments`
        // count reflects what the user actually sees.
        if !attachmentsCarouselView.attachments.isEmpty {
            height += attachmentsCarouselView.expandedHeight + Constants.attachmentsCarouselBottomSpacing - AIChatAttachmentsCarouselView.shadowMargin
        }
        if shouldShowAttachmentError {
            height += Constants.attachmentsErrorHeight
        }
        return height
    }

    /// Whether the attachments error label should be visible — either a sticky pick-time rejection
    /// or a live count-excess cue (one over the cap).
    private var shouldShowAttachmentError: Bool {
        !omnibarController.isPasteTextEnabled && attachmentErrorText != nil
    }

    /// An over-cap count, which stays until fixed. File excess wins over image excess as the more
    /// recently introduced, and tab excess falls last.
    private var persistentAttachmentError: String? {
        if hasVisibleFileExcess {
            // API-driven so the copy names the real per-conversation cap (3 free / 5 paid).
            return UserText.aiChatAttachmentFileCountLimit(maxFilesPerConversation: omnibarController.maxFileAttachments)
        }
        if hasVisibleImageExcess {
            return UserText.aiChatAttachmentImageTurnLimit(maxImagesPerTurn: omnibarController.maxImageAttachments)
        }
        if hasVisibleTabExcess {
            return UserText.aiChatAttachmentTabCountLimit(maxTabs: AIChatOmnibarController.maxTabAttachments)
        }
        return nil
    }

    /// A sticky pick-time rejection names the precise reason the file just chosen wasn't added, so it wins.
    /// The too-large and hidden-file errors come last: they leave Send enabled, so they never hide a count error or a required disclosure.
    /// A newly hidden file clears the too-large error, so whichever came last shows.
    private var attachmentErrorText: String? {
        lastAttachmentError ?? persistentAttachmentError ?? pageTooLargeErrorText ?? hiddenFileErrorText
    }

    private var pageTooLargeErrorText: String? {
        isPageTooLargeErrorShown
            ? UserText.aiChatAttachmentFileTooLarge(maxFileSizeMB: DocumentPageContextProvider.maxDocumentBytes / 1024 / 1024)
            : nil
    }

    /// What the notice area shows for attachments; nil with the flag off, where the label above the chips does.
    private var attachmentNotice: String? {
        omnibarController.isPasteTextEnabled ? attachmentErrorText : nil
    }

    /// Extra height needed beyond text and suggestions for dynamic content like attachments.
    /// This must be added to the container height calculation by the parent.
    var additionalContentHeight: CGFloat {
        attachmentRowReservation + Constants.containerTopPadding + usageWarningReservation
    }

    /// Calculates the total height that should be passthrough for the text container view.
    /// This includes the suggestions area and the tool buttons area (when enabled).
    var totalPassthroughHeight: CGFloat {
        // Without the card's region the text container overlay swallows clicks meant for it.
        var height = suggestionsHeight + usageWarningReservation
        if omnibarController.isOmnibarToolsEnabled || !imageUploadButton.isHidden {
            // Add tool buttons area: button size + spacing above suggestions
            height += Constants.toolButtonSize + Constants.toolButtonBottomInset
            height += attachmentRowReservation
        }
        return height
    }

    /// True when the user has more image attachments than the cap AND the model can render them
    /// in the carousel — i.e. the error label has visible cards to anchor against.
    private var hasVisibleImageExcess: Bool {
        (omnibarController.selectedModelSupportsImageUpload || omnibarController.isImageGenerationMode)
            && omnibarController.hasExcessActiveTabImageAttachments
    }

    /// File-side analogue of `hasVisibleImageExcess`.
    private var hasVisibleFileExcess: Bool {
        omnibarController.selectedModelSupportsFileUpload && hasExcessFileAttachments
    }

    /// Tab-side analogue of `hasVisibleImageExcess`. Not picker-flag-gated: tab cards always render.
    private var hasVisibleTabExcess: Bool {
        omnibarController.hasExcessTabAttachments
    }

    required init?(coder: NSCoder) {
        fatalError("AIChatOmnibarContainerViewController: Bad initializer")
    }

    required init(themeManager: ThemeManaging,
                  omnibarController: AIChatOmnibarController,
                  duckAiNativeStorageHandler: DuckAiNativeStorageHandling?,
                  burnerMode: BurnerMode,
                  launcherPromo: DuckAiLauncherPromo? = nil,
                  promptSuggestionsProvider: AIChatPromptSuggestionsProvider? = nil) {
        self.themeManager = themeManager
        self.omnibarController = omnibarController
        self.duckAiNativeStorageHandler = duckAiNativeStorageHandler
        self.burnerMode = burnerMode
        self.launcherPromo = launcherPromo
        self.promptSuggestionsProvider = promptSuggestionsProvider

        super.init(nibName: nil, bundle: nil)
    }

    override func loadView() {
        view = AIChatOmnibarRootView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupUI()
        setupSuggestionsView()
        setupUsageWarningCard()
        subscribeToThemeChanges()
        subscribeToTextChanges()
        subscribeToFeatureFlagChanges()
        subscribeToToolsVisibilityChanges()
        subscribeToImageGenModeChanges()
        setupAttachmentsProvider()
        subscribeToModelUpdates()
        observeSubmitButtonHoverState()
        applyThemeStyle()
    }

    /// Observe `MouseOverButton.isMouseOver` / `isMouseDown` so the submit button's fill
    /// animates through `accent{,Alt}{Primary,Secondary,Tertiary}` on hover/press without
    /// using the sub-layer-based `backgroundColor` property (which would obscure the icon).
    private func observeSubmitButtonHoverState() {
        submitButtonMouseOverObservation = submitButton.observe(\.isMouseOver, options: [.new]) { [weak self] _, _ in
            self?.applySubmitButtonFill()
        }
        submitButtonMouseDownObservation = submitButton.observe(\.isMouseDown, options: [.new]) { [weak self] _, _ in
            self?.applySubmitButtonFill()
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        applyTopClipMask()
        layoutShadowView()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        subscribeToViewAppearanceChanges()
    }

    private func subscribeToViewAppearanceChanges() {
        appearanceCancellable = view.publisher(for: \.effectiveAppearance)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.applyThemeStyle()
            }
    }

    private func subscribeToTextChanges() {
        textChangeCancellable = omnibarController.$currentText
            .receive(on: DispatchQueue.main)
            .sink { [weak self] text in
                guard let self else { return }
                self.updateSubmitButtonState(for: text)
                self.refreshPromptOverLimitIfChanged()
                self.refreshPromptSuggestions()
                // A file rejected at pick time leaves no card, so editing is the only way to clear its error
                // from the label. In the notice area it expires on its own.
                if self.lastAttachmentError != nil, !self.omnibarController.isPasteTextEnabled {
                    self.lastAttachmentError = nil
                    self.updateAttachmentsLayout()
                }
            }
    }

    /// Turning paste-text off lifts the limit with no text or attachment change to report it.
    private func subscribeToFeatureFlagChanges() {
        featureFlagsCancellable = omnibarController.featureFlagger.updatesPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                self.applyChipRedesignFlag()
                // Which files the model hides depends on the flag, and Send follows it at once.
                self.refreshCarouselForCurrentModelSupport()
                if self.isPageTooLargeErrorShown, !self.omnibarController.featureFlagger.isFeatureOn(.aiChatPageContextErrors) {
                    self.isPageTooLargeErrorShown = false
                    self.updateAttachmentsLayout()
                }
                // Paste-text turning on moves the error into the notice area, where it needs its timer; other updates keep the deadline.
                if self.pageTooLargeErrorExpiryTask == nil { self.schedulePageTooLargeErrorExpiry() }
                guard self.lastAttachmentError != nil else { return self.refreshPromptOverLimitIfChanged() }
                // A shown rejection swaps between the label and the notice with the flag, so both repaint.
                self.scheduleAttachmentErrorExpiry()
                self.updateAttachmentsLayout()
            }
    }

    private func applyChipRedesignFlag() {
        let usesPills = omnibarController.featureFlagger.isFeatureOn(.aiChatChipRedesign)
        guard usesPills != attachmentsCarouselView.usesPills else { return }
        attachmentsCarouselView.usesPills = usesPills
        updateAttachmentsLayout()
    }

    private func subscribeToToolsVisibilityChanges() {
        toolsVisibilityCancellable = omnibarController.isOmnibarToolsEnabledPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isEnabled in
                self?.updateToolButtonsVisibility(isEnabled: isEnabled)
            }
    }

    private func subscribeToImageGenModeChanges() {
        imageGenModeCancellable = omnibarController.$activeToolMode
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if !self.omnibarController.isImageGenerationMode {
                    self.clearCreateImageModelSwitchNotice()
                }
                self.updateToolButtonsVisibility(isEnabled: self.omnibarController.isOmnibarToolsEnabled)
                self.updateImageUploadVisibility(supportsImageUpload: self.omnibarController.selectedModelSupportsImageUpload)
                // The disclaimer names the send button, which reads "Create" while Create Image is selected.
                self.usageWarningCardView.updateTermsOfServiceSendButton(self.termsOfServiceSendButton)
                // Re-evaluate the submit button so voice mode is suppressed/restored when
                // image-generation toggles (voice mode is hidden while image-gen is active).
                self.updateSubmitButtonState(for: self.omnibarController.currentText)
                // Create Image decides whether a staged image ships, which can lower the limit.
                self.refreshPromptOverLimitIfChanged()
                self.refreshPromptSuggestions()
            }
    }

    private func refreshPromptOverLimitIfChanged() {
        guard omnibarController.promptOverLimitExcess != renderedPromptOverLimitExcess
                || attachmentNotice != renderedAttachmentNotice else { return }
        applyUsageWarning(omnibarController.usageWarningViewModel?.warning)
    }

    /// What the submit button does on click. Driven by whether the input has text — empty
    /// triggers a voice-chat tab open, otherwise the existing submit flow runs.
    private enum SubmitButtonMode {
        case submit
        case voice
    }

    private var submitButtonMode: SubmitButtonMode = .submit

    private func updateSubmitButtonState(for text: String) {
        let hasText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasContent = hasText || omnibarController.hasSendableAttachments
        let canSendImages = omnibarController.isImageGenerationMode || omnibarController.selectedModelSupportsImageUpload
        let imageBlockingExcess = canSendImages && omnibarController.hasExcessActiveTabImageAttachments
        let fileBlockingExcess = omnibarController.selectedModelSupportsFileUpload && hasExcessFileAttachments
        let tabBlockingExcess = omnibarController.hasExcessTabAttachments
        let hasBlockingExcess = imageBlockingExcess || fileBlockingExcess || tabBlockingExcess
            || omnibarController.promptOverLimitExcess != nil

        // Voice-chat mode only kicks in when the input is empty and we
        // aren't in image-generation mode (where the button must keep its image-flow semantics).
        // The Terms of Service disclaimer keeps a disabled "Ask" instead, until the user types.
        // Otherwise the button keeps its original arrow/disabled-when-empty behavior.
        if !hasContent && !omnibarController.isImageGenerationMode
            && !isTermsOfServiceDisclaimerShown {
            submitButtonMode = .voice
            setSubmitButtonContent(image: DesignSystemImages.Glyphs.Size16.voice)
            submitButton.toolTip = UserText.aiChatVoiceChatButtonTooltip
            submitButton.setAccessibilityLabel(UserText.aiChatVoiceChatButtonTooltip)
            // Voice has no Enter-on-empty shortcut, so the button must be tab-reachable.
            submitButton.refusesFirstResponder = false
            applySubmitButtonAppearance(enabled: true)
        } else {
            submitButtonMode = .submit
            if isTermsOfServiceDisclaimerShown {
                setSubmitButtonContent(title: termsOfServiceSendButton.title)
            } else {
                setSubmitButtonContent(image: DesignSystemImages.Glyphs.Size12.arrowRight)
            }
            submitButton.toolTip = UserText.aiChatSendButtonTooltip
            submitButton.setAccessibilityLabel(UserText.aiChatSendButtonTooltip)
            // Enter on the textarea handles submit; skip the button in tab order.
            submitButton.refusesFirstResponder = true
            applySubmitButtonAppearance(enabled: hasContent && !hasBlockingExcess)
        }
    }

    private func setSubmitButtonContent(image: NSImage) {
        submitButton.title = ""
        submitButton.image = image
        submitButton.imagePosition = .imageOnly
        submitButtonWidthConstraint.constant = Constants.submitButtonSize
    }

    /// The word the Terms of Service disclaimer names, in place of the arrow.
    private func setSubmitButtonContent(title: String) {
        submitButton.image = nil
        submitButton.imagePosition = .noImage
        submitButton.font = Constants.submitButtonTitleFont
        submitButton.title = title
        let titleWidth = (title as NSString).size(withAttributes: [.font: Constants.submitButtonTitleFont]).width
        submitButtonWidthConstraint.constant = max(Constants.submitButtonSize,
                                                   ceil(titleWidth) + 2 * Constants.submitButtonTitleHorizontalPadding)
    }

    private func applySubmitButtonAppearance(enabled requested: Bool) {
        let enabled = requested && !isInputBlockedByUsageLimit
        submitButton.isEnabled = enabled
        // Tints. Both modes keep the icon constant across hover/press; only the fill animates,
        // so `mouseOverTintColor` / `mouseDownTintColor` stay nil.
        NSAppearance.withAppearance(from: view) {
            if enabled {
                if submitButtonMode == .voice {
                    submitButton.normalTintColor = NSColor(designSystemColor: .iconsPrimary)
                } else {
                    submitButton.normalTintColor = NSColor(designSystemColor: .accentContentPrimary)
                }
            } else {
                submitButton.normalTintColor = NSColor.secondaryLabelColor
            }
            submitButton.mouseOverTintColor = nil
            submitButton.mouseDownTintColor = nil
        }
        // Fill. Driven via the view's main `layer.backgroundColor` directly so it renders BEHIND
        // the NSButton image content. We deliberately do NOT use `MouseOverButton`'s
        // `backgroundColor` property — that property drives a sub-layer added on top of the view's
        // main layer, and CALayer sub-layers always render above the parent layer's contents,
        // which would obscure the icon. The hover/press transitions are handled by KVO on
        // `isMouseOver` / `isMouseDown` (see `observeSubmitButtonHoverState`).
        applySubmitButtonFill()
    }

    /// Sets `submitButton.layer.backgroundColor` to the appropriate state-aware color. Called
    /// from `applySubmitButtonAppearance(enabled:)` and from the KVO observers on the hover/press
    /// dynamic properties. Disabled state and "submit mode while empty" both render no fill, except a
    /// disabled "Ask", which keeps a gray pill so it still reads as the button the disclaimer names.
    private func applySubmitButtonFill() {
        let designSystemColor: DesignSystemColor?
        if !submitButton.isEnabled {
            designSystemColor = submitButton.title.isEmpty ? nil : .controlsFillPrimary
        } else if submitButtonMode == .voice {
            if submitButton.isMouseDown {
                designSystemColor = .controlsFillTertiary
            } else if submitButton.isMouseOver {
                designSystemColor = .controlsFillSecondary
            } else {
                designSystemColor = .controlsFillPrimary
            }
        } else {
            if submitButton.isMouseDown {
                designSystemColor = .accentTertiary
            } else if submitButton.isMouseOver {
                designSystemColor = .accentSecondary
            } else {
                designSystemColor = .accentPrimary
            }
        }
        NSAppearance.withAppearance(from: view) {
            submitButton.layer?.backgroundColor = designSystemColor.map { NSColor(designSystemColor: $0).cgColor } ?? NSColor.clear.cgColor
        }
    }

    // MARK: - Tool Button Visibility

    private var shouldShowToolsButton: Bool {
        omnibarController.isOmnibarToolsEnabled && (isImageGenerationItemVisible || isWebSearchItemVisible || isCustomizeResponsesItemVisible)
    }

    private var createImagePresentationPolicy: AIChatCreateImagePresentationPolicy {
        AIChatCreateImagePresentationPolicy(
            isImageGenerationEnabled: omnibarController.isImageGenerationEnabled,
            isUpdatedCreateImageEnabled: omnibarController.isUpdatedCreateImageEnabled,
            selectedModelSupportsImageGeneration: omnibarController.selectedModelSupportsImageGeneration,
            isOmnibarToolsEnabled: omnibarController.isOmnibarToolsEnabled,
            hasModelPickerContent: !omnibarController.models.isEmpty || omnibarController.cachedModelShortName != nil,
            isImageGenerationMode: omnibarController.isImageGenerationMode
        )
    }

    private var isImageGenerationItemVisible: Bool {
        createImagePresentationPolicy.isImageGenerationItemVisible
    }

    private var isWebSearchItemVisible: Bool {
        omnibarController.isWebSearchEnabled && omnibarController.selectedModelSupportsWebSearch
    }

    private var isCustomizeResponsesItemVisible: Bool {
        omnibarController.isCustomizeResponsesEnabled
    }

    private var shouldShowWebSearchChip: Bool {
        shouldShowToolsButton && omnibarController.isWebSearchMode && omnibarController.selectedModelSupportsWebSearch
    }

    private var shouldShowImageUpload: Bool {
        omnibarController.isImageGenerationMode || omnibarController.selectedModelSupportsImageUpload
    }

    /// Image picker has room for at least one more attachment.
    private var canPickAdditionalImages: Bool {
        shouldShowImageUpload && !omnibarController.isActiveTabImageAttachmentsFull
    }

    /// File picker has room for at least one more attachment (and the model supports files).
    private var canPickAdditionalFiles: Bool {
        omnibarController.selectedModelSupportsFileUpload && !isFileAttachmentsFull
    }

    /// File-side analogue of `omnibarController.isActiveTabImageAttachmentsFull` — at or above the per-conversation cap.
    private var isFileAttachmentsFull: Bool {
        omnibarController.activeFileDescriptors.count >= omnibarController.maxFileAttachments
    }

    /// File-side analogue of `omnibarController.hasExcessActiveTabImageAttachments` — strictly over cap.
    private var hasExcessFileAttachments: Bool {
        omnibarController.activeFileDescriptors.count > omnibarController.maxFileAttachments
    }

    /// The attach button is now multi-purpose: it triggers either the legacy image-and-file
    /// picker (when only image upload is available) or a menu with both options (when the tab
    /// picker is also enabled). It needs to be visible when *any* attach mode is available
    /// — image upload, file upload (PDFs etc.), or the omnibar tab picker.
    private var shouldShowAttachButton: Bool {
        shouldShowImageUpload
            || omnibarController.isOmnibarTabPickerEnabled
            || omnibarController.selectedModelSupportsFileUpload
    }

    /// "Attach Image or File" is shown when *either* path can still accept one more attachment —
    /// images (within cap) or files (within cap). When both are full, hiding the item avoids the
    /// dead click that would otherwise just open a picker the user can't pick into.
    private var shouldShowImageOrFileMenuItem: Bool {
        canPickAdditionalImages || canPickAdditionalFiles
    }

    private var shouldShowAttachments: Bool {
        shouldShowImageUpload
    }

    private var shouldShowModelPicker: Bool {
        createImagePresentationPolicy.shouldShowModelPicker
    }

    private var shouldMakeModelPickerReadOnly: Bool {
        createImagePresentationPolicy.shouldMakeModelPickerReadOnly
    }

    private func updateToolButtonsVisibility(isEnabled: Bool) {
        toolsButton.isHidden = !shouldShowToolsButton
        imageGenActiveButton.isHidden = !shouldShowToolsButton || !omnibarController.isImageGenerationMode
        webSearchActiveButton.isHidden = !shouldShowWebSearchChip
        imageUploadButton.isHidden = !shouldShowAttachButton
        // Disable only when we'd be entering the legacy direct-file-picker path AND images are at
        // cap. With the tab picker enabled the button always opens the menu (which conditionally
        // omits the image item itself when full), so the outer button stays interactive.
        imageUploadButton.isEnabled = !isInputBlockedByUsageLimit
            && (omnibarController.isOmnibarTabPickerEnabled || !omnibarController.isActiveTabImageAttachmentsFull)
        modelPickerButton.isHidden = !shouldShowModelPicker
        modelPickerButton.isReadOnly = shouldMakeModelPickerReadOnly
        modelPickerButton.toolTip = shouldMakeModelPickerReadOnly ? nil : UserText.aiChatModelPickerButtonTooltip
        modelPickerButton.setAccessibilityLabel(
            shouldMakeModelPickerReadOnly ? persistedModelShortName : UserText.aiChatModelPickerButtonTooltip
        )
        toolsButton.label = omnibarController.activeToolMode != nil ? nil : UserText.aiChatToolsButtonLabel
        for button in focusableToolButtons where button !== imageUploadButton {
            button.isEnabled = !isInputBlockedByUsageLimit
        }
        modelPickerButton.isEnabled = !isInputBlockedByUsageLimit

        // The carousel row's height is recomputed centrally via `updateAttachmentsCarouselLayout()`.
        if !shouldShowAttachments {
            updateAttachmentsCarouselLayout()
        }

        updateToolsLeadingConstraint()
        updateToolModeUI()
        updateReasoningPickerVisibility()
        notifyPassthroughHeightChanged()
    }

    /// Switches the tools button's leading constraint between chaining after the upload button
    /// and pinning to the container edge. Deactivates first to avoid conflicts.
    private func updateToolsLeadingConstraint() {
        let uploadVisible = !imageUploadButton.isHidden
        if uploadVisible {
            toolsLeadingToContainer?.isActive = false
            toolsLeadingToUploadButton?.isActive = true
        } else {
            toolsLeadingToUploadButton?.isActive = false
            toolsLeadingToContainer?.isActive = true
        }
    }

    private func updateToolModeUI() {
        let isImageGenMode = omnibarController.isImageGenerationMode
        let isWebSearchMode = omnibarController.isWebSearchMode

        // Active pill styling for image gen
        imageGenActiveButton.activeBackgroundColor = isImageGenMode
            ? NSColor(designSystemColor: .controlsFillPrimary)
            : nil
        imageGenActiveButton.activeHoverBackgroundColor = isImageGenMode
            ? NSColor(designSystemColor: .controlsFillSecondary)
            : nil
        imageGenActiveButton.activePressedBackgroundColor = isImageGenMode
            ? NSColor(designSystemColor: .controlsFillTertiary)
            : nil

        // Active pill styling for web search
        webSearchActiveButton.activeBackgroundColor = isWebSearchMode
            ? NSColor(designSystemColor: .controlsFillPrimary)
            : nil
        webSearchActiveButton.activeHoverBackgroundColor = isWebSearchMode
            ? NSColor(designSystemColor: .controlsFillSecondary)
            : nil
        webSearchActiveButton.activePressedBackgroundColor = isWebSearchMode
            ? NSColor(designSystemColor: .controlsFillTertiary)
            : nil

        // Hide suggestions in image gen mode or when attachments are present
        let suppress = shouldSuppressSuggestions
        suggestionsView.isHidden = suppress
        suggestionsHeight = -1
        updateSuggestionsHeight(suppress ? 0 : lastKnownSuggestionsHeight)
    }

    private var hostDrawsChrome: Bool {
        omnibarController.surface.drawsOwnChrome
    }

    /// The panel casts a shadow whenever something sits under it, even over host-drawn chrome:
    /// that edge is the whole reason the card reads as below. The fill stays the host's.
    private var castsShadowOverCard: Bool {
        !hostDrawsChrome || isUsageWarningVisible
    }

    /// Sharing the outer radius across a 1pt inset leaves the arcs non-concentric, so the two
    /// strokes drift apart through the corner and read as one thickened line.
    static func innerBorderCornerRadius(for outerRadius: CGFloat) -> CGFloat {
        max(0, outerRadius - Constants.innerBorderInset)
    }

    private func applyTopClipMask() {
        view.wantsLayer = true
        guard !hostDrawsChrome else {
            view.layer?.mask = nil
            return
        }
        guard view.bounds.height > 10 else {
            view.layer?.mask = nil
            return
        }
        let mask = CAShapeLayer()
        mask.frame = view.bounds
        let visibleRect = CGRect(x: 0, y: 0, width: view.bounds.width, height: view.bounds.height - Constants.clipMaskBottomOffset)
        mask.path = CGPath(rect: visibleRect, transform: nil)
        view.layer?.mask = mask
    }

    private func setupUI() {
        backgroundView.translatesAutoresizingMaskIntoConstraints = false
        backgroundView.borderWidth = 1
        backgroundView.borderColor = NSColor.black.withAlphaComponent(0.2)
        view.addSubview(backgroundView)

        innerBorderView.translatesAutoresizingMaskIntoConstraints = false
        innerBorderView.borderWidth = 1
        backgroundView.addSubview(innerBorderView)

        shadowView.shadowColor = themeManager.theme.colorsProvider.addressBarShadowColor
        shadowView.shadowOpacity = 1
        shadowView.shadowOffset = CGSize(width: 0, height: 0)
        shadowView.shadowRadius = themeManager.theme.addressBarStyleProvider.suggestionShadowRadius
        // `ShadowView` rounds a corner only when both its sides are listed.
        shadowView.shadowSides = [.left, .right, .bottom]

        containerView.translatesAutoresizingMaskIntoConstraints = false
        backgroundView.addSubview(containerView)

        submitButton.translatesAutoresizingMaskIntoConstraints = false
        submitButton.title = ""
        submitButton.bezelStyle = .shadowlessSquare
        submitButton.isBordered = false
        submitButton.wantsLayer = true
        // The `MouseOverButton`-managed hover/press sub-layer reads `cornerRadius` from this property
        // when rendering its background — needed so the voice-chat fill renders rounded.
        submitButton.cornerRadius = Constants.submitButtonCornerRadius
        submitButton.target = self
        submitButton.action = #selector(submitButtonClicked)
        // Tab from the (voice-mode) submit button hands focus back to the textarea — same callback
        // the model picker uses, so the loop closes consistently regardless of which button is last.
        submitButton.onTabPressed = { [weak self] in self?.advanceFocusToChipsOrText() }

        // Conservative initial state — arrow icon. `updateSubmitButtonState(for:)` fires
        // immediately on subscribe and swaps to voice mode if the flag is on and input is empty.
        submitButton.image = DesignSystemImages.Glyphs.Size12.arrowRight
        submitButton.imagePosition = .imageOnly
        submitButton.toolTip = UserText.aiChatSendButtonTooltip
        submitButton.setAccessibilityLabel(UserText.aiChatSendButtonTooltip)
        containerView.addSubview(submitButton)

        imageUploadButton.translatesAutoresizingMaskIntoConstraints = false
        imageUploadButton.target = self
        imageUploadButton.action = #selector(attachButtonClicked)
        imageUploadButton.image = DesignSystemImages.Glyphs.Size16.attach
        updateAttachButtonTooltip()
        imageUploadButton.onTabPressed = { [weak self] in guard let self else { return }; self.advanceFocusAfter(self.imageUploadButton) }
        containerView.addSubview(imageUploadButton)

        toolsButton.translatesAutoresizingMaskIntoConstraints = false
        toolsButton.target = self
        toolsButton.action = #selector(toolsButtonClicked)
        toolsButton.image = DesignSystemImages.Glyphs.Size16.options
        toolsButton.keepIconLeadingAligned = false
        toolsButton.label = UserText.aiChatToolsButtonLabel
        toolsButton.toolTip = UserText.aiChatToolsButtonLabel
        toolsButton.setAccessibilityLabel(UserText.aiChatToolsButtonLabel)
        toolsButton.onTabPressed = { [weak self] in guard let self else { return }; self.advanceFocusAfter(self.toolsButton) }
        containerView.addSubview(toolsButton)

        imageGenActiveButton.translatesAutoresizingMaskIntoConstraints = false
        imageGenActiveButton.target = self
        imageGenActiveButton.action = #selector(imageGenActiveButtonClicked)
        imageGenActiveButton.image = DesignSystemImages.Glyphs.Size16.image
        imageGenActiveButton.label = UserText.aiChatImageGenButtonLabel
        imageGenActiveButton.trailingImage = DesignSystemImages.Glyphs.Size12.closeSmall
        imageGenActiveButton.toolTip = UserText.aiChatImageGenDeactivateTooltip
        imageGenActiveButton.setAccessibilityLabel(UserText.aiChatImageGenDeactivateTooltip)
        imageGenActiveButton.onTabPressed = { [weak self] in guard let self else { return }; self.advanceFocusAfter(self.imageGenActiveButton) }
        imageGenActiveButton.isHidden = true
        containerView.addSubview(imageGenActiveButton)

        webSearchActiveButton.translatesAutoresizingMaskIntoConstraints = false
        webSearchActiveButton.target = self
        webSearchActiveButton.action = #selector(webSearchActiveButtonClicked)
        webSearchActiveButton.image = DesignSystemImages.Glyphs.Size16.globe
        webSearchActiveButton.label = UserText.aiChatWebSearchButtonLabel
        webSearchActiveButton.trailingImage = DesignSystemImages.Glyphs.Size12.closeSmall
        webSearchActiveButton.toolTip = UserText.aiChatWebSearchDeactivateTooltip
        webSearchActiveButton.setAccessibilityLabel(UserText.aiChatWebSearchDeactivateTooltip)
        webSearchActiveButton.onTabPressed = { [weak self] in guard let self else { return }; self.advanceFocusAfter(self.webSearchActiveButton) }
        webSearchActiveButton.isHidden = true
        containerView.addSubview(webSearchActiveButton)

        reasoningPickerButton.translatesAutoresizingMaskIntoConstraints = false
        reasoningPickerButton.target = self
        reasoningPickerButton.action = #selector(reasoningPickerButtonClicked)
        reasoningPickerButton.font = .systemFont(ofSize: 12, weight: .regular)
        reasoningPickerButton.toolTip = UserText.aiChatReasoningEffortPickerButtonTooltip
        reasoningPickerButton.setAccessibilityLabel(UserText.aiChatReasoningEffortPickerButtonTooltip)
        reasoningPickerButton.onTabPressed = { [weak self] in guard let self else { return }; self.advanceFocusAfter(self.reasoningPickerButton) }
        reasoningPickerButton.isHidden = true
        containerView.addSubview(reasoningPickerButton)

        modelPickerButton.translatesAutoresizingMaskIntoConstraints = false
        modelPickerButton.target = self
        modelPickerButton.action = #selector(modelPickerButtonClicked)
        modelPickerButton.modelName = persistedModelShortName
        modelPickerButton.toolTip = UserText.aiChatModelPickerButtonTooltip
        modelPickerButton.setAccessibilityLabel(UserText.aiChatModelPickerButtonTooltip)
        // Tab from the model picker advances to the voice-mode submit button (when active), or
        // falls back to the textarea if voice mode is off.
        modelPickerButton.onTabPressed = { [weak self] in self?.advanceFocusToVoiceSubmitOrText() }
        containerView.addSubview(modelPickerButton)

        containerView.addSubview(attachmentsErrorLabel)

        attachmentsCarouselView.translatesAutoresizingMaskIntoConstraints = false
        attachmentsCarouselView.usesPills = omnibarController.featureFlagger.isFeatureOn(.aiChatChipRedesign)
        attachmentsCarouselView.onAttachmentsChanged = { [weak self] in
            self?.updateAttachmentsCarouselLayout()
        }
        // X clicks on a card route through the controller, which writes to shared state; the
        // `$aiChatPanelAttachments` publisher then drives the carousel re-render. Single source
        // of truth for the order; the carousel itself never mutates its own state.
        attachmentsCarouselView.onImageAttachmentRemoveRequested = { [weak self] id in
            guard let self else { return }
            let source = self.imageAttachmentSources.removeValue(forKey: id) ?? .file
            omnibarController.pixelHandler.fire(.imageRemoved(source: source))
            if source == .screenshot {
                omnibarController.pixelHandler.fire(.screenshotRemoved)
            }
            self.lastAttachmentError = nil
            self.resizeTasks[id]?.cancel()
            self.resizeTasks.removeValue(forKey: id)
            self.omnibarController.removeImageAttachmentFromActiveTab(id: id)
        }
        attachmentsCarouselView.onTabAttachmentRemoveRequested = { [weak self] id in
            // × on a tab card is the primary tab-removal action. The carousel doesn't
            // remember whether the tab was attached via the "Add Page Content" submenu or
            // the @-mention picker, so we fire `attach_tab_removed` here uniformly (the
            // mention-specific `mention_tab_removed` continues to fire only when the user
            // deselects through the @-picker UI, which keeps it as a clean signal of
            // @-picker engagement).
            self?.omnibarController.pixelHandler.fire(.tabAttachmentRemoved)
            self?.omnibarController.removeTabAttachmentFromActiveTab(id: id)
        }
        attachmentsCarouselView.onFileAttachmentRemoveRequested = { [weak self] id in
            self?.omnibarController.pixelHandler.fire(.fileRemoved)
            self?.lastAttachmentError = nil
            self?.omnibarController.removeFileAttachmentFromActiveTab(id: id)
        }
        attachmentsCarouselView.onPastedTextRemoveRequested = { [weak self] id in
            self?.omnibarController.pixelHandler.fire(.pastedTextRemoved)
            self?.omnibarController.removePastedTextFromActiveTab(id: id)
        }
        attachmentsCarouselView.onPastedTextEditRequested = { [weak self] id in
            guard let self, let viewModel = omnibarController.pastedTextEditorViewModel(id: id) else { return }
            omnibarController.pixelHandler.fire(.pastedTextDialogOpened)
            AIChatPastedTextEditorModal(viewModel: viewModel).show(in: view.window)
        }
        containerView.addSubview(attachmentsCarouselView)

        // Single subscription drives the carousel for both restore-on-tab-switch and live
        // mutations. `@Published.sink` delivers the current value on subscribe so the initial
        // render is automatic.
        omnibarController.onActiveTabPanelAttachmentsChanged = { [weak self] panelAttachments in
            self?.applyPanelAttachmentsFromSharedState(panelAttachments)
        }
        // Initial render — the controller's `$selectedTabViewModel` sink hasn't fired yet at
        // this point, so seed manually from whatever the active tab already has.
        applyPanelAttachmentsFromSharedState(omnibarController.activePanelAttachments)

        NSLayoutConstraint.activate([
            backgroundView.topAnchor.constraint(equalTo: view.topAnchor),
            backgroundView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            innerBorderView.topAnchor.constraint(equalTo: backgroundView.topAnchor, constant: Constants.innerBorderInset),
            innerBorderView.leadingAnchor.constraint(equalTo: backgroundView.leadingAnchor, constant: Constants.innerBorderInset),
            innerBorderView.trailingAnchor.constraint(equalTo: backgroundView.trailingAnchor, constant: -Constants.innerBorderInset),
            innerBorderView.bottomAnchor.constraint(equalTo: backgroundView.bottomAnchor, constant: -Constants.innerBorderInset),

            containerView.topAnchor.constraint(equalTo: backgroundView.topAnchor),
            containerView.leadingAnchor.constraint(equalTo: backgroundView.leadingAnchor),
            containerView.trailingAnchor.constraint(equalTo: backgroundView.trailingAnchor),
            containerView.bottomAnchor.constraint(equalTo: backgroundView.bottomAnchor),

            submitButton.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -Constants.submitButtonTrailingInset),
            // Bottom constraint is set in setupSuggestionsView() to be above suggestions
            submitButtonWidthConstraint,
            submitButton.heightAnchor.constraint(equalToConstant: Constants.submitButtonSize),

            modelPickerButton.heightAnchor.constraint(equalToConstant: Constants.modelPickerHeight),

            reasoningPickerButton.widthAnchor.constraint(greaterThanOrEqualToConstant: Constants.toolButtonSize),
            reasoningPickerButton.heightAnchor.constraint(equalToConstant: Constants.toolButtonSize),
            reasoningPickerButton.trailingAnchor.constraint(equalTo: modelPickerButton.leadingAnchor, constant: -Constants.toolButtonSpacing),

            imageUploadButton.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: Constants.toolButtonLeadingInset + Constants.contentLeadingInset),
            imageUploadButton.widthAnchor.constraint(greaterThanOrEqualToConstant: Constants.toolButtonSize),
            imageUploadButton.heightAnchor.constraint(equalToConstant: Constants.toolButtonSize),

            toolsButton.widthAnchor.constraint(greaterThanOrEqualToConstant: Constants.toolButtonSize),
            toolsButton.heightAnchor.constraint(equalToConstant: Constants.toolButtonSize),

            imageGenActiveButton.leadingAnchor.constraint(equalTo: toolsButton.trailingAnchor, constant: Constants.toolButtonSpacing),
            imageGenActiveButton.widthAnchor.constraint(greaterThanOrEqualToConstant: Constants.toolButtonSize),
            imageGenActiveButton.heightAnchor.constraint(equalToConstant: Constants.toolButtonSize),

            webSearchActiveButton.leadingAnchor.constraint(equalTo: toolsButton.trailingAnchor, constant: Constants.toolButtonSpacing),
            webSearchActiveButton.widthAnchor.constraint(greaterThanOrEqualToConstant: Constants.toolButtonSize),
            webSearchActiveButton.heightAnchor.constraint(equalToConstant: Constants.toolButtonSize),

            // The unified attachments carousel sits directly above the tools row. It contains the
            // image attachments view (leading) and the tab cards (trailing) — both flow into one
            // horizontally-scrollable strip.
            attachmentsCarouselView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: Constants.attachmentsLeadingInset + Constants.contentLeadingInset),
            attachmentsCarouselView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -Constants.attachmentsLeadingInset),
            // The carousel's bottom shadow-margin band already accounts for part of the visual
            // gap to the tools row; the constraint adds the remainder so the visible card-to-tools
            // distance is `attachmentsCarouselBottomSpacing`.
            attachmentsCarouselView.bottomAnchor.constraint(equalTo: imageUploadButton.topAnchor, constant: Constants.attachmentsCarouselBottomAnchorOffset),

            attachmentsErrorLabel.leadingAnchor.constraint(equalTo: attachmentsCarouselView.leadingAnchor),
            attachmentsErrorLabel.bottomAnchor.constraint(equalTo: attachmentsCarouselView.topAnchor, constant: -2),
        ])

        // Carousel height: 0 when empty, the carousel's `expandedHeight` when there's at least one
        // image thumbnail or tab card. The row collapses to nothing when both kinds are empty.
        attachmentsCarouselHeightConstraint = attachmentsCarouselView.heightAnchor.constraint(equalToConstant: 0)
        attachmentsCarouselHeightConstraint?.isActive = true

        // Model picker trailing: next to submit button when visible, or near container edge when hidden
        // Submit button is always visible, so model picker always sits to its left
        modelPickerButton.trailingAnchor.constraint(equalTo: submitButton.leadingAnchor, constant: -Constants.modelPickerTrailingSpacing).isActive = true

        applyTheme(theme: themeManager.theme)
    }

    // MARK: - Suggestions Setup

    private func setupSuggestionsView() {
        suggestionsView.isBurner = burnerMode.isBurner
        suggestionsView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(suggestionsView)

        // Height constraint controls visibility - 0 when no suggestions
        let heightConstraint = suggestionsView.heightAnchor.constraint(equalToConstant: 0)
        suggestionsHeightConstraint = heightConstraint

        let bottomConstraint = suggestionsView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor)

        NSLayoutConstraint.activate([
            suggestionsView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            suggestionsView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            bottomConstraint,
            heightConstraint,

            // Submit button sits above suggestions
            submitButton.bottomAnchor.constraint(equalTo: suggestionsView.topAnchor, constant: -Constants.submitButtonBottomInset),

            // Tool buttons sit above suggestions
            toolsButton.bottomAnchor.constraint(equalTo: suggestionsView.topAnchor, constant: -Constants.toolButtonBottomInset),
            imageGenActiveButton.bottomAnchor.constraint(equalTo: suggestionsView.topAnchor, constant: -Constants.toolButtonBottomInset),
            webSearchActiveButton.bottomAnchor.constraint(equalTo: suggestionsView.topAnchor, constant: -Constants.toolButtonBottomInset),
            imageUploadButton.bottomAnchor.constraint(equalTo: suggestionsView.topAnchor, constant: -Constants.toolButtonBottomInset),
            reasoningPickerButton.bottomAnchor.constraint(equalTo: suggestionsView.topAnchor, constant: -Constants.toolButtonBottomInset),
            modelPickerButton.bottomAnchor.constraint(equalTo: suggestionsView.topAnchor, constant: -Constants.toolButtonBottomInset)
        ])

        // Tools button chains after image upload button, or aligns to container when upload is hidden.
        // The container is edge to edge, so re-apply the leading inset here to match imageUploadButton.
        toolsLeadingToUploadButton = toolsButton.leadingAnchor.constraint(equalTo: imageUploadButton.trailingAnchor, constant: Constants.toolButtonSpacing)
        toolsLeadingToContainer = toolsButton.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: Constants.toolButtonLeadingInset + Constants.contentLeadingInset)
        toolsLeadingToUploadButton?.isActive = true
        toolsLeadingToContainer?.isActive = false

        // Handle suggestion clicks
        suggestionsView.onSuggestionClicked = { [weak self] suggestion in
            guard let self else { return }
            let pixel: AIChatPixel = suggestion.isPinned ? .aiChatRecentChatSelectedPinnedMouse : .aiChatRecentChatSelectedMouse
            PixelKit.fire(pixel, frequency: .dailyAndCount, includeAppVersionParameter: true)
            self.omnibarController.delegate?.aiChatOmnibarController(
                self.omnibarController,
                didSelectSuggestion: suggestion
            )
        }

        // Handle suggestion deletions
        suggestionsView.canDeleteSuggestions = true
        suggestionsView.onSuggestionDeleted = { [weak self] suggestion in
            guard let self, let window = self.view.window else { return }

            PixelKit.fire(AIChatPixel.aiChatRecentChatDeleteButtonClicked, frequency: .dailyAndCount, includeAppVersionParameter: true)

            let alert = NSAlert.recentChatDeleteConfirmation(title: suggestion.title)
            alert.beginSheetModal(for: window) { [weak self] response in
                guard let self else { return }
                guard response == .OK else {
                    PixelKit.fire(AIChatPixel.aiChatRecentChatDeleteCancelled, frequency: .dailyAndCount, includeAppVersionParameter: true)
                    return
                }
                PixelKit.fire(AIChatPixel.aiChatRecentChatDeleteConfirmed, frequency: .dailyAndCount, includeAppVersionParameter: true)
                self.omnibarController.suggestionsViewModel.removeSuggestion(suggestion)
                // Refresh after deletion: with native storage unavailable, only the JS clear removes the chat.
                self.aiChatDeleter.deleteChat(chatID: suggestion.chatId) { [weak self] in
                    self?.omnibarController.refreshSuggestions()
                }
            }
        }

        suggestionsView.onViewAllChatsClicked = { [weak self] in
            self?.omnibarController.viewAllChats()
        }

        promptSuggestionsRowView.translatesAutoresizingMaskIntoConstraints = false
        promptSuggestionsRowView.isHidden = true
        containerView.addSubview(promptSuggestionsRowView)
        NSLayoutConstraint.activate([
            promptSuggestionsRowView.topAnchor.constraint(equalTo: suggestionsView.topAnchor),
            promptSuggestionsRowView.bottomAnchor.constraint(equalTo: suggestionsView.bottomAnchor),
            promptSuggestionsRowView.leadingAnchor.constraint(equalTo: suggestionsView.leadingAnchor),
            promptSuggestionsRowView.trailingAnchor.constraint(equalTo: suggestionsView.trailingAnchor)
        ])
        promptSuggestionsRowView.onTabPressedOnLastChip = { [weak self] in self?.onReturnFocusToText?() }
        promptSuggestionsRowView.onChipClicked = { [weak self] chip in
            let selection = chip.selection.map { NSRange(location: $0.start, length: $0.length) }
                ?? NSRange(location: (chip.text as NSString).length, length: 0)
            guard let self else { return }
            var suggestion: PromptSuggestionRef?
            if let set = shownPromptSuggestionSet {
                suggestion = PromptSuggestionRef(set: set, id: chip.id)
                promptSuggestionsProvider?.reportClicked(set: set, id: chip.id, surface: pixelSurface)
            }
            omnibarController.fillPrompt(chip.text, selecting: selection, from: suggestion)
        }
        omnibarController.onPromptSubmittedFromSuggestion = { [weak self] suggestion in
            guard let self else { return }
            promptSuggestionsProvider?.reportPromptSent(set: suggestion.set, id: suggestion.id, surface: pixelSurface)
        }
        promptSuggestionsCancellable = promptSuggestionsProvider?.changesPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.refreshPromptSuggestions()
            }

        // Bind to view model with height change callback
        suggestionsView.bind(to: omnibarController.suggestionsViewModel) { [weak self] newHeight in
            self?.lastKnownSuggestionsHeight = newHeight
            self?.updateSuggestionsHeight(newHeight)
        }
    }

    // MARK: - Usage Warning Card

    private func setupUsageWarningCard() {
        usageWarningCardView.translatesAutoresizingMaskIntoConstraints = false
        usageWarningCardView.isHidden = true
        // Behind the chrome, so the panel paints over the card's top edge. Ordering is the effect:
        // above, it would look like a slab dropped under the panel.
        view.addSubview(usageWarningCardView, positioned: .below, relativeTo: backgroundView)

        // Lighter than the outer edge: this one falls on a surface a few points below, not into the
        // page behind the panel.
        usageWarningShadowView.shadowOpacity = Constants.usageWarningSeamShadowOpacity
        usageWarningShadowView.shadowOffset = CGSize(width: 0, height: 0)
        // Bottom only: `shadowView` owns the outer edge for the whole silhouette, card included, so
        // this draws nothing but the panel's edge falling onto the card.
        usageWarningShadowView.shadowSides = [.bottom]

        let bottomConstraint = backgroundView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        backgroundViewBottomConstraint = bottomConstraint
        bottomConstraint.isActive = true

        let topConstraint = usageWarningCardView.topAnchor.constraint(equalTo: backgroundView.bottomAnchor,
                                                                     constant: -usageWarningOverlap)
        usageWarningTopConstraint = topConstraint
        let cardBottomConstraint = usageWarningCardView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        usageWarningBottomConstraint = cardBottomConstraint

        NSLayoutConstraint.activate([
            usageWarningCardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            usageWarningCardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            cardBottomConstraint,
            topConstraint
        ])

        // Shares an ancestor with the omnibar's controls, so the card can sit in the same column
        // as them rather than keep margins of its own.
        usageWarningCardView.alignIcon(withCenterXOf: imageUploadButton)
        usageWarningCardView.alignCloseButton(withCenterXOf: submitButton)

        panelBottomEdgeStrokeView.translatesAutoresizingMaskIntoConstraints = false
        panelBottomEdgeStrokeView.isHidden = true
        view.addSubview(panelBottomEdgeStrokeView, positioned: .above, relativeTo: backgroundView)
        NSLayoutConstraint.activate([
            panelBottomEdgeStrokeView.topAnchor.constraint(equalTo: backgroundView.topAnchor),
            panelBottomEdgeStrokeView.leadingAnchor.constraint(equalTo: backgroundView.leadingAnchor),
            panelBottomEdgeStrokeView.trailingAnchor.constraint(equalTo: backgroundView.trailingAnchor),
            panelBottomEdgeStrokeView.bottomAnchor.constraint(equalTo: backgroundView.bottomAnchor)
        ])

        usageWarningCardView.onAction = { [weak self] in
            guard let self else { return }
            if isShowingLauncherPromo {
                launcherPromo?.tryNow(on: .addressBar)
                return
            }
            omnibarController.usageWarningViewModel?.performAction()
        }
        usageWarningCardView.onOpenSettings = {
            Application.appDelegate.windowControllersManager.showPreferencesTab(withSelectedPane: .aiChat)
        }
        usageWarningCardView.onOpenDefaultModelSettings = { [weak self] in
            self?.omnibarController.defaultModelNudge.openSettings(leavingCard: { self?.refreshUsageCard() })
        }
        usageWarningCardView.onDismiss = { [weak self] in
            guard let self else { return }
            if usageWarningCardView.isShowingDefaultModelNudge {
                omnibarController.defaultModelNudge.dismiss()
                refreshUsageCard()
                return
            }
            if launcherIntroductionShortcut != nil {
                launcherIntroductionShortcut = nil
                refreshUsageCard()
                return
            }
            if isShowingLauncherPromo {
                launcherPromo?.dismiss(on: .addressBar)
                refreshUsageCard()
                return
            }
            // Ahead of the pixel: this card is not a usage message, so closing it must not report
            // a dismissal against whichever usage exposure happens to be open.
            if createImageModelSwitchNotice != nil {
                omnibarController.pixelHandler.fire(.createImageModelSwitchNoticeDismissed)
                clearCreateImageModelSwitchNotice()
                return
            }

            omnibarController.usageWarningMeasurement.warningDismissed()
            if omnibarController.usageWarningViewModel?.warning != nil {
                omnibarController.usageWarningViewModel?.dismiss()
            } else {
                highUsageNoticeSource?.dismissCurrent()
            }
            refreshUsageCard()
        }
        usageWarningCardView.onOpenModelPicker = { [weak self] in
            self?.omnibarController.usageWarningViewModel?.openModelPicker()
        }
        usageWarningCardView.onLearnMore = { [weak self] in
            self?.openAttachmentPrivacyLearnMore()
        }
        usageWarningCardView.onTermsOfServiceLink = { [weak self] in
            self?.openTermsOfService()
        }

        omnibarController.usageWarningViewModel?.onOpenModelPicker = { [weak self] in
            guard let self else { return }
            let offersFreeModelsOnly = omnibarController.usageWarningViewModel?.warning?
                .modelPickerOffersFreeModelsOnly ?? false
            presentModelPicker(anchoredTo: usageWarningCardView.modelPickerAnchor,
                               freeModelsOnly: offersFreeModelsOnly,
                               raisedFromUsageCard: true)
        }

        omnibarController.onSubscriptionUpsellDialogRequested = { [weak self] origin in
            // Free tier only, so `.plus` always resolves to the purchase flow rather than an upgrade.
            self?.presentSubscriptionUpsellDialog(requiredTier: .plus, origin: origin)
        }

        subscribeToUsageWarnings()
        omnibarController.onUsageWarningsRefreshed = { [weak self] in
            self?.refreshUsageCard()
        }
        omnibarController.onPromptSubmitted = { [weak self] in
            guard let self, isShowingLauncherPromo, isUsageWarningVisible else { return }
            launcherPromo?.ignore(on: .addressBar)
        }
        launcherPromoCancellable = launcherPromo?.changesPublisher.sink { [weak self] in
            self?.refreshUsageCard()
        }
        highUsageNoticeSource?.refresh()
    }

    private func subscribeToUsageWarnings() {
        guard let viewModel = omnibarController.usageWarningViewModel else { return }

        usageWarningCancellable = viewModel.$warning
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] warning in
                self?.applyUsageWarning(warning)
            }
    }

    /// Not gated on `shouldSuppressSuggestions`: image-gen mode and attachments still spend the
    /// allowance, so the message stays up where suggestions don't.
    private func applyUsageWarning(_ warning: DuckAiUsageWarning?) {
        applyInputBlock(warning?.blocksInput == true)
        defer { applyTermsOfServiceDisclaimerState() }
        var shownErrorText: String?
        defer { reportPageErrorIfShown(shownErrorText, isVisible: isUsageWarningVisible) }
        isShowingLauncherPromo = false

        let promptOverLimitExcess = omnibarController.promptOverLimitExcess
        renderedPromptOverLimitExcess = promptOverLimitExcess
        renderedAttachmentNotice = attachmentNotice
        attachmentsCarouselView.isPastedTextOverLimit = promptOverLimitExcess != nil
        // Below out of usage, which disables Send for its own reason, and above everything else.
        if let promptOverLimitExcess, warning?.blocksInput != true {
            // A rejection covers the prompt error for its few seconds, but never the ToS.
            if omnibarController.isPasteTextEnabled, !omnibarController.termsOfServiceDisclaimer.isRequired, let rejection = lastAttachmentError {
                usageWarningCardView.updateForError(rejection)
                shownErrorText = rejection
            } else {
                usageWarningCardView.updateForPromptOverLimit(excess: promptOverLimitExcess)
            }
            currentUsageWarningExposure = nil
            setUsageWarningVisible(!isSuggestionsCollapsedByUnfocus)
            return
        }

        // Over a cap, it stays until fixed and replaces the disclosures like the prompt error. A rejection
        // is gone in seconds, so it never covers a required one.
        if warning?.blocksInput != true, omnibarController.isPasteTextEnabled, let persistentError = persistentAttachmentError {
            usageWarningCardView.updateForError(persistentError)
            currentUsageWarningExposure = nil
            setUsageWarningVisible(!isSuggestionsCollapsedByUnfocus)
            return
        }

        if let launcherIntroductionShortcut, !omnibarController.termsOfServiceDisclaimer.isRequired {
            usageWarningCardView.updateForLauncherIntroduction(shortcut: launcherIntroductionShortcut)
            currentUsageWarningExposure = nil
            setUsageWarningVisible(!isSuggestionsCollapsedByUnfocus)
            return
        }

        // Required > Action > Informational. Out of usage outranks the disclosures: it is the
        // reason Send is disabled, so a disclaimer that only Send can accept would deadlock.
        if let warning, warning.blocksInput {
            usageWarningCardView.update(with: warning)
            currentUsageWarningExposure = DuckAiUsageWarningExposure(warning: warning)
            setUsageWarningVisible(!isSuggestionsCollapsedByUnfocus)
            return
        }
        // Both required, so they stack, as on iOS: claiming the attachment notice's one display here
        // is right, since it shows under the disclaimer.
        if omnibarController.termsOfServiceDisclaimer.isRequired {
            usageWarningCardView.updateForTermsOfService(sendButton: termsOfServiceSendButton,
                                                         stacking: termsOfServiceStackedLine)
            currentUsageWarningExposure = nil
            setUsageWarningVisible(!isSuggestionsCollapsedByUnfocus)
            return
        }
        if shouldShowAttachmentPrivacyDisclosure {
            usageWarningCardView.updateForAttachmentPrivacy()
            currentUsageWarningExposure = nil
            setUsageWarningVisible(!isSuggestionsCollapsedByUnfocus)
            return
        }
        // After both required disclosures, so a rejection or the too-large error never hides one. Checked
        // here because asking the attachment privacy gate to show claims its one display.
        if omnibarController.isPasteTextEnabled, let rejection = attachmentErrorText {
            usageWarningCardView.updateForError(rejection)
            shownErrorText = rejection
            currentUsageWarningExposure = nil
            setUsageWarningVisible(!isSuggestionsCollapsedByUnfocus)
            return
        }
        if let createImageModelSwitchNotice {
            usageWarningCardView.update(with: createImageModelSwitchNotice)
            // Not a usage message, so nothing here is an impression — and leaving the last one set
            // would report it again for a card the user is no longer looking at.
            currentUsageWarningExposure = nil
            setUsageWarningVisible(!isSuggestionsCollapsedByUnfocus)
            return
        }
        if let warning {
            usageWarningCardView.update(with: warning)
            currentUsageWarningExposure = DuckAiUsageWarningExposure(warning: warning)
            setUsageWarningVisible(!isSuggestionsCollapsedByUnfocus)
            return
        }
        applyHighUsageNotice()
    }

    /// One pixel per file that newly went hidden: a tab PDF reports the page error, a picked file its failed validation.
    func reportNewlyHiddenFiles(_ hiddenEntries: [AIChatPanelAttachment], previouslyHidden: Set<String>, tabCount: Int) {
        for entry in hiddenEntries where !previouslyHidden.contains(entry.attachmentId) {
            switch entry {
            case .tab:
                omnibarController.pixelHandler.fire(.pageContextErrorShown(
                    error: .unsupportedType, reason: nil, tabCount: tabCount))
            case .file: omnibarController.pixelHandler.fire(.fileValidationFailed(reason: AIChatAttachmentValidator.FileValidationFailureReason.unsupportedType.rawValue))
            case .image, .pastedText: break
            }
        }
    }

    /// Only the address bar reports: the launcher popup shares this card but has no such pixel.
    private func reportPageErrorIfShown(_ shownText: String?, isVisible: Bool) {
        guard omnibarController.surface == .addressBar, isVisible, let shownText,
              let report = pendingPageErrorReports.removeValue(forKey: shownText) else { return }
        omnibarController.pixelHandler.fire(.pageContextErrorShown(error: report.error, reason: report.reason, tabCount: report.tabCount))
    }

    // MARK: - Terms of Service disclaimer

    private var termsOfServiceStackedLine: AIChatUsageWarningCardView.StackedLine? {
        .underTermsOfService(
            pageContextErrorsEnabled: omnibarController.featureFlagger.isFeatureOn(.aiChatPageContextErrors) && omnibarController.isPasteTextEnabled,
            // Too large expires like a rejection, so it is temporary here too.
            temporaryError: lastAttachmentError ?? pageTooLargeErrorText,
            // Under the ToS it is the only sign a file went; after the privacy disclosure, which a sent image still needs.
            persistentError: isPageTooLargeErrorShown ? nil : hiddenFileErrorText,
            showsAttachmentPrivacy: { shouldShowAttachmentPrivacyDisclosure })
    }

    /// The controller decides whether an Ask click accepts, and the send button reads "Ask" only while it would.
    private func applyTermsOfServiceDisclaimerState() {
        omnibarController.isTermsOfServiceDisclaimerShown = isTermsOfServiceDisclaimerShown
        updateSubmitButtonState(for: omnibarController.currentText)
    }

    /// A new tab, so the draft survives.
    private func openTermsOfService() {
        Application.appDelegate.windowControllersManager.show(url: URL.aiChatPrivacyTerms,
                                                              source: .ui,
                                                              newTab: true,
                                                              selected: true)
    }

    // MARK: - Attachment privacy disclosure

    /// Images and files only: a page-context chip is not scanned, so the claim would not apply.
    private var stagedAttachmentKind: AttachmentPrivacyDisclosureKind? {
        if !omnibarController.activeImageAttachments.isEmpty { return .image }
        if omnibarController.activeFileAttachments.contains(where: { !omnibarController.isFileHiddenWithError(.file($0)) }) { return .file }
        return nil
    }

    private var shouldShowAttachmentPrivacyDisclosure: Bool {
        attachmentPrivacyGate.shouldShow(attachmentKind: stagedAttachmentKind,
                                         tabID: omnibarController.currentTabUUID)
    }

    /// A new tab, so the staged attachment and the draft survive.
    private func openAttachmentPrivacyLearnMore() {
        if let stagedAttachmentKind {
            attachmentPrivacyPixelFirer.fireLearnMoreTapped(kind: stagedAttachmentKind)
        }
        Application.appDelegate.windowControllersManager.show(url: URL.aiChatUploadFilesAndImagesPrivacy,
                                                              source: .ui,
                                                              newTab: true,
                                                              selected: true)
    }

    /// Spent allowance: the whole input goes inert so the card is the only thing left to act on,
    /// matching the web app. The mode toggle is not ours and stays live — otherwise the user is
    /// stuck in a Duck.ai input they can neither use nor leave.
    private func applyInputBlock(_ blocked: Bool) {
        guard isInputBlockedByUsageLimit != blocked else { return }

        isInputBlockedByUsageLimit = blocked
        omnibarController.isInputBlockedByUsageLimit = blocked
        // Each of these owns its own enablement rule, so re-run them rather than assigning here.
        updateSubmitButtonState(for: omnibarController.currentText)
        updateToolButtonsVisibility(isEnabled: omnibarController.isOmnibarToolsEnabled)
        suggestionsView.isHidden = shouldSuppressSuggestions
        updateSuggestionsHeight(shouldSuppressSuggestions ? 0 : lastKnownSuggestionsHeight)
    }

    /// The fallback when no allowance message applies: web shows the same one, and shows it here too.
    private func applyHighUsageNotice() {
        guard let notice = highUsageNoticeSource?.notice else {
            return applyLauncherPromo()
        }
        usageWarningCardView.update(with: notice)
        currentUsageWarningExposure = DuckAiUsageWarningExposure(notice: notice)
        setUsageWarningVisible(!isSuggestionsCollapsedByUnfocus)
    }

    private func applyLauncherPromo() {
        currentUsageWarningExposure = nil
        guard !isLauncherPromoDeferred, let promo = launcherPromo?.presentation() else {
            return applyDefaultModelNudge()
        }
        usageWarningCardView.update(with: promo)
        isShowingLauncherPromo = true
        setUsageWarningVisible(!isSuggestionsCollapsedByUnfocus)
        if isUsageWarningVisible, !didReportLauncherPromoShown {
            didReportLauncherPromoShown = true
            launcherPromo?.shown(on: .addressBar)
        }
    }

    /// Last: every other message outranks it, and it waits, still due, until none is up.
    private func applyDefaultModelNudge() {
        guard omnibarController.defaultModelNudge.shouldShow else {
            return setUsageWarningVisible(false)
        }
        usageWarningCardView.updateForDefaultModelNudge()
        setUsageWarningVisible(!isSuggestionsCollapsedByUnfocus)
    }

    func showLauncherIntroduction(shortcut: String) {
        launcherIntroductionShortcut = shortcut
        refreshUsageCard()
    }

    /// Re-resolves the notice and re-applies whichever message wins. The warning half is published,
    /// so it only needs re-reading when the selected model changes.
    private func refreshUsageCard() {
        highUsageNoticeSource?.refresh()
        applyUsageWarning(omnibarController.usageWarningViewModel?.warning)
    }

    private func showCreateImageModelSwitchNotice(_ notice: AIChatCreateImageModelSwitchNotice) {
        createImageModelSwitchNotice = notice
        refreshUsageCard()
    }

    private func clearCreateImageModelSwitchNotice() {
        guard createImageModelSwitchNotice != nil else { return }
        createImageModelSwitchNotice = nil
        refreshUsageCard()
    }

    private func setUsageWarningVisible(_ visible: Bool, animated: Bool = true) {
        if visible && !isShowingLauncherPromo {
            isLauncherPromoDeferred = true
        }
        let wasVisible = isUsageWarningVisible
        let previousReservation = usageWarningReservation
        let didChangeVisibility = applyUsageWarningVisibility(visible)

        // Reported off the reveal rather than the resolve: the message is resolved while the panel
        // is still collapsed, and only shown when it expands. Not gated on the visibility changing,
        // because the message in the slot can be replaced without the card ever coming down — the
        // measurement ignores a repeat of the one already showing.
        if visible, let currentUsageWarningExposure {
            omnibarController.usageWarningMeasurement.cardBecameVisible(currentUsageWarningExposure)
        }

        guard didChangeVisibility else { return }

        if animated, wasVisible != visible, canSlideUsageWarningCard {
            slideUsageWarningCard(in: visible,
                                  cardHeight: (visible ? usageWarningReservation : previousReservation) + usageWarningOverlap)
            return
        }

        notifySuggestionsHeightChanged(suggestionsHeight)
        notifyPassthroughHeightChanged()
        layoutShadowView()
    }

    /// Over host-drawn chrome the card would slide across the chrome rather than behind it.
    private var canSlideUsageWarningCard: Bool {
        omnibarController.featureFlagger.isFeatureOn(.aiChatPageContextErrors)
            && !hostDrawsChrome
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && view.window?.isVisible == true
            // Opening resolves the card before the panel is shown, and must size it in one step.
            && !view.isHiddenOrHasHiddenAncestor
            && usageWarningTopConstraint != nil
            && onPassthroughHeightNeedsAnimatedUpdate != nil
    }

    /// Duck.ai's drawer motion: the card slides out from (or back behind) the panel's bottom edge
    /// while the panel grows or shrinks by the band, with no fade.
    private func slideUsageWarningCard(in visible: Bool, cardHeight: CGFloat) {
        guard let topConstraint = usageWarningTopConstraint,
              let backgroundViewBottomConstraint else { return }

        usageWarningSlideGeneration += 1
        let generation = usageWarningSlideGeneration
        let restingTop = -usageWarningOverlap
        let tuckedTop = -cardHeight
        let reservation = usageWarningReservation

        // Start from where the card was before this change, which `applyUsageWarningVisibility` already moved.
        usageWarningBottomConstraint?.isActive = false
        usageWarningSlideHeightConstraint.constant = cardHeight
        usageWarningSlideHeightConstraint.isActive = true
        usageWarningCardView.isHidden = false
        backgroundViewBottomConstraint.constant = visible ? 0 : -(cardHeight - usageWarningOverlap)
        topConstraint.constant = visible ? tuckedTop : restingTop
        view.layoutSubtreeIfNeeded()

        isSlidingUsageWarning = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.usageWarningSlideDuration
            context.timingFunction = Self.usageWarningSlideTimingFunction
            backgroundViewBottomConstraint.animator().constant = -reservation
            topConstraint.animator().constant = visible ? restingTop : tuckedTop
            onPassthroughHeightNeedsAnimatedUpdate?()
        } completionHandler: { [weak self] in
            guard let self, generation == self.usageWarningSlideGeneration else { return }
            self.isSlidingUsageWarning = false
            self.usageWarningSlideHeightConstraint.isActive = false
            self.usageWarningBottomConstraint?.isActive = true
            self.usageWarningTopConstraint?.constant = -self.usageWarningOverlap
            // A change during the slide wrote the band directly, and the slide's own target may have won.
            self.backgroundViewBottomConstraint?.constant = -self.usageWarningReservation
            self.usageWarningCardView.isHidden = !self.isUsageWarningVisible
            // Settles anything that changed while the slide held the panel's height.
            self.notifySuggestionsHeightChanged(self.suggestionsHeight)
            self.notifyPassthroughHeightChanged()
            self.layoutShadowView()
        }
    }

    /// The layout half, without asking the host to resize: teardown resets heights itself and must
    /// not drive a resize on a panel that is going away. Returns whether anything changed.
    @discardableResult
    private func applyUsageWarningVisibility(_ visible: Bool) -> Bool {
        // Every resolve and teardown passes through here, including one that swaps the message under a
        // card that stays up.
        defer {
            omnibarController.defaultModelNudge.displayChanged(isDisplayed: isUsageWarningVisible && usageWarningCardView.isShowingDefaultModelNudge)
        }
        // `setupUI` resolves the card before `setupUsageWarningCard` builds it; recording that state
        // would reserve the band with no constraint to move, and make every later resolve a no-op.
        guard let backgroundViewBottomConstraint else { return false }

        let reservation = visible ? usageWarningCardView.bandHeight : 0
        guard isUsageWarningVisible != visible || usageWarningReservation != reservation else { return false }

        isUsageWarningVisible = visible
        usageWarningReservation = reservation
        usageWarningCardView.isHidden = !visible
        usageWarningShadowView.isHidden = !visible || hostDrawsChrome
        panelBottomEdgeStrokeView.isHidden = !visible || !hostDrawsChrome
        backgroundViewBottomConstraint.constant = -reservation
        applyTermsOfServiceDisclaimerState()
        // Only while the panel's own shadow is up: `cleanup()` takes it down and then hides the card,
        // so without this guard teardown puts it straight back on the window.
        applyTheme(theme: themeManager.theme)
        if shadowView.superview != nil {
            addShadowToWindow()
        }
        return true
    }

    private var isPresentingModelPickerFromUsageCard = false

    /// Mirrors the controller's copy; kept here so the apply can early-out on no change.
    private var isInputBlockedByUsageLimit = false

    /// What the card is currently about, held so the reveal can report it.
    private var currentUsageWarningExposure: DuckAiUsageWarningExposure?

    /// Beside the usage warnings rather than part of them: it keys off the selected model, not the
    /// allowance. The warning wins the card when both apply.
    private lazy var highUsageNoticeSource: AIChatHighUsageNoticeSource? = {
        omnibarController.makeHighUsageNoticeSource()
    }()

    /// The recent chats' own height, kept up to date while they are suppressed so lifting the suppression
    /// shows what the list holds now, not what it held when it was hidden.
    private var lastKnownSuggestionsHeight: CGFloat = 0

    /// Whether suggestions are collapsed due to the address bar being unfocused while in duck.ai mode.
    private var isSuggestionsCollapsedByUnfocus: Bool = false

    private var shouldSuppressSuggestions: Bool {
        isInputBlockedByUsageLimit
            || omnibarController.isImageGenerationMode
            || !omnibarController.activeImageAttachments.isEmpty
            || !attachmentsCarouselView.attachments.isEmpty
            || isSuggestionsCollapsedByUnfocus
    }

    /// Collapses/expands the suggestions row without affecting tools, submit button, or model picker.
    /// Used to reflect unfocused duck.ai mode, where the panel stays on screen but suggestions are hidden.
    func setSuggestionsCollapsedByUnfocus(_ collapsed: Bool) {
        guard isSuggestionsCollapsedByUnfocus != collapsed else { return }
        isSuggestionsCollapsedByUnfocus = collapsed
        suggestionsView.isHidden = shouldSuppressSuggestions
        // The panel shrinks to a single line on unfocus, so the card goes with it.
        setUsageWarningVisible(!collapsed && omnibarController.usageWarningViewModel?.warning != nil, animated: false)
        suggestionsHeight = -1
        updateSuggestionsHeight(shouldSuppressSuggestions ? 0 : lastKnownSuggestionsHeight)
        notifyPassthroughHeightChanged()
    }

    private var pixelSurface: AIChatPromptSuggestionsPixelSurface {
        AIChatPromptSuggestionsPixelSurface(omnibarController.surface)
    }

    private var visiblePromptSuggestions: (set: AIChatPromptSuggestionsProvider.ChipSet, chips: [AIChatPromptSuggestionsRowView.Chip])? {
        guard let promptSuggestionsProvider,
              !isInputBlockedByUsageLimit,
              !isSuggestionsCollapsedByUnfocus,
              !omnibarController.isSubmitting else { return nil }
        return promptSuggestionsProvider.suggestions(attachments: attachmentsCarouselView.attachments,
                                                     isCreateImageOn: omnibarController.isImageGenerationMode,
                                                     text: omnibarController.currentText,
                                                     holding: heldPromptSuggestionSet)
    }

    /// The host hid the panel without a cleanup: the next show is a new appearance of the row,
    /// but the trigger is still in the draft, so the hold stays until the trigger ends.
    func promptSuggestionsPanelDidHide() {
        shownPromptSuggestionSet = nil
        promptSuggestionsRowView.setChips([])
    }

    private func releasePromptSuggestionHold() {
        guard let set = heldPromptSuggestionSet else { return }
        heldPromptSuggestionSet = nil
        promptSuggestionsProvider?.reportRowEnded(set: set)
    }

    func refreshPromptSuggestions() {
        if (visiblePromptSuggestions?.chips ?? []) != promptSuggestionsRowView.chips {
            suggestionsHeight = -1
        }
        updateSuggestionsHeight(lastKnownSuggestionsHeight)
    }

    private func updateSuggestionsHeight(_ newHeight: CGFloat) {
        if let held = heldPromptSuggestionSet,
           held != AIChatPromptSuggestionsProvider.triggerSet(attachments: attachmentsCarouselView.attachments,
                                                              isCreateImageOn: omnibarController.isImageGenerationMode) {
            releasePromptSuggestionHold()
        }
        let suggestions = visiblePromptSuggestions
        let chips = suggestions?.chips ?? []
        // A row nobody can see is not an appearance: the host refreshes again once the panel is shown.
        if !view.isHiddenOrHasHiddenAncestor, suggestions?.set != shownPromptSuggestionSet {
            shownPromptSuggestionSet = suggestions?.set
            if let set = suggestions?.set {
                promptSuggestionsProvider?.reportShown(set: set, surface: pixelSurface, isBurner: burnerMode.isBurner)
                if heldPromptSuggestionSet != set {
                    heldPromptSuggestionSet = set
                    promptSuggestionsProvider?.holdRow(set: set)
                }
            }
        }
        promptSuggestionsRowView.setChips(chips)
        promptSuggestionsRowView.isHidden = chips.isEmpty

        // Suppress suggestions height when image generation mode is active or attachments present
        let effectiveHeight = !chips.isEmpty ? AIChatPromptSuggestionsRowView.height : shouldSuppressSuggestions ? 0 : newHeight

        // Skip if height hasn't changed
        guard effectiveHeight != suggestionsHeight else { return }

        suggestionsHeight = effectiveHeight
        suggestionsHeightConstraint?.constant = effectiveHeight

        // Notify about height change for container resize
        notifySuggestionsHeightChanged(effectiveHeight)
    }

    /// Starts event monitoring. Call this when the view controller becomes visible.
    func startEventMonitoring() {
        backgroundView.startListening()
        addShadowToWindow()
        observeWindowFrameChanges()
    }

    /// Shows or hides the drop shadow that extends below the panel. The panel itself stays visible.
    /// Used to mirror the address-bar shadow behaviour: on focus the shadow is drawn, on unfocus it's removed.
    func setShadowVisible(_ visible: Bool) {
        if visible {
            addShadowToWindow()
        } else {
            shadowView.removeFromSuperview()
            usageWarningShadowView.removeFromSuperview()
        }
    }

    /// Hides the input with the draft kept; the too-large error goes, as it does on close.
    func inputHidden() {
        isPageTooLargeErrorShown = false
        isHiddenFileErrorShown = false
        // Nothing was seen: an error masked while hidden must not count when the panel comes back.
        pendingPageErrorReports.removeAll()
        omnibarController.inputHidden()
    }

    /// Stops event monitoring. Call this when the view controller is about to be dismissed.
    func cleanup() {
        backgroundView.stopListening()
        shadowView.removeFromSuperview()
        windowFrameObserver?.cancel()
        windowFrameObserver = nil
        viewBoundsObserver?.cancel()
        viewBoundsObserver = nil

        // Cancel pending resize tasks. Attachment data on shared state is intentionally left
        // intact — cleanup is panel teardown, not a user-driven clear.
        cancelAllImageResizeTasks()

        // The pick-time rejection error is transient panel UI, so drop it on teardown rather than
        // letting it resurface when the panel is reopened.
        lastAttachmentError = nil
        isPageTooLargeErrorShown = false
        isHiddenFileErrorShown = false
        // Teardown renders nothing, so a later update must not re-render the closed panel for it.
        renderedAttachmentNotice = attachmentNotice
        createImageModelSwitchNotice = nil

        // Restore model picker to persisted value
        modelPickerButton.modelName = persistedModelShortName

        omnibarController.cleanup()
        // Clearing the text re-fires the sinks next turn; without this they would re-resolve the card,
        // and show the launcher promo, on a hidden panel. Activation re-resolves it anyway.
        renderedPromptOverLimitExcess = omnibarController.promptOverLimitExcess

        // Reset cached height state so the next open doesn't reuse stale values from the previous session.
        // Without this, switching tabs after suggestions loaded leaves `lastKnownSuggestionsHeight` > 0,
        // and the next activation sizes the panel as if suggestions were still present.
        isSuggestionsCollapsedByUnfocus = false
        lastKnownSuggestionsHeight = 0
        suggestionsHeight = 0
        suggestionsHeightConstraint?.constant = 0
        promptSuggestionsRowView.setChips([])
        promptSuggestionsRowView.isHidden = true
        shownPromptSuggestionSet = nil
        // The hold stays: cleanup leaves the draft's attachments intact, so the trigger can outlive it.
        // The reservation has to come off too, or the next open sizes the panel as if it were up.
        highUsageNoticeSource?.clear()
        isShowingLauncherPromo = false
        isLauncherPromoDeferred = false
        didReportLauncherPromoShown = false
        launcherIntroductionShortcut = nil
        applyUsageWarningVisibility(false)
        usageWarningShadowView.removeFromSuperview()
    }

    private func addShadowToWindow() {
        guard castsShadowOverCard else { return }

        if shadowView.superview == nil {
            view.window?.contentView?.addSubview(shadowView)
        }
        // Mounted separately: the panel's goes up on focus, long before any card exists.
        if usageWarningShadowView.superview == nil {
            // Below the panel's, so its cast edge stays on top of the card.
            view.window?.contentView?.addSubview(usageWarningShadowView, positioned: .below, relativeTo: shadowView)
        }
        usageWarningShadowView.isHidden = !isUsageWarningVisible || hostDrawsChrome
        layoutShadowView()
    }

    private func observeWindowFrameChanges() {
        guard let window = view.window else { return }

        windowFrameObserver = window.publisher(for: \.frame)
            .sink { [weak self] _ in
                self?.layoutShadowView()
            }

        viewBoundsObserver = view.publisher(for: \.bounds)
            .sink { [weak self] _ in
                self?.layoutShadowView()
            }
    }

    private func layoutShadowView() {
        guard let superview = shadowView.superview else { return }

        let winFrame = view.convert(view.bounds, to: nil)
        let viewFrame = superview.convert(winFrame, from: nil)

        /// Do not overlap shadow of main address bar
        let overlap = Constants.shadowOverlapHeight
        let band = usageWarningReservation

        /// The whole silhouette, card band included, as one rounded rect. Two boxes cannot meet
        /// cleanly here: `ShadowView` rounds a corner only where both its sides are listed, so the
        /// panel's shadow curves inward at the bottom and anything abutting it square leaves a
        /// wedge bare at the radius — while overlapping it paints the sides twice instead.
        var frame = viewFrame
        /// `ShadowView` clamps its radius to half its shorter side, so trimming further would round
        /// the corners tighter than the background. Costs nothing: it draws no top edge anyway.
        frame.size.height = max(shadowView.cornerRadius * 2, frame.height - overlap)

        shadowView.frame = frame

        guard isUsageWarningVisible else { return }
        /// The seam, cast down from the panel's bottom edge onto the card — visible through it,
        /// since the card is translucent. Held off the sides by the corner radius: the panel's edge
        /// curves away there, so a straight cast would read as detached from it.
        var seamFrame = viewFrame
        seamFrame.origin.y += band
        seamFrame.size.height = viewFrame.height - band
        usageWarningShadowView.frame = seamFrame.insetBy(dx: shadowView.cornerRadius, dy: 0)
    }

    @objc private func submitButtonClicked() {
        switch submitButtonMode {
        case .submit:
            omnibarController.submit(sentWithAsk: true)
        case .voice:
            omnibarController.openNewVoiceChat()
        }
    }

    @objc private func toolsButtonClicked() {
        let menu = buildToolsMenu()
        popUp(menu, at: NSPoint(x: 0, y: -5), in: toolsButton)
    }

    /// `popUp` tracks modally without moving first responder, so the ring would stay lit under it.
    private func popUp<Button: NSView & FocusRingControlling>(_ menu: NSMenu, at point: NSPoint, in button: Button) {
        button.isFocusRingSuppressed = true
        menu.popUp(positioning: nil, at: point, in: button)
        button.isFocusRingSuppressed = false
    }

    @objc private func imageGenActiveButtonClicked() {
        omnibarController.pixelHandler.fire(.imageGenerationDeactivated)
        omnibarController.toggleImageGenerationMode()
        clearCreateImageModelSwitchNotice()
        onReturnFocusToText?()
    }

    @objc private func webSearchActiveButtonClicked() {
        omnibarController.pixelHandler.fire(.webSearchDeactivated)
        omnibarController.toggleWebSearchMode()
    }

    private func buildToolsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if isImageGenerationItemVisible {
            let createImageItem = NSMenuItem()
            createImageItem.attributedTitle = toolsMenuItemAttributedTitle(
                title: UserText.aiChatImageGenButtonLabel,
                subtitle: UserText.aiChatImageGenToolSubtitle
            )
            createImageItem.withImage(DesignSystemImages.Glyphs.Size16.images, visibleOnMacOS27: true)
            createImageItem.target = self
            createImageItem.action = #selector(toolsMenuCreateImageClicked)
            if omnibarController.isImageGenerationMode {
                createImageItem.state = .on
            }
            menu.addItem(createImageItem)
        }

        if isWebSearchItemVisible {
            let webSearchItem = NSMenuItem()
            webSearchItem.attributedTitle = toolsMenuItemAttributedTitle(
                title: UserText.aiChatWebSearchButtonLabel,
                subtitle: UserText.aiChatWebSearchToolSubtitle
            )
            webSearchItem.withImage(DesignSystemImages.Glyphs.Size16.globe, visibleOnMacOS27: true)
            webSearchItem.target = self
            webSearchItem.action = #selector(toolsMenuWebSearchClicked)
            if omnibarController.isWebSearchMode {
                webSearchItem.state = .on
            }
            menu.addItem(webSearchItem)
        }

        if isCustomizeResponsesItemVisible {
            if menu.numberOfItems > 0 {
                menu.addItem(.separator())
            }
            let store = CustomizeResponsesStore(storageHandler: duckAiNativeStorageHandler)
            let state = store.currentState()
            let subtitle = (state.hasCustomization ? state.subLabel : nil) ?? UserText.aiChatCustomizeResponsesToolSubtitle
            let rowView = CustomizeResponsesMenuRowView(
                title: UserText.aiChatCustomizeResponsesButtonLabel,
                subtitle: subtitle,
                icon: DesignSystemImages.Glyphs.Size16.glasses,
                showsToggle: state.hasCustomization,
                isActive: state.isActive,
                isEnabled: !omnibarController.isImageGenerationMode,
                onOpen: { [weak self] in self?.presentCustomizeResponsesModal() },
                onToggle: { active in
                    store.setActive(active)
                    NotificationCenter.default.post(name: .aiChatCustomizeResponsesDidChange, object: nil)
                }
            )
            let customizeItem = NSMenuItem()
            customizeItem.view = rowView
            menu.addItem(customizeItem)
        }

        return menu
    }

    private func toolsMenuItemAttributedTitle(title: String, subtitle: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        result.append(NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .regular)
        ]))
        result.append(NSAttributedString(string: "\n", attributes: [
            .font: NSFont.systemFont(ofSize: 4)
        ]))
        result.append(NSAttributedString(string: subtitle, attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor
        ]))
        return result
    }

    @objc private func toolsMenuCreateImageClicked() {
        if !omnibarController.isImageGenerationMode {
            omnibarController.pixelHandler.fire(.imageGenerationActivated)
        }
        if let notice = omnibarController.toggleImageGenerationMode() {
            showCreateImageModelSwitchNotice(notice)
        } else if !omnibarController.isImageGenerationMode {
            clearCreateImageModelSwitchNotice()
        }
    }

    @objc private func toolsMenuWebSearchClicked() {
        if !omnibarController.isWebSearchMode {
            omnibarController.pixelHandler.fire(.webSearchActivated)
        }
        omnibarController.toggleWebSearchMode()
    }

    private func presentCustomizeResponsesModal() {
        guard customizeResponsesModal == nil else { return }
        omnibarController.pixelHandler.fire(.customizeResponsesOpened)
        guard let parentWindow = view.window else {
            omnibarController.openCustomizeResponses()
            return
        }
        let modal = CustomizeResponsesModalController(burnerMode: burnerMode)
        modal.onClose = { [weak self] in
            self?.customizeResponsesModal = nil
            // Fires on every dismissal path (FE close, backdrop, Esc) so open NTPs re-push their config.
            NotificationCenter.default.post(name: .aiChatCustomizeResponsesDidChange, object: nil)
        }
        customizeResponsesModal = modal
        modal.present(over: parentWindow)
    }

    /// Routes the attach-button click. When the omnibar tab picker is enabled, opens a menu
    /// (Attach Image or File / Attach Page Content). Otherwise behaves as before — opens the
    /// image-and-file picker directly. Keeps the legacy file-picker path 1-to-1 when both
    /// the tab picker and screenshots are off.
    @objc private func attachButtonClicked() {
        if omnibarController.isOmnibarTabPickerEnabled || omnibarController.isOmnibarScreenshotEnabled {
            let menu = buildAttachMenu()
            menu.delegate = self
            // Hold the panel layout still while the menu is up — see `isDeferringCarouselLayout`
            // for the rationale. Carousel data still updates so the menu's checkmarks stay in sync.
            isDeferringCarouselLayout = true
            popUp(menu, at: NSPoint(x: 0, y: -5), in: imageUploadButton)
        } else {
            presentImageFilePicker()
        }
    }

    /// Opens the image-and-file picker. Pulled out of the legacy `imageUploadButtonClicked` so
    /// both the legacy direct-click path and the new "Attach Image or File" menu item can share it.
    private func presentImageFilePicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = pickerAllowedContentTypes()

        guard let window = view.window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK else { return }
            self.addPickedAttachments(from: panel.urls, source: .file)
        }
    }

    /// Adds picked images / files, enforcing the API-driven limits at pick-time. A file that
    /// violates a limit (unsupported type, too large, over the total-size budget, too many pages,
    /// encrypted / unreadable, or over the count limit) is not attached — the first such reason is
    /// surfaced in the error label. Limits are evaluated cumulatively so a multi-select batch can't
    /// collectively overshoot. Images keep the `displayCap` (one-over) cue since they have no
    /// size / page dimension and a single submission is bounded to the per-turn image count.
    private func addPickedAttachments(from urls: [URL], source: AIChatImageAttachmentSource, rejection: String? = nil) {
        // Reading bytes off disk and parsing PDFs (page count / encryption) is offloaded to a
        // background task per file — a large PDF would otherwise block the main thread. Validation,
        // attachment, and label updates stay on the main actor; files are processed in order so the
        // cumulative count / total-size checks remain correct.
        Task { @MainActor [weak self] in
            guard let self else { return }
            var imagesAdded = self.omnibarController.activeImageAttachments.count
            let imageCap = self.omnibarController.imageAttachmentsDisplayCap
            var firstFileError: String?

            for url in urls {
                let utType = UTType(filenameExtension: url.pathExtension.lowercased())
                if let utType, utType.conforms(to: .image) {
                    guard imagesAdded < imageCap else { continue }
                    self.addImageAttachment(from: url, source: source)
                    imagesAdded += 1
                } else {
                    guard let attachment = await Task.detached(priority: .userInitiated, operation: {
                        Self.makeFileAttachment(from: url)
                    }).value else { continue }
                    let descriptor = AIChatAttachmentValidator.FileDescriptor(attachment)
                    // Read after the await: a tab PDF may have attached while this file was inspected.
                    let pendingFiles = self.omnibarController.activeFileDescriptors

                    // Size / total-size / page / type / encryption reject the file outright. Count is
                    // handled separately by the `displayCap` (one-over) cue below, so we pass
                    // `enforceCount: false` here — otherwise an over-count file would be rejected with a
                    // count message instead of getting the "+1" visual cue that images also use.
                    if self.omnibarController.attachmentLimits != nil {
                        let validator = self.omnibarController.makeAttachmentValidator(
                            pendingImageCount: imagesAdded,
                            pendingFiles: pendingFiles
                        )
                        if let error = validator.fileValidationError(for: descriptor, enforceCount: false) {
                            self.omnibarController.pixelHandler.fire(.fileValidationFailed(reason: error.reason.rawValue))
                            if firstFileError == nil { firstFileError = error.message }
                            continue
                        }
                    }

                    // Count cue: allow up to `displayCap` (one over the limit) so the carousel renders
                    // the over-limit state and the error label calls it out; submit stays blocked while over.
                    guard pendingFiles.count < self.omnibarController.fileAttachmentsDisplayCap else { continue }

                    self.omnibarController.addFileAttachmentToActiveTab(attachment)
                    self.omnibarController.pixelHandler.fire(.fileAttached)
                }
            }

            self.lastAttachmentError = firstFileError ?? rejection
            self.updateAttachmentsLayout()
        }
    }

    /// Union of the UTTypes the picker should allow:
    /// - image formats from the model (extensions like `"png"`)
    /// - file MIME types from the model (`"application/pdf"` etc.)
    /// Defaults to image-only when both lists are empty so the picker never opens with no
    /// allowed types (which would let the user pick anything).
    private func pickerAllowedContentTypes() -> [UTType] {
        var types: [UTType] = []
        if canPickAdditionalImages {
            let imageTypes = omnibarController.selectedModelImageFormats
                .compactMap { UTType(filenameExtension: $0.lowercased()) }
            types.append(contentsOf: imageTypes.isEmpty ? [.jpeg, .png, .webP] : imageTypes)
        }
        if omnibarController.selectedModelSupportsFileUpload {
            let fileTypes = omnibarController.selectedModelSupportedFileTypes
                .compactMap { UTType(mimeType: $0) }
            types.append(contentsOf: fileTypes)
        }
        return types
    }

    /// Top-level attach menu: "Attach Image or File" (when image upload is supported by the
    /// current model) and "Attach Page Content" (with the tabs submenu). The image item is
    /// omitted when the model doesn't support image upload, because the omnibar attach button is
    /// also visible in that case (purely for tab attachment), and showing a non-functional item
    /// would be confusing.
    /// Label for the image/file picker menu item, adapted to what the selected model supports:
    /// "Add Images" (image-only), "Add PDFs" (file-only), or "Add Images or PDFs" (both). When the
    /// model advertises a non-PDF file type, the file noun is generalized from the accepted types.
    private func attachMenuItemTitle() -> String {
        let supportsImages = omnibarController.selectedModelSupportsImageUpload
        let supportsFiles = omnibarController.selectedModelSupportsFileUpload
        let fileTypes = omnibarController.selectedModelSupportedFileTypes
        let isPDFOnly = fileTypes == ["application/pdf"]

        switch (supportsImages, supportsFiles) {
        case (true, true):
            return isPDFOnly
                ? UserText.aiChatAttachMenuImageOrFile
                : UserText.aiChatAttachMenuImagesOrFilesTyped(fileTypesNoun(fileTypes))
        case (true, false):
            return UserText.aiChatAttachMenuImages
        case (false, true):
            return isPDFOnly
                ? UserText.aiChatAttachMenuFiles
                : UserText.aiChatAttachMenuFilesTyped(fileTypesNoun(fileTypes))
        case (false, false):
            return UserText.aiChatAttachMenuImageOrFile
        }
    }

    private func fileTypesNoun(_ mimeTypes: [String]) -> String {
        let names = mimeTypes.map(AIChatAttachmentValidator.fileTypeName(for:))
        return names.isEmpty ? "PDFs" : names.joined(separator: ", ")
    }

    /// Tooltip / accessibility label for the attach button. Uses the same adaptive copy as the
    /// attach-menu item ("Add Images" / "Add PDFs" / "Add Images or PDFs") so the wording always
    /// matches what the selected model accepts — never a misleading singular "Add image". When the
    /// model accepts neither images nor files (only the tab picker is available), it falls back to
    /// the page-content label.
    private func attachButtonTooltip() -> String {
        // Reflect what the button can actually do *now*. When image/file picking is unavailable —
        // unsupported by the model or both kinds at capacity — `shouldShowImageOrFileMenuItem` is
        // false and the menu only offers page content, so the tooltip must match rather than read
        // "Add Images or PDFs".
        guard shouldShowImageOrFileMenuItem else {
            return UserText.aiChatAttachMenuAttachTabs
        }
        return attachMenuItemTitle()
    }

    private func updateAttachButtonTooltip() {
        let tooltip = attachButtonTooltip()
        imageUploadButton.toolTip = tooltip
        imageUploadButton.setAccessibilityLabel(tooltip)
    }

    private func buildAttachMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if shouldShowImageOrFileMenuItem {
            let imageItem = NSMenuItem(
                title: attachMenuItemTitle(),
                action: #selector(attachMenuImageOrFileClicked),
                keyEquivalent: ""
            )
            imageItem.target = self
            imageItem.withImage(DesignSystemImages.Glyphs.Size16.folder, visibleOnMacOS27: true)
            menu.addItem(imageItem)
        }

        // Hidden when the model takes no images; disabled at the image cap.
        if omnibarController.isOmnibarScreenshotEnabled && shouldShowImageUpload {
            menu.addItem(makeScreenshotMenuItem())
        }

        // The prompt bar has no page context, so it shows screenshots without tabs.
        guard omnibarController.isOmnibarTabPickerEnabled else { return menu }

        let candidates = omnibarController.openTabsForOmnibarPicker()

        let attachTabsItem = NSMenuItem(
            title: UserText.aiChatAttachMenuAttachTabs,
            action: #selector(attachMenuAttachTabsClicked),
            keyEquivalent: ""
        )
        attachTabsItem.target = self
        attachTabsItem.withImage(DesignSystemImages.Glyphs.Size16.tabContent, visibleOnMacOS27: true)
        attachTabsItem.isEnabled = !candidates.isEmpty
        menu.addItem(attachTabsItem)

        appendRecentTabs(candidates, to: menu)

        return menu
    }

    private func makeScreenshotMenuItem() -> NSMenuItem {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let rows: [(title: String, image: NSImage, mode: AIChatScreenshotMode)] = [
            (UserText.aiChatScreenshotDragToSelect, DesignSystemImages.Glyphs.Size16.cut, .dragToSelect),
            (UserText.aiChatScreenshotSelectWindowOrDisplay, DesignSystemImages.Glyphs.Size16.deviceDesktop, .selectWindowOrDisplay)
        ]
        for row in rows {
            let item = NSMenuItem(title: row.title, action: #selector(screenshotModeClicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = row.mode.rawValue
            item.withImage(row.image, visibleOnMacOS27: true)
            submenu.addItem(item)
        }

        let item = NSMenuItem(title: UserText.aiChatAddScreenshot, action: nil, keyEquivalent: "")
        item.withImage(DesignSystemImages.Glyphs.Size16.camera, visibleOnMacOS27: true)
        item.isEnabled = canAttachScreenshot
        return item.submenu(submenu)
    }

    private func appendRecentTabs(_ allCandidates: [AIChatTabAttachment], to menu: NSMenu) {
        let attachedIds = Set(omnibarController.pickedTabAttachments.map(\.id))
        let currentTabId = omnibarController.currentTabUUID
        let candidates = allCandidates.prefix(Constants.recentTabsInMenu)

        // With nothing to offer, the disabled Add Tabs item already says so; a placeholder row and
        // the separator above it would just be more menu saying the same thing.
        guard !candidates.isEmpty else { return }

        menu.addItem(NSMenuItem.separator())

        let header = NSMenuItem(title: UserText.aiChatAttachMenuRecentTabsHeader, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let atCap = attachedIds.count >= omnibarController.tabAttachmentsDisplayCap

        for candidate in candidates {
            let isAttached = attachedIds.contains(candidate.id)
            var title = candidate.title.isEmpty ? (candidate.url.host ?? candidate.url.absoluteString) : candidate.title
            if candidate.id == currentTabId {
                title += " " + UserText.aiChatTabPickerCurrentTabSuffix
            }
            let item = NSMenuItem(title: title, action: #selector(recentTabClicked), keyEquivalent: "")
            item.target = self
            item.representedObject = candidate
            item.toolTip = candidate.url.absoluteString
            // An attached tab stays clickable so the same row detaches it; the cap only blocks adding.
            item.isEnabled = isAttached || !atCap
            item.state = isAttached ? .on : .off
            item.withImage(menuFavicon(for: candidate), visibleOnMacOS27: true)
            menu.addItem(item)
        }
    }

    private func menuFavicon(for attachment: AIChatTabAttachment) -> NSImage? {
        let image = (attachment.favicon ?? DesignSystemImages.Glyphs.Size16.globe).copy() as? NSImage
        image?.size = NSSize(width: 16, height: 16)
        return image
    }

    @objc private func recentTabClicked(_ sender: NSMenuItem) {
        guard let candidate = sender.representedObject as? AIChatTabAttachment else { return }
        let wasAttached = omnibarController.pickedTabAttachments.contains { $0.id == candidate.id }
        // Only a toggle that took counts as a mutation; a rejected stale row changed nothing.
        guard omnibarController.togglePickedTabAttachment(candidate) else { return }
        didMutateDuringAttachMenuSession = true
        omnibarController.pixelHandler.fire(wasAttached ? .tabAttachmentRemoved : .tabChosen)
        updateAttachmentsLayout()
    }

    @objc private func attachMenuImageOrFileClicked() {
        didMutateDuringAttachMenuSession = true
        presentImageFilePicker()
    }

    @objc private func attachMenuAttachTabsClicked() {
        didMutateDuringAttachMenuSession = true
        let candidates = omnibarController.openTabsForOmnibarPicker()
        AIChatAttachTabsModal(
            tabs: candidates,
            currentTabId: omnibarController.currentTabUUID,
            preselectedIds: Set(omnibarController.pickedTabAttachments.map(\.id)),
            maxSelection: AIChatOmnibarController.maxTabAttachments,
            onAttach: { [weak self] selected in
                self?.applyTabSelection(selected, offered: candidates)
            }
        ).show(in: view.window)
    }

    // MARK: - Screenshots

    /// A screenshot is an image, so it follows the image cap; one capture at a time across the app.
    private var canAttachScreenshot: Bool {
        canPickAdditionalImages && !NSApp.delegateTyped.aiChatScreenshotCaptureService.isCapturing
    }

    /// The prompt bar floats over other apps, so it stays out of the picker and the frozen frame.
    private var screenshotExcludedWindows: [NSWindow] {
        guard omnibarController.surface == .promptBar, let window = view.window else { return [] }
        return [window]
    }

    /// Moves our own chrome out of the capture's way and returns how to put it back. The address-bar
    /// panel sits over the page; the prompt bar's dim covers its whole display.
    private func clearSurfaceForScreenshot() -> () -> Void {
        switch omnibarController.surface {
        case .addressBar:
            // The shadows live in the window's content view, outside `view`.
            let views = [view, shadowView, usageWarningShadowView]
            views.forEach { $0.alphaValue = 0 }
            return {
                views.forEach { $0.alphaValue = 1 }
            }
        case .promptBar:
            let dimWindows = NSApp.windows.filter { $0.identifier == .promptBarDimWindow && $0.isVisible }
            dimWindows.forEach { $0.orderOut(nil) }
            return { [weak self] in
                guard let panel = self?.view.window, panel.isVisible else { return }
                dimWindows.forEach { $0.order(.below, relativeTo: panel.windowNumber) }
            }
        }
    }

    @objc private func screenshotModeClicked(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let mode = AIChatScreenshotMode(rawValue: rawValue),
              canAttachScreenshot else { return }
        didMutateDuringAttachMenuSession = true
        isCapturingScreenshot = true
        Task { @MainActor [weak self] in
            // The menu fades out after its action fires; keep it out of a frozen frame.
            try? await Task.sleep(nanoseconds: Constants.screenshotMenuFadeDelay)
            await self?.captureScreenshot(mode: mode)
        }
    }

    /// For a surface whose draft goes when it's dismissed, so a capture still open never lands in the next prompt.
    func cancelScreenshotCapture() {
        screenshotCaptureCancellation.send()
    }

    private func captureScreenshot(mode: AIChatScreenshotMode) async {
        let restoreSurface = clearSurfaceForScreenshot()
        // The screenshot lands in the active tab's draft, so switching or closing the tab cancels it.
        let result = await NSApp.delegateTyped.aiChatScreenshotCaptureService.capture(mode: mode,
                                                                          excluding: screenshotExcludedWindows,
                                                                          returningFocusTo: view.window,
                                                                          cancellingOn: omnibarController.activeDraftChangesPublisher
                                                                            .merge(with: screenshotCaptureCancellation)
                                                                            .eraseToAnyPublisher())
        restoreSurface()
        handleScreenshotResult(result)
        // The picker and the overlay hand focus back asynchronously, and the prompt bar would read
        // losing key then as a click outside; the capture lasts until focus has settled.
        try? await Task.sleep(nanoseconds: Constants.screenshotFocusSettleDelay)
        isCapturingScreenshot = false
        onScreenshotCaptureEnded?()
    }

    private func handleScreenshotResult(_ result: AIChatScreenshotCaptureResult) {
        // Every capture that isn't cancelled or refused for the permission ends as exactly one of taken (in `attachScreenshot`) or failed.
        if let reason = result.failureReason {
            omnibarController.pixelHandler.fire(.screenshotFailed(reason: reason))
        }
        switch result {
        case .image(let screenshot):
            attachScreenshot(screenshot)
        case .cancelled:
            return
        case .permissionDenied:
            NSApp.delegateTyped.aiChatScreenshotCaptureService.presentPermissionAlert(on: view.window)
        case .failed:
            lastAttachmentError = UserText.aiChatScreenshotCaptureFailed
            updateAttachmentsLayout()
        }
    }

    private func attachScreenshot(_ screenshot: AIChatProcessedScreenshot) {
        let fileExtension = screenshot.format == .png ? "png" : "jpg"
        // Already sized, so no resize task: those reload from a file URL, and this never had one.
        let attachment = AIChatImageAttachment(image: NSImage(cgImage: screenshot.image, size: .zero),
                                               fileName: "\(UserText.aiChatScreenshotAttachmentName).\(fileExtension)",
                                               fileURL: nil,
                                               skipResize: true)
        lastAttachmentError = nil
        guard omnibarController.addImageAttachmentToActiveTab(attachment) else {
            omnibarController.pixelHandler.fire(.screenshotFailed(reason: .failed))
            lastAttachmentError = UserText.aiChatAttachmentImageTurnLimit(maxImagesPerTurn: omnibarController.maxImageAttachments)
            updateAttachmentsLayout()
            return
        }
        imageAttachmentSources[attachment.id] = .screenshot
        omnibarController.pixelHandler.fire(.imageAttached(source: .screenshot))
        omnibarController.pixelHandler.fire(.screenshotTaken(kind: screenshot.kind))
        updateAttachmentsLayout()
    }

    /// A pasted bitmap has no file to reload from, so it's sized and encoded here like a screenshot.
    /// - Returns: `true` when the paste was consumed, including when it was refused with an error.
    func attachPastedImage(_ image: CGImage) -> Bool {
        lastAttachmentError = nil
        guard shouldShowImageUpload else {
            lastAttachmentError = dropRejectionMessage(hasRejectedFiles: false)
            updateAttachmentsLayout()
            return true
        }
        guard let encoded = AIChatScreenshotImageProcessor.encode(image) else { return false }
        let fileExtension = encoded.format == .png ? "png" : "jpg"
        let attachment = AIChatImageAttachment(image: NSImage(cgImage: encoded.image, size: .zero),
                                               fileName: "\(UserText.aiChatPastedImageAttachmentName).\(fileExtension)",
                                               fileURL: nil,
                                               skipResize: true)
        guard omnibarController.addImageAttachmentToActiveTab(attachment) else {
            lastAttachmentError = UserText.aiChatAttachmentImageTurnLimit(maxImagesPerTurn: omnibarController.maxImageAttachments)
            updateAttachmentsLayout()
            return true
        }
        imageAttachmentSources[attachment.id] = .paste
        omnibarController.pixelHandler.fire(.imageAttached(source: .paste))
        updateAttachmentsLayout()
        return true
    }

    private func applyTabSelection(_ selected: [AIChatTabAttachment], offered: [AIChatTabAttachment]) {
        // Confirming is a fresh pick action; a rejection from last time no longer applies.
        lastAttachmentError = nil
        let diff = AIChatTabSelectionDiff.compute(current: omnibarController.pickedTabAttachments,
                                                 selected: selected,
                                                 offered: offered)
        for id in diff.remove {
            omnibarController.removeTabAttachmentFromActiveTab(id: id)
            omnibarController.pixelHandler.fire(.tabAttachmentRemoved)
        }
        for tab in diff.add where omnibarController.togglePickedTabAttachment(tab) {
            omnibarController.pixelHandler.fire(.tabChosen)
        }
        updateAttachmentsLayout()
    }

    /// Attaches dropped or pasted images and PDFs through the same validation as the picker. A file of a kind
    /// the omnibar attaches always consumes the drag, even when it can't be taken — letting it fall
    /// through would put its absolute path into the prompt as text.
    /// - Returns: `true` if the drop was consumed.
    func addAttachmentsFromDrop(_ urls: [URL], source: AIChatImageAttachmentSource = .drop) -> Bool {
        let dropped = urls.compactMap { url in UTType(filenameExtension: url.pathExtension.lowercased()).map { (url: url, type: $0) } }
        let images = dropped.filter { $0.type.conforms(to: .image) }
        let files = dropped.filter { !$0.type.conforms(to: .image) }
        guard !dropped.isEmpty else { return false }

        // Images keep the picker's one-over cue; a file has to be a type the model listed, since
        // supporting files at all doesn't mean supporting PDFs.
        let imageRoom = max(0, omnibarController.imageAttachmentsDisplayCap - omnibarController.activeImageAttachments.count)
        let acceptedImages = shouldShowImageUpload ? images.prefix(imageRoom).map(\.url) : []
        let acceptedFiles = files.filter { canAttachDroppedFile(ofType: $0.type) }.map(\.url)

        // A drop is a pick action from the user's perspective, so clear any stale pick-time error.
        lastAttachmentError = nil
        // Files of a type the model doesn't take never reach the validator, so their rejection has
        // to be reported here — including when it rode along with images that were taken.
        let rejection = acceptedFiles.count < files.count || acceptedImages.count < images.count
            ? dropRejectionMessage(hasRejectedFiles: acceptedFiles.count < files.count)
            : nil
        guard !acceptedImages.isEmpty || !acceptedFiles.isEmpty else {
            lastAttachmentError = rejection
            updateAttachmentsLayout()
            return true
        }
        addPickedAttachments(from: acceptedImages + acceptedFiles, source: source, rejection: rejection)
        return true
    }

    private func canAttachDroppedFile(ofType type: UTType) -> Bool {
        guard omnibarController.selectedModelSupportsFileUpload else { return false }
        return omnibarController.selectedModelSupportedFileTypes
            .compactMap { UTType(mimeType: $0) }
            .contains { type.conforms(to: $0) }
    }

    private func dropRejectionMessage(hasRejectedFiles: Bool) -> String {
        guard !hasRejectedFiles, shouldShowImageUpload else {
            let acceptedNames = omnibarController.selectedModelSupportedFileTypes.map(AIChatAttachmentValidator.fileTypeName(for:))
            return UserText.aiChatAttachmentUnsupportedFileType(acceptedFileTypes: acceptedNames)
        }
        return UserText.aiChatAttachmentImageTurnLimit(maxImagesPerTurn: omnibarController.maxImageAttachments)
    }

    /// Reads file bytes off disk and builds a file attachment (PDFs etc.), inspecting PDFs for page
    /// count / encryption so the validator can enforce the page-count limit and reject encrypted or
    /// unreadable files. MIME type comes from the URL's UTType so it matches the model's
    /// `supportedFileTypes` (which are MIME types). Returns `nil` if the bytes can't be read.
    private nonisolated static func makeFileAttachment(from url: URL) -> AIChatFileAttachment? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let mimeType = UTType(filenameExtension: url.pathExtension.lowercased())?.preferredMIMEType
            ?? "application/octet-stream"
        let inspection = AIChatPDFInspector.inspect(data: data, mimeType: mimeType)
        return AIChatFileAttachment(
            data: data,
            fileName: url.lastPathComponent,
            mimeType: mimeType,
            pageCount: inspection.pageCount,
            isEncrypted: inspection.isEncrypted
        )
    }

    private func addImageAttachment(from url: URL, source: AIChatImageAttachmentSource) {
        guard let originalImage = NSImage(contentsOf: url) else { return }

        let placeholderId = UUID()
        let placeholder = AIChatImageAttachment(
            id: placeholderId,
            image: originalImage,
            fileName: url.lastPathComponent,
            fileURL: url,
            skipResize: true
        )
        omnibarController.addImageAttachmentToActiveTab(placeholder)
        imageAttachmentSources[placeholderId] = source
        omnibarController.pixelHandler.fire(.imageAttached(source: source))

        resizeTasks[placeholderId] = makeResizeTask(for: url, placeholderId: placeholderId)
    }

    /// Resizes the image on a background thread and replaces the placeholder when done.
    /// Loads a separate NSImage from disk — NSImage is not thread-safe,
    /// so sharing the same instance across threads would cause a data race.
    private func makeResizeTask(for fileURL: URL, placeholderId: UUID) -> Task<Void, Never> {
        Task.detached(priority: .userInitiated) { [weak self] in
            guard !Task.isCancelled else { return }

            guard let backgroundImage = NSImage(contentsOf: fileURL) else { return }
            let resized = AIChatImageAttachment(
                id: placeholderId,
                image: backgroundImage,
                fileName: fileURL.lastPathComponent,
                fileURL: fileURL,
                skipResize: false
            )

            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                self?.omnibarController.replaceImageAttachmentInActiveTab(id: placeholderId, with: resized)
                self?.resizeTasks.removeValue(forKey: placeholderId)
            }
        }
    }

    private func setupAttachmentsProvider() {
        // Submit-time clear callback: cancel any in-flight image-resize tasks. Data clearing
        // is handled by the controller calling `persistAttachmentsToActiveTab([])` directly.
        omnibarController.onAttachmentsClearRequested = { [weak self] in
            self?.cancelAllImageResizeTasks()
            // Submit clears all attachments, so a leftover pick-time rejection no longer applies.
            self?.lastAttachmentError = nil
            self?.updateAttachmentsLayout()
        }
        // Submit-time validation rejection: surface it where pick-time rejections show up.
        omnibarController.onAttachmentValidationFailed = { [weak self] message in
            self?.lastAttachmentError = message
            self?.updateAttachmentsLayout()
        }
        omnibarController.onPendingTabPicksChanged = { [weak self] in
            guard let self else { return }
            self.updateSubmitButtonState(for: self.omnibarController.currentText)
        }
        omnibarController.onTabReadFinished = { [weak self] failure in
            guard let self else { return }
            // The failed tab is never among the chips, so it is counted on top of them.
            if let failure {
                // A rejected PDF already fired `fileValidationFailed`; this pixel has no value for it.
                if let pixel = failure.pageErrorPixel {
                    let report = PageErrorReport(failure: failure, error: pixel.error, reason: pixel.reason,
                                                 tabCount: self.omnibarController.activeTabAttachments.count + 1)
                    pendingPageErrorReports[report.text] = report
                }
            } else {
                pendingPageErrorReports.removeAll()
            }
            switch failure {
            case .unreadable:
                self.lastAttachmentError = UserText.aiChatAttachTabPageUnreadable
            case .invalidFile(let error):
                self.lastAttachmentError = error.message
            case .tooLarge:
                // The newest failure shows, and the older temporary error would outrank this one.
                self.lastAttachmentError = nil
                self.isPageTooLargeErrorShown = true
            case nil:
                self.isPageTooLargeErrorShown = false
            }
            self.updateAttachmentsLayout()
        }
        // A read at Send can make an attached tab a hidden PDF without changing the attachment list.
        omnibarController.onTabAttachedHidden = { [weak self] in
            self?.refreshCarouselForCurrentModelSupport()
        }
        // Block submit until in-flight resize tasks finish so the prompt carries the resized
        // image, not the placeholder.
        omnibarController.waitForAttachmentsReady = { [weak self] in
            guard let self else { return }
            let tasks = Array(self.resizeTasks.values)
            for task in tasks {
                await task.value
            }
        }
    }

    private func cancelAllImageResizeTasks() {
        for task in resizeTasks.values {
            task.cancel()
        }
        resizeTasks.removeAll()
    }

    private func updateAttachmentsLayout() {
        let hasAttachments = !omnibarController.activeImageAttachments.isEmpty
        let isFull = omnibarController.isActiveTabImageAttachmentsFull

        omnibarController.hasImageAttachments = hasAttachments

        // Every path that changes the staged set lands here: menu, picker and drag & drop.
        refreshUsageCard()

        // Image thumbnails and tab cards share the carousel's row, so the row's height is driven
        // jointly through `updateAttachmentsCarouselLayout()` (single source of truth for the row).
        updateAttachmentsCarouselLayout()

        // `shouldShowAttachmentError` and the excess predicates it reads share the model-support gating
        // that `attachmentRowReservation` uses, so the label never shows where no row height is reserved.
        attachmentsErrorLabel.isHidden = !shouldShowAttachmentError
        if let attachmentErrorText {
            attachmentsErrorLabel.stringValue = attachmentErrorText
        }
        // With paste text off the label, not the card, carries the page error.
        reportPageErrorIfShown(attachmentErrorText, isVisible: !attachmentsErrorLabel.isHidden)

        // Disable the upload button only when *no* attach path can accept one more attachment.
        // The button stays enabled if image room remains, file room remains, OR the tab picker
        // is on (the menu always has the Attach Page Content option).
        if omnibarController.isOmnibarToolsEnabled {
            imageUploadButton.isEnabled = !isInputBlockedByUsageLimit
                && (omnibarController.isOmnibarTabPickerEnabled || !isFull || canPickAdditionalFiles)
            // "Limit reached" tooltip only when the picker is the only path AND it's exhausted
            // for both kinds — otherwise the default tooltip stays so the user knows they can
            // still attach the other kind.
            let allPickerPathsFull = isFull && (!omnibarController.selectedModelSupportsFileUpload || isFileAttachmentsFull)
            if allPickerPathsFull && !omnibarController.isOmnibarTabPickerEnabled {
                imageUploadButton.toolTip = UserText.aiChatAttachmentsLimitError
                imageUploadButton.setAccessibilityLabel(UserText.aiChatAttachmentsLimitError)
            } else {
                updateAttachButtonTooltip()
            }
        }

        // Disable submit when too many images
        updateSubmitButtonState(for: omnibarController.currentText)

        // Suppress or restore suggestions based on attachments presence
        let suppress = shouldSuppressSuggestions
        suggestionsView.isHidden = suppress
        suggestionsHeight = -1
        updateSuggestionsHeight(suppress ? 0 : lastKnownSuggestionsHeight)

        notifyPassthroughHeightChanged()
    }

    /// Pushes the unified attachments list (from `AddressBarSharedTextState.aiChatPanelAttachments`)
    /// into the carousel, filtering out attachment kinds the current model can't accept so the
    /// user doesn't see cards that would be silently stripped at submit time. The data itself
    /// survives in shared state — switching back to a supporting model brings the cards back.
    /// While the attach menu is open we skip the panel-reflow step; it runs once when the menu
    /// closes. Otherwise we run the full `updateAttachmentsLayout()` so the error label,
    /// attach-button enabled state, and submit-button state all refresh — this is the path that
    /// fires when a file is added/removed via the picker (or a tab via X click).
    private func applyPanelAttachmentsFromSharedState(_ attachments: [AIChatPanelAttachment]) {
        // From `attachments`, not the store: its publisher fires before the store holds the new list.
        let hiddenEntries = attachments.filter(omnibarController.isFileHiddenWithError)
        let hidden = Set(hiddenEntries.map(\.attachmentId))
        if !hidden.isSubset(of: hiddenAttachmentIds) {
            reportNewlyHiddenFiles(hiddenEntries, previouslyHidden: hiddenAttachmentIds, tabCount: attachments.filter { if case .tab = $0 { true } else { false } }.count)
            // The newest news, so older errors give way.
            lastAttachmentError = nil
            isPageTooLargeErrorShown = false
            isHiddenFileErrorShown = true
        }
        hiddenAttachmentIds = hidden
        let filtered = attachments.filter { entry in
            switch entry {
            case .image:
                return omnibarController.selectedModelSupportsImageUpload || omnibarController.isImageGenerationMode
            case .file, .tab:
                return !omnibarController.isHiddenByModel(entry)
            case .pastedText:
                return true
            }
        }
        attachmentsCarouselView.setAttachments(filtered)
        guard !isDeferringCarouselLayout else { return }
        updateAttachmentsLayout()
        // The height constraint just flipped to `expandedHeight` (when the carousel went
        // from zero → some attachments). Force layout to settle on the new frame before
        // scrolling, otherwise `scrollToVisible` reads the still-zero carousel height.
        attachmentsCarouselView.superview?.layoutSubtreeIfNeeded()
        attachmentsCarouselView.scrollLastAddedAttachmentIntoView()
    }

    /// Re-applies the active tab's saved panel attachments through the carousel filter — used
    /// by code paths that change *what the current model supports* without changing the
    /// attachments themselves (model picker change, image-gen mode toggle), so cards for newly
    /// unsupported kinds disappear and cards for newly supported kinds reappear.
    private func refreshCarouselForCurrentModelSupport() {
        applyPanelAttachmentsFromSharedState(omnibarController.activePanelAttachments)
    }

    private func updateAttachmentsCarouselLayout() {
        // Row collapses when there are no rendered cards in the carousel; expanded row otherwise.
        // The carousel's own attachment list is the post-filter view of shared state (e.g.
        // `applyPanelAttachmentsFromSharedState` drops image attachments when the selected
        // model doesn't support image upload), so reading from it is the right "what will the
        // user actually see" signal — checking `activeImageAttachments` here as well would
        // reserve the expanded height for zero visible cards in that filtered-out scenario.
        let hasAnyVisibleAttachment = !attachmentsCarouselView.attachments.isEmpty
        attachmentsCarouselHeightConstraint?.constant = hasAnyVisibleAttachment
            ? attachmentsCarouselView.expandedHeight
            : 0
        // Adding/removing a tab attachment changes whether suggestions should be visible —
        // mirroring the behavior of the image attachments path. (`shouldSuppressSuggestions`
        // already factors both lists in.)
        let suppress = shouldSuppressSuggestions
        suggestionsView.isHidden = suppress
        suggestionsHeight = -1
        updateSuggestionsHeight(suppress ? 0 : lastKnownSuggestionsHeight)
        notifyPassthroughHeightChanged()
    }

    @objc private func modelPickerButtonClicked() {
        presentModelPicker(anchoredTo: modelPickerButton)
    }

    /// Anchored, so a menu raised from the card's `>` lands under the control the user clicked.
    private func presentModelPicker(anchoredTo anchor: NSView,
                                    freeModelsOnly: Bool = false,
                                    raisedFromUsageCard: Bool = false) {
        // `popUp` tracks modally, so this still reads true inside `modelSelected`.
        isPresentingModelPickerFromUsageCard = raisedFromUsageCard
        defer { isPresentingModelPickerFromUsageCard = false }

        // Resolved once and passed on: `modelPickerItems` records a free-trial badge impression, so
        // asking for it twice per open would burn through the badge's view cap at double speed.
        let items = omnibarController.modelPickerItems(selectedModelId: selectedModelId,
                                                       freeModelsOnly: freeModelsOnly,
                                                       hidesGatedModels: raisedFromUsageCard)
        // Only a picker that actually shows a gated row is a subscription-funnel impression.
        if items.contains(where: { if case .gatedModel = $0 { return true } else { return false } }) {
            omnibarController.pixelHandler.fire(.modelPickerShown)
        }
        let menu = buildModelPickerMenu(items: items)
        // The y comes off the anchor's geometry because `NSButton` is flipped and `NSView` is not:
        // a hardcoded -5 opens below the toolbar's picker but over the card.
        let gap: CGFloat = 5
        let belowAnchor = anchor.isFlipped ? anchor.bounds.maxY + gap : anchor.bounds.minY - gap
        let point = NSPoint(x: anchor.bounds.width - menu.size.width, y: belowAnchor)

        // Only a `FocusRingControlling` anchor has a ring modal tracking would leave lit.
        if let focusRingAnchor = anchor as? (NSView & FocusRingControlling) {
            popUp(menu, at: point, in: focusRingAnchor)
        } else {
            menu.popUp(positioning: nil, at: point, in: anchor)
        }
    }

    private var selectedModelId: String {
        omnibarController.persistedModelId
    }

    /// Short display name for the currently persisted model.
    /// Falls back to the cached short name when models haven't been fetched yet.
    private var persistedModelShortName: String {
        omnibarController.models.first(where: { $0.id == omnibarController.persistedModelId })?.shortName
            ?? omnibarController.cachedModelShortName
            ?? ""
    }

    private func subscribeToModelUpdates() {
        modelsCancellable = omnibarController.$models
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshForSelectedModel()
            }

        // Or a switch made outside the picker leaves the label naming the model we just left.
        omnibarController.onSelectedModelChanged = { [weak self] in
            self?.refreshForSelectedModel()
        }

        omnibarController.onCreateImageModelSwitchNotice = { [weak self] notice in
            self?.showCreateImageModelSwitchNotice(notice)
        }
    }

    /// Everything keyed off the selected model — the tools button would otherwise pop an empty menu
    /// for a model that supports none of them.
    private func refreshForSelectedModel() {
        refreshUsageCard()
        modelPickerButton.isHidden = !shouldShowModelPicker
        modelPickerButton.modelName = persistedModelShortName
        updateImageUploadVisibility(supportsImageUpload: omnibarController.selectedModelSupportsImageUpload)
        updateToolButtonsVisibility(isEnabled: omnibarController.isOmnibarToolsEnabled)
        updateReasoningPickerVisibility()
    }

    private func buildModelPickerMenu(items: [AIChatModelPickerItem]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        // The controller decides what the menu shows; this only maps each item to an NSMenuItem.
        for item in items {
            switch item {
            case .model(let model, let subtitle, let isSelected):
                // Disabled rather than picked and then dropping what the user staged.
                let notice = isSelected ? nil : omnibarController.unsupportedAttachmentsNotice(for: model)
                let row = modelRow(for: model, subtitle: notice ?? subtitle, isSelected: isSelected,
                                   action: #selector(modelSelected(_:)))
                row.isEnabled = notice == nil
                menu.addItem(row)
            case .separator:
                menu.addItem(.separator())
            case .sectionHeader(let title):
                menu.addItem(.createMutedSectionHeader(title: title))
            case .unavailableModel(let model, let isSelected):
                // No action and no "…": there is no dialog behind this one, just no allowance left.
                let row = modelRow(for: model, isSelected: isSelected, action: #selector(modelSelected(_:)))
                row.isEnabled = false
                menu.addItem(row)
            case .gatedModel(let model, let routesToUpsell):
                let row = modelRow(for: model, isSelected: false, isGated: true,
                                   action: #selector(gatedModelSelected(_:)))
                // With no upsell to route to, the row is inert rather than a dead-end tap.
                row.isEnabled = routesToUpsell
                menu.addItem(row)
            }
        }

        menu.minimumWidth = max(menu.minimumWidth, 250)
        return menu
    }

    /// Stock `NSMenuItem`: native checkmark gutter, icon and highlight; the rest is the attributed title.
    /// A gated row's name trails off, marking it as a locked preview rather than a choice.
    private func modelRow(for model: AIChatModel, subtitle: String? = nil, isSelected: Bool, isGated: Bool = false, action: Selector) -> NSMenuItem {
        let title = model.titleComponents
        let name = title.regular.isEmpty ? title.bold : "\(title.bold) \(title.regular)"
        let item = NSMenuItem(title: model.name, action: action, keyEquivalent: "")
        item.target = self
        item.withImage(model.menuIcon, visibleOnMacOS27: true)
        item.state = isSelected ? .on : .off
        item.attributedTitle = Self.menuRowTitle(title: isGated ? name + "…" : name, subtitle: subtitle)
        item.representedObject = model
        return item
    }

    /// Row title: name plus an optional grey subtitle. Shared by the model and
    /// reasoning-effort pickers so their rows match.
    private static func menuRowTitle(title: String, subtitle: String?) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2

        // System semantic colors, so AppKit inverts them under the menu highlight.
        let result = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ])
        if let subtitle {
            result.append(NSAttributedString(string: "\n\(subtitle)", attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph
            ]))
        }
        return result
    }

    @objc private func gatedModelSelected(_ sender: NSMenuItem) {
        guard let model = sender.representedObject as? AIChatModel,
              let requiredTier = omnibarController.requiredTier(for: model) else { return }
        presentSubscriptionUpsellDialog(requiredTier: requiredTier, origin: .addressBarModelPicker)
    }

    @objc private func modelSelected(_ sender: NSMenuItem) {
        guard let model = sender.representedObject as? AIChatModel else { return }
        if !isPresentingModelPickerFromUsageCard {
            // Before the switch, while the message's suggestion still points at what was picked.
            omnibarController.usageWarningViewModel?.modelSwitchedToSuggestion(model.id)
        }
        clearCreateImageModelSwitchNotice()
        // Before the switch, like the card's own CTA does: applying it refreshes the card, and a
        // message replaced there would take the credit while the one acted on is called abandoned.
        omnibarController.usageWarningMeasurement.modelSwitched()
        // `updateSelectedModel` calls back into `refreshForSelectedModel`, whichever route changed it.
        omnibarController.updateSelectedModel(model.id)
        if isPresentingModelPickerFromUsageCard {
            omnibarController.usageWarningViewModel?.modelSwitchedFromMessage()
        }
        omnibarController.pixelHandler.fire(.modelSelected)
    }

    // MARK: - Reasoning Picker

    /// Width floor, so a two-line row's subtitle isn't cramped.
    private static let reasoningPickerMinimumWidth: CGFloat = 250

    @objc private func reasoningPickerButtonClicked() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.minimumWidth = Self.reasoningPickerMinimumWidth

        // The controller decides what the menu shows; this only maps each item to an NSMenuItem.
        let items = omnibarController.reasoningPickerItems()
        if items.contains(where: \.isGated) {
            omnibarController.pixelHandler.fire(.reasoningPickerShown)
        }
        var addedSeparator = false
        for item in items {
            // Gated efforts sit below a divider and their section heading, like the model picker's.
            if item.isGated && !addedSeparator {
                menu.addItem(.separator())
                addedSeparator = true
            }
            if let title = item.gatedSectionTitle {
                menu.addItem(.createMutedSectionHeader(title: title))
            }
            menu.addItem(reasoningEffortRow(for: item))
        }

        popUp(menu, at: NSPoint(x: 0, y: -5), in: reasoningPickerButton)
    }

    /// Stock `NSMenuItem`, matching the model picker's rows. A gated effort stays selectable so
    /// `reasoningEffortSelected` can route it to the upsell dialog.
    private func reasoningEffortRow(for item: AIChatReasoningPickerItem) -> NSMenuItem {
        let menuItem = NSMenuItem(title: item.effort.title, action: #selector(reasoningEffortSelected(_:)), keyEquivalent: "")
        menuItem.target = self
        menuItem.withImage(item.effort.icon, visibleOnMacOS27: true)
        menuItem.state = item.isSelected ? .on : .off
        menuItem.attributedTitle = Self.menuRowTitle(title: item.effort.title,
                                                     subtitle: item.effort.subtitle)
        menuItem.isEnabled = !item.isGated || item.routesToUpsell
        menuItem.representedObject = item.effort
        return menuItem
    }

    @objc private func reasoningEffortSelected(_ sender: NSMenuItem) {
        guard let effort = sender.representedObject as? AIChatReasoningEffort else { return }
        switch omnibarController.handleReasoningEffortSelection(effort) {
        case .selected(let effort):
            updateReasoningPickerAppearance(effort)
            omnibarController.pixelHandler.fire(.reasoningEffortSelected)
        case .gated(let requiredTier):
            // Explains the upsell via a sheet rather than navigating immediately, and leaves the
            // current selection unchanged.
            presentSubscriptionUpsellDialog(requiredTier: requiredTier, origin: .addressBarReasoningDropdown)
        }
    }

    /// Shows the upsell confirmation before routing to the subscription flow — both pickers route a
    /// gated tap here rather than navigating directly (per design review). A SwiftUI `ModalView`
    /// rather than `NSAlert`, which can't center its icon/title.
    private func presentSubscriptionUpsellDialog(requiredTier: AIChatModelPublicAccessTier, origin: SubscriptionFunnelOrigin) {
        var dialog: AIChatSubscriptionUpsellDialog
        switch omnibarController.userTier {
        case .free:
            dialog = .upsell(isEligibleForFreeTrial: omnibarController.shouldOfferFreeTrial)
        case .plus, .pro, .internal:
            dialog = .proUpgrade()
        }
        dialog.onSubscribe = { [weak self] in
            self?.omnibarController.presentSubscriptionUpsell(requiredTier: requiredTier, origin: origin)
        }
        dialog.onHaveSubscription = { [weak self] in
            self?.omnibarController.presentSubscriptionActivationFlow()
        }
        omnibarController.pixelHandler.fire(.gatedRowClick(origin: origin.rawValue))
        omnibarController.pixelHandler.fire(.subscriptionUpsellShown(origin: origin.rawValue))
        dialog.show()
    }

    private func updateReasoningPickerVisibility() {
        let efforts = omnibarController.pickerReasoningEfforts
        reasoningPickerButton.isHidden = efforts.count <= 1 || omnibarController.isImageGenerationMode
        guard let fallback = efforts.first else { return }
        // Display only. The controller owns stale-effort cleanup (on model switch and on models
        // refetch) so we never write to persistence from here — a saved value that isn't supported
        // by the current model is ignored for display and not attached to submissions.
        // `displayedReasoningEffort` maps stored bucket-equivalents (e.g. `.medium` → `.high`)
        // to the picker's representation so the chip label/icon stay in sync with what's
        // actually submitted.
        updateReasoningPickerAppearance(omnibarController.displayedReasoningEffort ?? fallback)
    }

    private func updateReasoningPickerAppearance(_ effort: AIChatReasoningEffort) {
        reasoningPickerButton.label = effort.title
        reasoningPickerButton.image = effort.icon
    }

    private func updateImageUploadVisibility(supportsImageUpload: Bool) {
        guard omnibarController.isOmnibarToolsEnabled else { return }

        // A model switch changes what's acceptable, so a stale pick-time error no longer applies.
        lastAttachmentError = nil

        let showImageSide = supportsImageUpload || omnibarController.isImageGenerationMode
        // The attach BUTTON should remain visible when *any* attach mode is available — image,
        // file (PDFs etc.), or tab picker.
        imageUploadButton.isHidden = !shouldShowAttachButton
        if !showImageSide {
            // Image side disappearing — recompute the shared row height; if tabs/files are
            // present the carousel stays at row height, otherwise it collapses.
            updateAttachmentsCarouselLayout()
            // No explicit `attachmentsErrorLabel.isHidden = true` here — the call to
            // `refreshCarouselForCurrentModelSupport()` below routes through
            // `applyPanelAttachmentsFromSharedState` → `updateAttachmentsLayout`, which now
            // evaluates the label visibility against `hasVisibleImageExcess` /
            // `hasVisibleFileExcess` and will correctly hide the label when the new model
            // doesn't support the kind of attachment in excess. Setting `isHidden = true`
            // here would just be undone by that re-invocation a few lines down.
        } else {
            updateAttachmentsLayout()
        }

        // Cards for kinds the new model can't accept disappear from the carousel here; the
        // underlying shared-state list is left untouched so a switch back restores them.
        refreshCarouselForCurrentModelSupport()

        updateSubmitButtonState(for: omnibarController.currentText)
        updateToolsLeadingConstraint()
        notifyPassthroughHeightChanged()
    }

    private func applyTheme(theme: ThemeStyleProviding) {
        let barStyleProvider = theme.addressBarStyleProvider
        let colorsProvider = theme.colorsProvider

        // Painted transparent rather than skipped: `applyTheme` re-runs on appearance changes and
        // would otherwise restore what `setupUI` set.
        backgroundView.backgroundColor = hostDrawsChrome ? .clear : colorsProvider.activeAddressBarBackgroundColor(isBurner: burnerMode.isBurner)
        backgroundView.cornerRadius = barStyleProvider.addressBarActiveBackgroundViewRadiusWithSuggestions

        backgroundView.roundedCorners = [.bottomLeft, .bottomRight]

        if !hostDrawsChrome {
            backgroundView.borderColor = NSColor(resource: .addressBarBorder)
        } else {
            backgroundView.borderColor = .clear
        }

        // Colour is set dynamically by applySubmitButtonAppearance based on enabled state.
        // Route through `updateSubmitButtonState(for:)` so voice mode is preserved on theme
        // changes — calling `applySubmitButtonAppearance` directly with the legacy
        // hasText-only enabled flag would re-disable the voice button on every theme refresh.
        updateSubmitButtonState(for: omnibarController.currentText)

        let toolButtonTintColor = NSColor(designSystemColor: .textPrimary)

        // Focus-ring colour matches the search/AI toggle, including the Fire Window accent.
        let focusRingColor = colorsProvider.addressBarActiveBorderColor(isBurner: burnerMode.isBurner)

        submitButton.focusRingColor = focusRingColor
        toolsButton.tintColor = toolButtonTintColor
        toolsButton.hoverBackgroundColor = NSColor(resource: .buttonMouseOver)
        toolsButton.pressedBackgroundColor = NSColor(resource: .buttonMouseDown)
        toolsButton.focusRingColor = focusRingColor
        imageGenActiveButton.tintColor = toolButtonTintColor
        imageGenActiveButton.hoverBackgroundColor = NSColor(resource: .buttonMouseOver)
        imageGenActiveButton.pressedBackgroundColor = NSColor(resource: .buttonMouseDown)
        imageGenActiveButton.focusRingColor = focusRingColor
        webSearchActiveButton.tintColor = toolButtonTintColor
        webSearchActiveButton.hoverBackgroundColor = NSColor(resource: .buttonMouseOver)
        webSearchActiveButton.pressedBackgroundColor = NSColor(resource: .buttonMouseDown)
        webSearchActiveButton.focusRingColor = focusRingColor
        imageUploadButton.tintColor = toolButtonTintColor
        imageUploadButton.hoverBackgroundColor = NSColor(resource: .buttonMouseOver)
        imageUploadButton.pressedBackgroundColor = NSColor(resource: .buttonMouseDown)
        imageUploadButton.focusRingColor = focusRingColor
        reasoningPickerButton.tintColor = toolButtonTintColor
        reasoningPickerButton.hoverBackgroundColor = NSColor(resource: .buttonMouseOver)
        reasoningPickerButton.pressedBackgroundColor = NSColor(resource: .buttonMouseDown)
        reasoningPickerButton.focusRingColor = focusRingColor
        modelPickerButton.tintColor = toolButtonTintColor
        modelPickerButton.focusRingColor = focusRingColor
        modelPickerButton.borderColor = NSColor(designSystemColor: .surfaceDecorationPrimary)
        suggestionsView.separatorColor = NSColor(designSystemColor: .surfaceDecorationPrimary)
        promptSuggestionsRowView.separatorColor = NSColor(designSystemColor: .surfaceDecorationPrimary)
        promptSuggestionsRowView.applyThemeStyle()

        // The two borders read as one crisp edge over an opaque fill, but split into a visible
        // double outline over a translucent one.
        innerBorderView.borderColor = hostDrawsChrome ? .clear : NSColor(resource: .addressBarInnerBorder)
        innerBorderView.backgroundColor = NSColor.clear
        innerBorderView.cornerRadius = Self.innerBorderCornerRadius(
            for: barStyleProvider.addressBarActiveBackgroundViewRadiusWithSuggestions
        )

        innerBorderView.roundedCorners = [.bottomLeft, .bottomRight]

        shadowView.shadowRadius = barStyleProvider.suggestionShadowRadius
        shadowView.cornerRadius = barStyleProvider.addressBarActiveBackgroundViewRadiusWithSuggestions

        let panelRadius = barStyleProvider.addressBarActiveBackgroundViewRadiusWithSuggestions
        usageWarningCardView.apply(hostDrawsChrome ? .hostPaintsSurface : .ownSurface)
        usageWarningCardView.applyThemeStyle()
        attachmentsCarouselView.applyThemeStyle()
        usageWarningCardView.applyPanelCornerRadius(panelRadius)
        usageWarningTopConstraint?.constant = -usageWarningOverlap
        panelBottomEdgeStrokeView.cornerRadius = panelRadius
        panelBottomEdgeStrokeView.strokeColor = NSColor(resource: .addressBarBorder)
        // Re-asserted because `applyTheme` re-runs on appearance changes. Over host-drawn chrome
        // the host owns the outer silhouette, so a shadow round the card falls inside the bar.
        usageWarningShadowView.isHidden = !isUsageWarningVisible || hostDrawsChrome
        panelBottomEdgeStrokeView.isHidden = !isUsageWarningVisible || !hostDrawsChrome
        usageWarningShadowView.shadowRadius = barStyleProvider.suggestionShadowRadius
        usageWarningShadowView.cornerRadius = panelRadius

        NSAppearance.withAppearance(from: view) {
            shadowView.shadowColor = colorsProvider.addressBarShadowColor
            usageWarningShadowView.shadowColor = colorsProvider.addressBarShadowColor
            imageUploadButton.hoverBackgroundColor = NSColor(resource: .buttonMouseOver)
            imageUploadButton.pressedBackgroundColor = NSColor(resource: .buttonMouseDown)
            modelPickerButton.hoverBackgroundColor = NSColor(resource: .buttonMouseOver)
            modelPickerButton.pressedBackgroundColor = NSColor(resource: .buttonMouseDown)
        }
    }
}

extension AIChatOmnibarContainerViewController: ThemeUpdateListening {

    func applyThemeStyle(theme: ThemeStyleProviding) {
        applyTheme(theme: theme)
    }
}

// MARK: - Attach menu delegate

extension AIChatOmnibarContainerViewController: NSMenuDelegate {

    func menuWillOpen(_ menu: NSMenu) {
        didMutateDuringAttachMenuSession = false
        // The menu also opens for screenshots alone; it's only the tab picker when it lists tabs.
        guard omnibarController.isOmnibarTabPickerEnabled else { return }
        omnibarController.pixelHandler.fire(.tabPickerShown)
    }

    /// `NSMenu` calls this when the entire menu chain (top-level menu + any open submenu) closes.
    /// Used to release the carousel-layout deferral that was started in `attachButtonClicked` —
    /// once unset, the panel reflows once with whatever toggles the user accumulated. Full
    /// `updateAttachmentsLayout()` (vs. just the row layout) so error label / attach-button
    /// state stay in sync with whatever the user attached while the menu was open.
    func menuDidClose(_ menu: NSMenu) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.omnibarController.isOmnibarTabPickerEnabled, !self.didMutateDuringAttachMenuSession else { return }
            self.omnibarController.pixelHandler.fire(.tabPickerCanceled)
        }
        guard isDeferringCarouselLayout else { return }
        isDeferringCarouselLayout = false
        updateAttachmentsLayout()
        attachmentsCarouselView.superview?.layoutSubtreeIfNeeded()
        attachmentsCarouselView.scrollLastAddedAttachmentIntoView()
    }
}

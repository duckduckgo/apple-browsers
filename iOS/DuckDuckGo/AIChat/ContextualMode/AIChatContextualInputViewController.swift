//
//  AIChatContextualInputViewController.swift
//  DuckDuckGo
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

import AIChat
import DesignResourcesKit
import DesignResourcesKitIcons
import UIKit

// MARK: - Delegate Protocol

/// Delegate protocol for handling user interactions with the contextual input view controller.
@MainActor
protocol AIChatContextualInputViewControllerDelegate: AnyObject {
    func contextualInputViewController(_ viewController: AIChatContextualInputViewController, didSubmitPrompt prompt: String)
    func contextualInputViewController(_ viewController: AIChatContextualInputViewController, didSelectQuickAction action: AIChatContextualQuickAction)
    func contextualInputViewController(_ viewController: AIChatContextualInputViewController, didSelectSuggestion suggestion: ContextualSuggestedPrompt)
    func contextualInputViewControllerDidTapVoice(_ viewController: AIChatContextualInputViewController)
    func contextualInputViewControllerDidRemoveContextChip(_ viewController: AIChatContextualInputViewController)
    func contextualInputViewController(_ viewController: AIChatContextualInputViewController, didTapLink url: URL)
}

// MARK: - Input Surface

protocol AIChatContextualInputSurface {
    @discardableResult func becomeFirstResponder() -> Bool
    @discardableResult func resignFirstResponder() -> Bool
    var isContextChipVisible: Bool { get }
    func setText(_ text: String)
    func appendText(_ text: String)
    func showContextChip(_ chipView: UIView)
    func hideContextChip()
    func updateContextChipState(_ state: AIChatContextChipView.State)
    func setChipTapCallback(_ callback: @escaping () -> Void)
}

private struct NoContextualInputSurface: AIChatContextualInputSurface {
    var isContextChipVisible: Bool { false }
    func becomeFirstResponder() -> Bool { false }
    func resignFirstResponder() -> Bool { false }
    func setText(_ text: String) {}
    func appendText(_ text: String) {}
    func showContextChip(_ chipView: UIView) {}
    func hideContextChip() {}
    func updateContextChipState(_ state: AIChatContextChipView.State) {}
    func setChipTapCallback(_ callback: @escaping () -> Void) {}
}

extension AIChatBasicNativeInputViewController: AIChatContextualInputSurface {}

// MARK: - View Controller

/// Container view controller that hosts the basic native input and handles keyboard adjustments.
final class AIChatContextualInputViewController: UIViewController {

    // MARK: - Constants

    private enum Constants {
        static let horizontalPadding: CGFloat = 20
        static let quickActionsBottomSpacing: CGFloat = 12
        static let keyboardSpacing: CGFloat = 20
        /// A hardware keyboard's shortcuts bar covers less than this, so it never floats the suggestions.
        static let floatingKeyboardOverlap: CGFloat = 150
        static let startActionsEdgeFadeLength: CGFloat = 24
        static let iPadBottomPadding: CGFloat = 16
        static let dimmedStartActionsAlpha: CGFloat = 0.4
    }

    // MARK: - Properties

    weak var delegate: AIChatContextualInputViewControllerDelegate?

    private let showsBasicNativeInput: Bool
    private let showsWelcomeMessage: Bool
    private let voiceSearchHelper: VoiceSearchHelperProtocol
    private let termsOfServiceDisclaimer: DuckAiTermsOfServiceDisclaimer
    private let inputOutcomeMeasurement: DuckAiInputOutcomeMeasurement
    private lazy var basicNativeInputViewController = AIChatBasicNativeInputViewController(voiceSearchHelper: voiceSearchHelper)
    private lazy var inputSurface: AIChatContextualInputSurface = {
        if showsBasicNativeInput {
            return basicNativeInputViewController
        } else {
            return NoContextualInputSurface()
        }
    }()

    private lazy var quickActionsScrollView: StartActionsScrollView = {
        let scrollView = StartActionsScrollView()
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.onLayout = { [weak self] in
            self?.keepNearestStartActionsVisible()
            self?.updateStartActionsEdgeFade()
        }
        return scrollView
    }()

    private lazy var quickActionsView: AIChatQuickActionsView<ContextualSheetAction> = {
        let view = AIChatQuickActionsView<ContextualSheetAction>()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.setContentCompressionResistancePriority(.required, for: .vertical)
        return view
    }()

    private lazy var welcomeLabel: UILabel = {
        let label = UILabel()
        label.numberOfLines = 0
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    /// Sits behind the basic native input and shows below it, like the UTI's footer card.
    private lazy var termsOfServiceCard: UTIFooterCardView = {
        let card = UTIFooterCardView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.isHidden = true
        card.onLinkTap = { [weak self] url in
            guard let self else { return }
            delegate?.contextualInputViewController(self, didTapLink: url)
        }
        return card
    }()

    private var welcomeCenterYConstraint: NSLayoutConstraint?
    private var startActionsLeadingConstraint: NSLayoutConstraint?
    private var startActionsTrailingConstraint: NSLayoutConstraint?
    /// Pins the input to the keyboard while the disclaimer is hidden.
    private var bottomConstraint: NSLayoutConstraint?
    /// Pins the disclaimer, and the input above it, to the keyboard while it shows.
    private var termsOfServiceBottomConstraint: NSLayoutConstraint?
    private var bottomInset: CGFloat = 0 {
        didSet {
            bottomConstraint?.constant = bottomInset
            termsOfServiceBottomConstraint?.constant = bottomInset
        }
    }
    private var displayedTermsOfServiceMessage: UTIFooterMessage?
    private var renderedStartActions: [ContextualSheetAction] = []
    private var lastStartActionsHeight: CGFloat = 0
    private lazy var startActionsEdgeFadeMask = CAGradientLayer()

    /// The sidebar column the suggestions float beside while a keyboard covers it, or nil when this input is not in one.
    var floatingSuggestionsColumn: () -> UIView? = { nil }

    private enum StartActionsPlacement {
        /// In the column's own list.
        case column
        /// Beside the column, while a keyboard covers it.
        case floating
        /// Flying back into the column, whose list waits for them to land before it reappears.
        case landing
        /// Away until a sent prompt's chat replaces this input, so they don't come back in the meantime.
        case awaitingSubmittedChat
    }

    private var startActionsPlacement = StartActionsPlacement.column
    /// The prompt typed into a host's own input, which replaces the basic one.
    private var hostInputText = ""
    private var inputText: String {
        showsBasicNativeInput ? basicNativeInputViewController.text : hostInputText
    }
    private lazy var floatingSuggestionsView: AIChatContextualFloatingSuggestionsView = {
        let view = AIChatContextualFloatingSuggestionsView()
        view.onActionSelected = { [weak self] action in self?.didSelectStartAction(action) }
        return view
    }()

    // MARK: - Initialization

    init(voiceSearchHelper: VoiceSearchHelperProtocol,
         showsBasicNativeInput: Bool = true,
         showsWelcomeMessage: Bool = true,
         termsOfServiceDisclaimer: DuckAiTermsOfServiceDisclaimer = DuckAiTermsOfServiceDisclaimer(),
         inputOutcomePixelFiring: DuckAiInputOutcomePixelFiring = DuckAiInputOutcomePixelAdapter()) {
        self.showsBasicNativeInput = showsBasicNativeInput
        self.showsWelcomeMessage = showsWelcomeMessage
        self.voiceSearchHelper = voiceSearchHelper
        self.termsOfServiceDisclaimer = termsOfServiceDisclaimer
        self.inputOutcomeMeasurement = DuckAiInputOutcomeMeasurement(pixelFiring: inputOutcomePixelFiring)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        if showsBasicNativeInput {
            configureBasicNativeInput()
            setupAppLifecycleObservers()
            refreshTermsOfServiceDisclaimer()
        }
        configureQuickActions()
        setupKeyboardObservers()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateWelcomeLabelCentering()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateBottomPaddingForOrientation()
        refreshTermsOfServiceDisclaimer()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        startInputOutcomeMeasurement()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        resetFloatingSuggestions(animated: animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        inputOutcomeMeasurement.inputClosed()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in
            self.updateBottomPaddingForOrientation()
        })
    }

    // MARK: - Public Methods

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        inputSurface.becomeFirstResponder()
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        inputSurface.resignFirstResponder()
    }

    var isContextChipVisible: Bool {
        inputSurface.isContextChipVisible
    }

    func setText(_ text: String) {
        inputSurface.setText(text)
    }

    func appendText(_ text: String) {
        inputSurface.appendText(text)
    }

    func showContextChip(_ chipView: UIView) {
        inputSurface.showContextChip(chipView)
    }

    func hideContextChip() {
        inputSurface.hideContextChip()
    }

    func updateContextChipState(_ state: AIChatContextChipView.State) {
        inputSurface.updateContextChipState(state)
    }

    func setChipTapCallback(_ callback: @escaping () -> Void) {
        inputSurface.setChipTapCallback(callback)
    }

    func updateStartActions(suggestions: [ContextualSuggestedPrompt], quickActions: [AIChatContextualQuickAction]) {
        let actions = suggestions.map(ContextualSheetAction.suggestion)
            + quickActions.map(ContextualSheetAction.quickAction)
        guard actions != renderedStartActions else { return }
        renderedStartActions = actions
        quickActionsView.configure(with: actions)
        floatingSuggestionsView.configure(with: actions)
    }

    func updateSuggestionsLoading(_ isLoading: Bool) {
        quickActionsView.setLoading(isLoading)
        floatingSuggestionsView.setLoading(isLoading)
    }

    /// Puts the start actions back in the column at once, e.g. when the surface leaves the sidebar.
    func resetFloatingSuggestions(animated: Bool = false) {
        guard startActionsPlacement == .floating else { return }
        startActionsPlacement = .column
        // The column is going away with this input, so floating chips fade rather than fly home into it.
        floatingSuggestionsView.hide(animated: animated)
        updateStartActionsVisibility()
    }

    /// Clipping is released because interactive glass scales a chip past its bounds on touch. Safe here:
    /// the scroll view is sized to its content, so it only scrolls when the screen runs out of room.
    func useGlassStartActionBackgrounds() {
        quickActionsView.chipBackgroundStyle = .glass
        quickActionsScrollView.clipsToBounds = false
        quickActionsView.clipsToBounds = false
    }

    var startActionCount: Int {
        quickActionsView.chipCount
    }

    func showStartActions() {
        quickActionsView.showChips()
    }

    /// Removes this controller's own horizontal inset so a host can align the chips itself.
    func clearStartActionsHorizontalInset() {
        startActionsLeadingConstraint?.constant = 0
        startActionsTrailingConstraint?.constant = 0
    }

    /// Whether `point`, expressed in `view`'s coordinate space, lands on a chip rather than the gaps
    /// around them. Lets a host pass taps in the empty areas through to whatever sits behind.
    func containsStartAction(at point: CGPoint, from view: UIView) -> Bool {
        !self.view.isHidden && quickActionsView.containsChip(at: point, from: view)
    }

    /// Whether a keyboard ending at `keyboardFrame` covers enough of a column with `columnBounds` to float the
    /// suggestions out of it; both in the column's space. A hardware keyboard's shortcuts bar covers too little.
    static func keyboardFloatsSuggestions(keyboardFrame: CGRect, columnBounds: CGRect) -> Bool {
        columnBounds.intersection(keyboardFrame).height >= Constants.floatingKeyboardOverlap
    }

    /// Call when a prompt is sent: in the sidebar, the suggestions leave instead of returning as the input empties.
    func hideStartActionsForSubmittedPrompt() {
        guard floatingSuggestionsColumn() != nil else { return }
        if startActionsPlacement == .floating {
            floatingSuggestionsView.hide(animated: true)
        }
        startActionsPlacement = .awaitingSubmittedChat
        UIView.animate(withDuration: 0.2) {
            self.updateStartActionsVisibility()
        }
    }

    /// Call when the input is back for a new chat.
    func showStartActionsForNewChat() {
        guard startActionsPlacement == .awaitingSubmittedChat else { return }
        startActionsPlacement = .column
        updateStartActionsVisibility()
    }

    /// For a host whose own input replaces the basic one, so floating suggestions step aside while a prompt is typed.
    func hostInputTextDidChange(_ text: String) {
        hostInputText = text
        updateStartActionsVisibilityForText()
    }

    func setStartActionsDimmed(_ dimmed: Bool) {
        quickActionsView.alpha = dimmed ? Constants.dimmedStartActionsAlpha : 1
        quickActionsView.isUserInteractionEnabled = !dimmed
        floatingSuggestionsView.setDimmed(dimmed)
    }

    /// Call only for an Ask tap: sending with the disclaimer on screen is the acceptance, a chip never is.
    /// Returns whether the terms are accepted afterwards, on this tap or an earlier one.
    @discardableResult
    func acceptTermsIfDisclaimerShown() -> Bool {
        if termsOfServiceDisclaimer.acceptIfShown(visibleTermsOfServiceMessage) {
            refreshTermsOfServiceDisclaimer()
        }
        return termsOfServiceDisclaimer.hasAccepted
    }

    /// Call before `acceptTermsIfDisclaimerShown()`, for every prompt the basic input sends.
    func recordInputOutcome(_ outcome: DuckAiInputOutcome) {
        inputOutcomeMeasurement.record(outcome)
    }

    /// The basic input shows only before the sheet's chat has a prompt, so every opening here starts a new chat.
    private func startInputOutcomeMeasurement() {
        guard showsBasicNativeInput, viewIfLoaded?.window != nil else { return }
        inputOutcomeMeasurement.inputOpened(surface: .contextualChat,
                                            isTermsOfServiceDisclaimerShown: visibleTermsOfServiceMessage != nil)
    }

    private var visibleTermsOfServiceMessage: UTIFooterMessage? {
        guard viewIfLoaded?.window != nil else { return nil }
        return displayedTermsOfServiceMessage
    }

}

// MARK: - Private Setup

private extension AIChatContextualInputViewController {

    func setupUI() {
        view.backgroundColor = .clear

        if showsBasicNativeInput {
            setupImprovedUI()
        } else {
            setupImmediateUTIUI()
        }
    }

    func setupOriginalUI() {
        view.addSubview(quickActionsScrollView)
        quickActionsScrollView.addSubview(quickActionsView)
        embedBasicNativeInputViewController()

        bottomConstraint = basicNativeInputViewController.view.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)

        NSLayoutConstraint.activate([
            quickActionsScrollView.topAnchor.constraint(equalTo: view.topAnchor),
            quickActionsScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Constants.horizontalPadding),
            quickActionsScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Constants.horizontalPadding),
            quickActionsScrollView.bottomAnchor.constraint(equalTo: basicNativeInputViewController.view.topAnchor, constant: -Constants.quickActionsBottomSpacing),

            quickActionsView.topAnchor.constraint(equalTo: quickActionsScrollView.contentLayoutGuide.topAnchor),
            quickActionsView.leadingAnchor.constraint(equalTo: quickActionsScrollView.contentLayoutGuide.leadingAnchor),
            quickActionsView.trailingAnchor.constraint(equalTo: quickActionsScrollView.contentLayoutGuide.trailingAnchor),
            quickActionsView.bottomAnchor.constraint(equalTo: quickActionsScrollView.contentLayoutGuide.bottomAnchor),
            quickActionsView.widthAnchor.constraint(equalTo: quickActionsScrollView.frameLayoutGuide.widthAnchor),
            quickActionsView.heightAnchor.constraint(greaterThanOrEqualTo: quickActionsScrollView.frameLayoutGuide.heightAnchor),

            basicNativeInputViewController.view.topAnchor.constraint(greaterThanOrEqualTo: quickActionsView.bottomAnchor, constant: Constants.quickActionsBottomSpacing),
            basicNativeInputViewController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Constants.horizontalPadding),
            basicNativeInputViewController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Constants.horizontalPadding),
            bottomConstraint!,
        ])
    }

    func setupImprovedUI() {
        view.addSubview(quickActionsScrollView)
        quickActionsScrollView.addSubview(quickActionsView)
        view.addSubview(welcomeLabel)
        embedBasicNativeInputViewController()
        view.insertSubview(termsOfServiceCard, belowSubview: basicNativeInputViewController.view)

        configureWelcomeLabel()

        bottomConstraint = basicNativeInputViewController.view.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        termsOfServiceBottomConstraint = termsOfServiceCard.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)

        let centerY = welcomeLabel.centerYAnchor.constraint(equalTo: view.topAnchor)
        centerY.priority = .defaultHigh
        welcomeCenterYConstraint = centerY

        NSLayoutConstraint.activate(startActionsConstraints(above: basicNativeInputViewController.view.topAnchor) + [
            // Welcome label centered horizontally, vertical position set dynamically
            centerY,
            welcomeLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            welcomeLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: Constants.horizontalPadding),
            welcomeLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -Constants.horizontalPadding),

            basicNativeInputViewController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Constants.horizontalPadding),
            basicNativeInputViewController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Constants.horizontalPadding),
            bottomConstraint!,

            termsOfServiceCard.topAnchor.constraint(equalTo: basicNativeInputViewController.view.bottomAnchor,
                                                    constant: -UTIFooterCardView.overlap),
            termsOfServiceCard.leadingAnchor.constraint(equalTo: basicNativeInputViewController.view.leadingAnchor),
            termsOfServiceCard.trailingAnchor.constraint(equalTo: basicNativeInputViewController.view.trailingAnchor),
        ])
    }

    /// Re-read whenever the input comes on screen: the user may have accepted on the web since.
    func refreshTermsOfServiceDisclaimer() {
        guard showsBasicNativeInput else { return }
        // The basic input has no tool picker, so Create Image never applies here.
        let message = termsOfServiceDisclaimer.message(sendButton: .ask)
        if let message {
            termsOfServiceCard.configure(with: message, animateIcon: false)
        }
        displayedTermsOfServiceMessage = message
        termsOfServiceCard.isHidden = message == nil
        if visibleTermsOfServiceMessage != nil { inputOutcomeMeasurement.termsOfServiceDisclaimerBecameVisible() }
        basicNativeInputViewController.submitButtonTitle = message == nil ? nil : UserText.duckAIAskButtonTitle

        // The outgoing pin goes first, so the two are never active together.
        let (outgoing, incoming) = message == nil
            ? (termsOfServiceBottomConstraint, bottomConstraint)
            : (bottomConstraint, termsOfServiceBottomConstraint)
        outgoing?.isActive = false
        incoming?.isActive = true
    }

    func setupImmediateUTIUI() {
        view.addSubview(quickActionsScrollView)
        quickActionsScrollView.addSubview(quickActionsView)
        view.addSubview(welcomeLabel)

        configureWelcomeLabel()

        let centerY = welcomeLabel.centerYAnchor.constraint(equalTo: view.topAnchor)
        centerY.priority = .defaultHigh
        welcomeCenterYConstraint = centerY

        NSLayoutConstraint.activate(startActionsConstraints(above: view.bottomAnchor) + [
            centerY,
            welcomeLabel.bottomAnchor.constraint(lessThanOrEqualTo: quickActionsScrollView.topAnchor, constant: -Constants.quickActionsBottomSpacing),
            welcomeLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            welcomeLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: Constants.horizontalPadding),
            welcomeLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -Constants.horizontalPadding),
        ])
    }

    /// Sized to the chips until the space above `bottom` runs out; then the list scrolls instead of growing upwards.
    func startActionsConstraints(above bottom: NSLayoutYAxisAnchor) -> [NSLayoutConstraint] {
        let fitContent = quickActionsScrollView.frameLayoutGuide.heightAnchor.constraint(
            equalTo: quickActionsScrollView.contentLayoutGuide.heightAnchor)
        fitContent.priority = .defaultHigh
        let leading = quickActionsScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Constants.horizontalPadding)
        startActionsLeadingConstraint = leading
        let trailing = quickActionsScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Constants.horizontalPadding)
        startActionsTrailingConstraint = trailing
        return [
            quickActionsScrollView.topAnchor.constraint(greaterThanOrEqualTo: view.topAnchor),
            leading,
            trailing,
            quickActionsScrollView.bottomAnchor.constraint(equalTo: bottom, constant: -Constants.quickActionsBottomSpacing),

            quickActionsView.topAnchor.constraint(equalTo: quickActionsScrollView.contentLayoutGuide.topAnchor),
            quickActionsView.leadingAnchor.constraint(equalTo: quickActionsScrollView.contentLayoutGuide.leadingAnchor),
            quickActionsView.trailingAnchor.constraint(equalTo: quickActionsScrollView.contentLayoutGuide.trailingAnchor),
            quickActionsView.bottomAnchor.constraint(equalTo: quickActionsScrollView.contentLayoutGuide.bottomAnchor),
            quickActionsView.widthAnchor.constraint(equalTo: quickActionsScrollView.frameLayoutGuide.widthAnchor),
            fitContent,
        ]
    }

    func embedBasicNativeInputViewController() {
        addChild(basicNativeInputViewController)
        basicNativeInputViewController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(basicNativeInputViewController.view)
        basicNativeInputViewController.didMove(toParent: self)
    }

    func configureBasicNativeInput() {
        basicNativeInputViewController.delegate = self
        basicNativeInputViewController.placeholder = UserText.searchInputFieldPlaceholderDuckAI
    }

    func configureQuickActions() {
        quickActionsView.onActionSelected = { [weak self] action in
            self?.didSelectStartAction(action)
        }
    }

    func didSelectStartAction(_ action: ContextualSheetAction) {
        switch action {
        case .quickAction(let quickAction):
            delegate?.contextualInputViewController(self, didSelectQuickAction: quickAction)
        case .suggestion(let suggestion):
            delegate?.contextualInputViewController(self, didSelectSuggestion: suggestion)
        }
    }

    func configureWelcomeLabel() {
        welcomeLabel.isHidden = !showsWelcomeMessage

        let font = UIFont(name: "DuckSansDisplay-Medium", size: 25) ?? UIFont.daxTitle2()

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center

        let defaultAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor(designSystemColor: .textPrimary),
            .paragraphStyle: paragraphStyle
        ]

        let shieldImage = DesignSystemImages.Color.Size32.shieldUtility
        let iconAttachment = NSTextAttachment()
        iconAttachment.image = shieldImage
        let iconVerticalOffset = (font.capHeight - shieldImage.size.height) / 2
        iconAttachment.bounds = CGRect(x: 0, y: iconVerticalOffset, width: shieldImage.size.width, height: shieldImage.size.height)
        let iconString = NSAttributedString(attachment: iconAttachment)

        let placeholder = "%@"
        let fullText = UserText.aiChatWelcomeMessage
        let mutableText = NSMutableAttributedString(string: fullText, attributes: defaultAttributes)

        if let placeholderRange = fullText.range(of: placeholder) {
            let nsRange = NSRange(placeholderRange, in: fullText)
            mutableText.replaceCharacters(in: nsRange, with: iconString)
        }

        welcomeLabel.attributedText = mutableText
    }

    func updateWelcomeLabelCentering() {
        let scrollViewTop = quickActionsScrollView.frame.minY
        guard scrollViewTop > 0 else { return }
        welcomeCenterYConstraint?.constant = scrollViewTop / 2
    }

    func scrollQuickActionsToBottom() {
        view.layoutIfNeeded()
        let bottomOffset = CGPoint(
            x: 0,
            y: max(0, quickActionsScrollView.contentSize.height - quickActionsScrollView.bounds.height)
        )
        quickActionsScrollView.setContentOffset(bottomOffset, animated: false)
    }

    func setupKeyboardObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillShow),
            name: UIResponder.keyboardWillShowNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillHide),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
    }

    /// Going to the background closes the input for measurement; one still on screen on return counts as a new opening.
    private func setupAppLifecycleObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
    }

    @objc private func appDidEnterBackground() {
        inputOutcomeMeasurement.inputClosed()
    }

    @objc private func appWillEnterForeground() {
        startInputOutcomeMeasurement()
    }

    @objc func keyboardWillShow(_ notification: Notification) {
        let animation = KeyboardAdaptationAnimation(notification)
        let floats = startActionsPlacement != .awaitingSubmittedChat
            && viewIfLoaded?.window != nil
            && keyboardCoversColumn(notification)
        let keyboardTop = keyboardTopInColumnHost(from: notification)
        bottomInset = -Constants.keyboardSpacing
        switch (floats, startActionsPlacement == .floating) {
        case (true, true):
            if let keyboardTop {
                floatingSuggestionsView.moveAbove(keyboardTop: keyboardTop, animation: (animation.duration, animation.options))
            }
        case (true, false):
            floatSuggestions(keyboardTop: keyboardTop, animation: animation)
        case (false, true):
            landFloatingSuggestions(animation: animation)
        case (false, false):
            break
        }
    }

    @objc func keyboardWillHide(_ notification: Notification) {
        bottomInset = bottomPaddingForOrientation()
        guard startActionsPlacement == .floating else { return }
        landFloatingSuggestions(animation: KeyboardAdaptationAnimation(notification))
    }

    /// Measured against the column, which keeps its frame while the input above the keyboard moves.
    func keyboardCoversColumn(_ notification: Notification) -> Bool {
        guard let column = floatingSuggestionsColumn(),
              let keyboardFrame = keyboardEndFrame(from: notification, in: column) else { return false }
        return Self.keyboardFloatsSuggestions(keyboardFrame: keyboardFrame, columnBounds: column.bounds)
    }

    /// Where the keyboard's top edge lands, in the coordinate space the floating suggestions are placed in.
    func keyboardTopInColumnHost(from notification: Notification) -> CGFloat? {
        guard let host = floatingSuggestionsColumn()?.superview else { return nil }
        return keyboardEndFrame(from: notification, in: host)?.minY
    }

    func keyboardEndFrame(from notification: Notification, in target: UIView) -> CGRect? {
        guard let endFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let screen = view.window?.windowScene?.screen else { return nil }
        return target.convert(endFrame, from: screen.coordinateSpace)
    }

    /// Runs alongside the keyboard, so the suggestions slide out of the column as it rises.
    func floatSuggestions(keyboardTop: CGFloat?, animation: KeyboardAdaptationAnimation) {
        guard let column = floatingSuggestionsColumn(), let host = column.superview else { return }
        let isColumnListShowing = startActionsPlacement == .column && quickActionsView.alpha > 0
        // The column is already laid out for the keyboard, but still drawn without it: the chips take off from there.
        let sourceFrames = isColumnListShowing ? onScreenStartActionFrames(in: host) : []
        startActionsPlacement = .floating
        floatingSuggestionsView.show(beside: column,
                                     keyboardTop: keyboardTop ?? host.bounds.maxY,
                                     from: sourceFrames,
                                     under: inputEdge(in: host, animation: animation))
        // The floating chips take over in place, so the column's own fade would show each one twice.
        UIView.performWithoutAnimation { updateStartActionsVisibility() }
    }

    /// Runs alongside the keyboard, so the suggestions fly back into the column as it falls.
    func landFloatingSuggestions(animation: KeyboardAdaptationAnimation) {
        let host = floatingSuggestionsColumn()?.superview
        // The column is already laid out for the keyboard going down, so its chips' frames are where they will rest.
        view.layoutIfNeeded()
        let targetFrames = inputText.isEmpty
            ? host.map { host in quickActionsView.chipViews.map { $0.convert($0.bounds, to: host) } } ?? []
            : []
        startActionsPlacement = targetFrames.isEmpty ? .column : .landing
        floatingSuggestionsView.hide(animated: true,
                                     to: targetFrames,
                                     under: host.map { inputEdge(in: $0, animation: animation) }) { [weak self] in
            guard let self, startActionsPlacement == .landing else { return }
            startActionsPlacement = .column
            updateStartActionsVisibility()
        }
        UIView.animate(withDuration: animation.duration, delay: 0, options: animation.options) {
            self.updateStartActionsVisibility()
        }
    }

    /// Where the column draws each chip right now, in `host`; nil for one scrolled out of sight.
    func onScreenStartActionFrames(in host: UIView) -> [CGRect?] {
        let visibleList = onScreenFrame(of: quickActionsScrollView, in: host)
        return quickActionsView.chipViews.map { chip in
            let frame = onScreenFrame(of: chip, in: host)
            return visibleList.contains(CGPoint(x: frame.midX, y: frame.midY)) ? frame : nil
        }
    }

    /// The input's top edge, from where it is drawn now to where the keyboard takes it. The floating chips pass under it.
    func inputEdge(in host: UIView,
                   animation: KeyboardAdaptationAnimation) -> AIChatContextualFloatingSuggestionsView.InputEdge {
        let list = quickActionsScrollView
        let laidOut = list.convert(list.bounds, to: host)
        return .init(leading: laidOut.minX,
                     fromTop: onScreenFrame(of: list, in: host).maxY + Constants.quickActionsBottomSpacing,
                     toTop: laidOut.maxY + Constants.quickActionsBottomSpacing,
                     motion: layoutMotion(of: list.layer) ?? animation.coreAnimation)
    }

    /// The animation UIKit gave `layer` for the keyboard's layout, if it moved; it carries the keyboard's exact timing.
    func layoutMotion(of layer: CALayer) -> CABasicAnimation? {
        layer.animationKeys()?.lazy
            .compactMap { layer.animation(forKey: $0) as? CABasicAnimation }
            .first { $0.keyPath?.hasPrefix("position") == true || $0.keyPath?.hasPrefix("bounds") == true }
    }

    /// Mid-animation, where `view` is drawn rather than where it is laid out.
    func onScreenFrame(of view: UIView, in host: UIView) -> CGRect {
        guard let layer = view.layer.presentation(), let hostLayer = host.layer.presentation() else {
            return view.convert(view.bounds, to: host)
        }
        return layer.convert(layer.bounds, to: hostLayer)
    }

    func updateStartActionsVisibilityForText() {
        guard startActionsPlacement == .floating else { return }
        UIView.animate(withDuration: 0.2) {
            self.updateStartActionsVisibility()
        }
    }

    /// The column's own list shows only while the start actions are in it. While they float, they step aside
    /// once the user types a prompt of their own; chips flying home with a prompt typed don't reappear on the way.
    func updateStartActionsVisibility() {
        let isColumnListShown = startActionsPlacement == .column
        quickActionsScrollView.alpha = isColumnListShown ? 1 : 0
        quickActionsScrollView.isUserInteractionEnabled = isColumnListShown
        if startActionsPlacement == .floating {
            floatingSuggestionsView.isSteppedAside = !inputText.isEmpty
        }
    }

    /// When the list has to scroll, the chips nearest the input stay in view.
    func keepNearestStartActionsVisible() {
        let height = quickActionsScrollView.bounds.height
        defer { lastStartActionsHeight = height }
        guard height != lastStartActionsHeight else { return }
        let maxOffset = max(0, quickActionsScrollView.contentSize.height - height)
        quickActionsScrollView.contentOffset = CGPoint(x: 0, y: maxOffset)
    }

    /// Fades whichever edge has chips scrolled out past it, so a cut-off chip reads as more to scroll to.
    func updateStartActionsEdgeFade() {
        let scrollView = quickActionsScrollView
        let length = scrollView.bounds.height
        let contentLength = scrollView.contentSize.height
        let offset = scrollView.contentOffset.y
        guard length > 0, contentLength > length + 1 else {
            scrollView.layer.mask = nil
            return
        }

        let fade = min(Constants.startActionsEdgeFadeLength / length, 0.5)
        let opaque = UIColor.black.cgColor
        let clear = UIColor.black.withAlphaComponent(0).cgColor
        let mask = startActionsEdgeFadeMask
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.startPoint = CGPoint(x: 0.5, y: 0)
        mask.endPoint = CGPoint(x: 0.5, y: 1)
        mask.colors = [offset > 1 ? clear : opaque, opaque, opaque, offset + length < contentLength - 1 ? clear : opaque]
        mask.locations = [0, NSNumber(value: Double(fade)), NSNumber(value: Double(1 - fade)), 1]
        mask.frame = scrollView.bounds
        CATransaction.commit()
        scrollView.layer.mask = mask
    }

    func updateBottomPaddingForOrientation() {
        bottomInset = bottomPaddingForOrientation()
    }

    func bottomPaddingForOrientation() -> CGFloat {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return 0 }
        return -Constants.iPadBottomPadding
    }
}

// MARK: - AIChatBasicNativeInputViewControllerDelegate

extension AIChatContextualInputViewController: AIChatBasicNativeInputViewControllerDelegate {

    func basicNativeInputViewController(_ viewController: AIChatBasicNativeInputViewController, didSubmitPrompt prompt: String) {
        delegate?.contextualInputViewController(self, didSubmitPrompt: prompt)
    }

    func basicNativeInputViewControllerDidTapVoice(_ viewController: AIChatBasicNativeInputViewController) {
        delegate?.contextualInputViewControllerDidTapVoice(self)
    }

    func basicNativeInputViewControllerDidRemoveContextChip(_ viewController: AIChatBasicNativeInputViewController) {
        delegate?.contextualInputViewControllerDidRemoveContextChip(self)
    }

    func basicNativeInputViewController(_ viewController: AIChatBasicNativeInputViewController, didChangeText text: String) {
        scrollQuickActionsToBottom()
        updateStartActionsVisibilityForText()
    }
}

// MARK: - Start Actions Scroll View

/// Reports each layout pass, the first point where its content size is current.
private final class StartActionsScrollView: UIScrollView {
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

// MARK: - Keyboard Animation

private struct KeyboardAdaptationAnimation {
    let duration: TimeInterval
    let options: UIView.AnimationOptions

    init(_ notification: Notification) {
        let userInfo = notification.userInfo
        duration = userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval ?? 0.25
        let curve = userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt ?? UInt(UIView.AnimationCurve.easeInOut.rawValue)
        options = UIView.AnimationOptions(rawValue: curve << 16)
    }

    /// Close to the keyboard's own curve, for when no layout animation is there to copy it from.
    var coreAnimation: CABasicAnimation {
        let animation = CABasicAnimation()
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.38, 0.7, 0.125, 1)
        return animation
    }
}

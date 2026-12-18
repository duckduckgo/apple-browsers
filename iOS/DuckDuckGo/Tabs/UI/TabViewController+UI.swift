//
//  TabViewController+UI.swift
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

import CoreText
import DesignResourcesKit
import DesignResourcesKitIcons
import DuckUI
import OfflineGames
import UIKit

extension TabViewController {

    func setupErrorActionButton() {
        errorActionButton.applyPrimaryStyle()
        errorReloadWithoutProtectionsButton.applyPrimaryStyle()
        // A template image takes the title's color from the primary style.
        errorReloadWithoutProtectionsButton.configuration?.image = DesignSystemImages.Glyphs.Size24.reload.withRenderingMode(.alwaysTemplate)
        errorReloadWithoutProtectionsButton.configuration?.imagePadding = Constants.ErrorPage.KeepsCrashing.reloadButtonImagePadding
    }

    func setupErrorReportBrokenSiteButton() {
        var buttonConfiguration = UIButton.Configuration.plain()
        buttonConfiguration.baseForegroundColor = UIColor(designSystemColor: .accentTextPrimary)
        buttonConfiguration.contentInsets = .zero
        // The rounded corner clips the games' pixel font, whose first letter starts at the edge.
        buttonConfiguration.cornerStyle = .fixed
        buttonConfiguration.background.cornerRadius = 0
        errorReportBrokenSiteButton.configuration = buttonConfiguration
        errorReportBrokenSiteButton.contentHorizontalAlignment = .center
        errorReportBrokenSiteButton.configurationUpdateHandler = { [weak self] button in
            guard var configuration = button.configuration else { return }
            configuration.baseForegroundColor = UIColor(designSystemColor: .accentTextPrimary).withAlphaComponent(button.isHighlighted ? 0.7 : 1)
            configuration.background.backgroundColor = .clear
            let isOfferingOfflineGame = self?.isOfferingOfflineGame == true
            configuration.image = isOfferingOfflineGame ? Self.offlineGamesDaxImage : nil
            configuration.imagePadding = 10
            configuration.contentInsets = isOfferingOfflineGame ? NSDirectionalEdgeInsets(top: 16, leading: 0, bottom: 0, trailing: 0) : .zero
            let font = (isOfferingOfflineGame ? Self.offlineGamesButtonFont : nil) ?? self?.errorReportBrokenSiteButtonFont ?? UIFont.daxBodyRegular()
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var transformed = incoming
                transformed.font = font
                return transformed
            }
            button.configuration = configuration
        }
    }

    /// The games' pixel font, when it can draw the button's title.
    private static let offlineGamesButtonFont = OfflineGamesFont.font(ofSize: 16, drawing: UserText.offlineGamesPlayButton).map { $0 as UIFont }

    /// The games' pixel Dax at 32 points.
    private static let offlineGamesDaxImage = OfflineGamesFont.daxImageURL
        .flatMap { UIImage(contentsOfFile: $0.path)?.cgImage }
        .map { UIImage(cgImage: $0, scale: CGFloat($0.width) / 32, orientation: .up).withRenderingMode(.alwaysOriginal) }

    /// The feedback button's font when the error page doesn't offer the games.
    private var errorReportBrokenSiteButtonFont: UIFont {
        errorPageOffersReloadWithoutProtections ? Constants.ErrorPage.KeepsCrashing.feedbackButtonFont : .daxBodyRegular()
    }

    /// The error page that offers the Reload Page reload follows its own design; other error pages keep theirs.
    func applyErrorPageStyle(offersReloadWithoutProtections: Bool) {
        typealias Standard = Constants.ErrorPage.Standard
        typealias KeepsCrashing = Constants.ErrorPage.KeepsCrashing
        let isKeepsCrashing = offersReloadWithoutProtections
        errorHeader.font = isKeepsCrashing ? KeepsCrashing.headerFont : Standard.headerFont
        errorMessage.font = isKeepsCrashing ? KeepsCrashing.messageFont : Standard.messageFont
        errorLabelsStack.setCustomSpacing(isKeepsCrashing ? KeepsCrashing.spacingAfterHeader : Standard.spacingAfterHeader, after: errorHeader)
        errorLabelsStackWidthConstraint.constant = isKeepsCrashing ? KeepsCrashing.labelsMaxWidth : Standard.labelsMaxWidth
        errorLabelsStack.setCustomSpacing(isKeepsCrashing ? KeepsCrashing.spacingAfterMessage : Standard.spacingAfterMessage, after: errorMessage)
        errorContentStack.setCustomSpacing(isKeepsCrashing ? KeepsCrashing.spacingAfterImage : Standard.spacingAfterImage, after: errorInfoImage)
        errorContentStack.setCustomSpacing(isKeepsCrashing ? KeepsCrashing.spacingAfterLabels : Standard.spacingAfterLabels, after: errorLabelsStack)
        errorPageOffersReloadWithoutProtections = isKeepsCrashing
        errorReportBrokenSiteButton.setNeedsUpdateConfiguration()
        applyErrorPageTextColor()
    }

    /// Sets the error texts' color for the current error page, so one page's color doesn't carry over to the next.
    func applyErrorPageTextColor() {
        let themeColor = ThemeManager.shared.currentTheme.barTintColor
        let color = errorPageOffersReloadWithoutProtections ? UIColor(designSystemColor: .textPrimary) : themeColor
        errorHeader.textColor = color
        errorMessage.textColor = color
    }

    func errorPageText(_ string: String, font: UIFont, lineHeight: CGFloat, kern: CGFloat? = nil) -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        let scaledLineHeight = UIFontMetrics.default.scaledValue(for: lineHeight)
        paragraphStyle.minimumLineHeight = scaledLineHeight
        paragraphStyle.maximumLineHeight = scaledLineHeight
        paragraphStyle.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [.font: font,
                                                         .foregroundColor: UIColor(designSystemColor: .textPrimary),
                                                         .paragraphStyle: paragraphStyle]
        let text = NSMutableAttributedString(string: string, attributes: attributes)
        if let kern {
            text.addAttribute(.kern, value: kern, range: NSRange(location: 0, length: text.length))
        }
        return text
    }

    func configureRootView() {
        class RootView: UIView { }
        let rootView = RootView()
        rootView.backgroundColor = UIColor(designSystemColor: .background)
        view = rootView

        containerStackView = UIStackView()
        containerStackView.axis = .vertical
        containerStackView.translatesAutoresizingMaskIntoConstraints = false

        final class OuterContainer: UIView { }
        outerContainer = OuterContainer()
        outerContainer.clipsToBounds = true
        outerContainer.translatesAutoresizingMaskIntoConstraints = false

        final class WebViewContainerView: UIView { }
        webViewContainer = WebViewContainerView()
        webViewContainer.translatesAutoresizingMaskIntoConstraints = false

        outerContainer.addSubview(webViewContainer)
        let webViewContainerBottom = webViewContainer.bottomAnchor.constraint(equalTo: outerContainer.bottomAnchor)
        webViewContainerBottomConstraint = webViewContainerBottom
        NSLayoutConstraint.activate([
            webViewContainer.topAnchor.constraint(equalTo: outerContainer.topAnchor),
            webViewContainer.leadingAnchor.constraint(equalTo: outerContainer.leadingAnchor),
            webViewContainer.trailingAnchor.constraint(equalTo: outerContainer.trailingAnchor),
            webViewContainerBottom
        ])

        containerStackView.addArrangedSubview(outerContainer)
        rootView.addSubview(containerStackView)

        let safeArea = rootView.safeAreaLayoutGuide
        // The tab's own manager, not a fresh one: a fresh instance ignores the injected UTI feature and
        // could disagree with the rest of the tab's floating layout.
        let isFloatingUIEnabled = floatingUIManager.isFloatingUIEnabled
        // Floating UI: top/bottom pin to the screen edges so content underflows the glass chrome (via
        // WebKit obscured insets); leading/trailing pin to the safe area so landscape respects the notch.
        let containerStackViewTop = isFloatingUIEnabled
            ? containerStackView.topAnchor.constraint(equalTo: rootView.topAnchor)
            : containerStackView.topAnchor.constraint(equalTo: safeArea.topAnchor)
        let edgeConstraints = [
            containerStackView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            containerStackView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
        ]
        containerStackViewTopConstraint = containerStackViewTop
        NSLayoutConstraint.activate([
            containerStackViewTop,
            containerStackView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
        ])
        if isFloatingUIEnabled {
            containerStackViewSideConstraints = (
                safeArea: [containerStackView.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
                           containerStackView.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor)],
                edges: edgeConstraints)
            updateContainerSideConstraints()
        } else {
            NSLayoutConstraint.activate(edgeConstraints)
        }

        final class PrivacyDashboardAnchorView: UIView { }
        privacyDashboardAnchor = PrivacyDashboardAnchorView()
        privacyDashboardAnchor.backgroundColor = .clear
        privacyDashboardAnchor.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(privacyDashboardAnchor)
        NSLayoutConstraint.activate([
            privacyDashboardAnchor.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: -80),
            privacyDashboardAnchor.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            privacyDashboardAnchor.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            privacyDashboardAnchor.heightAnchor.constraint(equalToConstant: 80)
        ])

        setupErrorView(in: outerContainer)

        final class JSAlertContainerView: UIView { }
        jsAlertContainerView = JSAlertContainerView()
        jsAlertContainerView.translatesAutoresizingMaskIntoConstraints = false
        // Hidden until a JS alert is presented. This fills rootView and sits above the web view,
        // so leaving it visible would swallow all touches/scrolls. The JSAlertView toggles this
        // container's visibility when presenting/dismissing; it starts hidden because setup is deferred.
        jsAlertContainerView.isHidden = true
        rootView.addSubview(jsAlertContainerView)
        NSLayoutConstraint.activate([
            jsAlertContainerView.topAnchor.constraint(equalTo: rootView.topAnchor),
            jsAlertContainerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            jsAlertContainerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            jsAlertContainerView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
        ])

        showBarsTapGestureRecogniser = UITapGestureRecognizer(target: self, action: #selector(onBottomOfScreenTapped(_:)))
        showBarsTapGestureRecogniser.delegate = self
        // This sits above the web view, so holding touch-end back would stall every tap on every
        // page while waiting for a recognizer that only fires on a bottom-of-screen tap.
        showBarsTapGestureRecogniser.delaysTouchesEnded = false
        rootView.addGestureRecognizer(showBarsTapGestureRecogniser)
    }

    func updateContainerSideConstraints() {
        guard let containerStackViewSideConstraints else { return }
        // Duck.ai's page centres its content on the full width, so it stays beside iPhone Duo's vertical bar, not under it.
        let runsUnderVerticalBar = VerticalBarControlsView.hasVerticalBar(in: view) && !isUnifiedToggleInputAffectingLayout
        let (wanted, unwanted) = runsUnderVerticalBar
            ? (containerStackViewSideConstraints.edges, containerStackViewSideConstraints.safeArea)
            : (containerStackViewSideConstraints.safeArea, containerStackViewSideConstraints.edges)
        guard wanted.first?.isActive != true else { return }
        NSLayoutConstraint.deactivate(unwanted)
        NSLayoutConstraint.activate(wanted)
    }

    func setupErrorView(in rootView: UIView) {
        let errorScrollView = UIScrollView()
        error = errorScrollView
        error.translatesAutoresizingMaskIntoConstraints = false
        error.isHidden = true
        rootView.addSubview(error)

        let errorContentStack = UIStackView()
        errorContentStack.axis = .vertical
        errorContentStack.alignment = .center
        errorContentStack.spacing = 24
        errorContentStack.translatesAutoresizingMaskIntoConstraints = false
        error.addSubview(errorContentStack)

        errorInfoImage = UIImageView(image: UIImage(resource: .daxAccident))
        errorInfoImage.contentMode = .scaleAspectFit
        errorInfoImage.translatesAutoresizingMaskIntoConstraints = false
        errorInfoImageWidthConstraint = errorInfoImage.widthAnchor.constraint(equalToConstant: 296)
        errorInfoImageHeightConstraint = errorInfoImage.heightAnchor.constraint(equalToConstant: 188)
        NSLayoutConstraint.activate([
            errorInfoImageWidthConstraint,
            errorInfoImageHeightConstraint
        ])

        let labelsStack = UIStackView()
        labelsStack.axis = .vertical
        labelsStack.alignment = .center
        labelsStack.spacing = 11
        labelsStack.translatesAutoresizingMaskIntoConstraints = false

        errorHeader = UILabel()
        errorHeader.translatesAutoresizingMaskIntoConstraints = false
        errorHeader.font = .systemFont(ofSize: 20, weight: .semibold)
        errorHeader.numberOfLines = 0
        errorHeader.textAlignment = .center
        errorHeader.text = UserText.webPageLoadErrorTitle

        errorMessage = UILabel()
        errorMessage.translatesAutoresizingMaskIntoConstraints = false
        errorMessage.font = Constants.ErrorPage.Standard.messageFont
        errorMessage.numberOfLines = 0
        errorMessage.textAlignment = .center
        errorMessage.text = UserText.webPageLoadErrorMessage

        labelsStack.addArrangedSubview(errorHeader)
        labelsStack.addArrangedSubview(errorMessage)
        labelsStack.setCustomSpacing(Constants.ErrorPage.Standard.spacingAfterMessage, after: errorMessage)
        errorLabelsStack = labelsStack
        self.errorContentStack = errorContentStack
        errorLabelsStackWidthConstraint = labelsStack.widthAnchor.constraint(lessThanOrEqualToConstant: Constants.ErrorPage.Standard.labelsMaxWidth)
        errorContentStack.addArrangedSubview(errorInfoImage)
        errorContentStack.addArrangedSubview(labelsStack)
        // Above the feedback button, on the error page that offers it; other error pages hide it.
        errorContentStack.addArrangedSubview(errorReloadWithoutProtectionsButton)
        errorContentStack.addArrangedSubview(errorReportBrokenSiteButton)
        errorContentStack.addArrangedSubview(errorActionButton)
        errorContentStack.setCustomSpacing(8, after: labelsStack)
        errorContentStack.setCustomSpacing(Constants.ErrorPage.KeepsCrashing.spacingAfterReloadButton, after: errorReloadWithoutProtectionsButton)
        errorContentStack.setCustomSpacing(32, after: errorReportBrokenSiteButton)

        let safeArea = rootView.safeAreaLayoutGuide
        let errorActionButtonFillWidthConstraint = errorActionButton.widthAnchor.constraint(equalTo: error.widthAnchor, constant: -64)
        errorActionButtonFillWidthConstraint.priority = .defaultHigh
        let reloadWithoutProtectionsWidthConstraint = errorReloadWithoutProtectionsButton.widthAnchor.constraint(
            equalTo: errorActionButton.widthAnchor)
        let errorContentHeightConstraint = errorScrollView.contentLayoutGuide.heightAnchor.constraint(
            equalTo: errorScrollView.frameLayoutGuide.heightAnchor)
        // Below the texts' and buttons' compression resistance: a page taller than the screen, as in landscape, scrolls
        // instead of squeezing them, and the hidden error page never squeezes views stacked above it, such as
        // contextual onboarding dialogs after a rotation.
        errorContentHeightConstraint.priority = .defaultLow
        errorTopConstraint = error.topAnchor.constraint(equalTo: safeArea.topAnchor)
        errorBottomConstraint = error.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor)
        NSLayoutConstraint.activate([
            errorTopConstraint,
            errorBottomConstraint,
            error.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
            error.widthAnchor.constraint(equalTo: rootView.widthAnchor),

            errorScrollView.contentLayoutGuide.heightAnchor.constraint(greaterThanOrEqualTo: errorScrollView.frameLayoutGuide.heightAnchor),
            errorContentHeightConstraint,
            errorContentStack.centerXAnchor.constraint(equalTo: errorScrollView.contentLayoutGuide.centerXAnchor),
            errorContentStack.centerYAnchor.constraint(equalTo: errorScrollView.contentLayoutGuide.centerYAnchor),
            errorContentStack.leadingAnchor.constraint(equalTo: errorScrollView.contentLayoutGuide.leadingAnchor, constant: 10),
            errorContentStack.trailingAnchor.constraint(equalTo: errorScrollView.contentLayoutGuide.trailingAnchor, constant: -10),
            errorContentStack.topAnchor.constraint(greaterThanOrEqualTo: errorScrollView.contentLayoutGuide.topAnchor),
            errorContentStack.bottomAnchor.constraint(lessThanOrEqualTo: errorScrollView.contentLayoutGuide.bottomAnchor),
            errorContentStack.widthAnchor.constraint(equalTo: errorScrollView.frameLayoutGuide.widthAnchor, constant: -20),

            errorLabelsStackWidthConstraint,
            errorMessage.widthAnchor.constraint(lessThanOrEqualTo: errorHeader.widthAnchor),
            errorActionButtonFillWidthConstraint,
            errorActionButton.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            errorActionButton.heightAnchor.constraint(equalToConstant: 50),
            errorActionButton.centerXAnchor.constraint(equalTo: errorContentStack.centerXAnchor),
            errorActionButton.leadingAnchor.constraint(greaterThanOrEqualTo: error.leadingAnchor, constant: 32),
            errorActionButton.trailingAnchor.constraint(lessThanOrEqualTo: error.trailingAnchor, constant: -32),
            reloadWithoutProtectionsWidthConstraint,
            errorReloadWithoutProtectionsButton.heightAnchor.constraint(equalTo: errorActionButton.heightAnchor),
            errorReloadWithoutProtectionsButton.centerXAnchor.constraint(equalTo: errorContentStack.centerXAnchor),
            errorReportBrokenSiteButton.centerXAnchor.constraint(equalTo: errorContentStack.centerXAnchor)
        ])
    }

    /// The floating chrome sits over the tab's content: in landscape it would cover the top of the error page.
    /// `obscuredInsets` are measured from the screen edges, the error page from the safe area.
    func updateErrorPageInsets(for obscuredInsets: UIEdgeInsets) {
        guard let error, let errorTopConstraint, let errorBottomConstraint else { return }
        let safeAreaInsets = error.superview?.safeAreaInsets ?? .zero
        let top = max(0, obscuredInsets.top - safeAreaInsets.top)
        let bottom = -max(0, obscuredInsets.bottom - safeAreaInsets.bottom)
        if errorTopConstraint.constant != top { errorTopConstraint.constant = top }
        if errorBottomConstraint.constant != bottom { errorBottomConstraint.constant = bottom }
    }

    /// Lazily creates the `JSAlertView` on first use.
    ///
    /// This is deliberately not called from `viewDidLoad`: the view contains a
    /// `UIVisualEffectView`/`UIBlurEffect` whose first decode triggers a synchronous
    /// CoreMaterial recipe-bundle scan. Doing that for every tab on the cold-launch path
    /// could exhaust the scene-create CPU budget and trip the watchdog (SIGKILL 0x8BADF00D).
    /// Deferring it to the first presented JS alert keeps that work off the launch path.
    func setupJSAlertViewIfNeeded() {
        guard jsAlertView == nil else { return }

        let alertView = JSAlertView()
        jsAlertView = alertView

        alertView.translatesAutoresizingMaskIntoConstraints = false
        jsAlertContainerView.addSubview(alertView)
        NSLayoutConstraint.activate([
            alertView.topAnchor.constraint(equalTo: jsAlertContainerView.topAnchor),
            alertView.leadingAnchor.constraint(equalTo: jsAlertContainerView.leadingAnchor),
            alertView.trailingAnchor.constraint(equalTo: jsAlertContainerView.trailingAnchor),
            alertView.bottomAnchor.constraint(equalTo: jsAlertContainerView.bottomAnchor)
        ])
    }

    func makeXSafariHTTPSURL(from url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }

        components.scheme = "x-safari-https"
        return components.url ?? url
    }
}

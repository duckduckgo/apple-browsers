//
//  TranslationBannerPresenter.swift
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

import ConcurrencyExtensions
import SwiftUI
import UIKit
import WebPageTranslation

extension TranslationBannerState {

    init(_ progress: PageTranslationSession.Progress) {
        switch progress {
        case .downloading(let fraction): self = .downloading(fraction)
        case .translating(let fraction): self = .translating(fraction)
        }
    }

    /// What the banner shows once a translation ends: the check for a whole page, otherwise nothing.
    static func finished(_ state: PageTranslationSession.State) -> TranslationBannerState? {
        state == .fullyTranslated ? .translated : nil
    }
}

/// Shows the translation banner over a tab, next to the address bar, until it times out, is swiped
/// away, or the tab dismisses it. The offer and the finished translation time out; progress stays.
@MainActor
final class TranslationBannerPresenter {

    private enum Constants {
        static let horizontalMargin: CGFloat = 24
        static let verticalMargin: CGFloat = 8
        static let autoDismissDelayDefault: TimeInterval = 5
    }

    private let appSettings: AppSettings
    /// Read each time the offer is shown, so a remote config change applies to the next banner.
    private let autoDismissDelay: @MainActor () -> TimeInterval
    private let translatedDismissDelay: TimeInterval
    private let isVoiceOverRunning: @MainActor () -> Bool

    private var hostingController: UIViewController?
    private var model: BannerModel?
    private var autoDismissTask: Task<Void, Never>?
    private var visibleBannerCount = 0 {
        didSet {
            guard (oldValue > 0) != isVisible else { return }
            onVisibilityChanged?(isVisible)
        }
    }
    /// Called when an offer closes without translating, by the user or by timing out; not when code dismisses it.
    var onOfferDismissed: ((WebPageTranslationPixel.DismissReason) -> Void)?
    var onVisibilityChanged: ((Bool) -> Void)?

    init(appSettings: AppSettings,
         autoDismissDelay: @escaping @MainActor () -> TimeInterval = { Constants.autoDismissDelayDefault },
         translatedDismissDelay: TimeInterval = 1,
         isVoiceOverRunning: @escaping @MainActor () -> Bool = { UIAccessibility.isVoiceOverRunning }) {
        self.appSettings = appSettings
        self.autoDismissDelay = autoDismissDelay
        self.translatedDismissDelay = translatedDismissDelay
        self.isVoiceOverRunning = isVoiceOverRunning
    }

    /// Nil while no banner is presented.
    var state: TranslationBannerState? {
        model?.state
    }

    /// Changes what the presented banner shows; does nothing once it's gone, so a swiped-away banner stays away.
    func update(_ state: TranslationBannerState) {
        guard let model else { return }
        model.state = state
        scheduleAutoDismiss()
    }

    private weak var addressBar: UIView?
    private var nextToBarConstraint: NSLayoutConstraint?
    private var clearOfChromeConstraint: NSLayoutConstraint?

    /// How far the chrome reaches in from the host's edges once the address bar has scrolled away (the
    /// collapsed pill included). The banner never goes past it, so it stays on screen while the bar is gone.
    var chromeInsets: UIEdgeInsets = .zero {
        didSet { updateClearOfChromeConstraint() }
    }
    
    private var isBarAtBottom: Bool {
        appSettings.currentAddressBarPosition == .bottom
    }

    var isPresented: Bool {
        hostingController != nil
    }

    /// Includes banners that are still on screen during their dismissal animation.
    var isVisible: Bool { visibleBannerCount > 0 }

    /// - Parameters:
    ///   - addressBar: the bar the banner sits under (bar at the top) or above (bar at the bottom).
    ///   - onTranslate: called when the user taps Translate; the banner stays for the caller to update or dismiss.
    func present(_ offer: TranslationOffer,
                 state: TranslationBannerState = .offer,
                 in host: UIViewController,
                 nextTo addressBar: UIView,
                 onTranslate: @escaping () -> Void = {}) {
        // Keep other prompts suspended when replacing a banner in the same update.
        visibleBannerCount += 1
        dismiss(animated: false)

        let model = BannerModel(state: state)
        let banner = SwipeableTranslationBanner(offer: offer,
                                                model: model,
                                                isBarAtBottom: isBarAtBottom,
                                                onTranslate: onTranslate,
                                                onDismiss: { [weak self] reason in
                                                    // A swipe has already carried the banner off.
                                                    self?.dismissOffer(reason, animated: reason != .swipe)
                                                },
                                                onSwipeIntoBar: { [weak self] dragOffset in
                                                    self?.dismissOffer(.swipe, animated: true, dragOffset: dragOffset)
                                                },
                                                onDraggingChanged: { [weak self] isDragging in
                                                    // Never time out under the user's finger.
                                                    if isDragging {
                                                        self?.autoDismissTask?.cancel()
                                                    } else {
                                                        self?.scheduleAutoDismiss()
                                                    }
                                                })
        let controller = UIHostingController(rootView: banner)
        controller.view.backgroundColor = .clear
        controller.view.translatesAutoresizingMaskIntoConstraints = false

        host.addChild(controller)
        host.view.addSubview(controller.view)
        let bannerView: UIView = controller.view
        let safeArea = host.view.safeAreaLayoutGuide
        // Next to the bar while it's on screen; once it scrolls away, held clear of the safe area and the chrome.
        // Pinned to where the bar is drawn, not to the bar: the chrome hides and shrinks it with transforms, which
        // Auto Layout doesn't see. followAddressBar() keeps the two in step.
        let nextToBar = isBarAtBottom
            ? bannerView.bottomAnchor.constraint(equalTo: host.view.topAnchor)
            : bannerView.topAnchor.constraint(equalTo: host.view.topAnchor)
        nextToBar.priority = .defaultHigh
        // The window's, not the tab's: the tab's safe area covers the chrome, so it would hold the banner where the bar was.
        let screenSafeArea = (host.view.window ?? host.view).safeAreaLayoutGuide
        let inSafeArea = isBarAtBottom
            ? bannerView.bottomAnchor.constraint(lessThanOrEqualTo: screenSafeArea.bottomAnchor, constant: -Constants.verticalMargin)
            : bannerView.topAnchor.constraint(greaterThanOrEqualTo: screenSafeArea.topAnchor, constant: Constants.verticalMargin)
        let clearOfChrome = isBarAtBottom
            ? bannerView.bottomAnchor.constraint(lessThanOrEqualTo: host.view.bottomAnchor)
            : bannerView.topAnchor.constraint(greaterThanOrEqualTo: host.view.topAnchor)
        let maximumWidth = NewTabPageView.escapeHatchMaximumWidth(horizontalSizeClass: UserInterfaceSizeClass(host.traitCollection.horizontalSizeClass))
        let fillWidth = bannerView.widthAnchor.constraint(equalTo: safeArea.widthAnchor, constant: -2 * Constants.horizontalMargin)
        fillWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            // Spans the safe area like on a phone, but on a wide screen stops growing and stays centred.
            bannerView.centerXAnchor.constraint(equalTo: safeArea.centerXAnchor),
            bannerView.widthAnchor.constraint(lessThanOrEqualTo: safeArea.widthAnchor, constant: -2 * Constants.horizontalMargin),
            bannerView.widthAnchor.constraint(lessThanOrEqualToConstant: maximumWidth),
            fillWidth,
            nextToBar,
            inSafeArea,
            clearOfChrome
        ])
        controller.didMove(toParent: host)
        hostingController = controller
        self.model = model
        self.addressBar = addressBar
        nextToBarConstraint = nextToBar
        clearOfChromeConstraint = clearOfChrome
        followAddressBar()
        updateClearOfChromeConstraint()

        appear(controller.view, model: model)
        scheduleAutoDismiss()
    }

    /// The empty card comes out of the address bar and settles with a little bounce, then its content fades in,
    /// so the banner reads as the browser's rather than the page's. Reduce Motion fades it in instead.
    private func appear(_ bannerView: UIView, model: BannerModel) {
        guard !UIAccessibility.isReduceMotionEnabled else {
            bannerView.alpha = 0
            UIView.animate(withDuration: Animation.reducedMotionFadeInDuration) { bannerView.alpha = 1 }
            return
        }
        bannerView.superview?.layoutIfNeeded()
        model.showsContent = false
        bannerView.transform = Self.tuckedTransform(height: bannerView.bounds.height, isBarAtBottom: isBarAtBottom)
        bannerView.alpha = 0
        swellAddressBar(Animation.appearSwell)
        UIView.animate(withDuration: Animation.fadeDuration) { bannerView.alpha = 1 }
        UIView.animate(withDuration: Animation.springDuration, delay: 0,
                       usingSpringWithDamping: Animation.springDamping, initialSpringVelocity: 0) {
            bannerView.transform = .identity
        }
        withAnimation(.easeOut(duration: Animation.contentFadeInDuration).delay(Animation.contentFadeInDelay)) {
            model.showsContent = true
        }
    }

    /// The reverse of `appear`: the content fades out, then the empty card goes back into the address bar.
    private func disappear(_ bannerView: UIView, model: BannerModel?, dragOffset: CGFloat, completion: @escaping () -> Void) {
        guard !UIAccessibility.isReduceMotionEnabled else {
            UIView.animate(withDuration: Animation.reducedMotionFadeOutDuration, animations: { bannerView.alpha = 0 }, completion: { _ in completion() })
            return
        }
        withAnimation(.easeIn(duration: Animation.contentFadeOutDuration)) {
            model?.showsContent = false
        }
        swellAddressBar(Animation.disappearSwell)
        let tucked = Self.tuckedTransform(height: bannerView.bounds.height, isBarAtBottom: isBarAtBottom, dragOffset: dragOffset)
        UIView.animate(withDuration: Animation.tuckDuration, delay: Animation.tuckDelay, options: .curveEaseIn,
                       animations: {
                           bannerView.transform = tucked
                           bannerView.alpha = 0
                       }, completion: { _ in completion() })
    }

    /// The address bar swells a little and settles as the card comes out of it or goes back in. Added on top of the
    /// bar's own transform, which the chrome uses to hide and shrink it, and never changes it.
    private func swellAddressBar(_ swell: Animation.Swell) {
        guard let layer = addressBar?.layer else { return }
        let animation = CAKeyframeAnimation(keyPath: "transform.scale")
        animation.isAdditive = true
        animation.values = [0, swell.scale - 1, 0]
        animation.keyTimes = [0, NSNumber(value: swell.peak / swell.duration), 1]
        animation.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        animation.duration = swell.duration
        layer.add(animation, forKey: "translationBannerSwell")
    }

    /// Shrunk toward the address bar, with its bar-side edge tucked behind the bar.
    /// - Parameter dragOffset: how far a swipe had moved the card when it let go. A card already past the tucked
    ///   position shrinks where it is, so it never moves back away from the bar.
    static func tuckedTransform(height: CGFloat, isBarAtBottom: Bool, dragOffset: CGFloat = 0) -> CGAffineTransform {
        let scale = Animation.tuckedScale.height
        let towardBar = max(0, isBarAtBottom ? dragOffset : -dragOffset)
        // Scaling keeps the view's centre and shrinks the drag offset with the card; the shift puts the card's
        // bar-side edge back, then on to the tucked position or where it was let go, whichever is closer to the bar.
        let shift = (1 - scale) * height / 2 - scale * towardBar + max(towardBar, Constants.verticalMargin + Animation.tuckDepth)
        return CGAffineTransform(scaleX: Animation.tuckedScale.width, y: scale)
            .concatenating(CGAffineTransform(translationX: 0, y: isBarAtBottom ? shift : -shift))
    }

    /// Timed from the design's animation.
    private enum Animation {
        static let tuckedScale = CGSize(width: 0.92, height: 0.5)
        /// How far the tucked card's edge goes behind the bar.
        static let tuckDepth: CGFloat = 8
        static let fadeDuration: TimeInterval = 0.1
        static let springDuration: TimeInterval = 0.5
        /// Under 1, so the card overshoots a little before it settles.
        static let springDamping: CGFloat = 0.75
        static let contentFadeInDelay: TimeInterval = 0.2
        static let contentFadeInDuration: TimeInterval = 0.3
        static let contentFadeOutDuration: TimeInterval = 0.12
        /// Starts shrinking while the content is still fading out.
        static let tuckDelay: TimeInterval = 0.08
        static let tuckDuration: TimeInterval = 0.15
        static let reducedMotionFadeInDuration: TimeInterval = 0.3
        static let reducedMotionFadeOutDuration: TimeInterval = 0.2

        struct Swell {
            let scale: CGFloat
            /// When the bar is largest, from the start.
            let peak: TimeInterval
            let duration: TimeInterval
        }
        static let appearSwell = Swell(scale: 1.023, peak: 0.08, duration: 0.32)
        static let disappearSwell = Swell(scale: 1.018, peak: 0.28, duration: 0.44)
    }

    /// - Parameter dragOffset: where a swipe toward the address bar left the card, so it goes into the bar from there.
    func dismiss(animated: Bool, dragOffset: CGFloat = 0) {
        autoDismissTask?.cancel()
        guard let controller = hostingController else { return }
        let model = self.model
        hostingController = nil
        self.model = nil
        nextToBarConstraint = nil
        clearOfChromeConstraint = nil

        let remove = { [weak self] in
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
            self?.visibleBannerCount -= 1
        }
        if animated {
            disappear(controller.view, model: model, dragOffset: dragOffset, completion: remove)
        } else {
            remove()
        }
    }

    private func dismissOffer(_ reason: WebPageTranslationPixel.DismissReason, animated: Bool, dragOffset: CGFloat = 0) {
        if model?.state == .offer {
            onOfferDismissed?(reason)
        }
        dismiss(animated: animated, dragOffset: dragOffset)
    }

    /// Moves the banner with the address bar as the bar shows, hides or shrinks.
    func followAddressBar() {
        guard let constraint = nextToBarConstraint, let addressBar, let hostView = hostingController?.view.superview else { return }
        let barFrame = addressBar.convert(addressBar.bounds, to: hostView)
        constraint.constant = isBarAtBottom
            ? barFrame.minY - Constants.verticalMargin
            : barFrame.maxY + Constants.verticalMargin
    }

    private func updateClearOfChromeConstraint() {
        guard let constraint = clearOfChromeConstraint else { return }
        constraint.constant = isBarAtBottom
            ? -(chromeInsets.bottom + Constants.verticalMargin)
            : chromeInsets.top + Constants.verticalMargin
    }

    /// Times out the offer and the finished translation; progress stays. A VoiceOver user may still be on their way
    /// to the offer's button, so the offer stays for them; the finished translation has nothing to reach.
    private func scheduleAutoDismiss() {
        autoDismissTask?.cancel()
        let delay: TimeInterval
        let staysForVoiceOver: Bool
        switch model?.state {
        case .offer: (delay, staysForVoiceOver) = (autoDismissDelay(), true)
        case .translated: (delay, staysForVoiceOver) = (translatedDismissDelay, false)
        case .downloading, .translating, nil: return
        }
        autoDismissTask = Task { [weak self] in
            try? await Task.sleep(interval: delay)
            guard let self, !Task.isCancelled, !(staysForVoiceOver && self.isVoiceOverRunning()) else { return }
            self.dismissOffer(.timeout, animated: true)
        }
    }
}

/// What the presented banner shows, so the presenter can change it in place.
private final class BannerModel: ObservableObject {
    @Published var state: TranslationBannerState
    /// False while the empty card comes out of or goes back into the address bar.
    @Published var showsContent = true

    init(state: TranslationBannerState) {
        self.state = state
    }
}

/// The banner follows a vertical drag either way; a long or quick enough drag dismisses it. Toward the address bar it
/// goes back into the bar, as when it times out; away from the bar it carries on off the screen.
private struct SwipeableTranslationBanner: View {

    private enum Constants {
        static let dismissDistance: CGFloat = 40
        static let minimumExitDistance: CGFloat = 120
        static let exitDuration: TimeInterval = 0.2
    }

    let offer: TranslationOffer
    @ObservedObject var model: BannerModel
    let isBarAtBottom: Bool
    let onTranslate: () -> Void
    let onDismiss: (_ reason: WebPageTranslationPixel.DismissReason) -> Void
    let onSwipeIntoBar: (_ dragOffset: CGFloat) -> Void
    let onDraggingChanged: (_ isDragging: Bool) -> Void

    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false
    @State private var isLeaving = false

    var body: some View {
        TranslationBannerView(offer: offer, state: model.state, showsContent: model.showsContent, onTranslate: onTranslate)
            .offset(y: dragOffset)
            .opacity(isLeaving ? 0 : 1)
            .gesture(
                DragGesture()
                    .onChanged { value in
                        if !isDragging {
                            isDragging = true
                            onDraggingChanged(true)
                        }
                        dragOffset = value.translation.height
                    }
                    .onEnded { value in
                        isDragging = false
                        let predicted = value.predictedEndTranslation.height
                        guard max(abs(dragOffset), abs(predicted)) > Constants.dismissDistance else {
                            withAnimation(.spring()) { dragOffset = 0 }
                            onDraggingChanged(false)
                            return
                        }
                        let direction: CGFloat = predicted == 0 ? (dragOffset < 0 ? -1 : 1) : (predicted < 0 ? -1 : 1)
                        // Toward the bar: back into it, starting from where the finger left it.
                        guard direction != (isBarAtBottom ? 1 : -1) else {
                            onSwipeIntoBar(dragOffset)
                            return
                        }
                        // Carry on in the flick's direction, then remove without a second fade.
                        withAnimation(.easeOut(duration: Constants.exitDuration)) {
                            dragOffset = direction * max(abs(predicted), Constants.minimumExitDistance)
                            isLeaving = true
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + Constants.exitDuration) { onDismiss(.swipe) }
                    }
            )
            .accessibilityAction(.escape) { onDismiss(.accessibility) }
    }
}

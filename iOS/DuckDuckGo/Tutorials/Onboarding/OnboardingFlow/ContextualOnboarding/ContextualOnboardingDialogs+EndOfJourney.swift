//
//  ContextualOnboardingDialogs+EndOfJourney.swift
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

import Lottie
import SwiftUI
import Onboarding
import MetricBuilder
import DesignResourcesKitIcons

// MARK: - End Of Journey Dialog

extension OnboardingRebranding {

    static let contextualThumbsUpDaxAnimation = DaxAnimation(
        animationName: "Dax-EndOfJourney-TryWebsite",
        size: CGSize(width: 153, height: 169.67),
        position: .left(bottomPadding: -70.0, xOffset: 0.0),
        largeScreenPosition: .left(bottomPadding: 0.0, xOffset: 0.0)
    )

    /// https://www.figma.com/design/YPE94Xkcrk2uqiF2l4VmSv/Onboarding--2026-?node-id=12206-51627&m=dev
    /// https://www.figma.com/design/vsuCJP9OGykRkk1iZIU0ek/Mobile-Onboarding---Segmented?node-id=938-134498&m=dev
    struct OnboardingEndOfJourneyDialog: View {
        @Environment(\.verticalSizeClass) private var vSizeClass
        @Environment(\.horizontalSizeClass) private var hSizeClass
        @Environment(\.onboardingTheme) private var theme
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        /// Global Y of the bubble's bottom edge; Dax shows only if it fits below it.
        @State private var bubbleBottomY: CGFloat = 0

        let content: OnboardingEndOfJourneyContent
        let onAction: (OnboardingEndOfJourneyAction) -> Void

        init(content: OnboardingEndOfJourneyContent, onAction: @escaping (OnboardingEndOfJourneyAction) -> Void) {
            self.content = content
            self.onAction = onAction
        }

        /// Legacy convenience initializer for single-button callers (fire-onboarding completion, standard
        /// final) that still pass discrete closures. Bridges them to the content-driven view.
        init(title: String = UserText.Onboarding.ContextualOnboarding.onboardingFinalScreenTitle,
             message: String,
             cta: String,
             showsDaxAnimation: Bool = true,
             dismissAction: @escaping () -> Void,
             onManualDismiss: (() -> Void)? = nil) {
            self.content = OnboardingEndOfJourneyContent(
                icon: nil,
                title: title,
                message: message,
                primaryCTA: cta,
                primaryAction: .completeAndActivateSearch,
                secondaryCTA: nil,
                secondaryAction: nil,
                daxAnimation: showsDaxAnimation ? OnboardingRebranding.contextualThumbsUpDaxAnimation : nil,
                isManuallyDismissable: onManualDismiss != nil
            )
            self.onAction = { action in
                switch action {
                case .manualDismiss: onManualDismiss?()
                default: dismissAction()
                }
            }
        }

        var body: some View {
            ZStack(alignment: .top) {
                // Dax at the bottom of the screen, only when the content provides one (iPad)
                // and the device isn't compact.
                if let daxAnimation = content.daxAnimation, !OnboardingBubbleAnimationMetrics.isCompactDevice {
                    ScreenBottomDaxOverlay(animation: daxAnimation, bubbleBottomY: bubbleBottomY)
                }

                OnboardingBubbleView(tailPosition: content.daxAnimation != nil && !OnboardingBubbleAnimationMetrics.shouldHideBubbleTail(for: dynamicTypeSize) ? .bottom(offset: 0.2, direction: .leading) : nil) {
                    dialogContent
                }
                .if(content.isManuallyDismissable) { view in
                    view.onboardingDismissable {
                        onAction(.manualDismiss)
                    }
                }
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: EndOfJourneyBubbleBottomPreferenceKey.self, value: proxy.frame(in: .global).maxY)
                    }
                )
                .padding(theme.contextualOnboardingMetrics.containerPadding)
                .applyMaxDialogWidth(iPhoneLandscape: theme.contextualOnboardingMetrics.maxContainerWidth, iPad: theme.contextualOnboardingMetrics.maxContainerWidth)
            }
            .onPreferenceChange(EndOfJourneyBubbleBottomPreferenceKey.self) { bubbleBottomY = $0 }
        }

        @ViewBuilder
        private var dialogContent: some View {
            if let icon = content.icon {
                iconDialogContent(icon: icon)
            } else {
                standardDialogContent
            }
        }

        /// Icon variant (Try-AI): promo-style layout — top icon with centered title/message.
        private func iconDialogContent(icon: OnboardingEndOfJourneyIcon) -> some View {
            VStack {
                icon.image
                    .resizable()
                    .scaledToFit()
                    .frame(width: Metrics.iconSize.width, height: Metrics.iconSize.height)
                OnboardingRebranding.ContextualDaxDialogContent(
                    title: content.title,
                    titleTextAlignment: .center,
                    message: content.message,
                    messageTextAlignment: .center
                ) {
                    buttons
                }
            }
        }

        /// Standard "You've got this!" / privateAIChat: bottom bubble tail, orientation-adaptive rich text.
        private var standardDialogContent: some View {
            OnboardingRebranding.ContextualDaxDialogContent(
                orientation: OnboardingRebranding.ContextualDynamicMetrics.dialogOrientation(horizontalAlignment: .center).build(v: vSizeClass, h: hSizeClass),
                title: AttributedString(content.title),
                message: AttributedString(OnboardingRichTextMessageRenderer.render(content.message))
            ) {
                buttons
            }
        }

        @ViewBuilder
        private var buttons: some View {
            VStack(spacing: Metrics.buttonSpacing) {
                Button(action: { onAction(content.primaryAction) }) {
                    Text(content.primaryCTA)
                }
                // Single-button dialogs keep the current width on iPad / iPhone-landscape; two-button dialogs stay full-width.
                .frame(maxWidth: content.secondaryCTA == nil ? Metrics.buttonMaxWidth.build(v: vSizeClass, h: hSizeClass) : nil)
                .buttonStyle(theme.primaryButtonStyle.style)

                if let secondaryCTA = content.secondaryCTA, let secondaryAction = content.secondaryAction {
                    Button(action: { onAction(secondaryAction) }) {
                        Text(secondaryCTA)
                    }
                    .buttonStyle(theme.secondaryButtonStyle.style)
                }
            }
        }
    }

}

// MARK: - Icon

extension OnboardingEndOfJourneyIcon {
    /// The view owns the mapping from the semantic icon case to its image.
    var image: Image {
        switch self {
        case .duckAI:
            return Image(uiImage: DesignSystemImages.Color.Size96.duckAI)
        }
    }
}

// MARK: - Screen-Bottom Dax Overlay

/// Reports the bubble's bottom edge (global Y) so the overlay can tell whether Dax fits below it.
private struct EndOfJourneyBubbleBottomPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Positions Dax at the screen bottom via global coordinates; re-anchors to the keyboard's
/// top edge when the keyboard is visible so it doesn't get covered. Renders beyond the
/// hosting controller's bounds (which doesn't clip). Hidden when it doesn't fit below the bubble.
struct ScreenBottomDaxOverlay: View {
    let animation: DaxAnimation
    /// Global Y of the bubble's bottom edge (tail included). `0` until measured; Dax stays hidden until then.
    let bubbleBottomY: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var keyboard = KeyboardResponder()

    /// `0` so Dax's bounding box rests directly on the keyboard's top edge.
    private static let keyboardTopPadding: CGFloat = 0
    /// Matches the standard iOS keyboard show/hide curve.
    private static let keyboardFollowAnimation: Animation = .easeInOut(duration: 0.25)

    private var xOffset: CGFloat {
        switch animation.position {
        case .left(_, let xOffset): return xOffset
        default: return 0
        }
    }

    private var bottomPadding: CGFloat {
        switch animation.position {
        case .left(let bottomPadding, _), .right(let bottomPadding, _): return bottomPadding
        case .bottom(_, let yOffset): return yOffset
        case .absolute(_, let y): return y
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let globalFrame = proxy.frame(in: .global)
            let windowHeight: CGFloat = {
                UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .first?
                    .keyWindow?.bounds.height ?? globalFrame.maxY
            }()

            let xCenter = animation.size.width / 2 + xOffset

            // Anchor above the screen bottom by the animation's own bottom padding (same spot as on the
            // linear onboarding steps), or on the keyboard top when visible.
            // `keyboardFrame` is in window coords; convert to local via `globalFrame.minY`.
            let distanceToScreenBottom = windowHeight - globalFrame.maxY
            let screenBottomYCenter = proxy.size.height + distanceToScreenBottom - bottomPadding - animation.size.height / 2

            let yCenter: CGFloat = {
                let keyboardFrame = keyboard.keyboardFrame
                guard keyboardFrame.height > 0 else { return screenBottomYCenter }
                let localKeyboardTop = keyboardFrame.minY - globalFrame.minY
                return localKeyboardTop - Self.keyboardTopPadding - animation.size.height / 2
            }()

            // Hidden when Dax doesn't fit between the bubble and where it stands (e.g. iPad landscape with the keyboard up).
            let fitsBelowBubble = globalFrame.minY + yCenter - animation.size.height / 2 >= bubbleBottomY

            // Two-stage animations (e.g. `.wingLeft`) play only the entrance, up to the midpoint:
            // the second stage is the exit. Reduce Motion freezes on that frame.
            let mode: LottiePlaybackMode = {
                let finalProgress = animation.twoStagesAnimation.map { AnimationProgressTime($0) } ?? 1.0
                if reduceMotion {
                    return .paused(at: .progress(finalProgress))
                }
                return .playing(.toProgress(finalProgress, loopMode: .playOnce))
            }()

            if bubbleBottomY > 0, fitsBelowBubble {
                Lottie.LottieView {
                    try await DotLottieFile.asset(named: animation.animationName)
                }
                .playbackMode(mode)
                .resizable()
                // Stable ID: moving with the keyboard doesn't restart the animation.
                .id(animation.animationName)
                .frame(width: animation.size.width, height: animation.size.height)
                .position(x: xCenter, y: yCenter)
                .animation(reduceMotion ? nil : Self.keyboardFollowAnimation, value: keyboard.keyboardFrame)
            }
        }
        .allowsHitTesting(false)
    }
}

private extension OnboardingRebranding.OnboardingEndOfJourneyDialog {

    enum Metrics {
        static let iconSize = CGSize(width: 96, height: 96)
        static let buttonSpacing: CGFloat = 8
        static let buttonMaxWidth = MetricBuilder<CGFloat?>(default: nil).iPhone(landscape: 170.0).iPad(170.0)
    }

}

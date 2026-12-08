//
//  RedesignedEscapeHatchModuleView.swift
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
import DesignResourcesKit
import DesignResourcesKitIcons

/// The text of a Duck.ai chat, drawn in place of a page screenshot.
struct RedesignedEscapeHatchChatPreview: Equatable {
    let title: String
    let snippet: String
}

/// Redesigned variant of `ReturnToTabCard`.
struct RedesignedEscapeHatchModuleView<MenuContent: View>: View {
    let title: String
    let domain: String?
    let thumbnail: UIImage?
    let chatPreview: RedesignedEscapeHatchChatPreview?
    var favicon: UIImage?
    var faviconDomain: String?
    var onMenuFrameChange: (CGRect) -> Void = { _ in }
    let swipeActionLabel: String
    let onSwipeCommit: () -> Void
    let onTap: () -> Void
    let onShowAllTap: () -> Void
    let tabCount: Int
    let showsReturnToRow: Bool
    @ViewBuilder let menuContent: () -> MenuContent

    @State private var rowHeight: CGFloat = Metrics.thumbnailSize + Metrics.thumbnailShadowRadius * 2
    @StateObject private var tabCountModel: TabCountModel
    @State private var isReturnToSectionFaded: Bool
    @State private var isReturnToSectionCollapsed: Bool

    init(title: String,
         domain: String?,
         thumbnail: UIImage?,
         chatPreview: RedesignedEscapeHatchChatPreview? = nil,
         favicon: UIImage? = nil,
         faviconDomain: String? = nil,
         onMenuFrameChange: @escaping (CGRect) -> Void = { _ in },
         swipeActionLabel: String,
         onSwipeCommit: @escaping () -> Void,
         onTap: @escaping () -> Void,
         onShowAllTap: @escaping () -> Void,
         tabCount: Int,
         showsReturnToRow: Bool = true,
         @ViewBuilder menuContent: @escaping () -> MenuContent) {
        self.title = title
        self.domain = domain
        self.thumbnail = thumbnail
        self.chatPreview = chatPreview
        self.favicon = favicon
        self.faviconDomain = faviconDomain
        self.onMenuFrameChange = onMenuFrameChange
        self.swipeActionLabel = swipeActionLabel
        self.onSwipeCommit = onSwipeCommit
        self.onTap = onTap
        self.onShowAllTap = onShowAllTap
        self.tabCount = tabCount
        self.showsReturnToRow = showsReturnToRow
        self.menuContent = menuContent
        // Seeded up front so the badge shows the number on the first frame.
        _tabCountModel = StateObject(wrappedValue: TabCountModel(count: tabCount))
        _isReturnToSectionFaded = State(initialValue: !showsReturnToRow)
        _isReturnToSectionCollapsed = State(initialValue: !showsReturnToRow)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Collapsing the height, instead of removing the views, clips the closing row in place
            // rather than sliding it over the Show All Tabs row.
            VStack(alignment: .leading, spacing: 0) {
                returnToSection
                separator
            }
            .frame(height: isReturnToSectionCollapsed ? 0 : nil, alignment: .top)
            .clipped()
            .opacity(isReturnToSectionFaded ? 0 : 1)
            .allowsHitTesting(showsReturnToRow)
            .accessibilityHidden(!showsReturnToRow)

            showAllTabsRow
        }
        .onChange(of: showsReturnToRow, perform: updateReturnToSection)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RedesignedNewTabPageModuleBackground()
        }
        // Clips the Return to row while it collapses, so the module morphs into the Show All Tabs row.
        .clipShape(RoundedRectangle(cornerRadius: RedesignedNewTabPageCardBackground.cornerRadius, style: .continuous))
        // Resolves the surface, clip and rows together, so the clip can't outrun the rows it reveals.
        .modifier(FocusedContentGeometryGroup())
    }

    /// Fades the closed tab's row out before the module shrinks, so it never slides over the Show All Tabs row.
    private func updateReturnToSection(isShown: Bool) {
        if isShown {
            withAnimation(Metrics.collapseAnimation) {
                isReturnToSectionCollapsed = false
                isReturnToSectionFaded = false
            }
        } else {
            withAnimation(Metrics.fadeAnimation) {
                isReturnToSectionFaded = true
            }
            withAnimation(Metrics.collapseAnimation.delay(Metrics.collapseDelay)) {
                isReturnToSectionCollapsed = true
            }
        }
    }

    // MARK: - Return to

    private var returnToSection: some View {
        swipeableBodyView
            .padding(Metrics.modulePadding)
    }

    private var separator: some View {
        Rectangle()
            .fill(Color(designSystemColor: .lines))
            .frame(height: Metrics.separatorHeight)
            .padding(.horizontal, Metrics.modulePadding)
    }

    // MARK: - Show All Tabs

    private var showAllTabsRow: some View {
        Button(action: onShowAllTap) {
            HStack(spacing: Metrics.showAllBadgeToLabelSpacing) {
                TabCountBadge(model: tabCountModel)
                    .foregroundColor(Color(designSystemColor: .icons))
                    .modifier(FocusedContentGeometryGroup())
                Text(UserText.escapeHatchShowAllTabs)
                    .daxSubheadRegular()
                    .foregroundColor(Color(designSystemColor: .textPrimary))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(uiImage: DesignSystemImages.Glyphs.Size16.chevronRight)
                    .flipsForRightToLeftLayoutDirection(true)
                    .foregroundColor(Color(designSystemColor: .icons))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Metrics.modulePadding)
            .frame(minHeight: isReturnToSectionCollapsed ? Metrics.showAllOnlyRowHeight : Metrics.showAllRowHeight)
            .contentShape(Rectangle())
            // Moves the row as one unit while the module collapses, so its text can't settle ahead of its icons.
            .modifier(FocusedContentGeometryGroup())
        }
        .buttonStyle(.plain)
        .onChange(of: tabCount) { newValue in
            // Animated like the collapse, so the badge doesn't jump ahead of the row while it moves.
            withAnimation(Metrics.collapseAnimation) {
                tabCountModel.count = newValue
            }
        }
        .accessibilityIdentifier("NewTabPage.escapeHatch.showAll")
    }

    // MARK: - Body

    private var swipeableBodyView: some View {
        SwipeActionView(onCommit: onSwipeCommit) {
            bodyView
                // Keeps the thumbnail shadow inside the swipe clip, so it isn't cut on the leading edge only.
                .padding(Metrics.thumbnailShadowRadius)
                // Include the gaps between the thumbnail, text and menu in the cell's drag target.
                .contentShape(Rectangle())
                .fixedSize(horizontal: false, vertical: true)
                .onFrameUpdate(in: .local, using: RedesignedEscapeHatchRowFrameKey.self) { frame in
                    // Hosting views can report an empty frame during measurement. Never let that
                    // collapse the swipe container, or its clipped content cannot recover its height.
                    guard frame.height.isFinite, frame.height > 0 else { return }
                    rowHeight = max(Metrics.thumbnailSize + Metrics.thumbnailShadowRadius * 2, frame.height)
                }
        } actions: {
            ZStack {
                Color(designSystemColor: .destructivePrimary)
                Text(swipeActionLabel)
                    .daxSubheadRegular()
                    .foregroundColor(Color(designSystemColor: .destructiveContentPrimary))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, Metrics.modulePadding)
            }
        }
        .frame(height: rowHeight)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.thumbnailCornerRadius, style: .continuous))
        .padding(-Metrics.thumbnailShadowRadius)
    }

    private var bodyView: some View {
        HStack(spacing: Metrics.bodySpacing) {
            Button(action: onTap) {
                HStack(spacing: Metrics.bodySpacing) {
                    thumbnailView
                    tabDetailsView
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(accessibilityLabel))
            .accessibilityHint(Text(UserText.escapeHatchAccessibilityHint))
            .accessibilityIdentifier("NewTabPage.escapeHatch.card")
            .accessibilityAction(named: Text(swipeActionLabel), onSwipeCommit)

            menuView
        }
    }

    /// A small tab card: the preview inset in a framed rounded square, with the favicon in its corner.
    private var thumbnailView: some View {
        let frameShape = RoundedRectangle(cornerRadius: Metrics.thumbnailCornerRadius, style: .continuous)
        let previewShape = RoundedRectangle(cornerRadius: Metrics.thumbnailCornerRadius - Metrics.thumbnailFrameWidth,
                                            style: .continuous)
        let previewSize = Metrics.thumbnailSize - Metrics.thumbnailFrameWidth * 2
        return thumbnailPreview
            .frame(width: previewSize, height: previewSize, alignment: .top)
            .clipShape(previewShape)
            .padding(Metrics.thumbnailFrameWidth)
            .background(frameShape.fill(Color(designSystemColor: .surfaceTertiary)))
            .shadow(color: Color(designSystemColor: .shadowTertiary), radius: Metrics.thumbnailShadowRadius)
            .overlay(alignment: .bottomLeading) {
                if showsCornerFavicon {
                    faviconView(size: Metrics.faviconSize)
                        // Lifts the favicon off the preview behind it.
                        .shadow(color: Color(designSystemColor: .shadowTertiary), radius: Metrics.faviconShadowRadius)
                        .padding(Metrics.thumbnailFaviconInset)
                }
            }
            .accessibilityHidden(true)
    }

    private var showsCornerFavicon: Bool {
        thumbnail != nil || chatPreview != nil
    }

    @ViewBuilder
    private var thumbnailPreview: some View {
        if let thumbnail {
            Image(uiImage: thumbnail)
                .resizable()
                // Shows the top of the page, like a tab switcher preview.
                .aspectRatio(contentMode: .fill)
        } else if let chatPreview {
            chatPreviewView(chatPreview)
        } else {
            Color(designSystemColor: .controlsFillPrimary)
                .overlay {
                    faviconView(size: Metrics.placeholderIconSize)
                }
        }
    }

    private func chatPreviewView(_ preview: RedesignedEscapeHatchChatPreview) -> some View {
        VStack(alignment: .leading, spacing: Metrics.chatPreviewSpacing) {
            Text(preview.title)
                .font(.system(size: Metrics.chatPreviewTitleFontSize, weight: .semibold))
                .foregroundColor(Color(designSystemColor: .textPrimary))
                .lineLimit(2)
            Text((try? AttributedString(markdown: preview.snippet)) ?? AttributedString(preview.snippet))
                .font(.system(size: Metrics.chatPreviewSnippetFontSize))
                .foregroundColor(Color(designSystemColor: .textSecondary))
        }
        .padding(Metrics.chatPreviewPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(designSystemColor: .surfaceTertiary))
    }

    @ViewBuilder
    private func faviconView(size: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.faviconCornerRadius, style: .continuous)
        if let favicon {
            Image(uiImage: favicon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(shape)
        } else if let faviconDomain = faviconDomain ?? domain {
            DomainFaviconView(domain: faviconDomain)
                .id(faviconDomain)
                .frame(width: size, height: size)
                .clipShape(shape)
        }
    }

    private var tabDetailsView: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(UserText.escapeHatchRedesignedReturnToLabel)
                .daxCaption()
                .foregroundColor(Color(designSystemColor: .textSecondary))
                .lineLimit(1)

            Text(title)
                .daxSubheadSemibold()
                .foregroundColor(Color(designSystemColor: .textPrimary))
                .lineLimit(Metrics.titleLineLimit)
                .multilineTextAlignment(.leading)

            Color.clear.frame(height: Metrics.titleToCaptionMinimumSpacing)

            captionView
        }
        .padding(.top, Metrics.tabDetailsTopPadding)
        .padding(.bottom, Metrics.tabDetailsBottomPadding)
        .frame(maxWidth: .infinity, minHeight: Metrics.thumbnailSize, alignment: .leading)
    }

    private var captionView: some View {
        Text(verbatim: domain ?? "")
            .daxCaption()
            .foregroundColor(Color(designSystemColor: .textSecondary))
            .lineLimit(1)
            .frame(minHeight: Metrics.captionHeight)
    }

    private var accessibilityLabel: String {
        guard let domain else {
            return String(format: UserText.escapeHatchReturnToAccessibilityLabelFormat, title)
        }
        return String(format: UserText.escapeHatchReturnToWithSubtitleAccessibilityLabelFormat, title, domain)
    }

    private var menuView: some View {
        Menu {
            menuContent()
        } label: {
            Image(uiImage: DesignSystemImages.Glyphs.Size24.menuDotsHorizontal)
                .foregroundColor(Color(designSystemColor: .icons))
                .frame(width: Metrics.menuButtonSize, height: Metrics.menuButtonSize)
                .contentShape(Circle())
        }
        .accessibilityLabel(Text(UserText.escapeHatchMoreButtonAccessibilityLabel))
        .accessibilityIdentifier("NewTabPage.escapeHatch.moreButton")
        .onFrameUpdate(in: .global, using: RedesignedEscapeHatchMenuFrameKey.self, perform: onMenuFrameChange)
    }
}

private struct RedesignedEscapeHatchRowFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

private struct RedesignedEscapeHatchMenuFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

private enum Metrics {
    static let modulePadding: CGFloat = 12

    static let separatorHeight: CGFloat = 1
    static let showAllBadgeToLabelSpacing: CGFloat = 8
    static let showAllRowHeight: CGFloat = 44
    static let showAllOnlyRowHeight: CGFloat = 48
    static let fadeAnimation = Animation.easeOut(duration: 0.1)
    static let collapseAnimation = Animation.easeInOut(duration: 0.225)
    static let collapseDelay: Double = 0.075

    static let bodySpacing: CGFloat = 12
    static let thumbnailSize: CGFloat = 56
    static let thumbnailCornerRadius: CGFloat = 12
    static let thumbnailFrameWidth: CGFloat = 2
    static let thumbnailShadowRadius: CGFloat = 2
    static let thumbnailFaviconInset: CGFloat = 4
    static let chatPreviewPadding: CGFloat = 4
    static let chatPreviewSpacing: CGFloat = 2
    static let chatPreviewTitleFontSize: CGFloat = 6
    static let chatPreviewSnippetFontSize: CGFloat = 5
    static let faviconSize: CGFloat = 16
    static let placeholderIconSize: CGFloat = 24
    static let faviconCornerRadius: CGFloat = 4
    static let faviconShadowRadius: CGFloat = 2
    static let titleLineLimit = 1
    static let titleToCaptionMinimumSpacing: CGFloat = 2
    static let tabDetailsTopPadding: CGFloat = 2
    static let tabDetailsBottomPadding: CGFloat = 2
    static let captionHeight: CGFloat = 16
    static let menuButtonSize: CGFloat = 44
}

// MARK: - Previews

#if DEBUG

#Preview("Return to module") {
    RedesignedEscapeHatchModuleView(title: "The BEST Chicken Marinade (For Grilling or Baking) | Mom On Timeout",
                                    domain: "recipesite.com",
                                    thumbnail: nil,
                                    swipeActionLabel: UserText.escapeHatchSwipeActionCloseTab,
                                    onSwipeCommit: {},
                                    onTap: {},
                                    onShowAllTap: {},
                                    tabCount: 9) {
        Button("Return to Tab") {}
        Button("Close Tab", role: .destructive) {}
    }
    .padding(16)
}

#Preview("Return to module - Duck.ai chat") {
    RedesignedEscapeHatchModuleView(title: "How big is an elephant?",
                                    domain: "Duck.ai",
                                    thumbnail: nil,
                                    chatPreview: RedesignedEscapeHatchChatPreview(
                                        title: "How big is an elephant?",
                                        snippet: "African elephants are the largest land animals, standing up to 4 meters tall at the shoulder."),
                                    favicon: DesignSystemImages.Color.Size24.duckAI,
                                    swipeActionLabel: UserText.escapeHatchSwipeActionCloseTab,
                                    onSwipeCommit: {},
                                    onTap: {},
                                    onShowAllTap: {},
                                    tabCount: 2) {
        Button("Return to Tab") {}
    }
    .padding(16)
}

#Preview("Return to module - Show All Tabs only") {
    RedesignedEscapeHatchModuleView(title: "Good Dog Name Ideas",
                                    domain: nil,
                                    thumbnail: nil,
                                    swipeActionLabel: UserText.escapeHatchSwipeActionCloseTab,
                                    onSwipeCommit: {},
                                    onTap: {},
                                    onShowAllTap: {},
                                    tabCount: 3,
                                    showsReturnToRow: false) {
        Button("Return to Tab") {}
    }
    .padding(16)
}

#Preview("Return to module - close transition") {
    struct CloseTransitionPreview: View {
        @State private var showsReturnToRow = true
        @State private var tabCount = 4

        var body: some View {
            VStack(spacing: 24) {
                RedesignedEscapeHatchModuleView(title: "Apple",
                                                domain: "apple.com",
                                                thumbnail: nil,
                                                swipeActionLabel: UserText.escapeHatchSwipeActionCloseTab,
                                                onSwipeCommit: closeTab,
                                                onTap: {},
                                                onShowAllTap: {},
                                                tabCount: tabCount,
                                                showsReturnToRow: showsReturnToRow) {
                    Button("Close Tab", role: .destructive, action: closeTab)
                }
                Button(showsReturnToRow ? "Close Tab" : "Reset", action: toggle)
                Spacer()
            }
            .padding(16)
        }

        private func toggle() {
            if showsReturnToRow {
                closeTab()
            } else {
                showsReturnToRow = true
                tabCount = 4
            }
        }

        private func closeTab() {
            showsReturnToRow = false
            tabCount -= 1
        }
    }

    return CloseTransitionPreview()
}

#Preview("Return to module - short title, no domain") {
    RedesignedEscapeHatchModuleView(title: "Good Dog Name Ideas",
                                    domain: nil,
                                    thumbnail: nil,
                                    swipeActionLabel: UserText.escapeHatchSwipeActionCloseTab,
                                    onSwipeCommit: {},
                                    onTap: {},
                                    onShowAllTap: {},
                                    tabCount: 9) {
        Button("Return to Tab") {}
    }
    .padding(16)
}

#endif

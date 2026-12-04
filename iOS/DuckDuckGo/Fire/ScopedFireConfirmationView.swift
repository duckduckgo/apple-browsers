//
//  ScopedFireConfirmationView.swift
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
import Core
import DuckUI
import Lottie
import MetricBuilder

struct ScopedFireConfirmationView: View {
    
    @ObservedObject var viewModel: ScopedFireConfirmationViewModel
    @State private var isAnimating = false
    @AppStorage(SlideToDeleteVariant.preferenceKey) private var slideVariant = SlideToDeleteVariant.defaultValue
    @AppStorage(SlideToDeleteStyle.preferenceKey) private var slideStyle = SlideToDeleteStyle.defaultValue

    /// Presenting context's size class; the built-in one reports `.compact` inside a popover even on a wide iPad.
    @Environment(\.presentationHorizontalSizeClass) private var presentationSizeClass

    init(viewModel: ScopedFireConfirmationViewModel) {
        self.viewModel = viewModel
    }

    private var contentPadding: EdgeInsets {
        var padding = presentationSizeClass == .compact ? Constants.sheetViewPadding : Constants.popoverViewPadding
        if viewModel.buttons.contains(where: { $0.style == .slide }) {
            padding.bottom = 48
        }
        return padding
    }
    
    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView {
                contentView
                    .padding(contentPadding)
            }
            .modifier(ScrollBounceBehaviorModifier())
            HStack(spacing: Constants.toolbarButtonSpacing) {
                if let onOpenSettings = viewModel.onOpenSettings {
                    settingsButton(action: onOpenSettings)
                }
                closeButton
            }
            .padding(16)
        }
        .background(Color(designSystemColor: .backgroundTertiary))
    }
    
    private var contentView: some View {
        VStack(spacing: Constants.mainSectionSpacing) {
            headerSection
            scopeButtons
        }
    }
    
    private var closeButton: some View {
        Button(action: viewModel.cancel) {
            Image(uiImage: DesignSystemImages.Glyphs.Size24.close)
        }
        .buttonStyle(ToolbarButtonStyle(isClose: true))
        .accessibilityIdentifier("Fire.Confirmation.Button.Close")
    }
    
    /// Draws the settings button's icon inline where the chats notice has its `%@` placeholder.
    private func subtitleText(_ subtitle: String) -> Text {
        // Only the chats notice: other subtitles can hold user text, such as a chat title, with a literal `%@`.
        guard subtitle == UserText.scopedFireConfirmationChatsNotDeletedHint else { return Text(subtitle) }
        let parts = subtitle.components(separatedBy: "%@")
        guard parts.count == 2 else { return Text(subtitle) }
        let icon = Text(Image(uiImage: DesignSystemImages.Glyphs.Size16.options).renderingMode(.template))
            .foregroundColor(Color(designSystemColor: .textSecondary))
            .baselineOffset(-3)
        // Non-breaking spaces keep the icon on the same line as the words next to it.
        let prefix = parts[0].hasSuffix(" ") ? String(parts[0].dropLast()) + "\u{00A0}" : parts[0]
        let suffix = parts[1].hasPrefix(" ") ? "\u{00A0}" + String(parts[1].dropFirst()) : parts[1]
        return Text(prefix) + icon + Text(suffix)
    }

    private func settingsButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(uiImage: DesignSystemImages.Glyphs.Size24.options)
        }
        .buttonStyle(ToolbarButtonStyle(isClose: false))
        .accessibilityLabel(UserText.scopedFireConfirmationSettingsButton)
        .accessibilityIdentifier("Fire.Confirmation.Button.Settings")
    }

    /// 44pt circle like default iOS buttons. On iOS 26+ the close button adopts the native glass look;
    /// earlier versions keep the filled circle. The settings button has no resting background so close stays first in the hierarchy.
    private struct ToolbarButtonStyle: ButtonStyle {
        let isClose: Bool
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        func makeBody(configuration: Configuration) -> some View {
            background(for: configuration)
                .contentShape(Circle())
        }

        @ViewBuilder
        private func background(for configuration: Configuration) -> some View {
            if #available(iOS 26.0, *), isClose, !reduceTransparency {
                label(configuration, color: .icons)
                    .glassEffect(.regular.interactive(), in: Circle())
            } else {
                label(configuration, color: .iconsSecondary)
                    .background(backgroundColor(isPressed: configuration.isPressed), in: Circle())
            }
        }

        private func label(_ configuration: Configuration, color: DesignSystemColor) -> some View {
            configuration.label
                .foregroundColor(Color(designSystemColor: color))
                .frame(width: Constants.toolbarButtonSize, height: Constants.toolbarButtonSize)
        }

        private func backgroundColor(isPressed: Bool) -> Color {
            if isPressed { return Color(designSystemColor: .controlsFillTertiary) }
            return isClose ? Color(designSystemColor: .controlsFillPrimary) : .clear
        }
    }

    private var headerSection: some View {
        VStack(spacing: SheetMetrics.contentSpacing) {
            if viewModel.showAnimation {
                animation
            }

            VStack(spacing: SheetMetrics.headerSpacing) {
                Text(viewModel.headerTitle)
                    .daxTitle3()
                    .foregroundColor(Color(designSystemColor: .textPrimary))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle = viewModel.subtitle {
                    subtitleText(subtitle)
                        .daxSubheadRegular()
                        .foregroundColor(Color(designSystemColor: .textSecondary))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(viewModel.subtitleAccessibilityLabel ?? subtitle)
                }
            }
        }
        .padding(viewModel.showAnimation ? Constants.headerSectionPadding : Constants.headerSectionPaddingNoAnimation)
    }
    
    /// Scope selection buttons
    private var scopeButtons: some View {
        VStack(spacing: Constants.buttonSpacing) {
            ForEach(viewModel.buttons.indices, id: \.self) { index in
                let button = viewModel.buttons[index]
                if button.style == .slide {
                    SlideToDeleteControl(title: button.title, variant: slideVariant, style: slideStyle, action: button.action)
                        .accessibilityIdentifier(button.accessibilityIdentifier)
                } else {
                    Button(action: button.action) {
                        Text(button.title)
                    }
                    .modifier(DestructiveButtonModifier(style: button.style))
                    .accessibilityIdentifier(button.accessibilityIdentifier)
                }
            }
        }
    }
    
    @ViewBuilder
    private var animation: some View {
        Lottie.LottieView { try await DotLottieFile.asset(named: "fire-icon") }
            .playbackMode(isAnimating ? .playing(.fromProgress(0, toProgress: 1, loopMode: .playOnce)) : .paused(at: .progress(0)))
            .resizable()
            .frame(width: Constants.headerIconSize, height: Constants.headerIconSize)
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + Constants.animationDelay) {
                    isAnimating = true
                }
            }
    }
    
}

private struct DestructiveButtonModifier: ViewModifier {
    let style: ScopedFireConfirmationViewModel.FireConfirmationButton.Style

    func body(content: Content) -> some View {
        switch style {
        case .primary:
            content.buttonStyle(PrimaryDestructiveButtonStyle())
        case .secondary:
            content.buttonStyle(SecondaryDestructiveButtonStyle())
        case .secondaryNeutral:
            content.buttonStyle(SecondaryFillButtonStyle())
        case .slide:
            content
        }
    }
}

/// Carries the presenting context's size class across the UIKit presentation boundary. Injected by `FireConfirmationPresenter`.
private struct PresentationHorizontalSizeClassKey: EnvironmentKey {
    static let defaultValue: UserInterfaceSizeClass? = nil
}

extension EnvironmentValues {
    var presentationHorizontalSizeClass: UserInterfaceSizeClass? {
        get {
            self[PresentationHorizontalSizeClassKey.self]
        }
        set {
            self[PresentationHorizontalSizeClassKey.self] = newValue
        }
    }
}

private extension ScopedFireConfirmationView {
    enum Constants {
        static let sheetViewPadding: EdgeInsets = .init(top: 24, leading: 24, bottom: 24, trailing: 24)
        static let popoverViewPadding: EdgeInsets = .init(top: 24, leading: 24, bottom: 24, trailing: 24)
        static let mainSectionSpacing: CGFloat = 16
        static let buttonSpacing: CGFloat = 16
        static let headerSectionPadding: EdgeInsets = .init(top: 24, leading: 0, bottom: 16, trailing: 0)
        static let headerSectionPaddingNoAnimation: EdgeInsets = .init(top: 52, leading: 0, bottom: 16, trailing: 0)
        static let headerIconSize: CGFloat = 96
        static let closeButtonPadding: CGFloat = 8
        static let toolbarButtonSize: CGFloat = 44
        static let toolbarButtonSpacing: CGFloat = 10
        static let animationDelay: Double = 0.5
    }
}

#if DEBUG
private struct PreviewDataClearingCapability: DataClearingCapable {
    var isFireButtonRefinementsEnabled: Bool { false }
}

private final class PreviewDownloadManager: DownloadManaging {
    var downloadList: Set<Download> { [] }
    var downloadsDirectoryFiles: [URL] { [] }
    func cancelDownload(_ download: Download) {}
    func cancelAllDownloads() {}
    func markAllDownloadsSeen() {}
    func startMonitoringDownloadsDirectoryChanges() {}
    func stopMonitoringDownloadsDirectoryChanges() {}
}

#Preview {
    // Lightweight dependencies so the preview avoids the app-group-backed shared providers.
    ScopedFireConfirmationView(
        viewModel: ScopedFireConfirmationViewModel(
            tabViewModel: nil,
            source: .tabSwitcher,
            fireContext: .singleTab,
            downloadManager: PreviewDownloadManager(),
            appSettings: AppUserDefaults(),
            dataClearingCapability: PreviewDataClearingCapability(),
            browsingMode: .normal,
            onConfirm: { _ in },
            onCancel: {}
        )
    )
}
#endif

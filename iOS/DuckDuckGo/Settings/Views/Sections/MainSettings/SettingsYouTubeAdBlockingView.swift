//
//  SettingsYouTubeAdBlockingView.swift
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

import BrowserServicesKit
import AppEnvironment
import AppTelemetry
import SwiftUI
import DesignResourcesKit
import DesignResourcesKitIcons
import DuckUI
import PixelKit

struct SettingsYouTubeAdBlockingView: View {

    /// The ContingencyMessageView may be redrawn multiple times in the onAppear method if the user scrolls it outside the list bounds.
    /// This property ensures that the associated action is only triggered once per viewing session, preventing redundant executions.
    @State private var hasFiredSettingsDisplayedPixel = false

    @State private var showDuckPlayer = false

    @EnvironmentObject var viewModel: SettingsViewModel

    var description: SettingsDescription {
        SettingsDescription(imageName: "SettingsAdBlockingHero",
                            title: UserText.youTubeAdBlockingTitle,
                            status: .alwaysOn,
                            explanation: "\(UserText.adBlockingDescription) [\(UserText.learnMore)](\(Self.adBlockingHelpURLString))")
    }

    var body: some View {
        List {
            SettingsDescriptionView(content: description)
                .listRowBackground(Color.clear)

            if viewModel.shouldDisplayDuckPlayerContingencyMessage {
                Section {
                    ContingencyMessageView {
                        viewModel.openDuckPlayerContingencyMessageSite()
                    }.onAppear {
                        if !hasFiredSettingsDisplayedPixel {
                            PixelKit.fire(Pixel.Event.duckPlayerContingencySettingsDisplayed)
                            hasFiredSettingsDisplayedPixel = true
                        }
                    }
                }
            }

            if !viewModel.shouldDisplayDuckPlayerContingencyMessage {
                if viewModel.isYouTubeAdBlockingRemotelyDisabled {
                    Section(header: Text(UserText.adBlockingYouTubeSectionHeader)) {
                        remotelyDisabledRow
                            .listRowBackground(Color(designSystemColor: .surfaceTertiary))
                    }
                } else if viewModel.isYouTubeAdBlockingDisclosureHidden {
                    Section(header: Text(UserText.adBlockingYouTubeSectionHeader)) {
                        adBlockingToggleCell
                    }
                } else {
                    Section(header: Text(UserText.adBlockingYouTubeSectionHeader),
                            footer: Text(footerAttributedString)) {
                        adBlockingToggleCell
                    }
                }
            }

            if viewModel.isSegmentSkipAvailable {
                Section(footer: Text(segmentSkipFooter)) {
                    SettingsPickerCellView(label: UserText.segmentSkipTitle,
                                           options: SegmentSkipSetting.allCases,
                                           selectedOption: viewModel.segmentSkipSetting,
                                           onOpen: viewModel.segmentSkipPickerOpened)
                }
            }

            Section(footer: Text(UserText.duckPlayerEnableFooter)) {
                NavigationLink(
                    destination: SettingsDuckPlayerView().environmentObject(viewModel),
                    isActive: $showDuckPlayer
                ) {
                    SettingsCellView(label: UserText.duckPlayerFeatureName)
                }
                .listRowBackground(Color(designSystemColor: .surfaceTertiary))
                .disabled(viewModel.shouldDisplayDuckPlayerContingencyMessage)
                .accessibilityIdentifier("Settings.DuckPlayer.Entry")
            }
        }
        .applySettingsListModifiers(title: UserText.youTubeAdBlockingTitle,
                                    displayMode: .inline,
                                    viewModel: viewModel)
        .onAppear {
            PixelKit.fire(Pixel.Event.webExtensionAdBlockingSettingsOpen,
                          frequency: .dailyAndStandard)
        }
        .onFirstAppear {
            if viewModel.deepLinkTarget == .duckPlayer,
               !viewModel.shouldDisplayDuckPlayerContingencyMessage {
                DispatchQueue.main.async {
                    showDuckPlayer = true
                }
            }
        }
    }

    private var adBlockingToggleCell: some View {
        SettingsCellView(
            label: UserText.youTubeAdBlockingToggle,
            subtitle: viewModel.isYouTubeAdBlockingDisabledUntilRelaunch ? UserText.youTubeAdBlockingDisabledUntilRelaunch : nil,
            accessory: .toggle(isOn: viewModel.youTubeAdBlockingEnabled)
        )
    }

    private var remotelyDisabledRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(uiImage: DesignSystemImages.Color.Size24.exclamationMedium)
            VStack(alignment: .leading, spacing: 4) {
                Text(UserText.youTubeAdBlockingToggle)
                    .daxHeadline()
                    .foregroundColor(Color(designSystemColor: .textPrimary))
                Text(UserText.youTubeAdBlockingUnavailableMessage)
                    .daxFootnoteRegular()
                    .foregroundColor(Color(designSystemColor: .textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    private static let adBlockingHelpURLString = "ddgQuickLink://duckduckgo.com/duckduckgo-help-pages/ad-blocking"
    private static let youTubeAdBlockingLearnMoreURL = URL(string: "ddgQuickLink://duckduckgo.com/duckduckgo-help-pages/privacy/detecting-ad-blocking-interference-anonymously")
    private static let segmentSkipLearnMoreURL = URL(string: "ddgQuickLink://duckduckgo.com/duckduckgo-help-pages/privacy/detecting-ad-blocking-interference-anonymously#sponsored-content")

    /// The analytics disclaimer and its Learn More link show only while turning the feature on would grant consent.
    private var segmentSkipFooter: AttributedString {
        guard viewModel.isSegmentSkipDisclaimerVisible else { return AttributedString(UserText.segmentSkipDescription) }
        return Self.appendingLearnMoreLink(to: "\(UserText.segmentSkipDescription)\n\n\(UserText.segmentSkipDisclaimer)",
                                           url: Self.segmentSkipLearnMoreURL)
    }

    private var footerAttributedString: AttributedString {
        Self.appendingLearnMoreLink(to: UserText.youTubeAdBlockingToggleFooter, url: Self.youTubeAdBlockingLearnMoreURL)
    }

    private static func appendingLearnMoreLink(to text: String, url: URL?) -> AttributedString {
        var base = AttributedString(text)
        base.append(AttributedString(" "))
        var link = AttributedString(UserText.youTubeAdBlockingLearnMoreButton)
        link.foregroundColor = Color(designSystemColor: .accentPrimary)
        link.link = url
        base.append(link)
        return base
    }
}

extension SegmentSkipSetting: @retroactive CustomStringConvertible {
    public var description: String {
        switch self {
        case .always: UserText.segmentSkipOptionAlways
        case .askToSkip: UserText.segmentSkipOptionAskToSkip
        case .off: UserText.segmentSkipOptionNever
        }
    }
}

private struct ContingencyMessageView: View {
    let buttonCallback: () -> Void

    private enum Copy {
        static let title: String = UserText.duckPlayerContingencyMessageTitle
        static let message: String = UserText.duckPlayerContingencyMessageBody
        static let buttonTitle: String = UserText.duckPlayerContingencyMessageCTA
    }
    private enum Constants {
        static let imageName: String = "WarningYoutube"
        static let imageSize: CGSize = CGSize(width: 48, height: 48)
        static let buttonCornerRadius: CGFloat = 8.0
    }

    var body: some View {
        VStack(alignment: .center, spacing: 8) {
            Image(Constants.imageName)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: Constants.imageSize.width, height: Constants.imageSize.height)
                .padding(.bottom, 8)

            Text(Copy.title)
                .daxHeadline()
                .foregroundColor(Color(designSystemColor: .textPrimary))

            Text(Copy.message)
                .daxBodyRegular()
                .multilineTextAlignment(.center)
                .lineLimit(nil)
                .foregroundColor(Color(designSystemColor: .textPrimary))

            Button {
                buttonCallback()
            } label: {
                Text(Copy.buttonTitle)
                    .bold()
            }
            .buttonStyle(SecondaryFillButtonStyle(compact: true, fullWidth: false))
            .padding(10)
        }
    }
}

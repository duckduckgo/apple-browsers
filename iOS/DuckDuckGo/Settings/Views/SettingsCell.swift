//
//  SettingsCell.swift
//  DuckDuckGo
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

import SwiftUI
import DesignResourcesKit
import DesignResourcesKitIcons
import UIComponents

struct SettingsCellComponents {
    static var chevron: some View {
        Image(systemName: "chevron.forward")
            .font(Font.system(.footnote).weight(.bold))
            // Bypasses the design system to match the system chevron color
            .foregroundColor(Color(UIColor.tertiaryLabel))
    }
    static var link: some View {
        Image(uiImage: DesignSystemImages.Glyphs.Size16.openIn)
            .font(Font.system(.footnote).weight(.bold))
            .foregroundColor(Color(designSystemColor: .iconsSecondary))
    }
}

/// Encapsulates a View representing a Cell with different configurations
struct SettingsCellView: View, Identifiable {

    enum Accessory {
        case none
        case rightDetail(String)
        case toggle(isOn: Binding<Bool>)
        case image(Image)
        case custom(AnyView)
    }

    var label: String
    var subtitle: String?
    var renderSubtitleAsMarkdown: Bool = false
    var image: Image?
    var action: () -> Void = {}
    var enabled: Bool = true
    var accessory: Accessory
    var accessoryAccessibilityIdentifier: String
    var statusIndicator: StatusIndicatorView?
    var disclosureIndicator: Bool
    var webLinkIndicator: Bool
    var id: UUID = UUID()
    var isButton: Bool
    var isGreyedOut: Bool
    var optionalBadgeText: String?
    var shouldShowWinBackOffer: Bool = false

    /// Initializes a `SettingsCellView` with the specified label and accessory.
    ///
    /// Use this initializer for standard cell types that require a label.
    /// - Parameters:
    ///   - label: The text to display in the cell.
    ///   - subtitle: Displayed below title (if present)
    ///   - image: Image displayed to the left of label
    ///   - action: The closure to execute when the view is tapped. (If not embedded in a NavigationLink)
    ///   - accessory: The type of cell to display. Excludes the custom cell type.
    ///   - enabled: A Boolean value that determines whether the cell is enabled.
    ///   - disclosureIndicator: Forces Adds a disclosure indicator on the right (chevron)
    ///   - webLinkIndicator: Adds a link indicator on the right
    ///   - isButton: Disables the tap actions on the cell if true
    ///   - optionalBadgeText: If non nil displays badges next to the item for feature discovery with the specified text
    ///   - renderSubtitleAsMarkdown: When true, the subtitle is parsed as Markdown so links are tappable and tinted with the accent color.
    init(label: String, subtitle: String? = nil, renderSubtitleAsMarkdown: Bool = false, image: Image? = nil, action: @escaping () -> Void = {}, accessory: Accessory = .none, accessoryAccessibilityIdentifier: String = "", enabled: Bool = true, statusIndicator: StatusIndicatorView? = nil, disclosureIndicator: Bool = false, webLinkIndicator: Bool = false, isButton: Bool = false, isGreyedOut: Bool = false, optionalBadgeText: String? = nil, shouldShowWinBackOffer: Bool = false) {
        self.label = label
        self.subtitle = subtitle
        self.renderSubtitleAsMarkdown = renderSubtitleAsMarkdown
        self.image = image
        self.action = action
        self.enabled = enabled
        self.accessory = accessory
        self.accessoryAccessibilityIdentifier = accessoryAccessibilityIdentifier
        self.statusIndicator = statusIndicator
        self.disclosureIndicator = disclosureIndicator
        self.webLinkIndicator = webLinkIndicator
        self.isButton = isButton
        self.isGreyedOut = isGreyedOut
        self.optionalBadgeText = optionalBadgeText
        self.shouldShowWinBackOffer = shouldShowWinBackOffer
    }

    /// Initializes a `SettingsCellView` for custom content.
    ///
    /// Use this initializer for creating a cell that displays custom content.
    /// This initializer does not require a label, as the content is entirely custom.
    /// - Parameters:
    ///   - action: The closure to execute when the view is tapped. (If not embedded in a NavigationLink)
    ///   - customView: A closure that returns the custom view (`AnyView`) to be displayed in the cell.
    ///   - enabled: A Boolean value that determines whether the cell is enabled.
    init(action: @escaping () -> Void = {}, @ViewBuilder customView: () -> AnyView, enabled: Bool = true, isButton: Bool = false) {
        self.label = "" // Not used for custom cell
        self.action = action
        self.enabled = enabled
        self.accessory = .custom(customView())
        self.disclosureIndicator = false
        self.webLinkIndicator = false
        self.isButton = isButton
        self.isGreyedOut = false
        self.shouldShowWinBackOffer = false
        self.accessoryAccessibilityIdentifier = ""
    }

    var body: some View {
        Group {
            if isButton {
                Button(action: action) {
                    cellContent
                        .disabled(!enabled)
                }
                .contentShape(Rectangle())
            } else {
                Button {
                    // No-op
                } label: {
                    cellContent
                }
                .contentShape(Rectangle())
            }
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color(designSystemColor: .surfaceTertiary))
    }

    private var cellContent: some View {
        defaultView
    }

    private var defaultView: some View {
        Group {
            HStack(alignment: .center) {
                HStack(alignment: .center) {
                    HStack(alignment: .top) {
                        // Image
                        if let image {
                            if isGreyedOut {
                                image
                                    .padding(.top, -2)
                                    .saturation(0)
                                    .opacity(0.5)
                            } else {
                                image
                                    .padding(.top, -2)
                            }
                        }
                        VStack(alignment: .leading) {
                            HStack(alignment: .top) {
                                // Title
                                Text(label)
                                    .daxBodyRegular()
                                    .foregroundColor(Color(designSystemColor: isGreyedOut == true ? .textSecondary : .textPrimary))
                                badgeView()
                            }
                            // Subtitle
                            if let subtitleText = subtitle {
                                Group {
                                    if renderSubtitleAsMarkdown {
                                        Text(LocalizedStringKey(subtitleText))
                                            .tint(Color(designSystemColor: .accentPrimary))
                                    } else {
                                        Text(subtitleText)
                                    }
                                }
                                .daxFootnoteRegular()
                                .foregroundColor(Color(designSystemColor: .textSecondary))
                            }
                        }.fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(0.7)
                    }.scaledToFit()
                }

                Spacer(minLength: 8)

                accessoryView()

                if let statusIndicator {
                    statusIndicator.fixedSize()
                }
                if disclosureIndicator {
                    SettingsCellComponents.chevron
                }
                if webLinkIndicator {
                    SettingsCellComponents.link
                }
            }.padding(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
        }.contentShape(Rectangle())
    }
    
    @ViewBuilder
    private func badgeView() -> some View {
        if shouldShowWinBackOffer {
            BadgeView(text: UserText.winBackCampaignMenuBadgeText)
        } else if let optionalBadgeText {
            BadgeView(text: optionalBadgeText)
        } else {
            EmptyView()
        }
    }

    @ViewBuilder
    private func accessoryView() -> some View {
        switch accessory {
        case .none:
            EmptyView()
        case .rightDetail(let value):
            Text(value)
                .daxSubheadRegular()
                .foregroundColor(Color(designSystemColor: .textSecondary))
                .layoutPriority(1)
        case .toggle(let isOn):
            Toggle("", isOn: isOn)
                .toggleStyle(SwitchToggleStyle(tint: Color(designSystemColor: .accentPrimary)))
                .fixedSize()
                .accessibilityIdentifier(accessoryAccessibilityIdentifier)
        case .image(let image):
            if isGreyedOut {
                image
                    .saturation(0)
                    .opacity(0.5)
            } else {
                image
            }
        case .custom(let customView):
            customView
        }
    }
}
//

/// Encapsulates a Picker with options derived from a generic type that conforms to CustomStringConvertible.
struct SettingsPickerCellView<T: Hashable & CustomStringConvertible>: View {

    let label: String
    let subtitle: String?
    let renderSubtitleAsMarkdown: Bool
    let image: Image?
    let options: [T?]
    @Binding var selectedOption: T
    let accessibilityIdentifier: String?

    let iconProvider: ((T) -> Image?)?
    let onOpen: (() -> Void)?

    @Environment(\.isEnabled) private var isEnabled: Bool

    /// Initializes a SettingsPickerCellView.
    /// Use a custom picker that mimics the MenuPickerStyle
    /// But with specific design
    /// - Parameters:
    ///   - label: The label to display above the Picker.
    ///   - subtitle: Optional subtitle text displayed below the label.
    ///   - renderSubtitleAsMarkdown: When true, the subtitle is parsed as Markdown so links are tappable and tinted with the accent color.
    ///   - image: Optional image displayed to the left of the label.
    ///   - options: An array of options of generic type `T` that conforms to CustomStringConvertible.
    ///   - selectedOption: A binding to a state variable that represents the selected option.
    ///   - onOpen: Called when the user first opens the picker on each visit to the screen.
    init(label: String, subtitle: String? = nil, renderSubtitleAsMarkdown: Bool = false, image: Image? = nil, options: [T?], selectedOption: Binding<T>,
         accessibilityIdentifier: String? = nil,
         iconProvider: ((T) -> Image?)? = nil, onOpen: (() -> Void)? = nil) {
        self.label = label
        self.subtitle = subtitle
        self.renderSubtitleAsMarkdown = renderSubtitleAsMarkdown
        self.image = image
        self.options = options
        self._selectedOption = selectedOption
        self.accessibilityIdentifier = accessibilityIdentifier
        self.iconProvider = iconProvider
        self.onOpen = onOpen
    }

    var body: some View {
        HStack(alignment: .center) {
            HStack(alignment: .top) {
                if let image {
                    image
                        .padding(.top, -2)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(label)
                        .daxBodyRegular()
                        .foregroundColor(isEnabled ? Color(designSystemColor: .textPrimary): Color(designSystemColor: .textSecondary))
                    if let subtitle {
                        Group {
                            if renderSubtitleAsMarkdown {
                                Text(LocalizedStringKey(subtitle))
                                    .tint(Color(designSystemColor: .accentPrimary))
                            } else {
                                Text(subtitle)
                            }
                        }
                        .daxFootnoteRegular()
                        .foregroundColor(Color(designSystemColor: .textSecondary))
                    }
                }
                .layoutPriority(-1)
            }
            // The label and the selected option share the row before the spacer takes any; either wraps when both are long.
            .layoutPriority(1)
            Spacer(minLength: 16)
            Menu {
                ForEach(options, id: \.self) { option in

                    if let option {
                        getButtonWithAction(action: { self.selectedOption = option },
                                            option: option.description,
                                            selected: option == selectedOption,
                                            icon: iconProvider?(option))
                    } else {
                        Divider()
                    }

                }
                // A Menu swallows taps on its label, so its content appearing is the open event.
                // ponytail: SwiftUI shows the content only once per screen visit, so later opens in the same visit are not reported.
                .onAppear { onOpen?() }
            } label: {
                HStack {
                    pickerSelectionLabel

                    Image(systemName: "chevron.up.chevron.down")
                        .font(Font.system(.footnote).weight(.bold))
                        .foregroundColor(Color(UIColor.tertiaryLabel))
                        .padding(.trailing, -2)
                }
            }
            .layoutPriority(1)
            .modifier(OptionalAccessibilityIdentifierModifier(identifier: accessibilityIdentifier))
        }
        .listRowBackground(Color(designSystemColor: .surfaceTertiary))
    }

    private var pickerSelectionLabel: some View {
        ZStack(alignment: .trailing) {
            ForEach(options.compactMap { $0 }, id: \.self) { option in
                Text(option.description)
                    .daxSubheadRegular()
                    .lineLimit(1)
                    .hidden()
            }

            Text(selectedOption.description)
                .daxSubheadRegular()
                .foregroundColor(Color(designSystemColor: .textSecondary))
                .multilineTextAlignment(.trailing)
        }
    }

    private func getButtonWithAction(action: @escaping () -> Void,
                                     option: String,
                                     selected: Bool,
                                     icon: Image?) -> some View {
        return Toggle(isOn: Binding<Bool>(get: {
            selected
        }, set: { _ in
            action()
        }), label: {
            Label(title: {
                Text(option)
            }, icon: {
                if let icon {
                    icon
                }
            })
        })
    }
}

private struct OptionalAccessibilityIdentifierModifier: ViewModifier {
    let identifier: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

/// A simple settings cell that can act as a link and include a disclosure indicator
struct SettingsCustomCell<Content: View>: View {
    var content: Content
    var action: () -> Void
    var disclosureIndicator: Bool
    var isButton: Bool
    var shouldShowWinBackOffer: Bool

    /// Initializes a `SettingsCustomCell`.
    /// - Parameters:
    ///   - content: A SwiftUI View to be displayed in the cell.
    ///   - action: The closure to execute when the view is tapped.
    ///   - disclosureIndicator: A Boolean value that determines if the cell shows a disclosure
    ///    indicator.
    ///   - isButton: Disables the tap actions on the cell if true
    ///   - shouldShowWinBackOffer: Displays win-back offer badge next to the content
    init(@ViewBuilder content: () -> Content, action: @escaping () -> Void = {}, disclosureIndicator: Bool = false, isButton: Bool = false, shouldShowWinBackOffer: Bool = false) {
        self.content = content()
        self.action = action
        self.disclosureIndicator = disclosureIndicator
        self.isButton = isButton
        self.shouldShowWinBackOffer = shouldShowWinBackOffer
    }

    var body: some View {
        Group {
            if isButton {
                ZStack {
                    Button(action: action) {
                        cellContent
                    }
                    .buttonStyle(PlainButtonStyle())
                    .contentShape(Rectangle())
                    .frame(maxWidth: .infinity)
                    .onTapGesture {
                        action() // We need this to make sure tap target is expanded to frame
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                cellContent
            }
        }
        .listRowBackground(Color(designSystemColor: .surfaceTertiary))
    }

    private var cellContent: some View {
        HStack {
            content
            if shouldShowWinBackOffer {
                BadgeView(text: UserText.winBackCampaignMenuBadgeText)
            }
            Spacer()
            if disclosureIndicator {
                SettingsCellComponents.chevron
            }
        }
    }
}

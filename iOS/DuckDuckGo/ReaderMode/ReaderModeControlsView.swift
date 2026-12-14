//
//  ReaderModeControlsView.swift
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

// Prototype copy: placeholder until the copy team reviews it, so it stays out of Localizable.strings.
enum ReaderModeText {
    static let readerMode = "Reader Mode"
    static let show = "Show Reader Mode"
    static let hide = "Hide Reader Mode"
    static let textSize = "Text Size"
    static let smaller = "Smaller Text"
    static let larger = "Larger Text"
    static let font = "Font"
    static let theme = "Theme"
    static let offerTitle = "Read in Reader Mode?"
    static let offerSubtitle = "Without ads or menus"
    static let offerButton = "Show"
    static let tip = "Reader Mode is always in the menu"
    static let menuHint = "Menu, Reader Mode available"

    static func name(_ font: ReaderAppearance.Font) -> String { font == .serif ? "Serif" : "Sans Serif" }
    static func name(_ theme: ReaderAppearance.Theme) -> String { theme == .light ? "Light" : "Dark" }
}

/// Art from the design prototype (app-design-workspace, karl/reader-mode); Aa and Text Size come from the design system.
enum ReaderModeGlyph {
    /// The 24pt Reader glyph, a template.
    static var reader: UIImage { UIImage(named: "Reader-24") ?? UIImage() }
    /// The Reader glyph at another size, still a template: 22pt on the filled reading button.
    static func reader(size: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
            reader.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
        }.withRenderingMode(.alwaysTemplate)
    }
    /// The coloured pictogram for the offer banner and the ☰ tip.
    static var pictogram: UIImage { UIImage(named: "Reader-Pictogram-56") ?? UIImage() }
    static var aa: UIImage { DesignSystemImages.Glyphs.Size24.typeSize }
    static var smaller: UIImage { DesignSystemImages.Glyphs.Size24.fontSmaller }
    static var larger: UIImage { DesignSystemImages.Glyphs.Size24.fontLarger }
    static var chevronDown: UIImage { UIImage(named: "Chevron-Down-12") ?? UIImage() }
}

/// Drives the controls. Changes apply straight away and are shared by every site.
final class ReaderModeControlsModel: ObservableObject {

    enum Presentation {
        /// The ☰ row's sheet: Show or Hide, then Aa.
        case menuSheet
        /// Aa on iPhone: Hide, then Aa.
        case aaSheet
        /// Aa on iPad: the controls alone.
        case popover
    }

    @Published var appearance: ReaderAppearance {
        didSet { onChange(appearance) }
    }
    let presentation: Presentation
    let isReading: Bool
    let isAvailable: Bool
    var onToggleReader: () -> Void = {}
    var onClose: () -> Void = {}
    private let onChange: (ReaderAppearance) -> Void

    init(appearance: ReaderAppearance, presentation: Presentation, isReading: Bool, isAvailable: Bool, onChange: @escaping (ReaderAppearance) -> Void) {
        self.appearance = appearance
        self.presentation = presentation
        self.isReading = isReading
        self.isAvailable = isAvailable
        self.onChange = onChange
    }
}

struct ReaderModeControlsView: View {

    /// Figma "Reader/Aa sheet (iPhone)", node 113:24341.
    enum Metrics {
        static let grabber: CGFloat = 17
        static let header: CGFloat = 56
        static let group: CGFloat = 48
        static let gap: CGFloat = 14
        static let radius: CGFloat = 24
        static let bottom: CGFloat = 24
        static let popoverWidth: CGFloat = 340

        /// The height the content needs, so the sheet or popover fits it exactly.
        static func height(for presentation: ReaderModeControlsModel.Presentation) -> CGFloat {
            let controls = group + gap + (2 * group + 0.5)
            switch presentation {
            case .popover: return 16 + controls + 16
            case .menuSheet, .aaSheet: return grabber + header + group + gap + controls + bottom
            }
        }
    }

    @ObservedObject var model: ReaderModeControlsModel

    var body: some View {
        VStack(spacing: 0) {
            if model.presentation != .popover {
                header
            }
            VStack(spacing: Metrics.gap) {
                if model.presentation != .popover {
                    toggleCapsule
                }
                textSizeStepper
                picks
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, model.presentation == .popover ? 16 : Metrics.grabber)
        .padding(.bottom, model.presentation == .popover ? 16 : Metrics.bottom)
        .frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.container, edges: .bottom)
        .background(Color(designSystemColor: .background).ignoresSafeArea())
    }

    private var header: some View {
        ZStack(alignment: .top) {
            Text(ReaderModeText.readerMode)
                .font(.system(size: 17, weight: .semibold))
                .tracking(-0.43)
                .foregroundColor(Color(designSystemColor: .textPrimary))
                .padding(.top, 11)
                .accessibilityAddTraits(.isHeader)
                .accessibilitySortPriority(1)
            HStack {
                Spacer()
                Button(action: model.onClose) {
                    Image(uiImage: DesignSystemImages.Glyphs.Size24.close)
                }
                .buttonStyle(GlassCloseButtonStyle.sheet)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("ReaderMode.close")
            }
        }
        .frame(height: Metrics.header, alignment: .top)
    }

    private var toggleCapsule: some View {
        Button(action: model.onToggleReader) {
            Text(model.isReading ? ReaderModeText.hide : ReaderModeText.show)
                .font(.system(size: 15))
                .foregroundColor(Color(designSystemColor: .accentTextPrimary))
                .frame(maxWidth: .infinity)
                .frame(height: Metrics.group)
                .background(Capsule().fill(Color(designSystemColor: .surfaceTertiary)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!model.isAvailable)
        .opacity(model.isAvailable ? 1 : 0.4)
        .accessibilityIdentifier("ReaderMode.toggle")
    }

    private var textSizeStepper: some View {
        HStack(spacing: 0) {
            stepButton(ReaderModeGlyph.smaller, enabled: model.appearance.canMakeTextSmaller, label: ReaderModeText.smaller, id: "ReaderMode.smaller") {
                model.appearance.textSizeIndex -= 1
            }
            stepDivider
            Text("\(Int((model.appearance.textScale * 100).rounded()))%")
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(Color(designSystemColor: .textSecondary))
                .frame(width: 48)
                .padding(.horizontal, 20)
                .accessibilityLabel(ReaderModeText.textSize)
                .accessibilityValue("\(Int((model.appearance.textScale * 100).rounded()))%")
                .accessibilityIdentifier("ReaderMode.textSizeValue")
            stepDivider
            stepButton(ReaderModeGlyph.larger, enabled: model.appearance.canMakeTextLarger, label: ReaderModeText.larger, id: "ReaderMode.larger") {
                model.appearance.textSizeIndex += 1
            }
        }
        .frame(height: Metrics.group)
        .background(RoundedRectangle(cornerRadius: Metrics.radius).fill(Color(designSystemColor: .surfaceTertiary)))
    }

    private func stepButton(_ image: UIImage, enabled: Bool, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(uiImage: image).renderingMode(.template)
                .foregroundColor(Color(designSystemColor: enabled ? .textPrimary : .textTertiary))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private var stepDivider: some View {
        Rectangle().fill(Color(designSystemColor: .decorationSecondary)).frame(width: 1, height: 24)
    }

    private var picks: some View {
        VStack(spacing: 0) {
            pickRow(ReaderModeText.font) {
                Menu {
                    Picker(ReaderModeText.font, selection: $model.appearance.font) {
                        ForEach(ReaderAppearance.Font.allCases, id: \.self) { Text(ReaderModeText.name($0)).tag($0) }
                    }
                } label: {
                    pill(ReaderModeText.name(model.appearance.font)) {
                        Text("Aa")
                            .font(.system(size: 17, design: model.appearance.font == .serif ? .serif : .default))
                            .foregroundColor(Color(designSystemColor: .textPrimary))
                            .frame(width: 24, height: 20)
                    }
                }
                .accessibilityIdentifier("ReaderMode.font")
            }
            Rectangle().fill(Color(designSystemColor: .decorationPrimary)).frame(height: 0.5)
            pickRow(ReaderModeText.theme) {
                Menu {
                    Picker(ReaderModeText.theme, selection: $model.appearance.theme) {
                        ForEach(ReaderAppearance.Theme.allCases, id: \.self) { theme in
                            Label(ReaderModeText.name(theme), systemImage: theme == .light ? "circle" : "circle.fill").tag(theme)
                        }
                    }
                } label: {
                    pill(ReaderModeText.name(model.appearance.theme)) { swatch(model.appearance.theme) }
                }
                .accessibilityIdentifier("ReaderMode.theme")
            }
        }
        .background(RoundedRectangle(cornerRadius: Metrics.radius).fill(Color(designSystemColor: .surfaceTertiary)))
    }

    private func pickRow<Control: View>(_ title: String, @ViewBuilder picker: () -> Control) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 15))
                .foregroundColor(Color(designSystemColor: .textPrimary))
            Spacer()
            picker()
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(minHeight: Metrics.group)
    }

    private func pill<Leading: View>(_ value: String, @ViewBuilder leading: () -> Leading) -> some View {
        HStack(spacing: 8) {
            leading()
            Text(value)
                .font(.system(size: 15))
                .foregroundColor(Color(designSystemColor: .textSecondary))
            Image(uiImage: ReaderModeGlyph.chevronDown)
                .renderingMode(.template)
                .foregroundColor(Color(designSystemColor: .textSecondary))
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .contentShape(Capsule())
    }

    /// The theme's own page colour, drawn in that theme's mode.
    private func swatch(_ theme: ReaderAppearance.Theme) -> some View {
        Circle()
            .fill(Color(designSystemColor: .background))
            .overlay(Circle().strokeBorder(Color(designSystemColor: .decorationSecondary), lineWidth: 1))
            .frame(width: 18, height: 18)
            .environment(\.colorScheme, theme == .light ? .light : .dark)
    }
}

//
//  GlassCloseButtonStyle.swift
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

#if os(iOS)

/// Matches the system close-sheet button: a Liquid Glass circle on iOS 26 and later.
/// Earlier versions, and Reduce Transparency, keep the filled circle from `CloseButtonStyle`.
public struct GlassCloseButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// A fixed circle; nil sizes the circle to the icon, with the same padding as `CloseButtonStyle`.
    private let diameter: CGFloat?

    /// Sized to the icon, with the same padding as `CloseButtonStyle`.
    public init() {
        diameter = nil
    }

    private init(diameter: CGFloat) {
        self.diameter = diameter
    }

    /// The close button at the top of a sheet, such as the Fire confirmation: a 44 pt circle like the system's.
    /// Place it 16 pt from the sheet's top and trailing edges.
    public static var sheet: GlassCloseButtonStyle {
        GlassCloseButtonStyle(diameter: 44)
    }

    @ViewBuilder
    public func makeBody(configuration: Configuration) -> some View {
        if let diameter {
            fixedCircle(configuration, diameter: diameter)
        } else if #available(iOS 26, *), !reduceTransparency {
            configuration.label
                .foregroundColor(Color(designSystemColor: .icons))
                .padding(CloseButtonStyle.Constant.padding)
                .glassEffect(.regular.interactive(), in: Circle())
                .padding(CloseButtonStyle.Constant.padding)
                .contentShape(Circle())
        } else {
            CloseButtonStyle().makeBody(configuration: configuration)
        }
    }

    @ViewBuilder
    private func fixedCircle(_ configuration: Configuration, diameter: CGFloat) -> some View {
        if #available(iOS 26, *), !reduceTransparency {
            configuration.label
                .foregroundColor(Color(designSystemColor: .icons))
                .frame(width: diameter, height: diameter)
                .glassEffect(.regular.interactive(), in: Circle())
                .contentShape(Circle())
        } else {
            let fill: DesignSystemColor = configuration.isPressed ? .controlsFillTertiary : .controlsFillPrimary
            configuration.label
                .foregroundColor(Color(designSystemColor: .iconsSecondary))
                .frame(width: diameter, height: diameter)
                .background(Color(designSystemColor: fill), in: Circle())
                .contentShape(Circle())
        }
    }
}

#endif // os(iOS)

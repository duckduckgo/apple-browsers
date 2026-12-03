//
//  CircularToolbarButtonStyle.swift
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

#if os(iOS)

import DesignResourcesKit
import SwiftUI

/// 44pt circle like default iOS buttons. On iOS 26+ the close button adopts the native glass look;
/// earlier versions keep the filled circle. A non-close button has no resting background so close stays first in the hierarchy.
public struct CircularToolbarButtonStyle: ButtonStyle {

    public static let size: CGFloat = 44

    let isClose: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(isClose: Bool) {
        self.isClose = isClose
    }

    public func makeBody(configuration: Configuration) -> some View {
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
            .frame(width: Self.size, height: Self.size)
    }

    private func backgroundColor(isPressed: Bool) -> Color {
        if isPressed { return Color(designSystemColor: .controlsFillTertiary) }
        return isClose ? Color(designSystemColor: .controlsFillPrimary) : .clear
    }
}

#endif

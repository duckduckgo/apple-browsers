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

    public init() { }

    @ViewBuilder
    public func makeBody(configuration: Configuration) -> some View {
        if #available(iOS 26, *), !reduceTransparency {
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
}

#endif // os(iOS)

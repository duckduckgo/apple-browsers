//
//  LaunchPromptScrollingLayout.swift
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

/// A launch prompt's layout for text larger than Extra Large: the header and footer stay pinned and the content scrolls
/// between them when the sheet can't fit it. It reports the height it needs without scrolling, so the presenter can
/// grow the sheet to fit, up to the screen.
struct LaunchPromptScrollingLayout<Header: View, Content: View, Footer: View>: View {

    let onFittingHeightChange: (CGFloat) -> Void
    @ViewBuilder let header: Header
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            header.reportsHeight(of: .header)
            ScrollView {
                content.reportsHeight(of: .content)
            }
            .scrollBouncesOnlyWhenScrollable()
            footer.reportsHeight(of: .footer)
        }
        .onPreferenceChange(LaunchPromptPartHeights.self) { heights in
            onFittingHeightChange(heights.values.reduce(0, +).rounded(.up))
        }
    }
}

private enum LaunchPromptPart {
    case header, content, footer
}

private struct LaunchPromptPartHeights: PreferenceKey {
    static let defaultValue: [LaunchPromptPart: CGFloat] = [:]

    static func reduce(value: inout [LaunchPromptPart: CGFloat], nextValue: () -> [LaunchPromptPart: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, updated in updated })
    }
}

private extension View {

    func reportsHeight(of part: LaunchPromptPart) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: LaunchPromptPartHeights.self, value: [part: geometry.size.height])
            }
        }
    }

    /// A sheet sized to its content would otherwise bounce on a drag that should swipe it down.
    @ViewBuilder
    func scrollBouncesOnlyWhenScrollable() -> some View {
        if #available(iOS 16.4, *) {
            scrollBounceBehavior(.basedOnSize)
        } else {
            self
        }
    }
}
